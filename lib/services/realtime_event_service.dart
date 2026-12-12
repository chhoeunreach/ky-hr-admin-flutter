import 'dart:async';
import 'dart:convert';

import 'package:cnattendance/core/ky_security/ky_http.dart';
import 'package:cnattendance/data/source/datastore/preferences.dart';
import 'package:flutter/foundation.dart';
import 'package:pusher_channels_flutter/pusher_channels_flutter.dart';

/// Authenticated Pusher connection shared by chat and notification screens.
/// The database remains authoritative; callers refresh persisted data on events.
class RealtimeEventService {
  RealtimeEventService._();

  static final RealtimeEventService instance = RealtimeEventService._();

  final Preferences _preferences = Preferences();
  final StreamController<Map<String, dynamic>> _events =
      StreamController<Map<String, dynamic>>.broadcast();
  final Set<String> _subscriptions = {};
  PusherChannelsFlutter? _pusher;
  Future<void>? _connecting;
  bool _connected = false;

  Stream<Map<String, dynamic>> get events => _events.stream;
  bool get isConnected => _connected;

  Future<void> connect() {
    if (_connected) return Future.value();
    return _connecting ??= _connect().whenComplete(() => _connecting = null);
  }

  Future<void> _connect() async {
    final baseUrl =
        (await _preferences.getAppUrl()).replaceFirst(RegExp(r'/+$'), '');
    final token = await _preferences.getToken();
    if (baseUrl.isEmpty || token.isEmpty) return;

    final configResponse = await KyHttp.get(
      Uri.parse('$baseUrl/api/realtime/config'),
      headers: {'Accept': 'application/json', 'Authorization': 'Bearer $token'},
    );
    if (configResponse.statusCode != 200) return;
    final config = jsonDecode(configResponse.body) as Map<String, dynamic>;
    if (config['enabled'] != true || (config['key'] ?? '').toString().isEmpty)
      return;

    final pusher = PusherChannelsFlutter.getInstance();
    _pusher = pusher;
    await pusher.init(
      apiKey: config['key'].toString(),
      cluster: (config['cluster'] ?? 'mt1').toString(),
      useTLS: config['scheme'] == 'https',
      authEndpoint: '$baseUrl/api/broadcasting/auth',
      onAuthorizer: (channelName, socketId, _) async {
        final response = await KyHttp.post(
          Uri.parse('$baseUrl/api/broadcasting/auth'),
          headers: {
            'Accept': 'application/json',
            'Authorization': 'Bearer $token',
          },
          body: {'socket_id': socketId, 'channel_name': channelName},
        );
        if (response.statusCode != 200) {
          throw StateError(
              'Realtime channel authorization failed (${response.statusCode}).');
        }
        return jsonDecode(response.body);
      },
      onConnectionStateChange: (current, _) {
        _connected = current.toLowerCase() == 'connected';
      },
      onEvent: (event) {
        try {
          final decoded =
              event.data is String ? jsonDecode(event.data) : event.data;
          if (decoded is Map) {
            _events.add({
              ...decoded.map((key, value) => MapEntry(key.toString(), value)),
              '_event': event.eventName,
              '_channel': event.channelName,
            });
          }
        } catch (error) {
          debugPrint('[REALTIME] Ignoring malformed event: $error');
        }
      },
      onError: (message, code, error) {
        _connected = false;
        debugPrint('[REALTIME] $message ($code): $error');
      },
      maxReconnectionAttempts: 10,
      maxReconnectGapInSeconds: 30,
    );

    await pusher.connect();
    for (final channel in _subscriptions) {
      await pusher.subscribe(channelName: channel);
    }
    await pusher.subscribe(
      channelName: 'private-App.Models.User.${await _preferences.getUserId()}',
    );
    final companyId = int.tryParse('${config['company_id']}') ?? 0;
    if (companyId > 0) {
      await pusher.subscribe(
        channelName: 'private-notifications.company.$companyId',
      );
    }
  }

  Future<void> subscribe(String channelName) async {
    final wasConnected = _connected;
    _subscriptions.add(channelName);
    await connect();
    if (wasConnected && _connected) {
      await _pusher?.subscribe(channelName: channelName);
    }
  }

  Future<void> unsubscribe(String channelName) async {
    _subscriptions.remove(channelName);
    if (_connected) await _pusher?.unsubscribe(channelName: channelName);
  }

  Future<void> disconnect() async {
    _connected = false;
    await _pusher?.disconnect();
    _pusher = null;
    _connecting = null;
  }
}
