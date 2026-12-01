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
  static const int _minimumMovementMeters = 5;
  static const Duration _heartbeatInterval = Duration(seconds: 20);

  final DeliveryApi _api = DeliveryApi();
  StreamSubscription<Position>? _positionSubscription;
  Timer? _heartbeatTimer;
  int? _activeDeliveryId;
  bool _isPinging = false;
  Position? _lastPingedPosition;
  Position? _pendingPosition;
  DateTime? _lastPingTime;

  final ValueNotifier<Position?> currentPosition =
      ValueNotifier<Position?>(null);
  final ValueNotifier<bool> isTracking = ValueNotifier<bool>(false);
  final ValueNotifier<String?> trackingError = ValueNotifier<String?>(null);

  int? get activeDeliveryId => _activeDeliveryId;

  /// Starts continuous GPS updates. Android uses a location foreground service
  /// notification, and iOS is configured to continue location updates in the
  /// background while a delivery is active.
  Future<bool> startTracking(int deliveryId) async {
    if (_activeDeliveryId == deliveryId && _positionSubscription != null) {
      return true;
    }

    await _positionSubscription?.cancel();
    _heartbeatTimer?.cancel();
    _activeDeliveryId = deliveryId;
    _lastPingedPosition = null;
    _pendingPosition = null;
    _lastPingTime = null;
    trackingError.value = null;

    if (!await Geolocator.isLocationServiceEnabled()) {
      trackingError.value = 'សូមបើក Location/GPS ដើម្បីតាមដានការដឹកជញ្ជូន។';
      isTracking.value = false;
      return false;
    }

    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever) {
      trackingError.value = 'សូមអនុញ្ញាត Location ដើម្បីតាមដានការដឹកជញ្ជូន។';
      isTracking.value = false;
      return false;
    }

    if (Platform.isIOS && permission != LocationPermission.always) {
      final alwaysPermission = await Permission.locationAlways.request();
      if (alwaysPermission.isGranted) {
        permission = LocationPermission.always;
      } else {
        trackingError.value =
            'បើចង់ឱ្យ tracking បន្តពេលបិទ app សូមអនុញ្ញាត Location: Always ក្នុង Settings។';
      }
    }
    if (Platform.isAndroid && permission != LocationPermission.always) {
      final backgroundPermission = await Permission.locationAlways.request();
      if (!backgroundPermission.isGranted) {
        trackingError.value =
            'បើចង់ឱ្យ tracking បន្តពេលប្ដូរ app សូមអនុញ្ញាត Location: Allow all the time។';
      }
    }

    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_prefActiveDeliveryIdKey, deliveryId);
    isTracking.value = true;

    final locationSettings = _locationSettings();
    _positionSubscription = Geolocator.getPositionStream(
      locationSettings: locationSettings,
    ).listen(
      _handlePosition,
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
        distanceFilter: 0,
        intervalDuration: const Duration(seconds: 5),
        foregroundNotificationConfig: const ForegroundNotificationConfig(
          notificationTitle: 'កំពុងដឹកជញ្ជូន',
          notificationText: 'KY CHECKIN កំពុងតាមដានទីតាំងក្នុងពេលដឹក',
          notificationChannelName: 'Delivery location tracking',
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
        distanceFilter: 0,
        activityType: ActivityType.otherNavigation,
        pauseLocationUpdatesAutomatically: false,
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
    _activeDeliveryId = null;
    _lastPingedPosition = null;
    _pendingPosition = null;
    _lastPingTime = null;
    isTracking.value = false;
    trackingError.value = null;

    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_prefActiveDeliveryIdKey);
  }

  Future<int?> getSavedActiveDeliveryId() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(_prefActiveDeliveryIdKey);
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
          trackingError.value = null;
        } else {
          // Retry the latest known position on the next GPS fix/heartbeat.
          _pendingPosition ??= position;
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

  Future<void> _sendHeartbeat() async {
    if (_activeDeliveryId == null || _isPinging) return;
    final lastPing = _lastPingTime;
    if (lastPing != null &&
        DateTime.now().difference(lastPing) < _heartbeatInterval) {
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
