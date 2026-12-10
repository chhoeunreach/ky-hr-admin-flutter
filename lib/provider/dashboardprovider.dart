import 'package:cnattendance/features/attendance/presence_tracker_service.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:core';
import 'dart:io';
import 'dart:math' as Random;

import 'package:awesome_notifications/awesome_notifications.dart';
import 'package:cnattendance/core/ky_security/ky_http.dart';
import 'package:cnattendance/core/ky_security/ky_security_manager.dart';
import 'package:cnattendance/data/source/datastore/preferences.dart';
import 'package:cnattendance/data/source/network/model/attendancestatus/AttendanceStatusResponse.dart';
import 'package:cnattendance/data/source/network/model/dashboard/Dashboardresponse.dart';
import 'package:cnattendance/data/source/network/model/dashboard/EmployeeTodayAttendance.dart';
import 'package:cnattendance/data/source/network/model/dashboard/Feature.dart';
import 'package:cnattendance/data/source/network/model/dashboard/Overview.dart';
import 'package:cnattendance/data/source/network/model/dashboard/User.dart';
import 'package:cnattendance/data/source/network/model/eventlistresponse/eventdetailresponse.dart';
import 'package:cnattendance/data/source/network/model/teamsheet/Employee.dart'
    as employees;
import 'package:cnattendance/data/source/network/model/trainingresponse/trainingresponse.dart';
import 'package:cnattendance/model/award.dart';
import 'package:cnattendance/features/daily_records/branch_route_storage.dart';
import 'package:cnattendance/models/monthly_attendance_summary.dart';
import 'package:cnattendance/models/top_bonus_employee.dart';
import 'package:cnattendance/model/holiday.dart';
import 'package:cnattendance/screen/auth/login_screen.dart';
import 'package:cnattendance/services/device_clock_monitor.dart';
import 'package:cnattendance/services/device_clock_service.dart';
import 'package:cnattendance/utils/app_device_info.dart';
import 'package:cnattendance/utils/constant.dart';
import 'package:cnattendance/utils/locationstatus.dart';
import 'package:cnattendance/utils/wifiinfo.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_translate/flutter_translate.dart';
import 'package:geocoding/geocoding.dart';
import 'package:geolocator/geolocator.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:nepali_date_picker/nepali_date_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:cnattendance/core/theme/app_colors.dart';

class DashboardProvider with ChangeNotifier {
  DashboardProvider({
    Preferences? attendanceSummaryPreferences,
    http.Client? attendanceSummaryClient,
  })  : _monthlySummaryPreferences =
            attendanceSummaryPreferences ?? Preferences(),
        _monthlySummaryClient = attendanceSummaryClient;

  final Preferences _monthlySummaryPreferences;
  final http.Client? _monthlySummaryClient;
  MonthlyAttendanceSummary? monthlyAttendanceSummary;
  List<TopBonusEmployee> topBonusEmployees = const [];
  bool employeeOnline = false;
  int _monthlySummaryRevision = 0;
  bool _summaryDisposed = false;

  @override
  void dispose() {
    _summaryDisposed = true;
    _monthlySummaryRevision++;
    super.dispose();
  }

  Future<void> refreshMonthlyAttendanceSummary() async {
    if (_summaryDisposed) return;
    final revision = ++_monthlySummaryRevision;
    monthlyAttendanceSummary = null;
    notifyListeners();
    try {
      final preferences = _monthlySummaryPreferences;
      final uri = Uri.parse(
          '${await preferences.getAppUrl()}${Constant.DASHBOARD_URL}/attendance-summary');
      final headers = {
        'Accept': 'application/json',
        'Authorization': 'Bearer ${await preferences.getToken()}',
      };
      final client = _monthlySummaryClient;
      final response = await (client == null
              ? KyHttp.get(uri, headers: headers)
              : KyHttp.getWithClient(client, uri, headers: headers))
          .timeout(const Duration(seconds: 15));
      if (revision != _monthlySummaryRevision) return;
      monthlyAttendanceSummary = response.statusCode == 200
          ? MonthlyAttendanceSummary.fromJson(jsonDecode(response.body)['data'])
          : null;
    } catch (_) {
      if (revision != _monthlySummaryRevision) return;
      monthlyAttendanceSummary = null;
    }
    notifyListeners();
  }

  final Map<String, String> _overviewList = {
    'present': '0',
    'holiday': '0',
    'leave': '0',
    'request': '0',
    'total_project': '0',
    'total_task': '0',
    'total_awards': '0',
    'active_training': '0',
    'active_event': '0',
  };

  late Map<String, String> features = {};
  Map<String, List<String>> mobileLayout = {};
  Map<String, Map<String, int>> mobileLayoutPositions = {};
  bool mobileLayoutConfigured = false;
  String mobileLayoutInitialTab = 'home';

  bool isMobileMenuAt(String menu, String zone) {
    if (!mobileLayoutConfigured || !mobileLayout.containsKey(menu)) return true;
    return mobileLayout[menu]?.contains(zone) ?? true;
  }

  int mobileMenuPosition(String menu, String zone) =>
      mobileLayoutPositions[menu]?[zone] ?? 1 << 20;

  List<String> mobileMenusAt(String zone) {
    final menus = mobileLayout.entries
        .where((entry) => entry.value.contains(zone))
        .map((entry) => entry.key)
        .toList();
    menus.sort((left, right) => mobileMenuPosition(left, zone)
        .compareTo(mobileMenuPosition(right, zone)));
    return menus;
  }

  final Map<String, double> locationStatus = {
    'latitude': 0.0,
    'longitude': 0.0,
  };

  static const Duration _locationCacheTtl = Duration(seconds: 10);
  static const double _defaultWorkspaceRadiusMeters = 100;
  static const double scanAttendanceMaxAccuracyMeters = 100;
  DateTime? _lastLocationRefreshAt;
  final Map<String, String> _addressCache = {};

  var department = "";
  var branch = "";
  List<PaymentQrCode> paymentQrCodes = [];
  String? _scheduledShiftsSignature;

  Map<String, String> get overviewList {
    return _overviewList;
  }

  final Map<String, dynamic> _attendanceList = {
    'check-in': '-',
    'check-out': '-',
    'production_hour': '0 hr 0 min',
    'production-time': 0.0
  };

  List<employees.Employee> employeeList = [];

  bool isAD = true;
  bool isNoteEnabled = false;
  bool isAttendanceSelfieEnabled = false;
  bool isAttendanceMapEnabled = true;
  bool isWorkspaceRadiusEnabled = true;
  String attendanceMapUrl = '';
  bool isLocationEnabled = false;
  bool animated = true;
  bool isBirthdayWished = false;
  List<String> attendanceMethods = [];
  double? currentLocationAccuracyMeters;

  double? workspaceLatitude;
  double? workspaceLongitude;
  double? workspaceRadiusMeters;
  double? lastWorkspaceDistanceMeters;

  Holiday? holiday;
  Award? award;
  Training? training;
  EventApi? event;

  final noteController = TextEditingController();

  Map<String, dynamic> get attendanceList {
    return _attendanceList;
  }

  final List<double> _weeklyReport = [];

  List<double> get weeklyReport {
    return _weeklyReport;
  }

  List<BarChartGroupData> barchartValue = [];

  List<BarChartGroupData> rawBarGroups = [];
  List<BarChartGroupData> showingBarGroups = [];

  void buildgraph() {
    const int daysInWeek = 7;
    for (int i = 0; i < daysInWeek; i++) {
      barchartValue.add(makeGroupData(i, 0));
    }

    rawBarGroups.addAll(barchartValue);
    showingBarGroups.addAll(rawBarGroups);
  }

  Future<void> checkAD() async {
    final Preferences preferences = Preferences();
    isAD = await preferences.getEnglishDate();
    notifyListeners();
  }

  Future<void> getFeatures() async {
    final Preferences preferences = Preferences();
    features = await preferences.getFeatures();
    mobileLayout = await preferences.getRoleMobileLayout();
    mobileLayoutPositions = await preferences.getRoleMobileLayoutPositions();
    mobileLayoutConfigured = await preferences.isRoleMobileLayoutConfigured();
    mobileLayoutInitialTab = await preferences.getRoleMobileInitialTab();
    notifyListeners();
  }

  int _featureRequest = 0;
  int _lastAppliedFeatureRequest = 0;

  Future<void> refreshMobileFeatures() async {
    final request = ++_featureRequest;
    final preferences = Preferences();
    final token = await preferences.getToken();
    if (token.isEmpty) return;

    try {
      final base = await preferences.getAppUrl();
      final response = await KyHttp.get(
        Uri.parse('$base${Constant.MOBILE_FEATURES_URL}'),
        headers: {
          'Accept': 'application/json',
          'Authorization': 'Bearer $token'
        },
      ).timeout(const Duration(seconds: 8));
      if (response.statusCode != 200) return;
      final payload = _decodeResponseBody(response.body);
      final data = payload['data'];
      if (data is! List ||
          data.isEmpty ||
          !data.every((item) =>
              item is Map &&
              item['key'] is String &&
              item['key'].toString().isNotEmpty &&
              item.containsKey('status'))) {
        return;
      }
      if (token != await preferences.getToken() ||
          request < _lastAppliedFeatureRequest ||
          _summaryDisposed) return;
      _lastAppliedFeatureRequest = request;
      await controlFeatures(data.map(Feature.fromJson).toList());

      final layoutResponse = await KyHttp.get(
        Uri.parse('$base${Constant.MOBILE_LAYOUT_URL}'),
        headers: {
          'Accept': 'application/json',
          'Authorization': 'Bearer $token',
        },
      ).timeout(const Duration(seconds: 8));
      if (layoutResponse.statusCode == 200 &&
          token == await preferences.getToken() &&
          request == _lastAppliedFeatureRequest &&
          !_summaryDisposed) {
        final layoutPayload = _decodeResponseBody(layoutResponse.body);
        final rawLayout = layoutPayload['data'];
        if (rawLayout is Map) {
          mobileLayoutConfigured = layoutPayload['configured'] == true;
          mobileLayout = mobileLayoutConfigured
              ? Map<String, List<String>>.fromEntries(
                  rawLayout.entries.map((entry) => MapEntry(
                        entry.key.toString(),
                        entry.value is List
                            ? (entry.value as List)
                                .map((zone) => zone.toString())
                                .toList()
                            : <String>[],
                      )),
                )
              : <String, List<String>>{};
          final rawPositions = layoutPayload['positions'];
          mobileLayoutPositions = mobileLayoutConfigured && rawPositions is Map
              ? Map<String, Map<String, int>>.fromEntries(
                  rawPositions.entries.map((entry) {
                    final zonePositions = entry.value is Map
                        ? Map<String, int>.fromEntries(
                            (entry.value as Map)
                                .entries
                                .map((position) => MapEntry(
                                      position.key.toString(),
                                      int.tryParse(position.value.toString()) ??
                                          0,
                                    )),
                          )
                        : <String, int>{};
                    return MapEntry(entry.key.toString(), zonePositions);
                  }),
                )
              : <String, Map<String, int>>{};
          mobileLayoutInitialTab =
              layoutPayload['initial_tab']?.toString() ?? 'home';
          await preferences.cacheRoleMobileLayout(
            mobileLayoutConfigured,
            mobileLayout,
            positions: mobileLayoutPositions,
            initialTab: mobileLayoutInitialTab,
          );
        }
      }
      notifyListeners();
    } catch (_) {
      // Server authorization still applies while the last snapshot is shown.
    }
  }

  Future<Dashboardresponse> getDashboard() async {
    final featureRequest = ++_featureRequest;
    final summaryRevision = _monthlySummaryRevision;
    final preferences = Preferences();
    final uri =
        Uri.parse(await preferences.getAppUrl() + Constant.DASHBOARD_URL);

    final token = await preferences.getToken();

    final headers = <String, String>{
      'Content-Type': 'application/json',
      'Accept': 'application/json; charset=UTF-8',
      'Authorization': 'Bearer $token',
    };

    try {
      final appDetails = await AppDeviceInfo.getDetails();
      if (appDetails.appVersion.isNotEmpty) {
        headers['X-App-Version'] = appDetails.appVersion;
        headers['App-Version'] = appDetails.appVersion;
      }
    } catch (error) {
      if (kDebugMode)
        debugPrint('Dashboard: failed to read app version details: $error');
    }

    final signedHeaders = await KySecurityManager.shared.authorizeRequest(
      method: 'GET',
      uri: uri,
      body: '',
      existingHeaders: headers,
    );
    if (signedHeaders != null) headers.addAll(signedHeaders);
    final response = await KyHttp.get(uri, headers: headers);
    final responseData = _decodeResponseBody(response.body);

    if (response.statusCode == 200) {
      _updateWorkspaceLocationFromResponse(responseData);
      final dashboardResponse = Dashboardresponse.fromJson(responseData);

      department = dashboardResponse.data.user.department;
      branch = dashboardResponse.data.user.branch;
      paymentQrCodes = dashboardResponse.data.user.paymentQrCodes;
      employeeOnline = dashboardResponse.data.user.onlineStatus;

      if (dashboardResponse.data.user.dob != "") {
        final dob =
            DateFormat("yyyy-MM-dd").parse(dashboardResponse.data.user.dob);
        final currentDate = DateTime.now();
        final isBirthday =
            dob.month == currentDate.month && currentDate.day == dob.day;

        if (isBirthday) {
          if (!await preferences.getBirthdayWished()) {
            isBirthdayWished = false;
            preferences.saveBirthdayWished(true);
          } else {
            isBirthdayWished = true;
          }
        } else {
          preferences.saveBirthdayWished(false);
          isBirthdayWished = true;
        }
      }

      if (summaryRevision == _monthlySummaryRevision) {
        monthlyAttendanceSummary =
            dashboardResponse.data.monthlyAttendanceSummary;
      }
      topBonusEmployees = dashboardResponse.data.topBonusEmployees;
      // Set every field the home screen reads, then notify once. Previously
      // this path emitted 3-4 notifications, rebuilding the whole dashboard
      // each time while the response was still being processed.
      updateAttendanceStatus(dashboardResponse.data.employeeTodayAttendance,
          notify: false);
      updateOverView(dashboardResponse.data.overview, notify: false);
      makeWeeklyReport(dashboardResponse.data.employeeWeeklyReport,
          notify: false);
      if (token == await preferences.getToken() &&
          featureRequest >= _lastAppliedFeatureRequest) {
        _lastAppliedFeatureRequest = featureRequest;
        await controlFeatures(dashboardResponse.data.features);
      }

      employeeList = dashboardResponse.data.employee;
      isAttendanceSelfieEnabled = dashboardResponse.data.attendance_selfie;
      isAttendanceMapEnabled = dashboardResponse.data.attendance_map;
      isWorkspaceRadiusEnabled =
          dashboardResponse.data.attendance_location_radius_enabled;
      attendanceMapUrl = dashboardResponse.data.attendance_map_url;
      attendanceMethods = dashboardResponse.data.attedanceMethod;

      // Independent SharedPreferences reads in parallel instead of serially.
      final dashboardReads = await Future.wait<Object?>([
        preferences.getNote(),
        preferences.getEnableLocation(),
        preferences.getEnglishDate(),
      ]);
      isNoteEnabled = dashboardReads[0] as bool;
      isLocationEnabled = dashboardReads[1] as bool;
      isAD = dashboardReads[2] as bool;

      final holidayResponse = dashboardResponse.data.holiday;
      final recentAwardResponse = dashboardResponse.data.recentAward;
      event = dashboardResponse.data.recentEvent;
      training = dashboardResponse.data.recentTraining;

      if (holidayResponse != null) {
        final DateTime tempDate =
            DateFormat("yyyy-MM-dd").parse(holidayResponse.eventDate);

        final NepaliDateTime nepaliDate = tempDate.toNepaliDateTime();
        holiday = Holiday(
            id: holidayResponse.id,
            day: isAD
                ? DateFormat('dd').format(tempDate)
                : NepaliDateFormat('dd').format(nepaliDate),
            month: isAD
                ? DateFormat('MMM').format(tempDate)
                : NepaliDateFormat('MMMM').format(nepaliDate),
            title: holidayResponse.event,
            description: holidayResponse.description,
            dateTime: tempDate,
            isPublicHoliday: holidayResponse.isPublicHoliday);
      } else {
        holiday = null;
      }

      if (recentAwardResponse != null) {
        award = Award(
            award_description: recentAwardResponse.award_description,
            award_name: recentAwardResponse.award_name,
            awarded_by: recentAwardResponse.awarded_by,
            awarded_date: recentAwardResponse.awarded_date,
            employee_name: recentAwardResponse.employee_name,
            gift_description: recentAwardResponse.gift_description,
            gift_item: recentAwardResponse.gift_item,
            id: recentAwardResponse.id,
            image: recentAwardResponse.image,
            awardImage: recentAwardResponse.awardImage,
            reward_code: recentAwardResponse.reward_code);
      } else {
        award = null;
      }

      // Everything visible is ready: paint the dashboard once.
      notifyListeners();

      // Persistence and notification scheduling are not required for the first
      // frame. Fire-and-forget them so slow disk/platform-channel work never
      // delays rendering or the next interaction.
      unawaited(preferences.saveUserDashboard(dashboardResponse.data.user));
      preferences.saveShowNfc(dashboardResponse.data.addNfc);
      preferences.saveNote(dashboardResponse.data.attendance_note);
      preferences
          .saveEmployeeLocation(dashboardResponse.data.employee_location);

      final startTime = DateFormat("hh:mm a")
          .parse(dashboardResponse.data.officeTime.startTime);
      final endTime = DateFormat("hh:mm a")
          .parse(dashboardResponse.data.officeTime.endTime);

      final now = DateTime.now();
      final todayStart = DateTime(now.year, now.month, now.day);
      final upcomingShifts = dashboardResponse.data.shift_dates.where((shift) {
        try {
          final shiftDate = DateFormat('yyyy-MM-dd').parse(shift);
          final diffDays = shiftDate.difference(todayStart).inDays;
          return diffDays >= 0 && diffDays <= 2;
        } catch (_) {
          return false;
        }
      }).toList();

      if (upcomingShifts.isNotEmpty) {
        // Re-scheduling cancels and recreates every notification; only do that
        // when the relevant schedule actually changed (e.g. once per day),
        // not on every home-page focus refresh.
        final signature =
            '${upcomingShifts.join(',')}|${startTime.hour}:${startTime.minute}|${endTime.hour}:${endTime.minute}';
        if (signature != _scheduledShiftsSignature) {
          _scheduledShiftsSignature = signature;
          unawaited(
              _scheduleShiftNotifications(upcomingShifts, startTime, endTime));
        }
      }

      return dashboardResponse;
    } else {
      if (response.statusCode == 401) {
        preferences.clearPrefs();
        Get.offAll(LoginScreen());
      }

      final serverMessage = responseData['message']?.toString() ??
          'Dashboard request failed (${response.statusCode})';
      final errorMessage = response.statusCode >= 500
          ? 'Dashboard is temporarily unavailable. Please try again later.'
          : serverMessage;
      throw errorMessage;
    }
  }

  Map<String, dynamic> _decodeResponseBody(String body) {
    try {
      final decoded = json.decode(body);
      if (decoded is Map<String, dynamic>) {
        return decoded;
      }
      return {'message': decoded.toString()};
    } catch (_) {
      return {'message': body.isEmpty ? 'Empty server response' : body};
    }
  }

  bool _isOutsideWorkspaceMessage(String message) {
    final normalized = message.toLowerCase();
    return normalized.contains('outside') &&
        (normalized.contains('workspace') ||
            normalized.contains('work space') ||
            normalized.contains('work-space'));
  }

  Future<AttendanceLocationDetails?> getAttendanceLocationDetailsIfNeeded(
      String errorMessage) async {
    if (!_isOutsideWorkspaceMessage(errorMessage)) {
      return null;
    }

    try {
      double currentLat = locationStatus['latitude'] ?? 0.0;
      double currentLon = locationStatus['longitude'] ?? 0.0;
      if (currentLat == 0.0 || currentLon == 0.0) {
        final preferences = Preferences();
        final position = await LocationStatus().determinePosition(
          await preferences.getWorkSpace(),
          forceHighAccuracy: true,
        );
        currentLat = position.latitude;
        currentLon = position.longitude;
        locationStatus.update('latitude', (value) => currentLat);
        locationStatus.update('longitude', (value) => currentLon);
        currentLocationAccuracyMeters = position.accuracy;
        _lastLocationRefreshAt = DateTime.now();
      }

      final currentAddress = await _getAddressLabel(currentLat, currentLon);
      final hasBranchLocation =
          workspaceLatitude != null && workspaceLongitude != null;
      final branchAddress = hasBranchLocation
          ? await _getAddressLabel(workspaceLatitude!, workspaceLongitude!)
          : null;
      final distanceMeters = hasBranchLocation
          ? Geolocator.distanceBetween(
              currentLat, currentLon, workspaceLatitude!, workspaceLongitude!)
          : null;

      return AttendanceLocationDetails(
        branchName: branch.trim().isEmpty ? null : branch.trim(),
        currentLatitude: currentLat,
        currentLongitude: currentLon,
        currentAddress: currentAddress,
        currentAccuracyMeters: currentLocationAccuracyMeters,
        branchLatitude: workspaceLatitude,
        branchLongitude: workspaceLongitude,
        branchAddress: branchAddress,
        distanceMeters: distanceMeters,
        allowedDistanceMeters: effectiveWorkspaceRadiusMeters,
      );
    } catch (_) {
      return null;
    }
  }

  Future<String?> buildWorkspaceDistanceInfoIfNeeded(
      String errorMessage) async {
    final details = await getAttendanceLocationDetailsIfNeeded(errorMessage);
    if (details == null) {
      return null;
    }

    final buffer = StringBuffer();
    if (details.branchName != null) {
      buffer.writeln('Branch: ${details.branchName}');
    }
    buffer.writeln(
        'Current device address: ${details.currentAddress ?? 'Unable to determine current address'}');
    buffer.writeln(
        'Current device location: ${details.currentLatitude.toStringAsFixed(6)}, ${details.currentLongitude.toStringAsFixed(6)}');
    if (details.currentAccuracyMeters != null &&
        details.currentAccuracyMeters! > 0) {
      buffer.writeln(
          'Device GPS accuracy: ${_formatDistanceInMeters(details.currentAccuracyMeters!)}');
    }

    if (details.hasBranchLocation) {
      buffer.writeln(
          'Branch address: ${details.branchAddress ?? 'Unable to determine branch address'}');
      buffer.writeln(
          'Branch location: ${details.branchLatitude!.toStringAsFixed(6)}, ${details.branchLongitude!.toStringAsFixed(6)}');
      if (details.distanceMeters != null) {
        buffer.writeln(
            'Distance from branch: ${_formatDistanceInMeters(details.distanceMeters!)}');
      }
      if (details.allowedDistanceMeters != null) {
        buffer.writeln(
            'Allowed distance: ${_formatDistanceInMeters(details.allowedDistanceMeters!)}');
      }
    }
    return buffer.toString().trim();
  }

  String _formatDistanceInMeters(double meters) {
    return '${meters.toStringAsFixed(0)} m';
  }

  Future<String?> _getAddressLabel(double latitude, double longitude) async {
    final cacheKey =
        '${latitude.toStringAsFixed(6)},${longitude.toStringAsFixed(6)}';
    final cached = _addressCache[cacheKey];
    if (cached != null) {
      return cached;
    }

    try {
      final placemarks = await placemarkFromCoordinates(latitude, longitude);
      if (placemarks.isEmpty) {
        return null;
      }

      final placemark = placemarks.first;
      final parts = <String?>[
        placemark.name,
        placemark.street,
        placemark.subLocality,
        placemark.locality,
        placemark.administrativeArea,
        placemark.country,
      ]
          .where((part) => part != null && part.trim().isNotEmpty)
          .cast<String>()
          .toList();

      if (parts.isEmpty) {
        return null;
      }

      final formatted = parts.join(', ');
      _addressCache[cacheKey] = formatted;
      return formatted;
    } catch (_) {
      return null;
    }
  }

  void _updateWorkspaceLocationFromResponse(dynamic responseData) {
    final workspace = _extractWorkspaceLocation(responseData);
    if (workspace == null) {
      return;
    }
    workspaceLatitude = workspace.lat;
    workspaceLongitude = workspace.lon;
    workspaceRadiusMeters = workspace.radiusMeters;
    isWorkspaceRadiusEnabled = workspace.radiusEnabled;
  }

  _WorkspaceLocation? _extractWorkspaceLocation(dynamic node) {
    if (node is Map) {
      // Common direct keys.
      final direct = _tryReadLocationFromMap(node);
      if (direct != null) {
        return direct;
      }

      // Common nested keys.
      const nestedKeys = [
        'office_location',
        'branch_location',
        'workspace_location',
        'attendance_location',
        'location',
        'office',
        'branch',
        'workspace',
        'geofence',
        'attendance',
        'data',
      ];
      for (final key in nestedKeys) {
        final value = node[key];
        final nested = _extractWorkspaceLocation(value);
        if (nested != null) {
          return nested;
        }
      }

      // Heuristic: scan maps whose key suggests workspace/branch/office.
      for (final entry in node.entries) {
        final k = entry.key.toString().toLowerCase();
        if (!(k.contains('office') ||
            k.contains('branch') ||
            k.contains('workspace') ||
            k.contains('location') ||
            k.contains('geofence'))) {
          continue;
        }
        final nested = _extractWorkspaceLocation(entry.value);
        if (nested != null) {
          return nested;
        }
      }
    }

    if (node is List) {
      for (final item in node) {
        final nested = _extractWorkspaceLocation(item);
        if (nested != null) {
          return nested;
        }
      }
    }
    return null;
  }

  _WorkspaceLocation? _tryReadLocationFromMap(Map<dynamic, dynamic> map) {
    double? lat;
    double? lon;

    // Try prefixed keys first (most likely to be workspace-related).
    lat ??= _tryParseDouble(map['branch_latitude']);
    lon ??= _tryParseDouble(map['branch_longitude']);
    lat ??= _tryParseDouble(map['office_latitude']);
    lon ??= _tryParseDouble(map['office_longitude']);
    lat ??= _tryParseDouble(map['workspace_latitude']);
    lon ??= _tryParseDouble(map['workspace_longitude']);

    // Try common latitude/longitude keys only if the map looks like a location object.
    final keys = map.keys.map((e) => e.toString().toLowerCase()).toList();
    final hasCoordinatePair =
        (map.containsKey('latitude') || map.containsKey('lat')) &&
            (map.containsKey('longitude') ||
                map.containsKey('lon') ||
                map.containsKey('lng') ||
                map.containsKey('long'));
    final looksLikeLocation = hasCoordinatePair ||
        keys.any((k) =>
            k.contains('office') ||
            k.contains('branch') ||
            k.contains('workspace') ||
            k.contains('geofence') ||
            k == 'location' ||
            k.endsWith('_location'));

    if (looksLikeLocation) {
      lat ??= _tryParseDouble(map['latitude'] ?? map['lat']);
      lon ??= _tryParseDouble(
          map['longitude'] ?? map['lon'] ?? map['lng'] ?? map['long']);
    }

    if (lat == null || lon == null) {
      return null;
    }

    final radius = _tryParseDouble(map['radius'] ??
        map['radius_in_meter'] ??
        map['radius_in_meters'] ??
        map['allowed_branch_radius_in_meter'] ??
        map['workspace_radius'] ??
        map['allowed_radius'] ??
        map['max_distance'] ??
        map['max_distance_in_meters'] ??
        map['workspace_area']);

    final radiusEnabled = _tryParseBool(map['radius_enabled'] ??
        map['attendance_location_radius_enabled'] ??
        map['location_radius_enabled'] ??
        map['is_radius_enabled'] ??
        map['geofence_enabled']);

    return _WorkspaceLocation(
      lat: lat,
      lon: lon,
      radiusMeters: radius,
      // Attendance responses can include branch coordinates without echoing
      // the radius toggle. Preserve the dashboard's admin setting in that
      // case instead of silently turning geofence enforcement back on.
      radiusEnabled: radiusEnabled ?? isWorkspaceRadiusEnabled,
    );
  }

  double? _tryParseDouble(dynamic value) {
    if (value == null) return null;
    if (value is num) return value.toDouble();
    return double.tryParse(value.toString());
  }

  bool? _tryParseBool(dynamic value) {
    if (value == null) return null;
    if (value is bool) return value;
    if (value is num) return value != 0;
    final normalized = value.toString().toLowerCase().trim();
    if (['1', 'true', 'yes', 'enabled', 'on'].contains(normalized)) {
      return true;
    }
    if (['0', 'false', 'no', 'disabled', 'off'].contains(normalized)) {
      return false;
    }
    return null;
  }

  void makeWeeklyReport(List<dynamic> employeeWeeklyReport,
      {bool notify = true}) {
    const int daysInWeek = 7;
    _weeklyReport.clear();
    for (var item in employeeWeeklyReport) {
      if (item != null) {
        final productiveMinutes =
            num.tryParse(item['productive_time_in_min'].toString()) ?? 0;
        final hr = productiveMinutes / 60;

        _weeklyReport.add(hr);
      } else {
        _weeklyReport.add(0);
      }
    }

    while (_weeklyReport.length < daysInWeek) {
      _weeklyReport.add(0);
    }

    barchartValue.clear();
    rawBarGroups.clear();
    showingBarGroups.clear();
    for (int i = 0; i < daysInWeek; i++) {
      barchartValue.add(makeGroupData(i, _weeklyReport[i].toDouble()));
    }

    rawBarGroups.addAll(barchartValue);
    showingBarGroups.addAll(rawBarGroups);

    if (notify) notifyListeners();
  }

  void updateAttendanceStatus(EmployeeTodayAttendance employeeTodayAttendance,
      {bool notify = true}) {
    _attendanceList.update('production-time',
        (value) => calculateProdHour(employeeTodayAttendance.productionTime));
    _attendanceList.update(
        'check-out', (value) => employeeTodayAttendance.checkOutAt);
    _attendanceList.update('production_hour',
        (value) => calculateHourText(employeeTodayAttendance.productionTime));
    _attendanceList.update(
        'check-in', (value) => employeeTodayAttendance.checkInAt);

    if (notify) notifyListeners();
  }

  void updateOverView(Overview overview, {bool notify = true}) {
    _overviewList.update('present', (value) => overview.presentDays.toString());
    _overviewList.update(
        'holiday', (value) => overview.totalHolidays.toString());
    _overviewList.update(
        'leave', (value) => overview.totalLeaveTaken.toString());
    _overviewList.update(
        'request', (value) => overview.totalPendingLeaves.toString());
    _overviewList.update('total_project',
        (value) => overview.total_assigned_projects.toString());
    _overviewList.update(
        'total_task', (value) => overview.total_pending_tasks.toString());
    _overviewList.update(
        'total_awards', (value) => overview.total_awards.toString());
    _overviewList.update(
        'active_training', (value) => overview.active_training.toString());
    _overviewList.update(
        'active_event', (value) => overview.active_event.toString());

    if (notify) notifyListeners();
  }

  double calculateProdHour(int value) {
    final double hour = value / 60;
    final double hr = hour / Constant.TOTAL_WORKING_HOUR;

    return hr > 1 ? 1 : hr;
  }

  String calculateHourText(int value) {
    final double second = value * 60.toDouble();
    final double min = second / 60;
    final int minGone = (min % 60).toInt();
    final int hour = min ~/ 60;

    if (kDebugMode) debugPrint("$hour hr $minGone min");
    return "$hour hr $minGone min";
  }

  Future<void> controlFeatures(List<Feature> features) async {
    final Preferences preferences = Preferences();
    final Map<String, String> featureList = <String, String>{};

    for (var feature in features) {
      featureList[feature.key] = feature.status;
    }

    this.features = featureList;
    unawaited(preferences.setFeatures(featureList));
  }

  Future<bool> getCheckInStatus({bool forceHighAccuracy = false}) async {
    try {
      final now = DateTime.now();
      if (!forceHighAccuracy &&
          _lastLocationRefreshAt != null &&
          now.difference(_lastLocationRefreshAt!) < _locationCacheTtl &&
          (locationStatus['latitude'] ?? 0) != 0.0 &&
          (locationStatus['longitude'] ?? 0) != 0.0) {
        await _validateWithinWorkspaceIfNeeded(
          latitude: locationStatus['latitude'] ?? 0,
          longitude: locationStatus['longitude'] ?? 0,
        );
        return true;
      }

      final Preferences preferences = Preferences();
      final position = await LocationStatus().determinePosition(
        await preferences.getWorkSpace(),
        forceHighAccuracy: forceHighAccuracy,
      );

      locationStatus.update('latitude', (value) => position.latitude);
      locationStatus.update('longitude', (value) => position.longitude);
      currentLocationAccuracyMeters = position.accuracy;
      _lastLocationRefreshAt = now;

      if (locationStatus['latitude'] != 0.0 &&
          locationStatus['longitude'] != 0.0) {
        await _validateWithinWorkspaceIfNeeded(
          latitude: position.latitude,
          longitude: position.longitude,
        );
        return true;
      } else {
        Future.error(
            'Location is not detected. Please check if location is enabled and try again.');
        return false;
      }
    } catch (e) {
      rethrow;
    }
  }

  Future<bool> _shouldEnforceWorkspaceLocation() async {
    if (isLocationEnabled || isWorkspaceRadiusEnabled) {
      return true;
    }
    try {
      return await Preferences().getEnableLocation();
    } catch (_) {
      return false;
    }
  }

  Future<void> _validateWithinWorkspaceIfNeeded({
    required double latitude,
    required double longitude,
  }) async {
    final shouldEnforce = await _shouldEnforceWorkspaceLocation();
    if (!shouldEnforce || !isWorkspaceRadiusEnabled) {
      lastWorkspaceDistanceMeters = null;
      return;
    }

    if (workspaceLatitude == null || workspaceLongitude == null) {
      lastWorkspaceDistanceMeters = null;
      return;
    }

    final allowedRadius = effectiveWorkspaceRadiusMeters;
    if (allowedRadius == null) {
      lastWorkspaceDistanceMeters = null;
      return;
    }

    final distanceMeters = Geolocator.distanceBetween(
      latitude,
      longitude,
      workspaceLatitude!,
      workspaceLongitude!,
    );
    lastWorkspaceDistanceMeters = distanceMeters;

    if (distanceMeters > allowedRadius) {
      throw 'You are outside the workspace location.';
    }
  }

  Future<double?> getWorkspaceDistanceMeters({
    bool forceHighAccuracy = false,
  }) async {
    if (workspaceLatitude == null || workspaceLongitude == null) {
      return null;
    }

    final now = DateTime.now();
    final isCacheValid = _lastLocationRefreshAt != null &&
        now.difference(_lastLocationRefreshAt!) <= _locationCacheTtl &&
        (locationStatus['latitude'] ?? 0) != 0 &&
        (locationStatus['longitude'] ?? 0) != 0;

    double currentLat;
    double currentLon;
    if (isCacheValid) {
      currentLat = locationStatus['latitude'] ?? 0.0;
      currentLon = locationStatus['longitude'] ?? 0.0;
    } else {
      final preferences = Preferences();
      final position = await LocationStatus().determinePosition(
        await preferences.getWorkSpace(),
        forceHighAccuracy: forceHighAccuracy,
      );
      currentLat = position.latitude;
      currentLon = position.longitude;
      locationStatus.update('latitude', (value) => currentLat);
      locationStatus.update('longitude', (value) => currentLon);
      currentLocationAccuracyMeters = position.accuracy;
      _lastLocationRefreshAt = now;
    }

    final distanceMeters = Geolocator.distanceBetween(
      currentLat,
      currentLon,
      workspaceLatitude!,
      workspaceLongitude!,
    );
    lastWorkspaceDistanceMeters = distanceMeters;
    return distanceMeters;
  }

  double? get effectiveWorkspaceRadiusMeters {
    if (!isWorkspaceRadiusEnabled) {
      return null;
    }
    if (workspaceLatitude == null || workspaceLongitude == null) {
      return null;
    }
    if (workspaceRadiusMeters != null && workspaceRadiusMeters! > 0) {
      return workspaceRadiusMeters!;
    }
    return _defaultWorkspaceRadiusMeters;
  }

  Future<String> onSendLocation() async {
    try {
      final Preferences preferences = Preferences();
      final requestedAt = DateTime.now();
      final config = await PresenceApi(preferences: preferences).config();
      if (config == null ||
          !config.tracking ||
          config.trackingValidForSeconds <= 0) {
        throw translate('presence_tracking.work_window_required');
      }
      final validUntil = requestedAt.add(
        Duration(seconds: config.trackingValidForSeconds),
      );
      if (!DateTime.now().isBefore(validUntil)) {
        throw translate('presence_tracking.work_window_required');
      }

      final position = await LocationStatus().determinePosition(
        await preferences.getWorkSpace(),
        forceHighAccuracy: true,
      );

      if (!DateTime.now().isBefore(validUntil)) {
        throw translate('presence_tracking.work_window_required');
      }

      locationStatus.update('latitude', (value) => position.latitude);
      locationStatus.update('longitude', (value) => position.longitude);
      currentLocationAccuracyMeters = position.accuracy;
      _lastLocationRefreshAt = DateTime.now();

      final deviceDetails = await AppDeviceInfo.getDetails();
      final uri =
          Uri.parse(await preferences.getAppUrl() + Constant.SEND_LOCATION);

      final String token = await preferences.getToken();

      final Map<String, String> headers = {
        'Accept': 'application/json; charset=UTF-8',
        'Authorization': 'Bearer $token'
      };

      final response = await KyHttp.post(uri, headers: headers, body: {
        'latitude': position.latitude.toString(),
        'longitude': position.longitude.toString(),
        'accuracy': position.accuracy.toString(),
        'captured_at': position.timestamp.toUtc().toIso8601String(),
        'device_name': deviceDetails.deviceName,
        'device_model': deviceDetails.deviceModel,
        'os_version': deviceDetails.osVersion,
        'app_name': deviceDetails.appName,
        'app_version': deviceDetails.appVersion,
        'app_build': deviceDetails.appBuild,
      });

      final responseData = json.decode(response.body);

      if (response.statusCode == 200) {
        final data = responseData['data'];
        final presenceStatus =
            data is Map ? data['presence_status']?.toString() : null;
        final statusMessage = switch (presenceStatus) {
          'inside' => translate('presence_tracking.status_inside'),
          'outside' => translate('presence_tracking.status_outside'),
          'unknown' => translate('presence_tracking.status_unknown'),
          _ => null,
        };
        final message = responseData["message"]?.toString() ??
            "Location updated successfully.";
        return statusMessage == null ? message : '$message\n$statusMessage';
      } else {
        if (response.statusCode == 401) {
          preferences.clearPrefs();
          Get.offAll(LoginScreen());
        }
        final errorMessage = responseData['message'];
        throw errorMessage;
      }
    } catch (e) {
      rethrow;
    }
  }

  Future<AttendanceStatusResponse> checkInAttendance() async {
    final Preferences preferences = Preferences();
    final uri =
        Uri.parse(await preferences.getAppUrl() + Constant.CHECK_IN_URL);

    final String token = await preferences.getToken();

    final Map<String, String> headers = {
      'Accept': 'application/json; charset=UTF-8',
      'Authorization': 'Bearer $token'
    };

    final deviceDetails = await AppDeviceInfo.getDetails();
    final response = await KyHttp.post(uri, headers: headers, body: {
      'router_bssid': await WifiInfo().info.getWifiBSSID() ?? "",
      'check_in_latitude': locationStatus['latitude'].toString(),
      'check_in_longitude': locationStatus['longitude'].toString(),
      'device_name': deviceDetails.deviceName,
      'device_model': deviceDetails.deviceModel,
      'os_version': deviceDetails.osVersion,
      'app_name': deviceDetails.appName,
      'app_version': deviceDetails.appVersion,
      'app_build': deviceDetails.appBuild,
    });

    final responseData = json.decode(response.body);

    if (response.statusCode == 200) {
      final attendanceResponse =
          AttendanceStatusResponse.fromJson(responseData);
      debugPrint(attendanceResponse.toString());

      updateAttendanceStatus(EmployeeTodayAttendance(
          checkInAt: attendanceResponse.data.checkInAt,
          checkOutAt: attendanceResponse.data.checkOutAt,
          productionTime: attendanceResponse.data.productiveTimeInMin));
      unawaited(refreshMonthlyAttendanceSummary());
      // Start or stop work-hours presence reporting for the new state.
      unawaited(PresenceTrackerService.instance.refresh(prompt: true));

      return attendanceResponse;
    } else {
      if (response.statusCode == 401) {
        preferences.clearPrefs();
        Get.offAll(LoginScreen());
      }
      final errorMessage = responseData['message'];
      throw errorMessage;
    }
  }

  Future<void> _scheduleShiftNotifications(
      List<String> upcomingShifts, DateTime startTime, DateTime endTime) async {
    try {
      await AwesomeNotifications().cancelAllSchedules();
      for (var shift in upcomingShifts) {
        await scheduleNewNotification(
            shift,
            "សូមកត់ត្រាវត្តមានចូលឱ្យទាន់ពេលវេលា ⏱️⌛️",
            startTime.hour,
            startTime.minute,
            "ជិតដល់ពេលចេញពីធ្វើការហើយ 😄⌛️ កុំភ្លេចកត់ត្រាវត្តមានចេញ ⏱️",
            endTime.hour,
            endTime.minute);
      }
    } catch (_) {
      // Notification scheduling must never break a dashboard refresh.
    }
  }

  Future<void> scheduleNewNotification(
      String date,
      String startMessage,
      int startHr,
      int startMin,
      String endMessage,
      int endHr,
      int endMin) async {
    final convertedDate = DateFormat('yyyy-MM-dd').parse(date);
    final now = DateTime.now();

    final checkInTime = DateTime(convertedDate.year, convertedDate.month,
        convertedDate.day, startHr, startMin - 15);
    final checkOutTime = DateTime(convertedDate.year, convertedDate.month,
        convertedDate.day, endHr, endMin - 15);

    if (checkInTime.isAfter(now)) {
      await AwesomeNotifications().createNotification(
          content: NotificationContent(
              id: Random.Random().nextInt(1000000),
              channelKey: 'digital_hr_channel',
              title: "សួស្តី",
              body: startMessage,
              notificationLayout: NotificationLayout.Default,
              payload: {'notificationId': '1234567890'}),
          actionButtons: [
            NotificationActionButton(
                key: 'REDIRECT', label: 'បើក', actionType: ActionType.Default),
            NotificationActionButton(
                key: 'DISMISS',
                label: 'បដិសេធ',
                actionType: ActionType.DismissAction,
                isDangerousOption: true)
          ],
          schedule: NotificationCalendar.fromDate(date: checkInTime));
    }

    if (checkOutTime.isAfter(now)) {
      await AwesomeNotifications().createNotification(
          content: NotificationContent(
              id: Random.Random().nextInt(1000000),
              channelKey: 'digital_hr_channel',
              title: "សួស្តី",
              body: endMessage,
              notificationLayout: NotificationLayout.Default,
              payload: {'notificationId': '1234567890'}),
          actionButtons: [
            NotificationActionButton(
                key: 'REDIRECT', label: 'បើក', actionType: ActionType.Default),
            NotificationActionButton(
                key: 'DISMISS',
                label: 'បដិសេធ',
                actionType: ActionType.DismissAction,
                isDangerousOption: true)
          ],
          schedule: NotificationCalendar.fromDate(date: checkOutTime));
    }
  }

  Future<AttendanceStatusResponse> checkOutAttendance() async {
    final Preferences preferences = Preferences();
    final uri =
        Uri.parse(await preferences.getAppUrl() + Constant.CHECK_OUT_URL);

    final String token = await preferences.getToken();

    final Map<String, String> headers = {
      'Accept': 'application/json; charset=UTF-8',
      'Authorization': 'Bearer $token'
    };

    await getCheckInStatus();

    final response = await KyHttp.post(uri, headers: headers, body: {
      'router_bssid': await WifiInfo().wifiBSSID() ?? "",
      'check_out_latitude': locationStatus['latitude'].toString(),
      'check_out_longitude': locationStatus['longitude'].toString(),
    });
    debugPrint(response.body.toString());

    final responseData = json.decode(response.body);

    if (response.statusCode == 200) {
      final attendanceResponse =
          AttendanceStatusResponse.fromJson(responseData);

      updateAttendanceStatus(EmployeeTodayAttendance(
          checkInAt: attendanceResponse.data.checkInAt,
          checkOutAt: attendanceResponse.data.checkOutAt,
          productionTime: attendanceResponse.data.productiveTimeInMin));
      unawaited(refreshMonthlyAttendanceSummary());
      await PresenceTrackerService.instance.stop();

      return attendanceResponse;
    } else {
      if (response.statusCode == 401) {
        preferences.clearPrefs();
        Get.offAll(LoginScreen());
      }
      final errorMessage = responseData['message'];
      throw errorMessage;
    }
  }

  Future<AttendanceStatusResponse> verifyAttendanceApi(String type, String note,
      {String attendanceStatus = "",
      String identifier = "",
      File? attendanceSelfie,
      String offlineRequestId = "",
      DateTime? recordedAt}) async {
    // Quick server validation of the device clock before punching — reuses a
    // background result up to 30s old, otherwise does one fast server check.
    final clockCheck = await DeviceClockMonitor.instance
        .refresh(staleAfter: const Duration(seconds: 30));
    if (clockCheck?.status == DeviceClockStatus.incorrect) {
      throw translate('device_clock.mismatch_message');
    }

    final Preferences preferences = Preferences();
    final uri =
        Uri.parse(await preferences.getAppUrl() + Constant.ATTENDANCE_URL);

    final String token = await preferences.getToken();

    final Map<String, String> headers = {
      'Accept': 'application/json; charset=UTF-8',
      'Authorization': 'Bearer $token'
    };

    // The radius toggle controls distance enforcement, not whether attendance
    // records a genuine device location. Every attendance method needs a fresh
    // GPS fix; only the radius check itself is optional.
    await getCheckInStatus(forceHighAccuracy: true);

    final latitude = locationStatus['latitude'].toString();
    final longitude = locationStatus['longitude'].toString();

    final deviceDetails = await AppDeviceInfo.getDetails();
    final body = {
      'attendance_type': type,
      'latitude': latitude,
      'longitude': longitude,
      'router_bssid': type == "wifi" ? await WifiInfo().wifiBSSID() ?? "" : "",
      'identifier': type != "wifi" ? identifier : "",
      // Explicit Scan In / Scan Out wins; wifi keeps its checkIn/checkOut;
      // empty lets the server infer direction (legacy auto QR/NFC).
      'attendance_status_type': attendanceStatus,
      'note': note,
      'offline_request_id': offlineRequestId,
      'recorded_at': (recordedAt ?? DateTime.now()).toIso8601String(),
      'accuracy': currentLocationAccuracyMeters?.toString() ?? "0",
      'device_name': deviceDetails.deviceName,
      'device_model': deviceDetails.deviceModel,
      'os_version': deviceDetails.osVersion,
      'app_name': deviceDetails.appName,
      'app_version': deviceDetails.appVersion,
      'app_build': deviceDetails.appBuild,
    };

    http.Response response;
    if (attendanceSelfie != null) {
      final request = http.MultipartRequest('POST', uri)
        ..headers.addAll(headers)
        ..fields.addAll(body)
        ..files.add(await http.MultipartFile.fromPath(
          'selfie',
          attendanceSelfie.path,
        ));

      final streamedResponse = await KyHttp.sendMultipart(request);
      response = await http.Response.fromStream(streamedResponse);
    } else {
      response = await KyHttp.post(uri, headers: headers, body: body);
    }

    final responseData = json.decode(response.body);

    if (response.statusCode == 200) {
      _updateWorkspaceLocationFromResponse(responseData);

      if (responseData is Map && responseData['status'] != true) {
        final errorMessage = responseData['message']?.toString().trim() ?? '';
        throw errorMessage.isEmpty
            ? translate('attendance_messages.verify_please_check')
            : errorMessage;
      }

      final attendanceResponse =
          AttendanceStatusResponse.fromJson(responseData);

      // Auto-clear active route if server indicates route completed upon check-out
      if (responseData is Map &&
          responseData['data'] is Map &&
          responseData['data']['branch_route_completed'] == true) {
        unawaited(BranchRouteStorage.clearActiveRoute());
      }

      updateAttendanceStatus(EmployeeTodayAttendance(
          checkInAt: attendanceResponse.data.checkInAt,
          checkOutAt: attendanceResponse.data.checkOutAt,
          productionTime: attendanceResponse.data.productiveTimeInMin));
      unawaited(refreshMonthlyAttendanceSummary());
      final checkOut = attendanceResponse.data.checkOutAt.trim();
      if (checkOut.isNotEmpty && checkOut != '-') {
        await PresenceTrackerService.instance.stop();
      } else {
        unawaited(PresenceTrackerService.instance.refresh(prompt: true));
      }
      noteController.clear();
      return attendanceResponse;
    } else {
      _updateWorkspaceLocationFromResponse(responseData);
      if (response.statusCode == 401) {
        preferences.clearPrefs();
        Get.offAll(LoginScreen());
      }
      if (responseData is Map) {
        final errorMessage = responseData['message']?.toString() ??
            'Attendance verification failed';
        final errorCode = responseData['error_code']?.toString();
        final data = responseData['data'] is Map
            ? Map<String, dynamic>.from(responseData['data'])
            : null;
        throw AttendanceApiException(
          errorMessage,
          errorCode: errorCode,
          statusCode: response.statusCode,
          data: data,
        );
      }
      final errorMessage = responseData['message']?.toString() ?? response.body;
      throw errorMessage;
    }
  }

  final Color leftBarColor = AppColors.white;

  final double width = 15;

  BarChartGroupData makeGroupData(int x, double y1) {
    return BarChartGroupData(barsSpace: 4, x: x, barRods: [
      BarChartRodData(
        toY: y1,
        color: leftBarColor,
        width: width,
      ),
    ]);
  }
}

class AttendanceApiException implements Exception {
  final String message;
  final String? errorCode;
  final int statusCode;
  final Map<String, dynamic>? data;

  const AttendanceApiException(
    this.message, {
    this.errorCode,
    this.statusCode = 400,
    this.data,
  });

  @override
  String toString() => message;
}

class _WorkspaceLocation {
  final double lat;
  final double lon;
  final double? radiusMeters;
  final bool radiusEnabled;

  const _WorkspaceLocation({
    required this.lat,
    required this.lon,
    this.radiusMeters,
    this.radiusEnabled = true,
  });
}

class AttendanceLocationDetails {
  final String? branchName;
  final double currentLatitude;
  final double currentLongitude;
  final String? currentAddress;
  final double? currentAccuracyMeters;
  final double? branchLatitude;
  final double? branchLongitude;
  final String? branchAddress;
  final double? distanceMeters;
  final double? allowedDistanceMeters;

  const AttendanceLocationDetails({
    required this.branchName,
    required this.currentLatitude,
    required this.currentLongitude,
    required this.currentAddress,
    required this.currentAccuracyMeters,
    required this.branchLatitude,
    required this.branchLongitude,
    required this.branchAddress,
    required this.distanceMeters,
    required this.allowedDistanceMeters,
  });

  bool get hasBranchLocation =>
      branchLatitude != null && branchLongitude != null;
}
