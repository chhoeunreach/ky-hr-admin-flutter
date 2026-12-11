import 'package:cnattendance/services/app_online_heartbeat_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('sends on foreground and resumes sending after backgrounding', () async {
    var requests = 0;
    final service = AppOnlineHeartbeatService.forTesting(() async {
      requests++;
    });

    service.start();
    expect(requests, 1);

    service.setForeground(false);
    service.setForeground(true);
    await Future<void>.delayed(Duration.zero);
    expect(requests, 2);

    service.dispose();
  });
}
