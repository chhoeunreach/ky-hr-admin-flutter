import 'package:cnattendance/features/attendance/presence_tracker_service.dart';
import 'package:cnattendance/features/location/background_location_disclosure.dart';
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'delivery_api.dart';

class DeliveryTrackerService {
  DeliveryTrackerService._();
  static final DeliveryTrackerService instance = DeliveryTrackerService._();

  static const String _prefActiveDeliveryIdKey = 'ky_active_delivery_id';
  // Keep the customer/internal map current while avoiding a network update for
  // every small GPS fluctuation. Platform streams use a 10-second Android
  // interval and a 15-meter movement threshold where supported.
  static const int _minimumMovementMeters = 15;
  static const Duration _heartbeatInterval = Duration(seconds: 45);

  /// Backoff schedule used when a location ping cannot reach the server.
  /// The latest fix stays pending; these delays only control retry timing.
  static const List<Duration> _retryBackoff = [
    Duration(seconds: 5),
    Duration(seconds: 15),
    Duration(seconds: 45),
  ];

  final DeliveryApi _api = DeliveryApi();
  StreamSubscription<Position>? _positionSubscription;
  Timer? _heartbeatTimer;
  Timer? _retryTimer;
  int? _activeDeliveryId;
  bool _isPinging = false;
  Position? _lastPingedPosition;
  Position? _pendingPosition;
  DateTime? _lastPingTime;
  DateTime? _lastStreamFixTime;
  int _retryAttempt = 0;

  final ValueNotifier<Position?> currentPosition =
      ValueNotifier<Position?>(null);
  final ValueNotifier<bool> isTracking = ValueNotifier<bool>(false);
  final ValueNotifier<String?> trackingError = ValueNotifier<String?>(null);

  int? get activeDeliveryId => _activeDeliveryId;

  /// Starts continuous GPS updates. Android uses a location foreground service
  /// notification, and iOS is configured to continue location updates in the
  /// background while a delivery is active.
  ///
  /// Set [promptForPermissions] to false for automatic resume paths so a cold
  /// start never pops permission dialogs; tracking then only starts when the
  /// user already granted location access.
  Future<bool> startTracking(
    int deliveryId, {
    bool promptForPermissions = true,
  }) async {
    if (_activeDeliveryId == deliveryId && _positionSubscription != null) {
      return true;
    }

    await _positionSubscription?.cancel();
    _positionSubscription = null;
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    _cancelRetry();
    _activeDeliveryId = null;
    _lastPingedPosition = null;
    _pendingPosition = null;
    _lastPingTime = null;
    _lastStreamFixTime = null;
    _retryAttempt = 0;
    trackingError.value = null;

    if (!await Geolocator.isLocationServiceEnabled()) {
      await _failToStart('សូមបើក Location/GPS ដើម្បីតាមដានការដឹកជញ្ជូន។');
      return false;
    }

    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied && promptForPermissions) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever) {
      await _failToStart('សូមអនុញ្ញាត Location ដើម្បីតាមដានការដឹកជញ្ជូន។');
      return false;
    }

    if (promptForPermissions &&
        (Platform.isIOS || Platform.isAndroid) &&
        permission != LocationPermission.always) {
      // Google Play requires this disclosure before the background prompt.
      final disclosed = await showBackgroundLocationDisclosure(
          BackgroundLocationPurpose.delivery);
      final alwaysPermission = disclosed
          ? await Permission.locationAlways.request()
          : PermissionStatus.denied;
      if (alwaysPermission.isGranted) {
        permission = LocationPermission.always;
      } else {
        trackingError.value = Platform.isIOS
            ? 'បើចង់ឱ្យ tracking បន្តពេលបិទ app សូមអនុញ្ញាត Location: Always ក្នុង Settings។'
            : 'បើចង់ឱ្យ tracking បន្តពេលប្ដូរ app សូមអនុញ្ញាត Location: Allow all the time។';
      }
    }

    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_prefActiveDeliveryIdKey, deliveryId);
    _activeDeliveryId = deliveryId;
    isTracking.value = true;

    // Delivery owns the shared GPS stream; presence reporting pauses
    // (delivery trips are exempt from presence alerts on the server).
    await PresenceTrackerService.instance.suspend();
    final locationSettings = _locationSettings();
    _positionSubscription = Geolocator.getPositionStream(
      locationSettings: locationSettings,
    ).listen(
      _handleStreamPosition,
      onError: (Object error) {
        debugPrint('Delivery GPS stream error: $error');
        trackingError.value = 'GPS មិនអាចផ្ញើទីតាំងបាន។ សូមពិនិត្យ Location។';
      },
      cancelOnError: false,
    );

    _heartbeatTimer = Timer.periodic(_heartbeatInterval, (_) {
      _sendHeartbeat();
    });

    // Send one location immediately rather than waiting for the first stream
    // event. The stream provides subsequent movement updates.
    try {
      final initialPosition = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 12),
        ),
      );
      await _handlePosition(initialPosition, force: true);
    } catch (error) {
      // Keep the stream active; a later GPS fix can still start tracking.
      debugPrint('Initial delivery GPS fix failed: $error');
    }

    return true;
  }

  LocationSettings _locationSettings() {
    if (Platform.isAndroid) {
      return AndroidSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: _minimumMovementMeters,
        intervalDuration: const Duration(seconds: 10),
        foregroundNotificationConfig: const ForegroundNotificationConfig(
          notificationTitle: 'កំពុងដឹកជញ្ជូន',
          notificationText: 'KNEAYERNG កំពុងតាមដានទីតាំងក្នុងពេលដឹក',
          notificationChannelName: 'Delivery location tracking',
          notificationIcon:
              AndroidResource(name: 'launcher_icon', defType: 'mipmap'),
          // Hold the CPU awake only while an active route is being tracked;
          // otherwise Android can batch GPS fixes until the screen wakes.
          enableWakeLock: true,
          setOngoing: true,
        ),
      );
    }

    if (Platform.isIOS) {
      return AppleSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: _minimumMovementMeters,
        activityType: ActivityType.automotiveNavigation,
        pauseLocationUpdatesAutomatically: true,
        allowBackgroundLocationUpdates: true,
        showBackgroundLocationIndicator: true,
      );
    }

    return const LocationSettings(
      accuracy: LocationAccuracy.high,
      distanceFilter: 0,
    );
  }

  Future<void> stopTracking() async {
    await _positionSubscription?.cancel();
    _positionSubscription = null;
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    _cancelRetry();
    _activeDeliveryId = null;
    _lastPingedPosition = null;
    _pendingPosition = null;
    _lastPingTime = null;
    _lastStreamFixTime = null;
    _retryAttempt = 0;
    isTracking.value = false;
    trackingError.value = null;

    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_prefActiveDeliveryIdKey);
    unawaited(PresenceTrackerService.instance.resume());
  }

  Future<void> _failToStart(String message) async {
    _activeDeliveryId = null;
    isTracking.value = false;
    trackingError.value = message;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_prefActiveDeliveryIdKey);
  }

  Future<int?> getSavedActiveDeliveryId() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(_prefActiveDeliveryIdKey);
  }

  /// Resumes tracking for a delivery that was active when the process died.
  /// Never prompts for permissions — it silently skips when location access
  /// has not already been granted, so cold start stays dialog-free.
  Future<bool> resumeFromSaved() async {
    if (isTracking.value) return false;
    final savedId = await getSavedActiveDeliveryId();
    if (savedId == null) return false;
    if (!await Geolocator.isLocationServiceEnabled()) return false;
    final permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever) {
      return false;
    }
    return startTracking(savedId, promptForPermissions: false);
  }

  void _handleStreamPosition(Position position) {
    _lastStreamFixTime = DateTime.now();
    unawaited(_handlePosition(position));
  }

  Future<void> _handlePosition(Position position, {bool force = false}) async {
    currentPosition.value = position;
    final deliveryId = _activeDeliveryId;
    if (deliveryId == null) return;

    final now = DateTime.now();
    final hasMoved = _lastPingedPosition == null ||
        Geolocator.distanceBetween(
              _lastPingedPosition!.latitude,
              _lastPingedPosition!.longitude,
              position.latitude,
              position.longitude,
            ) >=
            _minimumMovementMeters;
    final heartbeatDue = _lastPingTime == null ||
        now.difference(_lastPingTime!) >= _heartbeatInterval;
    if (!force && !hasMoved && !heartbeatDue) return;

    // Keep the newest fix while a network request is in flight. Dropping every
    // callback during a slow request caused the map to jump from start to end.
    _pendingPosition = position;
    await _flushPendingPosition(deliveryId);
  }

  Future<void> _flushPendingPosition(int deliveryId) async {
    if (_isPinging) return;
    _isPinging = true;
    try {
      while (_pendingPosition != null && _activeDeliveryId == deliveryId) {
        final position = _pendingPosition!;
        _pendingPosition = null;
        final success = await _api.pingLocation(
          deliveryId: deliveryId,
          latitude: position.latitude,
          longitude: position.longitude,
          heading: position.heading,
          speed: position.speed,
        );
        if (success && _activeDeliveryId == deliveryId) {
          _lastPingedPosition = position;
          _lastPingTime = DateTime.now();
          _retryAttempt = 0;
          _cancelRetry();
          trackingError.value = null;
        } else {
          // Keep the latest fix and retry with backoff instead of waiting
          // only for the next GPS event or heartbeat tick.
          _pendingPosition ??= position;
          _scheduleRetry();
          break;
        }
      }
    } catch (error) {
      debugPrint('GPS Ping Error: $error');
    } finally {
      _isPinging = false;
      final nextDeliveryId = _activeDeliveryId;
      if (nextDeliveryId != null &&
          nextDeliveryId != deliveryId &&
          _pendingPosition != null) {
        unawaited(_flushPendingPosition(nextDeliveryId));
      }
    }
  }

  /// Delay before retrying a failed ping for the given attempt index.
  /// Exposed for tests; see [_retryBackoff].
  @visibleForTesting
  static Duration retryDelayFor(int attempt) => _retryBackoff[
      attempt < _retryBackoff.length ? attempt : _retryBackoff.length - 1];

  void _scheduleRetry() {
    if (_retryTimer != null) return;
    final delay = retryDelayFor(_retryAttempt);
    _retryAttempt++;
    _retryTimer = Timer(delay, () {
      _retryTimer = null;
      final deliveryId = _activeDeliveryId;
      if (deliveryId != null && _pendingPosition != null) {
        unawaited(_flushPendingPosition(deliveryId));
      }
    });
  }

  void _cancelRetry() {
    _retryTimer?.cancel();
    _retryTimer = null;
  }

  Future<void> _sendHeartbeat() async {
    if (_activeDeliveryId == null || _isPinging) return;
    final lastPing = _lastPingTime;
    if (lastPing != null &&
        DateTime.now().difference(lastPing) < _heartbeatInterval) {
      return;
    }
    // A stream fix younger than one heartbeat keeps the server fresh without
    // forcing another GPS acquisition (battery + up to 12 s of waiting).
    final freshStreamFix = currentPosition.value;
    final streamFixTime = _lastStreamFixTime;
    if (freshStreamFix != null &&
        streamFixTime != null &&
        DateTime.now().difference(streamFixTime) < _heartbeatInterval) {
      await _handlePosition(freshStreamFix, force: true);
      return;
    }
    try {
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 12),
        ),
      );
      await _handlePosition(position, force: true);
    } catch (error) {
      debugPrint('Delivery GPS heartbeat failed: $error');
    }
  }
}
