import 'package:cnattendance/features/attendance/presence_tracker_service.dart';
import 'package:cnattendance/features/location/background_location_disclosure.dart';
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart';

import 'branch_route_model.dart';
import 'branch_route_storage.dart';
import 'daily_records_api.dart';

/// Battery-conscious GPS breadcrumb capture for an active Branch Route.
class BranchRouteTrackerService {
  BranchRouteTrackerService._();
  static final BranchRouteTrackerService instance =
      BranchRouteTrackerService._();

  static const int _minimumMovementMeters = 80;
  static const Duration _minimumSampleInterval = Duration(seconds: 45);
  static const List<Duration> _syncRetryDelays = [
    Duration(minutes: 1),
    Duration(minutes: 5),
    Duration(minutes: 15),
    Duration(minutes: 30),
  ];

  StreamSubscription<Position>? _subscription;
  Timer? _healthTimer;
  Timer? _syncRetryTimer;
  String? _routeId;
  RouteTrackPoint? _lastPoint;
  bool _savingPoint = false;
  bool _syncingPoints = false;
  Future<void> _recordQueue = Future<void>.value();
  int _syncRetryAttempt = 0;
  final List<RouteTrackPoint> _pendingPoints = [];
  DailyRecordsApi _api = DailyRecordsApi();

  @visibleForTesting
  bool? permissionOverrideForTesting;
  @visibleForTesting
  bool skipNativeTrackingForTesting = false;

  final ValueNotifier<bool> isTracking = ValueNotifier(false);

  Future<bool> requestRequiredPermissions() async {
    final override = permissionOverrideForTesting;
    if (override != null) return override;
    if (!await Geolocator.isLocationServiceEnabled()) return false;
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever) {
      return false;
    }
    if (permission == LocationPermission.always) return true;
    // Google Play requires this disclosure before the background prompt.
    if (!await showBackgroundLocationDisclosure(
        BackgroundLocationPurpose.branchRoute)) {
      return false;
    }
    final always = await Permission.locationAlways.request();
    return always.isGranted &&
        await Geolocator.checkPermission() == LocationPermission.always;
  }

  Future<bool> start(
    String routeId, {
    bool requestPermissions = true,
    DailyRecordsApi? api,
  }) async {
    final ready = permissionOverrideForTesting ??
        (requestPermissions
            ? await requestRequiredPermissions()
            : await Geolocator.isLocationServiceEnabled() &&
                await Geolocator.checkPermission() ==
                    LocationPermission.always);
    if (!ready) {
      await stop();
      return false;
    }
    if (skipNativeTrackingForTesting) {
      _routeId = routeId;
      if (api != null) _api = api;
      isTracking.value = true;
      return true;
    }
    if (_routeId == routeId &&
        (_subscription != null || skipNativeTrackingForTesting)) {
      return true;
    }
    await stop();

    _routeId = routeId;
    if (api != null) _api = api;
    _lastPoint = null;
    _syncRetryAttempt = 0;
    _pendingPoints.clear();
    isTracking.value = true;
    if (skipNativeTrackingForTesting) return true;
    // The mission owns the shared GPS stream; presence reporting pauses.
    await PresenceTrackerService.instance.suspend();
    _subscription = Geolocator.getPositionStream(
      locationSettings: _settings(),
    ).listen(
      _enqueuePosition,
      onError: (Object error) {
        debugPrint('Branch Route GPS error: $error');
        isTracking.value = false;
      },
      cancelOnError: false,
    );
    _healthTimer = Timer.periodic(const Duration(seconds: 30), (_) async {
      final enabled = await Geolocator.isLocationServiceEnabled();
      final permission = await Geolocator.checkPermission();
      if (!enabled || permission != LocationPermission.always) {
        await stop();
      }
    });
    unawaited(_queueStoredPoints(routeId));
    unawaited(_captureInitialPosition());
    return true;
  }

  LocationSettings _settings() {
    if (Platform.isAndroid) {
      return AndroidSettings(
        accuracy: LocationAccuracy.medium,
        distanceFilter: _minimumMovementMeters,
        intervalDuration: const Duration(seconds: 30),
        foregroundNotificationConfig: const ForegroundNotificationConfig(
          notificationTitle: 'កំពុងតាមដានការចេញក្រៅ',
          notificationText: 'ទីតាំងនឹងត្រូវបានរក្សាទុកពេលកំពុងធ្វើដំណើរ',
          notificationChannelName: 'Branch Route location tracking',
          notificationIcon:
              AndroidResource(name: 'launcher_icon', defType: 'mipmap'),
          enableWakeLock: false,
          setOngoing: true,
        ),
      );
    }
    if (Platform.isIOS) {
      return AppleSettings(
        accuracy: LocationAccuracy.medium,
        distanceFilter: _minimumMovementMeters,
        activityType: ActivityType.otherNavigation,
        pauseLocationUpdatesAutomatically: true,
        allowBackgroundLocationUpdates: true,
        showBackgroundLocationIndicator: true,
      );
    }
    return const LocationSettings(
      accuracy: LocationAccuracy.medium,
      distanceFilter: _minimumMovementMeters,
    );
  }

  Future<void> _captureInitialPosition() async {
    try {
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.medium,
          timeLimit: Duration(seconds: 15),
        ),
      );
      _enqueuePosition(position, force: true);
    } catch (error) {
      debugPrint('Initial Branch Route location unavailable: $error');
    }
  }

  void _enqueuePosition(Position position, {bool force = false}) {
    _recordQueue = _recordQueue.then((_) => _record(position, force: force));
  }

  Future<void> _record(Position position, {bool force = false}) async {
    final routeId = _routeId;
    if (routeId == null || _savingPoint || position.accuracy > 100) return;
    final point = RouteTrackPoint(
      recordedAt: position.timestamp,
      latitude: position.latitude,
      longitude: position.longitude,
      accuracyMeters: position.accuracy,
    );
    final previous = _lastPoint;
    if (!force && previous != null) {
      final moved = Geolocator.distanceBetween(
        previous.latitude,
        previous.longitude,
        point.latitude,
        point.longitude,
      );
      if (moved < _minimumMovementMeters &&
          point.recordedAt.difference(previous.recordedAt) <
              _minimumSampleInterval) {
        return;
      }
    }
    _savingPoint = true;
    var persisted = false;
    try {
      await BranchRouteStorage.appendTrackPoint(routeId, point);
      _lastPoint = point;
      persisted = true;
    } catch (error) {
      debugPrint('Could not persist Branch Route location: $error');
    } finally {
      _savingPoint = false;
    }
    if (persisted) {
      _pendingPoints.add(point);
      if (_pendingPoints.length > BranchRouteStorage.maxTrackPoints) {
        _pendingPoints.removeAt(0);
      }
      unawaited(_flushPendingPoints(routeId));
    }
  }

  Future<void> _queueStoredPoints(String routeId) async {
    final route = await BranchRouteStorage.getActiveRoute();
    if (route == null || route.id != routeId || _routeId != routeId) return;
    _pendingPoints.addAll(route.trackPoints);
    if (_pendingPoints.length > BranchRouteStorage.maxTrackPoints) {
      _pendingPoints.removeRange(
        0,
        _pendingPoints.length - BranchRouteStorage.maxTrackPoints,
      );
    }
    await _flushPendingPoints(routeId);
  }

  Future<void> _flushPendingPoints(String routeId) async {
    if (_syncingPoints || _syncRetryTimer != null || _routeId != routeId) {
      return;
    }
    _syncingPoints = true;
    try {
      while (_pendingPoints.isNotEmpty && _routeId == routeId) {
        final route = await BranchRouteStorage.getActiveRoute();
        if (route == null || route.id != routeId) break;
        final entryId = await BranchRouteStorage.ensureTrackingEntry(
          route,
          _api,
        );
        if (entryId == null) break;
        final batch = List<RouteTrackPoint>.of(_pendingPoints);
        await _api.appendBranchRouteTrackPoints(
          routeId,
          batch.map((point) => point.toMap()).toList(),
        );
        _pendingPoints.removeRange(0, batch.length);
      }
      if (_pendingPoints.isEmpty) _syncRetryAttempt = 0;
    } catch (error) {
      debugPrint('Branch Route location sync paused: $error');
    } finally {
      _syncingPoints = false;
      _syncRetryTimer?.cancel();
      _syncRetryTimer = null;
      if (_pendingPoints.isNotEmpty && _routeId == routeId) {
        final delay = _syncRetryDelays[
            _syncRetryAttempt.clamp(0, _syncRetryDelays.length - 1).toInt()];
        _syncRetryAttempt++;
        _syncRetryTimer = Timer(delay, () {
          _syncRetryTimer = null;
          unawaited(_flushPendingPoints(routeId));
        });
      } else if (_pendingPoints.isNotEmpty && _routeId != null) {
        unawaited(_flushPendingPoints(_routeId!));
      }
    }
  }

  Future<void> stop() async {
    _healthTimer?.cancel();
    _healthTimer = null;
    _syncRetryTimer?.cancel();
    _syncRetryTimer = null;
    await _subscription?.cancel();
    _subscription = null;
    await _recordQueue;
    _routeId = null;
    _lastPoint = null;
    _pendingPoints.clear();
    isTracking.value = false;
    unawaited(PresenceTrackerService.instance.resume());
  }
}
