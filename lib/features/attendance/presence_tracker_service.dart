import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_translate/flutter_translate.dart';
import 'package:geolocator/geolocator.dart';
import 'package:get/get.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:cnattendance/core/ky_security/ky_http.dart';
import 'package:cnattendance/data/source/datastore/preferences.dart';
import 'package:cnattendance/utils/constant.dart';

/// Server settings for work-hours presence tracking.
class PresenceConfig {
  const PresenceConfig({
    required this.enabled,
    required this.tracking,
    this.pingIntervalSeconds = 120,
    this.heartbeatSeconds = 300,
    this.minDistanceMeters = 50,
    this.checkedIn = false,
    this.attendanceId,
    this.trackingValidForSeconds = 120,
  });

  /// Admin turned the feature on and this employee is trackable.
  final bool enabled;

  /// Enabled and currently checked in (not yet checked out).
  final bool tracking;
  final int pingIntervalSeconds;
  final int heartbeatSeconds;
  final int minDistanceMeters;
  final bool checkedIn;
  final int? attendanceId;
  final int trackingValidForSeconds;

  static PresenceConfig? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final data = raw['data'];
    if (data is! Map) return null;
    int readInt(Object? value, int fallback) =>
        int.tryParse('${value ?? ''}') ?? fallback;
    return PresenceConfig(
      enabled: data['enabled'] == true,
      tracking: data['tracking'] == true,
      checkedIn: data['checked_in'] == true,
      attendanceId: int.tryParse('${data['attendance_id'] ?? ''}'),
      trackingValidForSeconds:
          readInt(data['tracking_valid_for_seconds'], 0).clamp(0, 120),
      pingIntervalSeconds:
          readInt(data['ping_interval_seconds'], 120).clamp(15, 600),
      heartbeatSeconds: readInt(data['heartbeat_seconds'], 300).clamp(30, 1800),
      minDistanceMeters: readInt(data['min_distance_meters'], 50).clamp(5, 500),
    );
  }
}

/// Talks to `employees/attendance/presence/*`.
class PresenceApi {
  PresenceApi({Preferences? preferences})
      : _preferences = preferences ?? Preferences();

  final Preferences _preferences;

  Future<Map<String, String>> _headers() async => {
        'Accept': 'application/json',
        'Authorization': 'Bearer ${await _preferences.getToken()}',
      };

  Future<Uri> _uri(String path) async => Uri.parse(
      '${await _preferences.getAppUrl()}${Constant.API_URL}/employees/attendance/presence/$path');

  /// Null when the server could not be reached (keep the current state).
  Future<PresenceConfig?> config() async {
    final token = await _preferences.getToken();
    if (token.isEmpty)
      return const PresenceConfig(enabled: false, tracking: false);
    final response = await KyHttp.get(await _uri('config'),
        headers: await _headers(), timeout: const Duration(seconds: 15));
    if (response.statusCode == 401 || response.statusCode == 403) {
      return const PresenceConfig(enabled: false, tracking: false);
    }
    if (response.statusCode != 200) return null;
    return PresenceConfig.fromJson(jsonDecode(response.body));
  }

  /// Returns whether the server wants tracking to continue, or null on a
  /// network/server failure.
  Future<bool?> ping(Position position) async {
    final response = await KyHttp.post(
      await _uri('ping'),
      headers: await _headers(),
      body: {
        'latitude': position.latitude.toString(),
        'longitude': position.longitude.toString(),
        'accuracy': position.accuracy.toStringAsFixed(1),
        'captured_at': position.timestamp.toUtc().toIso8601String(),
      },
      timeout: const Duration(seconds: 20),
    );
    if (response.statusCode == 401 || response.statusCode == 403) return false;
    if (response.statusCode != 200) return null;
    final body = jsonDecode(response.body);
    final data = body is Map ? body['data'] : null;
    return data is Map ? data['tracking'] == true : null;
  }

  /// Keeps the server aware that the background location stream is alive.
  /// This request does not ask the device for a new GPS fix.
  Future<bool?> heartbeat() async {
    final response = await KyHttp.post(
      await _uri('heartbeat'),
      headers: await _headers(),
      timeout: const Duration(seconds: 20),
    );
    if (response.statusCode == 401 || response.statusCode == 403) return false;
    if (response.statusCode != 200) return null;
    final body = jsonDecode(response.body);
    final data = body is Map ? body['data'] : null;
    return data is Map ? data['tracking'] == true : null;
  }
}

/// Reports the phone's location to the server between check-in and
/// check-out, so HR can see who left the work zone. The server decides
/// inside/outside, grace period and Telegram alerts; the app only reports.
///
/// Battery: request location updates after movement of
/// [PresenceConfig.minDistanceMeters], report at most once per
/// [PresenceConfig.pingIntervalSeconds], and send a GPS-free heartbeat every
/// [PresenceConfig.heartbeatSeconds] while standing still.
class PresenceTrackerService {
  PresenceTrackerService._(this._api);

  @visibleForTesting
  PresenceTrackerService.forTesting(this._api);

  static final PresenceTrackerService instance =
      PresenceTrackerService._(PresenceApi());

  static const String _consentKey = 'presence_tracking_consent_v2';
  static const _maxFixAge = Duration(minutes: 2);
  static const String _alwaysAskedKey = 'presence_tracking_always_asked_v1';

  final PresenceApi _api;
  final ValueNotifier<bool> isTracking = ValueNotifier<bool>(false);

  /// Another feature (delivery, branch mission) owns the GPS stream; those
  /// trips are exempt on the server, so presence pauses meanwhile.
  bool _suspended = false;
  bool _refreshing = false;
  bool _refreshPending = false;
  bool _pendingPrompt = false;
  bool _sending = false;
  PresenceConfig _config =
      const PresenceConfig(enabled: false, tracking: false);
  StreamSubscription<Position>? _subscription;
  Timer? _heartbeatTimer;
  Timer? _configRefreshTimer;
  Timer? _authorizationTimer;
  DateTime? _authorizedUntil;
  int _generation = 0;
  Timer? _pendingTimer;
  Position? _latest;
  DateTime? _lastSentAt;

  /// Replaces the GPS layer in tests.
  @visibleForTesting
  Stream<Position> Function(LocationSettings settings)? positionStreamOverride;
  @visibleForTesting
  Future<bool> Function({required bool prompt})? permissionOverride;

  /// Asks the server whether to track now and starts or stops accordingly.
  /// Prompt calls may show consent only while the server confirms an active
  /// work window. A declined prompt is remembered for that attendance session.
  Future<void> refresh({bool prompt = false}) async {
    if (_refreshing) {
      _refreshPending = true;
      _pendingPrompt = _pendingPrompt || prompt;
      return;
    }
    _refreshing = true;
    final generation = _generation;
    final requestedAt = DateTime.now();
    try {
      final config = await _api.config();
      if (config == null || generation != _generation || _suspended) return;
      final previousConfig = _config;
      _config = config;
      final expiresAt = requestedAt.add(
        Duration(seconds: config.trackingValidForSeconds),
      );
      if (!config.tracking || !DateTime.now().isBefore(expiresAt)) {
        await _stopStream();
        if (config.checkedIn && generation == _generation) {
          _scheduleConfigCheck(prompt: prompt);
        }
        return;
      }
      if (_subscription != null) {
        final samplingChanged =
            config.pingIntervalSeconds != previousConfig.pingIntervalSeconds ||
                config.heartbeatSeconds != previousConfig.heartbeatSeconds ||
                config.minDistanceMeters != previousConfig.minDistanceMeters;
        if (!samplingChanged) {
          _authorizeUntil(expiresAt);
          return;
        }
        await _stopStream();
      }
      final allowed = await (permissionOverride?.call(prompt: prompt) ??
          _ensurePermission(prompt: prompt));
      if (!allowed ||
          generation != _generation ||
          _suspended ||
          _subscription != null) return;
      if (!DateTime.now().isBefore(expiresAt)) {
        _scheduleConfigCheck(prompt: prompt);
        return;
      }
      _authorizeUntil(expiresAt);
      await _start();
    } catch (error) {
      if (kDebugMode) debugPrint('Presence refresh failed: $error');
    } finally {
      _refreshing = false;
      if (_refreshPending) {
        final prompt = _pendingPrompt;
        _refreshPending = false;
        _pendingPrompt = false;
        unawaited(refresh(prompt: prompt));
      }
    }
  }

  /// Call before another feature opens its own GPS stream.
  Future<void> suspend() async {
    _suspended = true;
    await stop();
  }

  /// Call after that feature stopped its GPS stream.
  Future<void> resume() async {
    if (!_suspended) return;
    _suspended = false;
    await refresh();
  }

  Future<void> stop() async {
    _refreshPending = false;
    _pendingPrompt = false;
    _generation++;
    await _stopStream();
  }

  void _scheduleConfigCheck({bool prompt = false}) {
    _configRefreshTimer?.cancel();
    _configRefreshTimer = Timer(
      const Duration(minutes: 1),
      () => unawaited(refresh(prompt: prompt)),
    );
  }

  void _authorizeUntil(DateTime expiresAt) {
    _authorizedUntil = expiresAt;
    _authorizationTimer?.cancel();
    _authorizationTimer = Timer(
      expiresAt.difference(DateTime.now()),
      () => unawaited(_expireAuthorization()),
    );
    _scheduleConfigCheck();
  }

  Future<void> _expireAuthorization() async {
    final expiredGeneration = _generation + 1;
    await stop();
    if (_generation == expiredGeneration &&
        !_suspended &&
        (_config.checkedIn || _config.tracking)) {
      _scheduleConfigCheck();
    }
  }

  bool get _authorizationIsCurrent =>
      _authorizedUntil?.isAfter(DateTime.now()) ?? false;

  Future<void> _stopStream() async {
    _authorizedUntil = null;
    _authorizationTimer?.cancel();
    _authorizationTimer = null;
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    _configRefreshTimer?.cancel();
    _configRefreshTimer = null;
    _pendingTimer?.cancel();
    _pendingTimer = null;
    final subscription = _subscription;
    _subscription = null;
    _latest = null;
    _lastSentAt = null;
    isTracking.value = false;
    await subscription?.cancel();
  }

  Future<void> _start() async {
    final settings = _locationSettings(_config);
    final stream = positionStreamOverride?.call(settings) ??
        Geolocator.getPositionStream(locationSettings: settings);
    _subscription = stream.listen(
      _onPosition,
      onError: (Object error) {
        if (kDebugMode) debugPrint('Presence GPS stream error: $error');
      },
      cancelOnError: false,
    );
    isTracking.value = true;
    _heartbeatTimer = Timer.periodic(
      Duration(seconds: _config.heartbeatSeconds),
      (_) => unawaited(_heartbeat()),
    );
    if (positionStreamOverride == null) unawaited(_heartbeat());
  }

  void _onPosition(Position position) {
    _latest = position;
    final last = _lastSentAt;
    final interval = Duration(seconds: _config.pingIntervalSeconds);
    if (last == null || DateTime.now().difference(last) >= interval) {
      unawaited(_send(position));
      return;
    }
    // Throttled: send the newest fix once the interval has passed.
    _pendingTimer ??= Timer(interval - DateTime.now().difference(last), () {
      _pendingTimer = null;
      final latest = _latest;
      if (latest != null && _subscription != null) unawaited(_send(latest));
    });
  }

  Future<void> _heartbeat() async {
    if (_subscription == null || !_authorizationIsCurrent) return;
    if (_sending) return;
    final generation = _generation;
    _sending = true;
    try {
      final keepTracking = await _api.heartbeat();
      if (keepTracking == false && generation == _generation) {
        await _expireAuthorization();
      }
    } catch (error) {
      if (kDebugMode) debugPrint('Presence heartbeat failed: $error');
    } finally {
      _sending = false;
    }
  }

  Future<void> _send(Position position) async {
    final age = DateTime.now().difference(position.timestamp);
    if (_sending ||
        _subscription == null ||
        !_authorizationIsCurrent ||
        age > _maxFixAge ||
        age < const Duration(seconds: -15)) return;
    final generation = _generation;
    _sending = true;
    try {
      _lastSentAt = DateTime.now();
      final keepTracking = await _api.ping(position);
      if (keepTracking == false && generation == _generation) {
        await _expireAuthorization();
      }
    } catch (error) {
      // Offline: the next movement or heartbeat retries.
      if (kDebugMode) debugPrint('Presence ping failed: $error');
    } finally {
      _sending = false;
    }
  }

  LocationSettings _locationSettings(PresenceConfig config) {
    final distance = config.minDistanceMeters;
    if (Platform.isAndroid) {
      return AndroidSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: distance,
        intervalDuration: Duration(seconds: config.pingIntervalSeconds),
        foregroundNotificationConfig: ForegroundNotificationConfig(
          notificationTitle: translate('presence_tracking.notification_title'),
          notificationText: translate('presence_tracking.notification_text'),
          notificationChannelName: 'Work-hours presence',
          notificationIcon:
              const AndroidResource(name: 'launcher_icon', defType: 'mipmap'),
          enableWakeLock: false,
          setOngoing: true,
        ),
      );
    }
    if (Platform.isIOS) {
      return AppleSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: distance,
        activityType: ActivityType.other,
        pauseLocationUpdatesAutomatically: true,
        allowBackgroundLocationUpdates: true,
        showBackgroundLocationIndicator: true,
      );
    }
    return LocationSettings(
      accuracy: LocationAccuracy.high,
      distanceFilter: distance,
    );
  }

  /// Tracking needs the employee's consent first. While-in-use is enough once
  /// started in the foreground (Android foreground service / iOS background
  /// location indicator); "Always" is requested once, after the explanation.
  Future<bool> _ensurePermission({required bool prompt}) async {
    final prefs = await SharedPreferences.getInstance();
    final account = Preferences();
    final server = await account.getConfiguredAppUrl();
    final employeeId = await account.getUserId();
    final consentKey = '$_consentKey:$server:$employeeId';
    if (!(prefs.getBool(consentKey) ?? false)) {
      final attendanceId = _config.attendanceId;
      final declineKey = attendanceId == null
          ? null
          : 'presence_tracking_declined_v1:$server:$employeeId:$attendanceId';
      if (!prompt ||
          (declineKey != null && (prefs.getBool(declineKey) ?? false))) {
        return false;
      }
      final accepted = await _showConsent();
      if (!accepted) {
        if (declineKey != null) await prefs.setBool(declineKey, true);
        return false;
      }
      await prefs.setBool(consentKey, true);
    }

    if (!await Geolocator.isLocationServiceEnabled()) return false;
    var permission = await Geolocator.checkPermission();
    if (prompt && permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (prompt &&
        permission == LocationPermission.whileInUse &&
        !(prefs.getBool(_alwaysAskedKey) ?? false)) {
      // Asked once: on Android this opens system settings.
      await prefs.setBool(_alwaysAskedKey, true);
      await Permission.locationAlways.request();
      permission = await Geolocator.checkPermission();
    }
    return permission == LocationPermission.always ||
        permission == LocationPermission.whileInUse;
  }

  Future<bool> _showConsent() async {
    if (Get.context == null) return false;
    final accepted = await Get.dialog<bool>(
      AlertDialog(
        icon: const Icon(Icons.share_location_rounded),
        title: Text(translate('presence_tracking.consent_title')),
        content: Text(translate('presence_tracking.consent_message')),
        actions: [
          TextButton(
            onPressed: () => Get.back(result: false),
            child: Text(translate('presence_tracking.not_now')),
          ),
          FilledButton(
            onPressed: () => Get.back(result: true),
            child: Text(translate('presence_tracking.continue')),
          ),
        ],
      ),
      barrierDismissible: false,
    );
    return accepted ?? false;
  }
}
