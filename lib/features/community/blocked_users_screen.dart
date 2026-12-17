import 'dart:async';

import 'package:cnattendance/services/user_block_service.dart';
import 'package:flutter/material.dart';

import 'community_api.dart';
import 'community_strings.dart';

/// Lists the people this user blocked in the company feed and lets them
/// unblock. Pops `true` when anything changed so the feed can reload.
class BlockedUsersScreen extends StatefulWidget {
  const BlockedUsersScreen({super.key, this.api});

  final CommunityApi? api;

  @override
  State<BlockedUsersScreen> createState() => _BlockedUsersScreenState();
}

class _BlockedUsersScreenState extends State<BlockedUsersScreen> {
  late final CommunityApi _api = widget.api ?? CommunityApi();
  List<Map<String, dynamic>> _users = [];
  final Set<int> _busy = {};
  bool _loading = true;
  bool _changed = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    if (widget.api == null) _api.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final response = await _api.request('GET', 'social-blocked-users');
      if (!mounted) return;
      setState(() => _users = [
            for (final item in response['data'] as List? ?? const [])
              if (item is Map) Map<String, dynamic>.from(item),
          ]);
    } catch (error) {
      if (mounted) setState(() => _error = communityError(error));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _unblock(Map<String, dynamic> user) async {
    final id = user['id'];
    if (id is! int || _busy.contains(id)) return;
    setState(() => _busy.add(id));
    try {
      await _api.request('DELETE', 'social-users/$id/block');
      if (!mounted) return;
      _changed = true;
      setState(() => _users.removeWhere((item) => item['id'] == id));
      // Chat shares this block list.
      unawaited(UserBlockService.instance.refresh().catchError((_) {}));
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(communityText('User unblocked.'))));
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(communityError(error))));
      }
    } finally {
      if (mounted) setState(() => _busy.remove(id));
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.pop(context, _changed);
      },
      child: Scaffold(
        appBar: AppBar(title: Text(communityText('Blocked people'))),
        body: RefreshIndicator(onRefresh: _load, child: _body()),
      ),
    );
  }

  Widget _body() {
    if (_loading && _users.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    final message = _error ??
        (_users.isEmpty ? communityText('You have not blocked anyone.') : null);
    if (message != null) {
      return ListView(children: [
        Padding(
          padding: const EdgeInsets.all(32),
          child: Text(message, textAlign: TextAlign.center),
        ),
      ]);
    }
    return ListView.separated(
      itemCount: _users.length,
      separatorBuilder: (_, __) => const Divider(height: 1),
      itemBuilder: (context, index) {
        final user = _users[index];
        final avatar = user['avatar']?.toString() ?? '';
        final name = user['name']?.toString() ?? '';
        return ListTile(
          leading: CircleAvatar(
            backgroundImage: avatar.isEmpty ? null : NetworkImage(avatar),
            child: avatar.isEmpty
                ? Text(name.isEmpty ? '?' : name.characters.first)
                : null,
          ),
          title: Text(name),
          subtitle: user['department'] == null
              ? null
              : Text(user['department'].toString()),
          trailing: OutlinedButton(
            onPressed: _busy.contains(user['id']) ? null : () => _unblock(user),
            child: Text(communityText('Unblock')),
          ),
        );
      },
    );
  }
}
