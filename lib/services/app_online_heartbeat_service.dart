import 'dart:async';

import 'package:cnattendance/core/ky_security/ky_http.dart';
import 'package:cnattendance/data/source/datastore/preferences.dart';
import 'package:cnattendance/utils/constant.dart';
import 'package:flutter/foundation.dart';

class AppOnlineHeartbeatService {
  AppOnlineHeartbeatService({Future<void> Function()? sendHeartbeat})
      : _sendHeartbeat = sendHeartbeat ?? _postHeartbeat;

  @visibleForTesting
  AppOnlineHeartbeatService.forTesting(this._sendHeartbeat);

  static final AppOnlineHeartbeatService instance = AppOnlineHeartbeatService();
  static const _interval = Duration(minutes: 1);

  final Future<void> Function() _sendHeartbeat;
  Timer? _timer;
  bool _foreground = false;
  bool _sending = false;
  bool _sendPending = false;

  void start() => setForeground(true);

  void setForeground(bool foreground) {
    if (_foreground == foreground) return;
    _foreground = foreground;
    _timer?.cancel();
    _timer = null;
    if (!foreground) {
      _sendPending = false;
      return;
    }

    unawaited(_send());
    _timer = Timer.periodic(_interval, (_) => unawaited(_send()));
  }

  void dispose() {
    _foreground = false;
    _timer?.cancel();
    _timer = null;
    _sendPending = false;
  }

  Future<void> _send() async {
    if (!_foreground) return;
    if (_sending) {
      _sendPending = true;
      return;
    }
    _sending = true;
    try {
      await _sendHeartbeat();
    } catch (error) {
      if (kDebugMode) debugPrint('App online heartbeat failed: $error');
    } finally {
      _sending = false;
      if (_sendPending && _foreground) {
        _sendPending = false;
        unawaited(_send());
      }
    }
  }

  static Future<void> _postHeartbeat() async {
    final preferences = Preferences();
    final token = await preferences.getToken();
    if (token.trim().isEmpty) return;

    final appUrl = await preferences.getAppUrl();
    final uri = Uri.parse('$appUrl${Constant.APP_HEARTBEAT_URL}');
    final response = await KyHttp.post(
      uri,
      headers: {
        'Accept': 'application/json',
        'Authorization': 'Bearer $token',
      },
      body: const <String, String>{},
      timeout: const Duration(seconds: 15),
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError(
        'Heartbeat request returned HTTP ${response.statusCode}.',
      );
    }
  }
}
