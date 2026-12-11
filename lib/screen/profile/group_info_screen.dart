import 'dart:convert';
import 'dart:io';

import 'package:cnattendance/data/source/datastore/preferences.dart';
import 'package:cnattendance/data/source/network/connect.dart';
import 'package:cnattendance/model/chat_contact.dart';
import 'package:cnattendance/model/group_chat_detail.dart';
import 'package:cnattendance/model/group_chat_member.dart';
import 'package:cnattendance/provider/groupchatcontroller.dart';
import 'package:cnattendance/utils/constant.dart';
import 'package:cnattendance/widget/radialDecoration.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:image_picker/image_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:cached_network_image/cached_network_image.dart';

class GroupInfoScreen extends StatefulWidget {
  final int groupId;

  const GroupInfoScreen({required this.groupId});

  @override
  State<GroupInfoScreen> createState() => _GroupInfoScreenState();
}

class _GroupInfoScreenState extends State<GroupInfoScreen> {
  late GroupChatController _controller;
  late final bool _ownsController;
  final ImagePicker _picker = ImagePicker();

  @override
  void initState() {
    super.initState();
    // Group details can be opened from the group list as well as a chat.
    // The list has its own controller tag, so do not assume a chat screen
    // controller exists here.
    final tag = 'group_info_${widget.groupId}';
    _ownsController = !Get.isRegistered<GroupChatController>(tag: tag);
    _controller = _ownsController
        ? Get.put(GroupChatController(), tag: tag)
        : Get.find<GroupChatController>(tag: tag);
    _controller.loadCurrentUser();
    _controller.loadGroupDetail(widget.groupId);
  }

  @override
  void dispose() {
    if (_ownsController) {
      Get.delete<GroupChatController>(tag: 'group_info_${widget.groupId}');
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = _GroupInfoPalette.of(context);
    return Container(
      decoration: RadialDecoration(),
      child: Scaffold(
        backgroundColor: colors.canvas,
        appBar: AppBar(
          backgroundColor: colors.surface,
          foregroundColor: colors.ink,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          title: const Text('Group Info & Settings',
              style: TextStyle(fontWeight: FontWeight.w600)),
          centerTitle: true,
        ),
        body: Obx(() {
          final colors = _GroupInfoPalette.of(context);
          final group = _controller.currentGroup.value;
          final isCreator = group != null &&
              (group.isCreator ||
                  group.creatorId == _controller.currentUserId.value);
          final isAdmin = group != null && (group.isAdmin || isCreator);
          if (_controller.isLoading.value && group == null) {
            return Center(
                child: CircularProgressIndicator(color: colors.primary));
          }
          if (group == null) {
            return Center(
                child: Text('Group not found',
                    style: TextStyle(color: colors.muted)));
          }
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              _HeaderSection(
                group: group,
                isAdmin: isAdmin && !isCreator,
                onEditName: () => _showEditGroupDialog(group),
                onChangeAvatar: () => _pickAvatar(group.id),
              ),
              const SizedBox(height: 24),
              _MembersSection(
                group: group,
                controller: _controller,
                isCreator: isCreator,
                canAddMembers: isAdmin,
                onAddMembers: () => _showAddMembersDialog(group.id),
              ),
              if (isCreator) ...[
                const SizedBox(height: 24),
                _OwnerSettingsSection(
                  group: group,
                  controller: _controller,
                  onEditGroup: () => _showEditGroupDialog(group),
                  onChangeAvatar: () => _pickAvatar(group.id),
                  onAddMembers: () => _showAddMembersDialog(group.id),
                ),
              ],
              const SizedBox(height: 24),
              _ActionsSection(
                group: group,
                controller: _controller,
                isCreator: isCreator,
              ),
            ],
          );
        }),
      ),
    );
  }

  void _showEditGroupDialog(GroupChatDetail group) {
    final colors = _GroupInfoPalette.of(context);
    final nameController = TextEditingController(text: group.name);
    final descController = TextEditingController(text: group.description ?? '');

    Get.dialog(
      AlertDialog(
        backgroundColor: colors.surface,
        title: Text('Edit Group', style: TextStyle(color: colors.ink)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameController,
              style: TextStyle(color: colors.ink),
              decoration: _inputDeco('Group Name'),
              cursorColor: colors.primary,
            ),
            const SizedBox(height: 12),
            TextField(
              controller: descController,
              style: TextStyle(color: colors.ink),
              decoration: _inputDeco('Description'),
              maxLines: 2,
              cursorColor: colors.primary,
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Get.back(), child: const Text('Cancel')),
          TextButton(
            onPressed: () {
              Get.back();
              _controller.updateGroupInfo(
                group.id,
                name: nameController.text.trim(),
                description: descController.text.trim(),
              );
            },
            child: Text('Save', style: TextStyle(color: colors.primary)),
          ),
        ],
      ),
    );
  }

  Future<void> _pickAvatar(int groupId) async {
    final colors = _GroupInfoPalette.of(context);
    final source = await Get.bottomSheet<ImageSource>(
      Container(
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                    color: colors.border,
                    borderRadius: BorderRadius.circular(2))),
            const SizedBox(height: 20),
            ListTile(
              leading: Icon(Icons.camera_alt, color: colors.ink),
              title: Text('Take Photo', style: TextStyle(color: colors.ink)),
              onTap: () => Get.back(result: ImageSource.camera),
            ),
            ListTile(
              leading: Icon(Icons.photo_library, color: colors.ink),
              title: Text('Choose from Gallery',
                  style: TextStyle(color: colors.ink)),
              onTap: () => Get.back(result: ImageSource.gallery),
            ),
          ],
        ),
      ),
    );
    if (source != null) {
      final picked = await _picker.pickImage(
          source: source, maxWidth: 512, maxHeight: 512);
      if (picked != null) {
        _controller.updateGroupAvatar(groupId, File(picked.path));
      }
    }
  }

  void _showAddMembersDialog(int groupId) {
    Get.dialog(
      AddMembersDialog(groupId: groupId, controller: _controller),
    );
  }

  InputDecoration _inputDeco(String label) {
    final colors = _GroupInfoPalette.of(context);
    return InputDecoration(
      labelText: label,
      labelStyle: TextStyle(color: colors.muted),
      enabledBorder:
          OutlineInputBorder(borderSide: BorderSide(color: colors.border)),
      focusedBorder:
          OutlineInputBorder(borderSide: BorderSide(color: colors.primary)),
    );
  }
}

class AddMembersDialog extends StatefulWidget {
  final int groupId;
  final GroupChatController controller;

  const AddMembersDialog({required this.groupId, required this.controller});

  @override
  State<AddMembersDialog> createState() => _AddMembersDialogState();
}

class _AddMembersDialogState extends State<AddMembersDialog> {
  List<ChatContact> _contacts = [];
  List<ChatContact> _filtered = [];
  final Set<String> _selected = {};
  bool _loading = true;
  final _searchController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _loadContacts();
    _searchController.addListener(_onSearch);
  }

  void _onSearch() {
    final q = _searchController.text.trim().toLowerCase();
    setState(() {
      _filtered = q.isEmpty
          ? List.from(_contacts)
          : _contacts
              .where((c) =>
                  c.name.toLowerCase().contains(q) ||
                  c.department.toLowerCase().contains(q))
              .toList();
    });
  }

  Future<void> _loadContacts() async {
    try {
      final preferences = Preferences();
      final token = await preferences.getToken();
      final connect = Connect();
      final response = await connect.getResponse(
        Constant.CHAT_CONTACTS,
        {
          'Authorization': 'Bearer $token',
          'Accept': 'application/json; charset=UTF-8'
        },
      );
      final data = _decodeBody(response.body);
      if (response.statusCode == 200) {
        final responseData = data['data'];
        if (responseData is Map) {
          final contacts = responseData['contacts'];
          if (contacts is List) {
            final existingIds = widget.controller.currentGroup.value?.members
                    .map((m) => m.userId.toString())
                    .toSet() ??
                {};
            _contacts = contacts
                .map((c) => ChatContact.fromJson(c))
                .where((c) =>
                    c.directoryType != 'admin' &&
                    !existingIds.contains(c.sourceId))
                .toList();
            _filtered = List.from(_contacts);
          }
        }
      }
    } catch (error) {
      if (kDebugMode) debugPrint('Group info: failed to load contacts: $error');
    }
    if (!mounted) return;
    setState(() => _loading = false);
  }

  @override
  void dispose() {
    _searchController.removeListener(_onSearch);
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = _GroupInfoPalette.of(context);
    return Dialog(
      backgroundColor: colors.surface,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 40),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('Add Members',
                    style: TextStyle(
                        color: colors.ink,
                        fontSize: 18,
                        fontWeight: FontWeight.w600)),
                IconButton(
                  icon: Icon(Icons.close, color: colors.muted),
                  onPressed: () => Get.back(),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: TextField(
              controller: _searchController,
              style: TextStyle(color: colors.ink, fontSize: 14),
              decoration: InputDecoration(
                hintText: 'Search contacts...',
                hintStyle: TextStyle(color: colors.subtle),
                prefixIcon: Icon(Icons.search, color: colors.subtle, size: 20),
                filled: true,
                fillColor: colors.card,
                border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(color: colors.border)),
                contentPadding: const EdgeInsets.symmetric(vertical: 10),
              ),
              cursorColor: colors.primary,
            ),
          ),
          const SizedBox(height: 8),
          if (_selected.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Text('${_selected.length} selected',
                  style: TextStyle(color: colors.muted, fontSize: 13)),
            ),
          Flexible(
            child: _loading
                ? Center(
                    child: CircularProgressIndicator(color: colors.primary))
                : _filtered.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.all(40),
                        child: Center(
                            child: Text('No contacts available',
                                style: TextStyle(color: colors.muted))),
                      )
                    : ListView.builder(
                        shrinkWrap: true,
                        itemCount: _filtered.length,
                        itemBuilder: (_, i) {
                          final c = _filtered[i];
                          final sel = _selected.contains(c.sourceId);
                          return ListTile(
                            leading: CircleAvatar(
                              radius: 18,
                              backgroundColor: colors.card,
                              backgroundImage: c.avatar.isNotEmpty
                                  ? CachedNetworkImageProvider(c.avatar)
                                  : null,
                              child: c.avatar.isEmpty
                                  ? Icon(Icons.person,
                                      color: colors.muted, size: 18)
                                  : null,
                            ),
                            title: Text(c.name,
                                style:
                                    TextStyle(color: colors.ink, fontSize: 14)),
                            subtitle: Text(c.post,
                                style: TextStyle(
                                    color: colors.muted, fontSize: 12)),
                            trailing: Container(
                              width: 22,
                              height: 22,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color:
                                    sel ? colors.primary : Colors.transparent,
                                border: Border.all(
                                    color: sel ? colors.primary : colors.subtle,
                                    width: 2),
                              ),
                              child: sel
                                  ? const Icon(Icons.check,
                                      size: 14, color: Colors.white)
                                  : null,
                            ),
                            onTap: () => setState(() {
                              if (sel) {
                                _selected.remove(c.sourceId);
                              } else {
                                _selected.add(c.sourceId);
                              }
                            }),
                          );
                        },
                      ),
          ),
          if (_selected.isNotEmpty)
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: colors.primary,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10)),
                    ),
                    onPressed: () {
                      final ids = _selected
                          .map((e) => int.tryParse(e) ?? 0)
                          .where((e) => e > 0)
                          .toList();
                      if (ids.isNotEmpty) {
                        widget.controller.addMembers(widget.groupId, ids);
                      }
                      Get.back();
                    },
                    child: Text(
                        'Add ${_selected.length} member${_selected.length > 1 ? 's' : ''}',
                        style: const TextStyle(
                            color: Colors.white, fontWeight: FontWeight.w600)),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Map<String, dynamic> _decodeBody(String body) {
    if (body.trim().isEmpty) return {};
    try {
      final decoded = json.decode(body);
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
      return {'message': decoded.toString()};
    } catch (_) {
      return {'message': body};
    }
  }
}

class _HeaderSection extends StatelessWidget {
  final GroupChatDetail group;
  final bool isAdmin;
  final VoidCallback onEditName;
  final VoidCallback onChangeAvatar;

  const _HeaderSection({
    required this.group,
    required this.isAdmin,
    required this.onEditName,
    required this.onChangeAvatar,
  });

  @override
  Widget build(BuildContext context) {
    final colors = _GroupInfoPalette.of(context);
    return Column(
      children: [
        Stack(
          children: [
            CircleAvatar(
              radius: 48,
              backgroundColor: colors.card,
              backgroundImage: group.avatar != null
                  ? CachedNetworkImageProvider(group.avatar!)
                  : null,
              child: group.avatar == null
                  ? Icon(Icons.group, size: 44, color: colors.muted)
                  : null,
            ),
            if (isAdmin)
              Positioned(
                bottom: 0,
                right: 0,
                child: GestureDetector(
                  onTap: onChangeAvatar,
                  child: Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: colors.primary,
                      shape: BoxShape.circle,
                      border: Border.all(color: colors.canvas, width: 2),
                    ),
                    child: const Icon(Icons.camera_alt,
                        size: 16, color: Colors.white),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Flexible(
              child: Text(
                group.name,
                style: TextStyle(
                    color: colors.ink,
                    fontSize: 20,
                    fontWeight: FontWeight.bold),
                textAlign: TextAlign.center,
              ),
            ),
            if (isAdmin) ...[
              const SizedBox(width: 8),
              GestureDetector(
                onTap: onEditName,
                child: Icon(Icons.edit, color: colors.muted, size: 18),
              ),
            ],
          ],
        ),
        if (group.description != null && group.description!.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4, left: 20, right: 20),
            child: Text(
              group.description!,
              style: TextStyle(color: colors.muted, fontSize: 14),
              textAlign: TextAlign.center,
            ),
          ),
        const SizedBox(height: 6),
        Text('${group.memberCount} members',
            style: TextStyle(color: colors.muted, fontSize: 13)),
      ],
    );
  }
}

class _MembersSection extends StatelessWidget {
  final GroupChatDetail group;
  final GroupChatController controller;
  final bool isCreator;
  final bool canAddMembers;
  final VoidCallback? onAddMembers;

  const _MembersSection({
    required this.group,
    required this.controller,
    required this.isCreator,
    required this.canAddMembers,
    this.onAddMembers,
  });

  @override
  Widget build(BuildContext context) {
    final colors = _GroupInfoPalette.of(context);
    final creators = group.members.where((m) => m.isCreator).toList();
    final admins =
        group.members.where((m) => m.isAdmin && !m.isCreator).toList();
    final regulars = group.members.where((m) => !m.isAdmin).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('Members',
                style: TextStyle(
                    color: colors.ink,
                    fontSize: 16,
                    fontWeight: FontWeight.bold)),
            if (canAddMembers)
              TextButton.icon(
                onPressed: onAddMembers,
                icon: Icon(Icons.person_add, color: colors.primary, size: 18),
                label: Text('Add', style: TextStyle(color: colors.primary)),
              ),
          ],
        ),
        const SizedBox(height: 4),
        if (creators.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.only(left: 8, bottom: 4, top: 8),
            child: Text('Owner',
                style: TextStyle(
                    color: colors.owner,
                    fontSize: 12,
                    fontWeight: FontWeight.w600)),
          ),
          ...creators.map((m) => _MemberTile(
              member: m,
              group: group,
              isGroupCreator: isCreator,
              controller: controller)),
        ],
        if (admins.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.only(left: 8, bottom: 4, top: 8),
            child: Text('Admins',
                style: TextStyle(
                    color: colors.admin,
                    fontSize: 12,
                    fontWeight: FontWeight.w600)),
          ),
          ...admins.map((m) => _MemberTile(
              member: m,
              group: group,
              isGroupCreator: isCreator,
              controller: controller)),
        ],
        if (regulars.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.only(left: 8, bottom: 4, top: 8),
            child: Text('Members',
                style: TextStyle(
                    color: colors.muted,
                    fontSize: 12,
                    fontWeight: FontWeight.w600)),
          ),
          ...regulars.map((m) => _MemberTile(
              member: m,
              group: group,
              isGroupCreator: isCreator,
              controller: controller)),
        ],
        const SizedBox(height: 10),
        _RolePermissionsCard(
          isCreator: isCreator,
          isAdmin: group.isAdmin,
        ),
      ],
    );
  }
}

class _RolePermissionsCard extends StatelessWidget {
  final bool isCreator;
  final bool isAdmin;

  const _RolePermissionsCard({
    required this.isCreator,
    required this.isAdmin,
  });

  @override
  Widget build(BuildContext context) {
    final colors = _GroupInfoPalette.of(context);
    final role = isCreator ? 'Owner' : (isAdmin ? 'Admin' : 'Member');
    final permissions = isCreator
        ? 'You can manage members and roles, edit group details, and delete this group.'
        : isAdmin
            ? 'Admins can add or remove members and edit group details. Only the owner can change roles or delete the group.'
            : 'Members can chat and leave the group. Ask an owner to change your role.';
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colors.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.admin_panel_settings_outlined,
              color: colors.primary, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Your role: $role',
                    style: TextStyle(
                        color: colors.ink, fontWeight: FontWeight.w600)),
                const SizedBox(height: 3),
                Text(permissions,
                    style: TextStyle(
                        color: colors.muted, fontSize: 12, height: 1.35)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MemberTile extends StatelessWidget {
  final GroupChatMember member;
  final GroupChatDetail group;
  final bool isGroupCreator;
  final GroupChatController controller;

  const _MemberTile({
    required this.member,
    required this.group,
    required this.isGroupCreator,
    required this.controller,
  });

  @override
  Widget build(BuildContext context) {
    final colors = _GroupInfoPalette.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: ListTile(
        dense: true,
        leading: CircleAvatar(
          radius: 18,
          backgroundColor: colors.card,
          backgroundImage: member.avatar != null
              ? CachedNetworkImageProvider(member.avatar!)
              : null,
          child: member.avatar == null
              ? Icon(Icons.person, color: colors.muted, size: 18)
              : null,
        ),
        title: Text(member.name,
            style: TextStyle(
                color: colors.ink, fontSize: 14, fontWeight: FontWeight.w500)),
        subtitle: Row(
          children: [
            if (member.isCreator)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                    color: colors.owner.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(4)),
                child: Text('Owner',
                    style: TextStyle(color: colors.owner, fontSize: 11)),
              )
            else if (member.isAdmin)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                    color: colors.admin.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(4)),
                child: Text('Admin',
                    style: TextStyle(color: colors.admin, fontSize: 11)),
              )
            else
              Text('Member',
                  style: TextStyle(color: colors.muted, fontSize: 12)),
          ],
        ),
        trailing: !member.isCreator && (isGroupCreator || group.isAdmin)
            ? PopupMenuButton<String>(
                icon: Icon(Icons.more_vert, color: colors.muted, size: 20),
                onSelected: (value) {
                  switch (value) {
                    case 'promote':
                      controller.promoteToAdmin(group.id, member.userId);
                      break;
                    case 'demote':
                      controller.demoteToMember(group.id, member.userId);
                      break;
                    case 'remove':
                      _confirmRemove(context);
                      break;
                  }
                },
                itemBuilder: (_) => [
                  if (isGroupCreator && !member.isAdmin)
                    PopupMenuItem(
                      value: 'promote',
                      child: Text('Promote to admin',
                          style: TextStyle(color: colors.ink)),
                    ),
                  if (isGroupCreator && member.isAdmin)
                    PopupMenuItem(
                      value: 'demote',
                      child: Text('Change to member',
                          style: TextStyle(color: colors.ink)),
                    ),
                  PopupMenuItem(
                    value: 'remove',
                    child: Text('Remove from group',
                        style: TextStyle(color: colors.danger)),
                  ),
                ],
              )
            : null,
      ),
    );
  }

  void _confirmRemove(BuildContext context) {
    final colors = _GroupInfoPalette.of(context);
    Get.dialog(
      AlertDialog(
        backgroundColor: colors.surface,
        title: Text('Remove Member?', style: TextStyle(color: colors.ink)),
        content: Text('Remove ${member.name} from the group?',
            style: TextStyle(color: colors.muted)),
        actions: [
          TextButton(onPressed: () => Get.back(), child: const Text('Cancel')),
          TextButton(
            onPressed: () {
              Get.back();
              controller.removeMember(group.id, member.userId);
            },
            child: Text('Remove', style: TextStyle(color: colors.danger)),
          ),
        ],
      ),
    );
  }
}

class _OwnerSettingsSection extends StatelessWidget {
  final GroupChatDetail group;
  final GroupChatController controller;
  final VoidCallback onEditGroup;
  final VoidCallback onChangeAvatar;
  final VoidCallback onAddMembers;

  const _OwnerSettingsSection({
    required this.group,
    required this.controller,
    required this.onEditGroup,
    required this.onChangeAvatar,
    required this.onAddMembers,
  });

  @override
  Widget build(BuildContext context) {
    final colors = _GroupInfoPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Owner Settings',
          style: TextStyle(
            color: colors.ink,
            fontSize: 16,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 8),
        Container(
          decoration: BoxDecoration(
            color: colors.surface,
            border: Border.all(color: colors.border),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            children: [
              _OwnerSettingTile(
                icon: Icons.edit_note_rounded,
                title: 'Group details',
                subtitle: 'Change the group name or description',
                onTap: onEditGroup,
              ),
              Divider(height: 1, indent: 56, color: colors.border),
              _OwnerSettingTile(
                icon: Icons.photo_camera_back_outlined,
                title: 'Group photo',
                subtitle: 'Update the group avatar',
                onTap: onChangeAvatar,
              ),
              Divider(height: 1, indent: 56, color: colors.border),
              _OwnerSettingTile(
                icon: Icons.person_add_alt_1_rounded,
                title: 'Add members',
                subtitle: 'Invite employees to this group',
                onTap: onAddMembers,
              ),
              Divider(height: 1, indent: 56, color: colors.border),
              _OwnerSettingTile(
                icon: Icons.delete_outline_rounded,
                title: 'Delete group',
                subtitle: 'Permanently remove this group and its chat',
                isDestructive: true,
                onTap: () => _confirmDelete(context),
              ),
            ],
          ),
        ),
      ],
    );
  }

  void _confirmDelete(BuildContext context) {
    final colors = _GroupInfoPalette.of(context);
    Get.dialog(
      AlertDialog(
        backgroundColor: colors.surface,
        title: Text('Delete Group?', style: TextStyle(color: colors.ink)),
        content: Text(
          'This permanently deletes the group and removes its chat for all members.',
          style: TextStyle(color: colors.muted),
        ),
        actions: [
          TextButton(onPressed: () => Get.back(), child: const Text('Cancel')),
          TextButton(
            onPressed: () {
              Get.back();
              controller.deleteGroup(group.id);
            },
            child: Text('Delete', style: TextStyle(color: colors.danger)),
          ),
        ],
      ),
    );
  }
}

class _OwnerSettingTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final bool isDestructive;

  const _OwnerSettingTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.isDestructive = false,
  });

  @override
  Widget build(BuildContext context) {
    final colors = _GroupInfoPalette.of(context);
    final color = isDestructive ? colors.danger : colors.ink;
    return ListTile(
      leading: Icon(icon, color: color),
      title: Text(title,
          style: TextStyle(color: color, fontWeight: FontWeight.w600)),
      subtitle:
          Text(subtitle, style: TextStyle(color: colors.muted, fontSize: 12)),
      trailing: Icon(Icons.chevron_right_rounded,
          color: isDestructive ? colors.danger : colors.muted),
      onTap: onTap,
    );
  }
}

class _ActionsSection extends StatelessWidget {
  final GroupChatDetail group;
  final GroupChatController controller;
  final bool isCreator;

  const _ActionsSection({
    required this.group,
    required this.controller,
    required this.isCreator,
  });

  @override
  Widget build(BuildContext context) {
    final colors = _GroupInfoPalette.of(context);
    return Column(
      children: [
        if (!isCreator)
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: () => _confirmLeave(context),
              icon: Icon(Icons.exit_to_app, color: colors.danger),
              label:
                  Text('Leave Group', style: TextStyle(color: colors.danger)),
              style: OutlinedButton.styleFrom(
                side: BorderSide(color: colors.danger.withValues(alpha: 0.3)),
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10)),
              ),
            ),
          ),
      ],
    );
  }

  void _confirmLeave(BuildContext context) {
    final colors = _GroupInfoPalette.of(context);
    Get.dialog(
      AlertDialog(
        backgroundColor: colors.surface,
        title: Text('Leave Group?', style: TextStyle(color: colors.ink)),
        content: Text('You will no longer have access to this group.',
            style: TextStyle(color: colors.muted)),
        actions: [
          TextButton(onPressed: () => Get.back(), child: const Text('Cancel')),
          TextButton(
            onPressed: () {
              Get.back();
              controller.leaveGroup(group.id);
            },
            child: Text('Leave', style: TextStyle(color: colors.danger)),
          ),
        ],
      ),
    );
  }
}

class _GroupInfoPalette {
  final Color canvas;
  final Color surface;
  final Color card;
  final Color ink;
  final Color muted;
  final Color subtle;
  final Color border;
  final Color primary;
  final Color danger;
  final Color owner;
  final Color admin;

  const _GroupInfoPalette({
    required this.canvas,
    required this.surface,
    required this.card,
    required this.ink,
    required this.muted,
    required this.subtle,
    required this.border,
    required this.primary,
    required this.danger,
    required this.owner,
    required this.admin,
  });

  factory _GroupInfoPalette.of(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return dark
        ? const _GroupInfoPalette(
            canvas: Color(0xFF0E1726),
            surface: Color(0xFF162235),
            card: Color(0xFF22324A),
            ink: Color(0xFFE8EEF7),
            muted: Color(0xFF9AAAC0),
            subtle: Color(0xFF73849D),
            border: Color(0xFF2A3B54),
            primary: Color(0xFF378CE8),
            danger: Color(0xFFFF6B72),
            owner: Color(0xFFFFC857),
            admin: Color(0xFF78B8FF),
          )
        : const _GroupInfoPalette(
            canvas: Color(0xFFF3F6FC),
            surface: Colors.white,
            card: Color(0xFFF5F8FC),
            ink: Color(0xFF17243A),
            muted: Color(0xFF66758B),
            subtle: Color(0xFF8996A9),
            border: Color(0xFFE1E8F1),
            primary: Color(0xFF1677D2),
            danger: Color(0xFFCF3844),
            owner: Color(0xFF966000),
            admin: Color(0xFF176CB2),
          );
  }
}
