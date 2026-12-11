import 'package:cnattendance/features/attendance/presence_tracker_service.dart';
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_translate/flutter_translate.dart';
import 'package:get/get.dart';
import 'package:provider/provider.dart';

import 'package:cnattendance/core/ky_security/ky_security_manager.dart';
import 'package:cnattendance/data/source/datastore/preferences.dart';
import 'package:cnattendance/model/auth.dart';
import 'package:cnattendance/screen/auth/login_screen.dart';

/// Signs this phone out when an administrator cleared its session from
/// Admin › Phone Sessions. The server marks that 401 with a header so it is not
/// confused with an ordinary expired token or a network problem.
class SessionClearedHandler {
  SessionClearedHandler._();

  /// Lower-case because `package:http` normalises response header names.
  static const String header = 'x-ky-session-cleared';

  static bool _handling = false;

  /// Replaces the real sign-out in tests.
  @visibleForTesting
  static Future<void> Function()? signOutOverride;

  static bool isCleared(int statusCode, Map<String, String> headers) =>
      statusCode == 401 && headers[header] == '1';

  /// Set by Laravel's Handler::unauthenticated when the Passport token is
  /// invalid, expired or revoked. Other 401s (app-security signature checks,
  /// unauthorized actions) do not carry it and must not sign the user out.
  static const String expiredHeader = 'x-ky-auth-expired';

  static bool isExpired(int statusCode, Map<String, String> headers) =>
      statusCode == 401 && headers[expiredHeader] == '1';

  /// Called by KyHttp for every API response.
  static void inspect(int statusCode, Map<String, String> headers) {
    if (_handling) return;
    final cleared = isCleared(statusCode, headers);
    if (!cleared && !isExpired(statusCode, headers)) return;
    _handling = true;
    unawaited(_run(expired: !cleared));
  }

  static Future<void> _run({required bool expired}) async {
    try {
      final override = signOutOverride;
      if (override != null) {
        await override();
      } else {
        await _signOut(expired: expired);
      }
    } catch (error) {
      if (kDebugMode) debugPrint('SessionClearedHandler: $error');
    } finally {
      _handling = false;
    }
  }

  /// Same local clean-up as the Log Out button, then the login screen.
  static Future<void> _signOut({required bool expired}) async {
    KySecurityManager.shared.clearLocalSession();
    await PresenceTrackerService.instance.stop();
    final preferences = Preferences();
    await preferences.clearPrefs();
    await preferences.setCompanyVerifyRequired(true);
    final context = Get.context;
    if (context != null && context.mounted) {
      try {
        await context.read<Auth>().resetAppUrl();
      } catch (_) {
        // Auth is not provided above every route in widget tests.
      }
    }
    Get.offAll(() => LoginScreen());
    await Get.dialog<void>(
      AlertDialog(
        icon: const Icon(Icons.phonelink_lock_rounded),
        title: Text(translate(expired
            ? 'session_control.expired_title'
            : 'session_control.cleared_title')),
        content: Text(translate(expired
            ? 'session_control.expired_message'
            : 'session_control.cleared_message')),
        actions: [
          TextButton(
            onPressed: () => Get.back<void>(),
            child: Text(translate('session_control.ok')),
          ),
        ],
      ),
      barrierDismissible: false,
    );
  }
}
