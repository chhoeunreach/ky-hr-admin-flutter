import 'dart:async';

import 'package:cnattendance/features/attendance/presence_tracker_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';

class _FakeApi extends PresenceApi {
  PresenceConfig? config_ = const PresenceConfig(
    enabled: true,
    tracking: true,
    pingIntervalSeconds: 60,
  );
  bool? pingResult = true;
  final List<Position> pings = [];
  int configCalls = 0;
  Completer<PresenceConfig?>? pendingConfig;

  @override
  Future<PresenceConfig?> config() async {
    configCalls++;
    final pending = pendingConfig;
    pendingConfig = null;
    return pending == null ? config_ : await pending.future;
  }

  @override
  Future<bool?> ping(Position position) async {
    pings.add(position);
    return pingResult;
  }
}

Position _at(double latitude, {DateTime? timestamp}) => Position(
      latitude: latitude,
      longitude: 104.92,
      timestamp: timestamp ?? DateTime.now(),
      accuracy: 10,
      altitude: 0,
      altitudeAccuracy: 0,
      heading: 0,
      headingAccuracy: 0,
      speed: 0,
      speedAccuracy: 0,
    );

void main() {
  late _FakeApi api;
  late PresenceTrackerService service;
  late StreamController<Position> gps;
  late int streamsOpened;
  var permissionGranted = true;

  setUp(() {
    api = _FakeApi();
    gps = StreamController<Position>.broadcast();
    streamsOpened = 0;
    permissionGranted = true;
    service = PresenceTrackerService.forTesting(api)
      ..positionStreamOverride = (settings) {
        streamsOpened++;
        return gps.stream;
      }
      ..permissionOverride =
          ({required bool prompt}) async => permissionGranted;
  });

  tearDown(() async {
    await service.stop();
    await gps.close();
  });

  test('does not track when the server says not checked in', () async {
    api.config_ = const PresenceConfig(enabled: true, tracking: false);
    await service.refresh(prompt: true);

    expect(service.isTracking.value, isFalse);
    expect(streamsOpened, 0);
  });

  test('an explicit check-in preserves its prompt during an in-flight refresh',
      () async {
    final firstConfig = api.pendingConfig = Completer<PresenceConfig?>();
    final prompts = <bool>[];
    service.permissionOverride = ({required bool prompt}) async {
      prompts.add(prompt);
      return prompt;
    };
    final refresh = service.refresh();
    await service.refresh(prompt: true);
    firstConfig.complete(const PresenceConfig(enabled: true, tracking: false));
    await refresh;
    await pumpEventQueue();

    expect(prompts, [true]);
    expect(service.isTracking.value, isTrue);
  });

  test('stopping ignores a pending config response from the previous session',
      () async {
    final pending = api.pendingConfig = Completer<PresenceConfig?>();
    final refresh = service.refresh();
    await service.stop();
    pending.complete(api.config_);
    await refresh;
    expect(service.isTracking.value, isFalse);
    expect(streamsOpened, 0);
  });

  test('does not track without location permission or consent', () async {
    permissionGranted = false;
    await service.refresh(prompt: true);

    expect(service.isTracking.value, isFalse);
    expect(streamsOpened, 0);
  });

  test('reports the first fix and throttles the next ones', () async {
    await service.refresh(prompt: true);
    expect(service.isTracking.value, isTrue);

    gps.add(_at(11.55));
    await pumpEventQueue();
    gps.add(_at(11.56));
    gps.add(_at(11.57));
    await pumpEventQueue();

    expect(api.pings.map((p) => p.latitude), [11.55]);
  });

  test('stops when the server says the shift ended', () async {
    api.pingResult = false;
    await service.refresh();
    gps.add(_at(11.55));
    await pumpEventQueue();

    expect(service.isTracking.value, isFalse);
  });

  test('keeps the current authorization during a short network failure',
      () async {
    await service.refresh();
    api.config_ = null;
    await service.refresh();
    expect(service.isTracking.value, isTrue);

    api.pingResult = null;
    gps.add(_at(11.55));
    await pumpEventQueue();
    expect(service.isTracking.value, isTrue);
  });

  test('never sends a cached GPS fix past its freshness window', () async {
    await service.refresh();
    gps.add(_at(11.55,
        timestamp: DateTime.now().subtract(
          const Duration(minutes: 3),
        )));
    await pumpEventQueue();
    expect(api.pings, isEmpty);
  });

  test('expires an active authorization when it cannot be renewed', () async {
    api.config_ = const PresenceConfig(
      enabled: true,
      tracking: true,
      trackingValidForSeconds: 1,
    );
    await service.refresh();
    api.config_ = null;
    await Future<void>.delayed(const Duration(milliseconds: 1100));
    expect(service.isTracking.value, isFalse);
    expect(api.pings, isEmpty);
  });

  test('check-out from the server stops tracking on refresh', () async {
    await service.refresh();
    api.config_ = const PresenceConfig(enabled: true, tracking: false);
    await service.refresh();

    expect(service.isTracking.value, isFalse);
  });

  test('pauses while another feature owns GPS and resumes after', () async {
    await service.refresh();
    await service.suspend();
    expect(service.isTracking.value, isFalse);

    await service.refresh();
    expect(service.isTracking.value, isFalse, reason: 'still suspended');

    await service.resume();
    expect(service.isTracking.value, isTrue);
    expect(streamsOpened, 2);
  });

  test('resume without a suspension does nothing', () async {
    await service.resume();
    expect(api.configCalls, 0);
  });

  test('reopens the GPS stream only when server sampling changes', () async {
    final distanceFilters = <int>[];
    service.positionStreamOverride = (settings) {
      distanceFilters.add(settings.distanceFilter);
      return gps.stream;
    };

    await service.refresh();
    await service.refresh();
    api.config_ = const PresenceConfig(
      enabled: true,
      tracking: true,
      minDistanceMeters: 10,
    );
    await service.refresh();

    expect(distanceFilters, [25, 10]);
    expect(service.isTracking.value, isTrue);
  });

  test('parses server config defensively', () {
    final config = PresenceConfig.fromJson({
      'data': {
        'enabled': true,
        'tracking': true,
        'attendance_id': 10,
        'ping_interval_seconds': '5',
        'heartbeat_seconds': 300,
        'min_distance_meters': 50,
      },
    })!;
    expect(config.tracking, isTrue);
    expect(config.attendanceId, 10);
    expect(config.pingIntervalSeconds, 15, reason: 'clamped to the minimum');
    expect(PresenceConfig.fromJson('oops'), isNull);
    expect(PresenceConfig.fromJson({'data': null}), isNull);
  });
}
