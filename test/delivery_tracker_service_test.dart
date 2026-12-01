import 'package:cnattendance/features/delivery/delivery_tracker_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Resolved inside each test so the singleton's HTTP client is created
  // inside the test zone (the test binding mocks HttpClient there).
  DeliveryTrackerService tracker() => DeliveryTrackerService.instance;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await tracker().stopTracking();
  });

  group('saved active delivery id', () {
    test('round-trips through preferences', () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt('ky_active_delivery_id', 42);

      expect(await tracker().getSavedActiveDeliveryId(), 42);
    });

    test('returns null when no delivery was active', () async {
      expect(await tracker().getSavedActiveDeliveryId(), isNull);
    });

    test('stopTracking clears the persisted id', () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt('ky_active_delivery_id', 7);

      await tracker().stopTracking();

      expect(await tracker().getSavedActiveDeliveryId(), isNull);
      expect(tracker().isTracking.value, isFalse);
    });
  });

  group('resumeFromSaved', () {
    test('is a no-op without a saved delivery (no permission prompts)',
        () async {
      expect(await tracker().resumeFromSaved(), isFalse);
      expect(tracker().isTracking.value, isFalse);
    });
  });

  group('failed-ping backoff', () {
    test('progresses 5s → 15s → 45s and caps at 45s', () {
      expect(DeliveryTrackerService.retryDelayFor(0),
          const Duration(seconds: 5));
      expect(DeliveryTrackerService.retryDelayFor(1),
          const Duration(seconds: 15));
      expect(DeliveryTrackerService.retryDelayFor(2),
          const Duration(seconds: 45));
      expect(DeliveryTrackerService.retryDelayFor(9),
          const Duration(seconds: 45));
    });
  });
}
