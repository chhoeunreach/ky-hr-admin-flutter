import 'package:cnattendance/features/community/community_api.dart';
import 'package:flutter/foundation.dart';

/// Someone the signed-in employee blocked.
class BlockedUser {
  const BlockedUser({
    required this.id,
    required this.name,
    this.username,
    this.blockedAt,
  });

  final int id;
  final String name;
  final String? username;
  final DateTime? blockedAt;

  factory BlockedUser.fromJson(Map json) => BlockedUser(
        id: int.tryParse(json['id']?.toString() ?? '') ?? 0,
        name: json['name']?.toString() ?? '',
        username: json['username']?.toString(),
        blockedAt: DateTime.tryParse(json['blocked_at']?.toString() ?? ''),
      );
}

/// The block list shared by chat and the company feed
/// (App Store Guideline 1.2, Google Play User Generated Content policy).
class UserBlockService {
  UserBlockService({CommunityApi? api}) : _api = api;

  static UserBlockService instance = UserBlockService();

  CommunityApi? _api;
  CommunityApi get _client => _api ??= CommunityApi();

  /// Current block list. Empty until [refresh] succeeds.
  final ValueNotifier<List<BlockedUser>> blocked = ValueNotifier(const []);

  Future<void> refresh() async {
    final generation = ++_generation;
    final response = await _client.request('GET', 'user-blocks');
    // A newer refresh, account switch or unblock won; drop this stale list.
    if (generation != _generation) return;
    blocked.value = [
      for (final item in response['data'] as List? ?? const [])
        if (item is Map) BlockedUser.fromJson(item),
    ];
  }

  /// Loads the list once per signed-in account; failures keep the last
  /// known list and retry on the next call.
  Future<void> ensureLoaded(String forUsername) {
    final account = forUsername.trim().toLowerCase();
    if (_loadedFor == account) return Future.value();
    if (_loadingFor == account && _loading != null) return _loading!;
    if (_loadedFor != null || _loadingFor != account) {
      // Another account's list must never be applied to this one.
      _loadedFor = null;
      _generation++;
      blocked.value = const [];
    }
    _loadingFor = account;
    return _loading = () async {
      try {
        await refresh();
        if (_loadingFor == account) _loadedFor = account;
      } catch (error) {
        if (kDebugMode) debugPrint('Block list unavailable: $error');
      } finally {
        if (_loadingFor == account) {
          _loadingFor = null;
          _loading = null;
        }
      }
    }();
  }

  String? _loadedFor;
  String? _loadingFor;
  Future<void>? _loading;
  int _generation = 0;

  BlockedUser? byUsername(String username) {
    final key = username.trim().toLowerCase();
    if (key.isEmpty) return null;
    for (final user in blocked.value) {
      if (user.username?.trim().toLowerCase() == key) return user;
    }
    return null;
  }

  bool isBlockedUsername(String username) => byUsername(username) != null;

  /// Blocks by user id when known, otherwise by username.
  Future<void> block({int? userId, String? username}) async {
    await _client.request('POST', 'user-blocks', data: {
      if (userId != null) 'user_id': userId,
      if (userId == null && username != null) 'username': username,
    });
    await refresh();
  }

  Future<void> unblock(int userId) async {
    await _client.request('DELETE', 'user-blocks/$userId');
    _generation++;
    blocked.value = [
      for (final user in blocked.value)
        if (user.id != userId) user,
    ];
  }
}
