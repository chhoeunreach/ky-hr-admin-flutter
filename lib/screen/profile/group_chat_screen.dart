import 'dart:io';

import 'package:cnattendance/model/group_chat_message.dart';
import 'package:cnattendance/provider/groupchatcontroller.dart';
import 'package:cnattendance/screen/profile/group_info_screen.dart';
import 'package:cnattendance/widget/chat/chat_file_bubble.dart';
import 'package:cnattendance/widget/chat/chat_image_bubble.dart';
import 'package:cnattendance/widget/chat/chat_message_text.dart';
import 'package:cnattendance/widget/chat/chat_location_bubble.dart';
import 'package:cnattendance/widget/chat/chat_voice_bubble.dart';
import 'package:cnattendance/widget/chat/chat_emoji_picker.dart';
import 'package:cnattendance/utils/constant.dart';
import 'package:cnattendance/widget/radialDecoration.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';
import 'package:image_picker/image_picker.dart';
import 'package:file_picker/file_picker.dart';
import 'package:cnattendance/core/theme/app_colors.dart';
import 'package:cnattendance/widgets/app_cached_image.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:geolocator/geolocator.dart';
import 'package:visibility_detector/visibility_detector.dart';

class GroupChatScreen extends StatefulWidget {
  final int groupId;
  final String groupName;

  const GroupChatScreen({
    required this.groupId,
    required this.groupName,
  });

  @override
  State<GroupChatScreen> createState() => _GroupChatScreenState();
}

class _GroupChatScreenState extends State<GroupChatScreen> {
  late GroupChatController _controller;
  final ImagePicker _picker = ImagePicker();
  bool _showAttachments = false;

  @override
  void initState() {
    super.initState();
    _controller = Get.put(
      GroupChatController(),
      tag: 'group_chat_${widget.groupId}',
    );
    _controller.currentGroupId.value = widget.groupId;
    _controller.currentGroupName.value = widget.groupName;
    _controller.loadCurrentUser();
    _controller.loadMessages(widget.groupId);
    _controller.scrollController.addListener(_controller.onScroll);
  }

  @override
  void dispose() {
    _controller.scrollController.removeListener(_controller.onScroll);
    Get.delete<GroupChatController>(tag: 'group_chat_${widget.groupId}');
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = _GroupChatPalette.of(context);
    return Container(
      decoration: RadialDecoration(),
      child: Scaffold(
        backgroundColor: colors.canvas,
        appBar: AppBar(
          elevation: 0,
          backgroundColor: colors.surface,
          foregroundColor: colors.ink,
          surfaceTintColor: Colors.transparent,
          automaticallyImplyLeading: false,
          leadingWidth: 56,
          leading: Padding(
            padding: const EdgeInsets.only(left: 8, top: 6, bottom: 6),
            child: IconButton(
              tooltip: 'Back',
              onPressed: () => Get.back(),
              style: IconButton.styleFrom(
                backgroundColor: colors.isDark
                    ? const Color(0xFF24344A)
                    : const Color(0xFFEAF0F7),
                foregroundColor: colors.ink,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: BorderSide(color: colors.border),
                ),
              ),
              icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 17),
            ),
          ),
          titleSpacing: 0,
          shape: Border(
            bottom: BorderSide(color: colors.border),
          ),
          title: Obx(() {
            final group = _controller.currentGroup.value;
            return InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: () =>
                  Get.to(() => GroupInfoScreen(groupId: widget.groupId)),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircleAvatar(
                    radius: 18,
                    backgroundColor: colors.primary,
                    backgroundImage: group?.avatar != null
                        ? CachedNetworkImageProvider(group!.avatar!)
                        : null,
                    child: group?.avatar == null
                        ? const Icon(Icons.groups_rounded,
                            size: 20, color: Colors.white)
                        : null,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          group?.name ?? _controller.currentGroupName.value,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: colors.ink,
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          group != null
                              ? '${group.memberCount} members'
                              : 'Group chat',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: colors.muted, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          }),
          actions: [
            IconButton(
              tooltip: 'Chat background',
              icon: const Icon(Icons.wallpaper_rounded),
              onPressed: _showBackgroundOptions,
            ),
            IconButton(
              tooltip: 'Group info and settings',
              icon: const Icon(Icons.info_outline_rounded),
              onPressed: () =>
                  Get.to(() => GroupInfoScreen(groupId: widget.groupId)),
            ),
          ],
        ),
        body: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: Obx(() {
                  if (_controller.isLoading.value &&
                      _controller.chatMessages.isEmpty) {
                    return Center(
                        child:
                            CircularProgressIndicator(color: colors.primary));
                  }
                  if (_controller.chatMessages.isEmpty) {
                    return Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.forum_outlined,
                              color: colors.muted.withValues(alpha: .5),
                              size: 56),
                          const SizedBox(height: 12),
                          Text(
                            'No messages yet',
                            style: TextStyle(color: colors.ink, fontSize: 15),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Say hello to the group!',
                            style: TextStyle(color: colors.muted, fontSize: 13),
                          ),
                        ],
                      ),
                    );
                  }
                  return Stack(
                    children: [
                      Obx(() => DecoratedBox(
                            decoration: _groupBackgroundDecoration(
                                _controller.backgroundPath.value, colors),
                            child: ListView.builder(
                              controller: _controller.scrollController,
                              padding: const EdgeInsets.only(top: 8, bottom: 8),
                              itemCount: _controller.chatMessages.length,
                              itemBuilder: (context, index) {
                                final message = _controller.chatMessages[index];
                                final isMe = message.senderId ==
                                    _controller.currentUserId.value;

                                final prev = index > 0
                                    ? _controller.chatMessages[index - 1]
                                    : null;
                                final next =
                                    index < _controller.chatMessages.length - 1
                                        ? _controller.chatMessages[index + 1]
                                        : null;

                                final showDate = _isDifferentDay(
                                    prev?.createdAt, message.createdAt);
                                final showSender = !isMe &&
                                    (prev == null ||
                                        prev.senderId != message.senderId ||
                                        _isDifferentDay(
                                            prev.createdAt, message.createdAt));
                                final isGroupStart = showSender || showDate;
                                final isGroupEnd = next == null ||
                                    next.senderId != message.senderId ||
                                    _isDifferentDay(
                                        message.createdAt, next.createdAt);

                                return VisibilityDetector(
                                  key: Key(
                                      'group-chat-${widget.groupId}-${message.id}'),
                                  onVisibilityChanged: (visibility) {
                                    if (!isMe &&
                                        visibility.visibleFraction >= .25 &&
                                        ModalRoute.of(context)?.isCurrent ==
                                            true) {
                                      _controller.markMessageSeen(message);
                                    }
                                  },
                                  child: Column(
                                    children: [
                                      if (showDate && message.createdAt != null)
                                        _DateSeparator(
                                            date: message.createdAt!),
                                      _MessageBubble(
                                        message: message,
                                        isMe: isMe,
                                        showSender: showSender,
                                        isGroupStart: isGroupStart,
                                        isGroupEnd: isGroupEnd,
                                        onTap: () => _handleMessageTap(message),
                                        onLongPress: () =>
                                            _handleMessageLongPress(message),
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
                          )),
                      Obx(() {
                        if (!_controller.isAtBottom.value) {
                          return Positioned(
                            bottom: 8,
                            right: 16,
                            child: FloatingActionButton.small(
                              backgroundColor: colors.primary,
                              onPressed: _controller.scrollToBottom,
                              child: const Icon(Icons.keyboard_arrow_down,
                                  color: AppColors.white),
                            ),
                          );
                        }
                        return const SizedBox.shrink();
                      }),
                    ],
                  );
                }),
              ),
              _ChatInputBar(
                controller: _controller,
                groupId: widget.groupId,
                picker: _picker,
                showAttachments: _showAttachments,
                onToggleAttachments: () =>
                    setState(() => _showAttachments = !_showAttachments),
                onPickImage: _pickImage,
                onPickFile: _pickFile,
                onPickLocation: _pickLocation,
                onPickTrackingLink: _pickTrackingLink,
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _handleMessageTap(GroupChatMessage message) {
    if (message.isImage && message.mediaUrl != null) {
      _showImagePreview(message.mediaUrl!);
    }
  }

  void _handleMessageLongPress(GroupChatMessage message) {
    if (!_controller.canModifyMessage(message)) {
      return;
    }
    Get.bottomSheet(
      _GroupActionSheet(
        children: [
          if (message.isText && !message.isDeleted)
            _GroupActionTile(
              icon: Icons.edit_rounded,
              label: 'Edit message',
              onTap: () {
                Get.back();
                _showEditMessageDialog(message);
              },
            ),
          _GroupActionTile(
            icon: Icons.delete_outline_rounded,
            label: 'Delete message',
            isDestructive: true,
            onTap: () {
              Get.back();
              _controller.deleteMessage(widget.groupId, message);
            },
          ),
        ],
      ),
    );
  }

  void _showEditMessageDialog(GroupChatMessage message) {
    final editController = TextEditingController(text: message.message ?? '');
    Get.dialog(
      AlertDialog(
        title: const Text('Edit message'),
        content: TextField(
          controller: editController,
          autofocus: true,
          maxLines: null,
        ),
        actions: [
          TextButton(onPressed: () => Get.back(), child: const Text('Cancel')),
          TextButton(
            onPressed: () {
              final text = editController.text.trim();
              Get.back();
              _controller.editMessage(widget.groupId, message, text);
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  void _showBackgroundOptions() {
    Get.bottomSheet(
      _GroupActionSheet(
        children: [
          _GroupActionTile(
            icon: Icons.photo_library_rounded,
            label: 'Change background photo',
            onTap: () async {
              Get.back();
              final picked = await _picker.pickImage(
                source: ImageSource.gallery,
                imageQuality: 88,
              );
              if (picked != null) {
                await _controller.setBackground(widget.groupId, picked.path);
              }
            },
          ),
          _GroupActionTile(
            icon: Icons.restart_alt_rounded,
            label: 'Reset to original background',
            onTap: () {
              Get.back();
              _controller.resetBackground(widget.groupId);
            },
          ),
        ],
      ),
    );
  }

  void _showImagePreview(String url) {
    final screenSize = MediaQuery.sizeOf(context);
    final previewWidth = screenSize.width * .9;
    final previewHeight = screenSize.height * .8;

    Get.dialog(
      Dialog(
        backgroundColor: AppColors.black,
        insetPadding: const EdgeInsets.all(12),
        child: SizedBox(
          width: previewWidth,
          height: previewHeight,
          child: Stack(
            fit: StackFit.expand,
            children: [
              InteractiveViewer(
                minScale: .5,
                maxScale: 4,
                child: Center(
                  child: AppCachedImage(
                    url,
                    fit: BoxFit.contain,
                    width: previewWidth,
                    height: previewHeight,
                    errorWidget: const Icon(Icons.broken_image,
                        color: AppColors.white54, size: 64),
                  ),
                ),
              ),
              Positioned(
                top: 8,
                right: 8,
                child: IconButton(
                  icon:
                      const Icon(Icons.close, color: AppColors.white, size: 28),
                  onPressed: () => Get.back(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _pickImage() async {
    setState(() => _showAttachments = false);
    final picked = await _picker.pickImage(
      source: ImageSource.gallery,
      imageQuality: 85,
    );
    if (picked != null) {
      _controller.sendImageMessage(widget.groupId, picked.path);
    }
  }

  Future<void> _pickFile() async {
    setState(() => _showAttachments = false);
    final result = await FilePicker.platform.pickFiles();
    if (result != null && result.files.single.path != null) {
      _controller.sendFileMessage(
        widget.groupId,
        result.files.single.path!,
        fileName: result.files.single.name,
      );
    }
  }

  Future<void> _pickTrackingLink() async {
    setState(() => _showAttachments = false);
    FocusScope.of(context).unfocus();
    await _controller.sendActiveTrackingLink(widget.groupId);
  }

  void _pickLocation() {
    setState(() => _showAttachments = false);
    _showLocationPicker();
  }

  void _showLocationPicker() {
    final colors = _GroupChatPalette.of(context);
    final latController = TextEditingController();
    final lngController = TextEditingController();
    var isGettingLocation = false;
    String? locationAccuracyLabel;
    Get.dialog(
      StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          backgroundColor: colors.surface,
          title: Text('Send Location', style: TextStyle(color: colors.ink)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: isGettingLocation
                      ? null
                      : () async {
                          setDialogState(() => isGettingLocation = true);
                          try {
                            if (!await Geolocator.isLocationServiceEnabled()) {
                              showToast(
                                  'Turn on location services to get your current location.');
                              await Geolocator.openLocationSettings();
                              return;
                            }

                            var permission = await Geolocator.checkPermission();
                            if (permission == LocationPermission.denied) {
                              permission = await Geolocator.requestPermission();
                            }
                            if (permission ==
                                LocationPermission.deniedForever) {
                              showToast(
                                  'Allow location access in app settings to continue.');
                              await Geolocator.openAppSettings();
                              return;
                            }
                            if (permission == LocationPermission.denied) {
                              showToast('Location permission was not granted.');
                              return;
                            }

                            final position =
                                await Geolocator.getCurrentPosition(
                              locationSettings: const LocationSettings(
                                accuracy: LocationAccuracy.high,
                                timeLimit: Duration(seconds: 15),
                                distanceFilter: 0,
                              ),
                            );
                            if (!dialogContext.mounted) return;
                            setDialogState(() {
                              latController.text =
                                  position.latitude.toStringAsFixed(6);
                              lngController.text =
                                  position.longitude.toStringAsFixed(6);
                              locationAccuracyLabel =
                                  'GPS accuracy: about ±${position.accuracy.round()} m';
                            });
                          } catch (error) {
                            showToast(
                                'Could not get current location. Try again.');
                          } finally {
                            if (dialogContext.mounted) {
                              setDialogState(() => isGettingLocation = false);
                            }
                          }
                        },
                  icon: isGettingLocation
                      ? SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: colors.primary,
                          ),
                        )
                      : Icon(Icons.my_location_rounded, color: colors.primary),
                  label: Text(
                    isGettingLocation
                        ? 'Getting location…'
                        : 'Use my current location',
                    style: TextStyle(color: colors.primary),
                  ),
                ),
              ),
              if (locationAccuracyLabel != null) ...[
                const SizedBox(height: 4),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    locationAccuracyLabel!,
                    style: TextStyle(color: colors.muted, fontSize: 12),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              TextField(
                controller: latController,
                keyboardType: const TextInputType.numberWithOptions(
                    decimal: true, signed: true),
                style: TextStyle(color: colors.ink),
                decoration: InputDecoration(
                  labelText: 'Latitude',
                  labelStyle: TextStyle(color: colors.muted),
                  enabledBorder: OutlineInputBorder(
                      borderSide: BorderSide(color: colors.border)),
                  focusedBorder: OutlineInputBorder(
                      borderSide: BorderSide(color: colors.primary)),
                ),
                cursorColor: colors.primary,
              ),
              const SizedBox(height: 10),
              TextField(
                controller: lngController,
                keyboardType: const TextInputType.numberWithOptions(
                    decimal: true, signed: true),
                style: TextStyle(color: colors.ink),
                decoration: InputDecoration(
                  labelText: 'Longitude',
                  labelStyle: TextStyle(color: colors.muted),
                  enabledBorder: OutlineInputBorder(
                      borderSide: BorderSide(color: colors.border)),
                  focusedBorder: OutlineInputBorder(
                      borderSide: BorderSide(color: colors.primary)),
                ),
                cursorColor: colors.primary,
              ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Get.back(), child: const Text('Cancel')),
            TextButton(
              onPressed: () {
                final lat = double.tryParse(latController.text.trim());
                final lng = double.tryParse(lngController.text.trim());
                if (lat == null ||
                    lng == null ||
                    lat < -90 ||
                    lat > 90 ||
                    lng < -180 ||
                    lng > 180) {
                  showToast('Enter valid latitude and longitude.');
                  return;
                }
                Get.back();
                _controller.sendLocationMessage(widget.groupId, lat, lng);
              },
              child: Text('Send', style: TextStyle(color: colors.primary)),
            ),
          ],
        ),
      ),
    );
  }

  bool _isDifferentDay(String? a, String? b) {
    if (a == null || b == null) return true;
    try {
      final da = DateTime.parse(a);
      final db = DateTime.parse(b);
      return da.day != db.day || da.month != db.month || da.year != db.year;
    } catch (_) {
      return true;
    }
  }
}

class _DateSeparator extends StatelessWidget {
  final String date;
  const _DateSeparator({required this.date});

  @override
  Widget build(BuildContext context) {
    final colors = _GroupChatPalette.of(context);
    String label;
    try {
      final dt = DateTime.parse(date);
      final now = DateTime.now();
      if (dt.year == now.year && dt.month == now.month && dt.day == now.day) {
        label = 'Today';
      } else {
        final yesterday = now.subtract(const Duration(days: 1));
        if (dt.year == yesterday.year &&
            dt.month == yesterday.month &&
            dt.day == yesterday.day) {
          label = 'Yesterday';
        } else {
          label = DateFormat('MMMM dd, yyyy').format(dt);
        }
      }
    } catch (_) {
      label = date;
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 20),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          decoration: BoxDecoration(
            color: colors.dateChip,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Text(
            label,
            style: TextStyle(
                color: colors.muted, fontSize: 12, fontWeight: FontWeight.w600),
          ),
        ),
      ),
    );
  }
}

class _MessageBubble extends StatelessWidget {
  final GroupChatMessage message;
  final bool isMe;
  final bool showSender;
  final bool isGroupStart;
  final bool isGroupEnd;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  const _MessageBubble({
    required this.message,
    required this.isMe,
    this.showSender = false,
    this.isGroupStart = true,
    this.isGroupEnd = true,
    this.onTap,
    this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    final colors = _GroupChatPalette.of(context);
    final borderRadius = BorderRadius.only(
      topLeft: const Radius.circular(18),
      topRight: const Radius.circular(18),
      bottomLeft: Radius.circular(isMe ? 18 : (isGroupEnd ? 4 : 18)),
      bottomRight: Radius.circular(isMe ? (isGroupEnd ? 4 : 18) : 18),
    );

    return Padding(
      padding: EdgeInsets.only(
        left: isMe ? 60 : 12,
        right: isMe ? 12 : 60,
        top: isGroupStart ? 4 : 1,
        bottom: isGroupEnd ? 6 : 1,
      ),
      child: Column(
        crossAxisAlignment:
            isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          if (showSender && !isMe)
            Padding(
              padding: const EdgeInsets.only(left: 44, bottom: 2),
              child: Text(
                message.senderName,
                style: TextStyle(
                  color: _senderColor(message.senderName, colors.isDark),
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          Align(
            alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (!isMe && isGroupEnd)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: CircleAvatar(
                      radius: 14,
                      backgroundColor: colors.avatarFallback,
                      backgroundImage: message.senderAvatar != null
                          ? CachedNetworkImageProvider(message.senderAvatar!)
                          : null,
                      child: message.senderAvatar == null
                          ? Icon(Icons.person, size: 14, color: colors.muted)
                          : null,
                    ),
                  )
                else if (!isMe)
                  const SizedBox(width: 34),
                Flexible(
                  child: GestureDetector(
                    onTap: onTap,
                    onLongPress: onLongPress,
                    child: Container(
                      constraints: BoxConstraints(
                        maxWidth: isMe
                            ? MediaQuery.of(context).size.width * 0.75
                            : MediaQuery.of(context).size.width * 0.7,
                      ),
                      padding: EdgeInsets.all(message.isImage ? 4 : 12),
                      decoration: BoxDecoration(
                        color: isMe ? colors.outgoing : colors.surface,
                        borderRadius: borderRadius,
                        border: isMe ? null : Border.all(color: colors.border),
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x0A14233B),
                            blurRadius: 8,
                            offset: Offset(0, 2),
                          ),
                        ],
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (message.isDeleted)
                            Text(
                              'Message deleted',
                              style: TextStyle(
                                color: isMe
                                    ? Colors.white.withValues(alpha: .78)
                                    : colors.muted,
                                fontSize: 15,
                                fontStyle: FontStyle.italic,
                              ),
                            ),
                          if (!message.isDeleted &&
                              message.isText &&
                              message.message != null)
                            ChatMessageText(
                              text: message.message!,
                              style: TextStyle(
                                  color: isMe ? Colors.white : colors.ink,
                                  fontSize: 15,
                                  height: 1.3),
                              linkColor: isMe
                                  ? const Color(0xFFBFE3FF)
                                  : colors.primary,
                            ),
                          if (!message.isDeleted &&
                              message.isImage &&
                              message.mediaUrl != null)
                            ClipRRect(
                              borderRadius: BorderRadius.circular(12),
                              child: ChatImageBubble(
                                imageUrl: message.mediaUrl!,
                                width: message.mediaWidth,
                                height: message.mediaHeight,
                              ),
                            ),
                          if (!message.isDeleted && message.isFile)
                            ChatFileBubble(
                              fileUrl: message.mediaUrl ?? '',
                              fileName: message.fileName ?? '',
                              isIncoming: !isMe,
                              lightIncoming: !colors.isDark,
                            ),
                          if (!message.isDeleted && message.isVoice)
                            ChatVoiceBubble(
                              mediaUrl: message.mediaUrl ?? '',
                              mediaPath: message.mediaPath ?? '',
                              isIncoming: !isMe,
                              durationSeconds: message.durationSeconds,
                              lightIncoming: !colors.isDark,
                            ),
                          if (!message.isDeleted && message.isLocation)
                            ChatLocationBubble(
                              latitude: message.latitude ?? 0,
                              longitude: message.longitude ?? 0,
                              isIncoming: !isMe,
                              lightIncoming: !colors.isDark,
                            ),
                          const SizedBox(height: 4),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (message.createdAt != null)
                                Text(
                                  _formatTime(message.createdAt!),
                                  style: TextStyle(
                                    color: isMe
                                        ? Colors.white.withValues(alpha: .72)
                                        : colors.muted,
                                    fontSize: 11,
                                  ),
                                ),
                              if (isMe) ...[
                                const SizedBox(width: 4),
                                Icon(
                                  message.readBy.isNotEmpty
                                      ? Icons.done_all_rounded
                                      : Icons.check_rounded,
                                  size: 14,
                                  color: message.readBy.isNotEmpty
                                      ? const Color(0xFF9BE7FF)
                                      : Colors.white.withValues(alpha: .72),
                                ),
                                const SizedBox(width: 2),
                                Text(
                                  message.readBy.isNotEmpty ? 'Seen' : 'Sent',
                                  style: TextStyle(
                                    color: message.readBy.isNotEmpty
                                        ? const Color(0xFF9BE7FF)
                                        : Colors.white.withValues(alpha: .72),
                                    fontSize: 10,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                              if (message.isEdited && !message.isDeleted) ...[
                                const SizedBox(width: 5),
                                Text('Edited',
                                    style: TextStyle(
                                        color: isMe
                                            ? Colors.white
                                                .withValues(alpha: .72)
                                            : colors.muted,
                                        fontSize: 11)),
                              ],
                            ],
                          ),
                          if (isMe &&
                              message.readBy.isNotEmpty &&
                              !message.isDeleted)
                            Padding(
                              padding: const EdgeInsets.only(top: 2),
                              child: Text(
                                _seenByLabel(message),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: .78),
                                  fontSize: 10,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                if (!isMe && !isGroupEnd) const SizedBox(width: 34),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Color _senderColor(String name, bool isDark) {
    final hash = name.hashCode;
    final colors = isDark
        ? [
            AppColors.amber[200],
            AppColors.green[200],
            AppColors.purple[200],
            AppColors.orange[200],
            AppColors.teal[200],
            AppColors.pink[200],
            AppColors.cyan[200],
          ]
        : [
            AppColors.amber[800],
            AppColors.green[800],
            AppColors.purple[800],
            AppColors.orange[800],
            AppColors.teal[800],
            AppColors.pink[800],
            AppColors.cyan[800],
          ];
    return colors[hash.abs() % colors.length]!;
  }

  String _formatTime(String iso) {
    try {
      return DateFormat('hh:mm a').format(DateTime.parse(iso));
    } catch (_) {
      return '';
    }
  }

  String _seenByLabel(GroupChatMessage message) {
    final names = message.readByNames;
    if (names.isEmpty) {
      return 'Seen by ${message.readBy.length} ${message.readBy.length == 1 ? 'member' : 'members'}';
    }
    final visibleNames = names.take(2).join(', ');
    final remaining = names.length - 2;
    return remaining > 0
        ? 'Seen by $visibleNames +$remaining'
        : 'Seen by $visibleNames';
  }
}

BoxDecoration _groupBackgroundDecoration(
    String path, _GroupChatPalette colors) {
  if (path.trim().isNotEmpty && File(path).existsSync()) {
    return BoxDecoration(
      image: DecorationImage(
        image: FileImage(File(path)),
        fit: BoxFit.cover,
        colorFilter: const ColorFilter.mode(
          AppColors.customAA06142F,
          BlendMode.darken,
        ),
      ),
    );
  }
  return BoxDecoration(color: colors.canvas);
}

class _GroupChatPalette {
  final bool isDark;
  final Color canvas;
  final Color surface;
  final Color ink;
  final Color muted;
  final Color primary;
  final Color outgoing;
  final Color border;
  final Color dateChip;
  final Color avatarFallback;
  final Color composer;

  const _GroupChatPalette._({
    required this.isDark,
    required this.canvas,
    required this.surface,
    required this.ink,
    required this.muted,
    required this.primary,
    required this.outgoing,
    required this.border,
    required this.dateChip,
    required this.avatarFallback,
    required this.composer,
  });

  factory _GroupChatPalette.of(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return isDark
        ? const _GroupChatPalette._(
            isDark: true,
            canvas: Color(0xFF0E1726),
            surface: Color(0xFF162235),
            ink: Color(0xFFE8EEF7),
            muted: Color(0xFF9AAAC0),
            primary: Color(0xFF378CE8),
            outgoing: Color(0xFF24589D),
            border: Color(0xFF263750),
            dateChip: Color(0xFF23324A),
            avatarFallback: Color(0xFF263750),
            composer: Color(0xFF111E30),
          )
        : const _GroupChatPalette._(
            isDark: false,
            canvas: Color(0xFFF3F6FC),
            surface: Color(0xFFFFFFFF),
            ink: Color(0xFF17243A),
            muted: Color(0xFF77849A),
            primary: Color(0xFF1677D2),
            outgoing: Color(0xFF24589D),
            border: Color(0xFFE4EAF3),
            dateChip: Color(0xFFE4EAF3),
            avatarFallback: Color(0xFFE8EEF7),
            composer: Color(0xFFF8FAFD),
          );
  }
}

class _GroupActionSheet extends StatelessWidget {
  final List<Widget> children;

  const _GroupActionSheet({required this.children});

  @override
  Widget build(BuildContext context) {
    final colors = _GroupChatPalette.of(context);
    return SafeArea(
      child: Container(
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
        ),
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 16),
        child: Column(mainAxisSize: MainAxisSize.min, children: children),
      ),
    );
  }
}

class _GroupActionTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool isDestructive;

  const _GroupActionTile({
    required this.icon,
    required this.label,
    required this.onTap,
    this.isDestructive = false,
  });

  @override
  Widget build(BuildContext context) {
    final colors = _GroupChatPalette.of(context);
    final color = isDestructive ? AppColors.customFFFF6B6B : colors.ink;
    return ListTile(
      leading: Icon(icon, color: color),
      title: Text(label, style: TextStyle(color: color)),
      onTap: onTap,
    );
  }
}

class _ChatInputBar extends StatelessWidget {
  final GroupChatController controller;
  final int groupId;
  final ImagePicker picker;
  final bool showAttachments;
  final VoidCallback onToggleAttachments;
  final VoidCallback onPickImage;
  final VoidCallback onPickFile;
  final VoidCallback onPickLocation;
  final VoidCallback onPickTrackingLink;

  const _ChatInputBar({
    required this.controller,
    required this.groupId,
    required this.picker,
    required this.showAttachments,
    required this.onToggleAttachments,
    required this.onPickImage,
    required this.onPickFile,
    required this.onPickLocation,
    required this.onPickTrackingLink,
  });

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final colors = _GroupChatPalette.of(context);
      final isRecordingActive = controller.isRecording.value ||
          controller.hasPendingVoiceRecording.value;
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showAttachments && !isRecordingActive)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              decoration: BoxDecoration(
                color: colors.surface,
                border: Border(top: BorderSide(color: colors.border)),
              ),
              child: Wrap(
                alignment: WrapAlignment.center,
                spacing: 22,
                runSpacing: 12,
                children: [
                  _AttachmentButton(
                      icon: Icons.image,
                      label: 'Photo',
                      color: AppColors.purple[300]!,
                      onTap: onPickImage),
                  _AttachmentButton(
                      icon: Icons.insert_drive_file,
                      label: 'File',
                      color: AppColors.blue[300]!,
                      onTap: onPickFile),
                  _AttachmentButton(
                      icon: Icons.mic,
                      label: 'Voice',
                      color: AppColors.amber[300]!,
                      onTap: () {
                        FocusScope.of(context).unfocus();
                        onToggleAttachments();
                        controller.startVoiceRecording();
                      }),
                  _AttachmentButton(
                      icon: Icons.location_on,
                      label: 'Location',
                      color: AppColors.green[300]!,
                      onTap: onPickLocation),
                  _AttachmentButton(
                    icon: Icons.local_shipping_outlined,
                    label: 'Tracking link',
                    color: colors.primary,
                    onTap: onPickTrackingLink,
                  ),
                ],
              ),
            ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: colors.surface,
              border: Border(top: BorderSide(color: colors.border)),
            ),
            child: isRecordingActive
                ? _GroupRecordingControls(
                    controller: controller, groupId: groupId)
                : Row(
                    children: [
                      GestureDetector(
                        onTap: onToggleAttachments,
                        child: Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: showAttachments
                                ? colors.primary
                                : colors.avatarFallback,
                            borderRadius: BorderRadius.circular(18),
                          ),
                          child: Icon(
                            showAttachments ? Icons.close : Icons.add,
                            color:
                                showAttachments ? Colors.white : colors.primary,
                            size: 20,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      GestureDetector(
                        onTap: controller.isSending.value ? null : onPickImage,
                        child: Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            color: colors.avatarFallback,
                            borderRadius: BorderRadius.circular(18),
                          ),
                          child: Icon(
                            Icons.photo_camera_rounded,
                            color: colors.primary,
                            size: 20,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      GestureDetector(
                        onTap: controller.isSending.value
                            ? null
                            : () {
                                FocusScope.of(context).unfocus();
                                controller.startVoiceRecording();
                              },
                        child: Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            color: colors.avatarFallback,
                            borderRadius: BorderRadius.circular(18),
                          ),
                          child: Icon(
                            Icons.mic,
                            color: colors.muted,
                            size: 20,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 15),
                          decoration: BoxDecoration(
                            color: colors.composer,
                            borderRadius: BorderRadius.circular(24),
                            border: Border.all(color: colors.border, width: 1),
                          ),
                          child: TextField(
                            controller: controller.chatController,
                            minLines: 1,
                            maxLines: 4,
                            style: TextStyle(
                              color: colors.ink,
                              fontSize: 15,
                              height: 1.35,
                            ),
                            decoration: InputDecoration(
                              hintText: 'Message...',
                              hintMaxLines: 1,
                              hintStyle: TextStyle(
                                color: colors.muted,
                                fontSize: 16,
                              ),
                              suffixIcon: IconButton(
                                tooltip: 'Add emoji',
                                onPressed: () => showChatEmojiPicker(
                                  context,
                                  controller.chatController,
                                ),
                                icon: Icon(
                                  Icons.sentiment_satisfied_alt_rounded,
                                  color: colors.muted,
                                  size: 24,
                                ),
                              ),
                              suffixIconConstraints: const BoxConstraints(
                                minWidth: 46,
                                minHeight: 44,
                              ),
                              border: InputBorder.none,
                              isDense: true,
                              contentPadding: const EdgeInsets.symmetric(
                                vertical: 11,
                              ),
                            ),
                            cursorColor: colors.primary,
                            textInputAction: TextInputAction.send,
                            onSubmitted: (value) =>
                                controller.sendTextMessage(groupId, value),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      controller.isSending.value
                          ? Padding(
                              padding: const EdgeInsets.all(8),
                              child: SizedBox(
                                width: 22,
                                height: 22,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2, color: colors.muted),
                              ),
                            )
                          : GestureDetector(
                              onTap: () {
                                final text = controller.chatController.text;
                                if (text.trim().isNotEmpty) {
                                  controller.sendTextMessage(groupId, text);
                                }
                              },
                              child: Container(
                                width: 40,
                                height: 40,
                                decoration: BoxDecoration(
                                  color: colors.primary,
                                  shape: BoxShape.circle,
                                ),
                                child: const Icon(Icons.send,
                                    color: AppColors.white, size: 18),
                              ),
                            ),
                    ],
                  ),
          ),
        ],
      );
    });
  }
}

class _GroupRecordingControls extends StatelessWidget {
  final GroupChatController controller;
  final int groupId;

  const _GroupRecordingControls({
    required this.controller,
    required this.groupId,
  });

  @override
  Widget build(BuildContext context) {
    final colors = _GroupChatPalette.of(context);
    return Obx(() {
      final isRecording = controller.isRecording.value;
      final isSending = controller.isSending.value;
      final seconds = controller.recordingSeconds.value;

      return Row(
        children: [
          GestureDetector(
            onTap: isSending ? null : controller.cancelVoiceRecording,
            child: Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: AppColors.dangerToken.withValues(alpha: 0.2),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.close_rounded,
                color: AppColors.dangerToken,
                size: 20,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Container(
              height: 42,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: colors.composer,
                borderRadius: BorderRadius.circular(21),
                border: Border.all(color: colors.border),
              ),
              child: Row(
                children: [
                  Icon(
                    isRecording ? Icons.mic : Icons.check_circle,
                    color: AppColors.dangerToken,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    _formatDuration(seconds),
                    style: TextStyle(
                      color: colors.ink,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const Spacer(),
                  if (isRecording)
                    IconButton(
                      constraints:
                          const BoxConstraints.tightFor(width: 34, height: 34),
                      padding: EdgeInsets.zero,
                      onPressed:
                          isSending ? null : controller.stopVoiceRecording,
                      icon: const Icon(
                        Icons.stop_circle,
                        color: AppColors.dangerToken,
                        size: 24,
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          isSending
              ? Padding(
                  padding: EdgeInsets.all(8),
                  child: SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: colors.muted),
                  ),
                )
              : GestureDetector(
                  onTap: () => controller.sendVoiceRecording(groupId),
                  child: Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: colors.primary,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.send,
                        color: AppColors.white, size: 18),
                  ),
                ),
        ],
      );
    });
  }

  String _formatDuration(int totalSeconds) {
    final minutes = totalSeconds ~/ 60;
    final seconds = totalSeconds % 60;
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }
}

class _AttachmentButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  const _AttachmentButton({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
                color: color.withValues(alpha: 0.2), shape: BoxShape.circle),
            child: Icon(icon, color: color, size: 24),
          ),
          const SizedBox(height: 4),
          Text(label,
              style: const TextStyle(color: AppColors.white54, fontSize: 11)),
        ],
      ),
    );
  }
}
