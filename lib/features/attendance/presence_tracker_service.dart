import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_translate/flutter_translate.dart';
import 'package:geolocator/geolocator.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:cnattendance/core/ky_security/ky_http.dart';
import 'package:cnattendance/data/source/datastore/preferences.dart';
import 'package:cnattendance/features/attendance/presence_location_queue.dart';
import 'package:cnattendance/services/background_sync_manager.dart';
import 'package:cnattendance/utils/constant.dart';
import 'package:uuid/uuid.dart';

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
  Future<bool?> ping(Position position) => _postPing(position);

  Future<bool?> pingQueued(Position position, String clientRecordId) =>
      _postPing(position, clientRecordId: clientRecordId);

  Future<bool?> _postPing(Position position, {String? clientRecordId}) async {
    final response = await KyHttp.post(
      await _uri('ping'),
      headers: await _headers(),
      body: {
        'latitude': position.latitude.toString(),
        'longitude': position.longitude.toString(),
        'accuracy': position.accuracy.toStringAsFixed(1),
        'captured_at': position.timestamp.toUtc().toIso8601String(),
        if (clientRecordId != null) 'client_record_id': clientRecordId,
      },
      timeout: const Duration(seconds: 20),
    );
    if (response.statusCode == 401 || response.statusCode == 403) return false;
    if (response.statusCode != 200) return null;
    final body = jsonDecode(response.body);
    final data = body is Map ? body['data'] : null;
    return data is Map ? data['tracking'] == true : null;
  }

  Future<Set<String>?> syncBatch(List<PresenceLocationRecord> records) async {
    if (records.isEmpty) return <String>{};
    final response = await KyHttp.post(
      await _uri('pings'),
      headers: await _headers(),
      body: {
        'records': records.map((record) => record.toApiJson()).toList(),
      },
      timeout: const Duration(seconds: 25),
    );
    if (response.statusCode == 401 || response.statusCode == 403) return null;
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError('Presence batch returned HTTP ${response.statusCode}.');
    }
    final body = jsonDecode(response.body);
    final data = body is Map ? body['data'] : null;
    if (data is! Map)
      throw const FormatException('Invalid presence batch response.');
    final ids = <String>{
      if (data['synced_record_ids'] is List)
        ...(data['synced_record_ids'] as List).map((id) => id.toString()),
      if (data['rejected'] is List)
        ...(data['rejected'] as List)
            .whereType<Map>()
            .map((item) => item['client_record_id']?.toString() ?? '')
            .where((id) => id.isNotEmpty),
    };
    return ids;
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
/// Location is sampled every five minutes even when stationary, plus on
/// meaningful movement. Each point is saved locally first; offline points are
/// sent later in bounded, idempotent batches. A GPS-free heartbeat is only
/// sent when no location report has arrived within the configured interval.
class PresenceTrackerService {
  PresenceTrackerService._(this._api);

  @visibleForTesting
  PresenceTrackerService.forTesting(this._api);

  static final PresenceTrackerService instance =
      PresenceTrackerService._(PresenceApi());

  static const String _consentKey = 'presence_tracking_consent_v2';
  static const _maxFixAge = Duration(minutes: 2);
  static const _fixedSampleInterval = Duration(minutes: 5);
  static const _queueBatchSize = 50;
  static const _queueBatchesPerPass = 5;

  final PresenceApi _api;
  final ValueNotifier<bool> isTracking = ValueNotifier<bool>(false);

  /// Another feature (delivery, branch mission) owns the GPS stream; those
  /// trips are exempt on the server, so presence pauses meanwhile.
  bool _suspended = false;
  bool _refreshing = false;
  bool _refreshPending = false;
  bool _pendingPrompt = false;
  bool _sending = false;
  bool _flushingQueue = false;
  PresenceConfig _config =
      const PresenceConfig(enabled: false, tracking: false);
  StreamSubscription<Position>? _subscription;
  Timer? _heartbeatTimer;
  Timer? _configRefreshTimer;
  Timer? _authorizationTimer;
  DateTime? _authorizedUntil;
  DateTime? _lastSuccessfulLocationAt;
  int _generation = 0;
  Timer? _pendingTimer;
  Timer? _sampleTimer;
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
    _sampleTimer?.cancel();
    _sampleTimer = null;
    final subscription = _subscription;
    _subscription = null;
    _latest = null;
    _lastSentAt = null;
    _lastSuccessfulLocationAt = null;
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
      (_) {
        unawaited(_heartbeat());
        unawaited(flushPendingLocationUploads());
      },
    );
    _sampleTimer = Timer.periodic(
      _fixedSampleInterval,
      (_) => unawaited(_sampleCurrentPosition()),
    );
    if (positionStreamOverride == null) {
      unawaited(flushPendingLocationUploads());
    }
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
    final lastLocation = _lastSuccessfulLocationAt;
    if (lastLocation != null &&
        DateTime.now().difference(lastLocation) <
            Duration(seconds: _config.heartbeatSeconds) +
                const Duration(minutes: 1)) {
      return;
    }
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
      // Keep the injected stream path isolated from platform storage/network;
      // production always persists before attempting the direct online ping.
      if (positionStreamOverride != null) {
        final keepTracking = await _api.ping(position);
        if (keepTracking == false && generation == _generation) {
          await _expireAuthorization();
        }
        return;
      }
      final queued = await _queuePosition(position);
      if (queued == null) return;
      final keepTracking = await _api.pingQueued(
        position,
        queued.clientRecordId,
      );
      if (keepTracking == true) {
        _lastSuccessfulLocationAt = DateTime.now();
        await PresenceLocationQueue.instance.removeIds([queued.id]);
      } else if (keepTracking == false && generation == _generation) {
        await _expireAuthorization();
        unawaited(BackgroundSyncManager.instance.scheduleOneOffUpload());
      } else {
        unawaited(BackgroundSyncManager.instance.scheduleOneOffUpload());
      }
    } catch (error) {
      if (kDebugMode) debugPrint('Presence location queue failed: $error');
      unawaited(BackgroundSyncManager.instance.scheduleOneOffUpload());
    } finally {
      _sending = false;
    }
  }

  Future<void> _sampleCurrentPosition() async {
    if (_subscription == null || !_authorizationIsCurrent || _suspended) return;
    try {
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.medium,
          timeLimit: Duration(seconds: 25),
        ),
      );
      final age = DateTime.now().difference(position.timestamp);
      if (age > _maxFixAge || age < const Duration(seconds: -15)) return;
      _latest = position;
      await _send(position);
    } catch (error) {
      if (kDebugMode)
        debugPrint('Presence scheduled location sample failed: $error');
    }
  }

  Future<PresenceLocationRecord?> _queuePosition(Position position) async {
    final attendanceId = _config.attendanceId;
    if (attendanceId == null || position.accuracy <= 0) return null;
    final preferences = Preferences();
    final origin = (await preferences.getConfiguredAppUrl())
        .replaceFirst(RegExp(r'/+$'), '');
    final employeeId = await preferences.getUserId();
    if (employeeId <= 0) return null;
    final record = await PresenceLocationQueue.instance.add(
      clientRecordId: const Uuid().v4(),
      serverOrigin: origin,
      employeeId: employeeId,
      attendanceId: attendanceId,
      latitude: position.latitude,
      longitude: position.longitude,
      accuracy: position.accuracy,
      capturedAt: position.timestamp,
    );
    return record;
  }

  /// Upload a bounded batch so reconnecting devices don't create a burst of
  /// one request per missed GPS sample. Server acknowledgements are idempotent.
  Future<void> flushPendingLocationUploads() async {
    if (_flushingQueue || _sending) return;
    _flushingQueue = true;
    try {
      final preferences = Preferences();
      final origin = (await preferences.getConfiguredAppUrl())
          .replaceFirst(RegExp(r'/+$'), '');
      final employeeId = await preferences.getUserId();
      if (employeeId <= 0) return;
      for (var pass = 0; pass < _queueBatchesPerPass; pass++) {
        final pending = await PresenceLocationQueue.instance.pending(
          serverOrigin: origin,
          employeeId: employeeId,
          limit: _queueBatchSize,
        );
        if (pending.isEmpty) return;
        final handled = await _api.syncBatch(pending);
        if (handled == null || handled.isEmpty) return;
        await PresenceLocationQueue.instance.removeIds(
          pending
              .where((record) => handled.contains(record.clientRecordId))
              .map((record) => record.id),
        );
        if (handled.length < pending.length) return;
      }
    } catch (error) {
      if (kDebugMode) debugPrint('Presence location batch sync failed: $error');
    } finally {
      _flushingQueue = false;
    }
  }

  LocationSettings _locationSettings(PresenceConfig config) {
    final distance = config.minDistanceMeters;
    if (Platform.isAndroid) {
      return AndroidSettings(
        accuracy: LocationAccuracy.medium,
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
        accuracy: LocationAccuracy.medium,
        distanceFilter: distance,
        activityType: ActivityType.other,
        pauseLocationUpdatesAutomatically: false,
        allowBackgroundLocationUpdates: true,
        showBackgroundLocationIndicator: true,
      );
    }
    return LocationSettings(
      accuracy: LocationAccuracy.medium,
      distanceFilter: distance,
    );
  }

  /// Tracking needs the employee's consent first. Use the existing device
  /// location grant; do not escalate it to "Always" from this feature.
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
