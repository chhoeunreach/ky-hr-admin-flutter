import 'package:cnattendance/core/session/session_cleared_handler.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  tearDown(() => SessionClearedHandler.signOutOverride = null);

  test('only a 401 marked by the server counts as cleared by admin', () {
    expect(SessionClearedHandler.isCleared(401, {'x-ky-session-cleared': '1'}),
        isTrue);
    expect(SessionClearedHandler.isCleared(401, const {}), isFalse);
    expect(SessionClearedHandler.isCleared(403, {'x-ky-session-cleared': '1'}),
        isFalse);
    expect(SessionClearedHandler.isCleared(401, {'x-ky-session-cleared': '0'}),
        isFalse);
  });

  test('parallel cleared responses sign out once', () async {
    var signOuts = 0;
    SessionClearedHandler.signOutOverride = () async {
      signOuts++;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    };

    for (var i = 0; i < 3; i++) {
      SessionClearedHandler.inspect(401, {'x-ky-session-cleared': '1'});
    }
    SessionClearedHandler.inspect(401, const {});
    await Future<void>.delayed(const Duration(milliseconds: 30));

    expect(signOuts, 1);
  });
}
