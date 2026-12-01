import 'dart:async';
import 'dart:convert';
import 'package:cnattendance/core/ky_security/ky_certificate_pinning.dart';
import 'package:cnattendance/config/backend_server_defaults.dart';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// Resolves the server before sending business requests, so writes are never
/// automatically replayed against another server after an uncertain failure.
class ServerUrlResolver {
  ServerUrlResolver({
    http.Client? client,
    this.checkInterval = const Duration(seconds: 15),
    this.timeout = const Duration(seconds: 5),
    this.healthyCacheTtl = Duration.zero,
  }) : _client = client ?? http.Client();

  static final shared = ServerUrlResolver();

  /// How long a successful primary-server health check may be reused without
  /// probing again. Zero preserves the strict "probe before every request"
  /// contract (used by tests and callers that need it). The running app opts
  /// into a short window to halve the round-trips on every screen, while still
  /// re-checking often enough to fail over quickly. Writes are never replayed
  /// against another server: a stale selection only causes that single request
  /// to fail, and the next call re-resolves.
  Duration healthyCacheTtl;

  /// Notified when the configured primary health probe fails. [fallback] is
  /// only the configured backup URL; this resolver does not probe or switch
  /// to it. Keep listeners non-blocking because individual API requests decide
  /// whether their feature can continue offline.
  static void Function(String primary, String? fallback)?
      onAllServersUnreachable;

  final http.Client _client;
  final Duration checkInterval;
  final Duration timeout;
  final _pending = <String, Future<String>>{};
  final _cached = <String, ({String url, DateTime checkedAt})>{};

  void invalidate(String url) {
    _cached.remove(normalize(url));
  }

  Future<void> seedDefaults(String url, SharedPreferences prefs) async {
    final primary = normalize(url);
    if (primary != normalize(BackendServerDefaults.primaryUrl)) return;
    final backup = normalize(BackendServerDefaults.fallbackUrl) ?? '';
    final marker = 'server_defaults:$primary';
    if (prefs.getString(marker) != backup) {
      await prefs.setString('server_fallback:$primary', backup);
      await prefs.setString(marker, backup);
      _cached.remove(primary);
    }
  }

  static String? normalize(String? value) {
    final uri = Uri.tryParse(value?.trim() ?? '');
    if (uri == null ||
        !['http', 'https'].contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      return null;
    }
    return '${uri.toString().replaceFirst(RegExp(r'/+$'), '')}/';
  }

  Future<String> resolve(String configuredUrl, SharedPreferences prefs,
      {bool forceCheck = false}) async {
    final primary = normalize(configuredUrl);
    if (primary == null) return configuredUrl;
    await seedDefaults(primary, prefs);
    final cached = _cached[primary];
    if (!forceCheck && cached != null) {
      final age = DateTime.now().difference(cached.checkedAt);
      if (cached.url == primary && age < healthyCacheTtl) {
        // Reuse a recently verified healthy primary without another probe.
        return primary;
      }
    }

    // Business requests should not wait on a separate health check. Return the
    // configured server immediately and refresh health/configuration in the
    // background; the actual API call is the authoritative connectivity check.
    if (!forceCheck) {
      if (!_pending.containsKey(primary)) {
        final refresh = _resolve(primary, prefs);
        _pending[primary] = refresh;
        unawaited(refresh
            .then<void>((_) {}, onError: (Object _, StackTrace __) {})
            .whenComplete(() => _pending.remove(primary)));
      }
      return primary;
    }

    final selected =
        await (_pending[primary] ??= _resolve(primary, prefs).whenComplete(() {
      _pending.remove(primary);
    }));
    return selected;
  }

  Future<String> _resolve(String primary, SharedPreferences prefs) async {
    final key = 'server_fallback:$primary';
    final response = await _probe(primary);
    if (_isBackend(response)) {
      // Only accept configuration from a successful HR backend envelope.
      if (response != null) {
        try {
          final envelope = jsonDecode(response.body);
          final data = envelope is Map && envelope['status'] == true
              ? envelope['data']
              : null;
          if (data is Map && data.containsKey('server_fallback_url')) {
            final value = data['server_fallback_url'];
            final fallback = normalize(value is String ? value : null);
            if (fallback == null || fallback == primary) {
              // An empty value explicitly disables even the bundled backup.
              await prefs.setString(key, '');
            } else {
              await prefs.setString(key, fallback);
            }
          }
        } catch (_) {
          // Older servers may not expose backup configuration yet.
        }
      }
      _cached[primary] = (url: primary, checkedAt: DateTime.now());
    } else {
      _cached.remove(primary);
      final fallback = normalize(prefs.containsKey(key)
          ? prefs.getString(key)
          : primary == normalize(BackendServerDefaults.primaryUrl)
              ? BackendServerDefaults.fallbackUrl
              : null);
      onAllServersUnreachable?.call(
        primary,
        fallback != primary ? fallback : null,
      );
    }
    // Strict server binding: never automatically switch to backup behind the scenes.
    // The connected server remains the selected server until the user explicitly
    // scans a new QR code or confirms switching to the backup server.
    return primary;
  }

  Future<http.Response?> _probe(String url) async {
    try {
      final uri = Uri.parse('${url}api/app-version');
      final client = KyCertificatePinning.clientFor(uri, _client);
      return await client.get(
        uri,
        headers: const {'Accept': 'application/json'},
      ).timeout(timeout);
    } catch (_) {
      return null;
    }
  }

  bool _isBackend(http.Response? response) {
    if (response == null || response.statusCode != 200) return false;
    try {
      final data = jsonDecode(response.body);
      return data is Map &&
          data['status'] == true &&
          data.containsKey('message');
    } catch (_) {
      return false;
    }
  }
}
