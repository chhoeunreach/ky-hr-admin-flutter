import 'dart:async';

import 'package:cnattendance/features/community/community_api.dart';
import 'package:cnattendance/model/chat.dart';
import 'package:cnattendance/provider/chatcontroller.dart';
import 'package:cnattendance/services/user_block_service.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeApi extends CommunityApi {
  final List<String> calls = [];
  final List<Map<String, dynamic>?> payloads = [];
  List<Map<String, dynamic>> list = [];
  Object? failure;

  @override
  Future<Map<String, dynamic>> request(String method, String path,
      {Map<String, dynamic>? data,
      String? filePath,
      String? fileMime,
      List<String>? filePaths,
      List<String>? fileMimes}) async {
    calls.add('$method $path');
    payloads.add(data);
    if (failure != null) throw failure!;
    if (method == 'POST' && path == 'user-blocks') {
      list = [
        ...list,
        {
          'id': 7,
          'name': 'Dara',
          'username': data?['username'],
          'blocked_at': '2026-12-17T03:00:00Z',
        }
      ];
    }
    return {'data': list};
  }
}

class _SlowApi extends CommunityApi {
  _SlowApi(this.gate);
  final Completer<void> gate;
  bool slow = true;

  @override
  Future<Map<String, dynamic>> request(String method, String path,
      {Map<String, dynamic>? data,
      String? filePath,
      String? fileMime,
      List<String>? filePaths,
      List<String>? fileMimes}) async {
    final wasSlow = slow;
    if (wasSlow) await gate.future;
    return {
      'data': [
        {'id': 1, 'name': 'x', 'username': wasSlow ? 'a-list' : 'b-list'}
      ]
    };
  }
}

Chat _msg(String sender, String iso) =>
    Chat('c1', 'hi', sender, 'me', DateTime.parse(iso));

void main() {
  test('block by username, look up case-insensitively, then unblock',
      () async {
    final api = _FakeApi();
    final service = UserBlockService(api: api);

    await service.block(username: 'Dara');
    expect(api.payloads.first, {'username': 'Dara'});
    expect(service.isBlockedUsername(' dara '), isTrue);
    expect(service.byUsername('DARA')!.blockedAt,
        DateTime.parse('2026-12-17T03:00:00Z'));

    await service.unblock(7);
    expect(api.calls.last, 'DELETE user-blocks/7');
    expect(service.isBlockedUsername('dara'), isFalse);
  });

  test('ensureLoaded loads once per account and survives failures', () async {
    final api = _FakeApi()..failure = Exception('offline');
    final service = UserBlockService(api: api);

    await service.ensureLoaded('me');
    expect(service.blocked.value, isEmpty);

    api.failure = null;
    api.list = [
      {'id': 7, 'name': 'Dara', 'username': 'dara'}
    ];
    await service.ensureLoaded('me');
    await service.ensureLoaded('ME');
    expect(api.calls.where((c) => c == 'GET user-blocks'), hasLength(2));
    expect(service.isBlockedUsername('dara'), isTrue);

    api.list = [];
    await service.ensureLoaded('someone-else');
    expect(service.blocked.value, isEmpty);
  });

  test('a failed account switch never keeps or reuses the old list',
      () async {
    final api = _FakeApi()
      ..list = [
        {'id': 7, 'name': 'Dara', 'username': 'dara'}
      ];
    final service = UserBlockService(api: api);
    await service.ensureLoaded('a');

    api.failure = Exception('offline');
    await service.ensureLoaded('b');
    expect(service.blocked.value, isEmpty);

    api.failure = null;
    await service.ensureLoaded('a');
    expect(service.isBlockedUsername('dara'), isTrue);
  });

  test('a slow response for the previous account is dropped', () async {
    final gate = Completer<void>();
    final api = _SlowApi(gate);
    final service = UserBlockService(api: api);

    final first = service.ensureLoaded('a');
    api.slow = false;
    await service.ensureLoaded('b');
    gate.complete();
    await first;

    expect(service.blocked.value.map((u) => u.username), ['b-list']);
  });

  test('chat hides only what the blocked person sent after the block', () {
    final messages = [
      _msg('dara', '2026-12-17T02:00:00Z'),
      _msg('me', '2026-12-17T04:00:00Z'),
      _msg('Dara', '2026-12-17T05:00:00Z'),
    ];
    final blockedAt = DateTime.parse('2026-12-17T03:00:00Z');

    expect(visibleChatMessages(messages, 'dara', null), messages);
    expect(
        visibleChatMessages(messages, 'dara', blockedAt)
            .map((m) => m.dateTime.hour),
        [2, 4]);
  });
}
