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

  @override
  Future<PresenceConfig?> config() async {
    configCalls++;
    return config_;
  }

  @override
  Future<bool?> ping(Position position) async {
    pings.add(position);
    return pingResult;
  }
}

Position _at(double latitude) => Position(
      latitude: latitude,
      longitude: 104.92,
      timestamp: DateTime(2026, 12, 8),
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
      ..permissionOverride = ({required bool prompt}) async => permissionGranted;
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

  test('keeps tracking when the network fails', () async {
    await service.refresh();
    api.config_ = null;
    await service.refresh();
    expect(service.isTracking.value, isTrue);

    api.pingResult = null;
    gps.add(_at(11.55));
    await pumpEventQueue();
    expect(service.isTracking.value, isTrue);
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

  test('parses server config defensively', () {
    final config = PresenceConfig.fromJson({
      'data': {
        'enabled': true,
        'tracking': true,
        'ping_interval_seconds': '5',
        'heartbeat_seconds': 300,
        'min_distance_meters': 50,
      },
    })!;
    expect(config.tracking, isTrue);
    expect(config.pingIntervalSeconds, 30, reason: 'clamped to the minimum');
    expect(PresenceConfig.fromJson('oops'), isNull);
    expect(PresenceConfig.fromJson({'data': null}), isNull);
  });
}
