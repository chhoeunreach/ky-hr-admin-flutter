import 'dart:io';

import 'package:cnattendance/model/chat.dart';
import 'package:cnattendance/provider/chatcontroller.dart';
import 'package:cnattendance/screen/profile/employeedetailscreen.dart';
import 'package:cnattendance/widget/chat/chat_composer_widget.dart';
import 'package:cnattendance/widget/chat/chat_file_bubble.dart';
import 'package:cnattendance/widget/chat/chat_image_bubble.dart';
import 'package:cnattendance/widget/chat/chat_message_text.dart';
import 'package:cnattendance/widget/chat/chat_location_bubble.dart';
import 'package:cnattendance/widget/chat/chat_voice_bubble.dart';
import 'package:flutter/material.dart';
import 'package:flutter_translate/flutter_translate.dart';
import 'package:get/get.dart';
import 'package:cnattendance/utils/constant.dart';
import 'package:intl/intl.dart';
import 'package:cnattendance/core/theme/app_colors.dart';
import 'package:cnattendance/widgets/app_cached_image.dart';
import 'package:visibility_detector/visibility_detector.dart';

class ChatScreen extends StatelessWidget {
  const ChatScreen({super.key});

  bool _hasValidNetworkImage(String url) {
    final uri = Uri.tryParse(url.trim());
    return uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty;
  }

  Widget _buildAvatar(String imageUrl,
      {double size = 36, required _PersonalChatPalette colors}) {
    if (!_hasValidNetworkImage(imageUrl)) {
      return Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: colors.dateChip,
          shape: BoxShape.circle,
        ),
        child: Icon(
          Icons.person,
          size: size * .55,
          color: colors.muted,
        ),
      );
    }

    return ClipOval(
      child: AppCachedImage(
        imageUrl,
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorWidget: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: colors.dateChip,
            shape: BoxShape.circle,
          ),
          child: Icon(
            Icons.person,
            size: size * .55,
            color: colors.muted,
          ),
        ),
      ),
    );
  }

  PreferredSizeWidget _buildHeader(
      ChatController model, _PersonalChatPalette colors) {
    return AppBar(
      elevation: 0,
      scrolledUnderElevation: 0,
      backgroundColor: colors.surface,
      shadowColor: Colors.transparent,
      foregroundColor: colors.ink,
      titleSpacing: 2,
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
      title: Obx(
        () => InkWell(
          borderRadius: BorderRadius.circular(22),
          onTap: () => _openProfile(model),
          child: Row(
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  _buildAvatar(model.hostImage, size: 38, colors: colors),
                  Positioned(
                    right: -1,
                    bottom: -1,
                    child: Container(
                      width: 11,
                      height: 11,
                      decoration: BoxDecoration(
                        color: AppColors.customFF31C65B,
                        shape: BoxShape.circle,
                        border: Border.all(color: colors.surface, width: 2),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      model.host.value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: colors.ink,
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      translate('chat_screen.active_now'),
                      style: TextStyle(
                        color: colors.muted,
                        fontSize: 13,
                        height: 1.1,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        _HeaderActionButton(
          icon: Icons.wallpaper_rounded,
          iconColor: colors.accent,
          onPressed: () => _showBackgroundOptions(model),
        ),
        Obx(() => _HeaderActionButton(
              icon: model.isHostBlocked.value
                  ? Icons.lock_open_rounded
                  : Icons.block_rounded,
              iconColor: colors.accent,
              tooltip: translate(model.isHostBlocked.value
                  ? 'chat_block.unblock'
                  : 'chat_block.block'),
              onPressed: model.isBlockBusy.value
                  ? null
                  : () => _confirmBlockToggle(model),
            )),
        _HeaderActionButton(
          icon: Icons.call_rounded,
          iconColor: colors.accent,
          onPressed: () {},
        ),
        _HeaderActionButton(
          icon: Icons.videocam_rounded,
          iconColor: colors.accent,
          onPressed: () {},
        ),
        const SizedBox(width: 6),
      ],
    );
  }

  void _openProfile(ChatController model) {
    Get.to(() => EmployeeDetailScreen(
          employeeId: model.hostEmployeeId,
          chatUsername: model.hostUsername,
          chatName: model.host.value,
          chatAvatar: model.hostImage,
        ));
  }

  Widget _buildDateSeparator(DateTime dateTime, _PersonalChatPalette colors) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 18),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: colors.dateChip,
            border: Border.all(color: colors.border),
            borderRadius: BorderRadius.circular(16),
            boxShadow: const [
              BoxShadow(
                color: AppColors.custom33000000,
                blurRadius: 12,
                offset: Offset(0, 4),
              ),
            ],
          ),
          child: Text(
            DateFormat("MMM d 'AT' h:mm a").format(dateTime).toUpperCase(),
            textAlign: TextAlign.center,
            style: TextStyle(
              color: colors.muted,
              fontSize: 11,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
    );
  }

  void _showBackgroundOptions(ChatController model) {
    Get.bottomSheet(
      _ChatActionSheet(
        children: [
          _ChatActionTile(
            icon: Icons.photo_library_rounded,
            label: 'Change background photo',
            onTap: () {
              Get.back();
              model.pickBackgroundPhoto();
            },
          ),
          _ChatActionTile(
            icon: Icons.restart_alt_rounded,
            label: 'Reset to original background',
            onTap: () {
              Get.back();
              model.resetBackgroundPhoto();
            },
          ),
        ],
      ),
    );
  }

  Widget _buildMessageBubble({
    required BuildContext context,
    required Chat message,
    required bool isIncoming,
    required _PersonalChatPalette colors,
  }) {
    final type = message.type;
    final mediaUrl = message.mediaUrl;
    final isImage = type == "image" && mediaUrl.trim().isNotEmpty;
    final isRichBubble =
        isImage || type == "voice" || type == "location" || type == "file";
    final bubbleColor = isIncoming ? colors.receivedBubble : colors.sentBubble;

    return Align(
      alignment: isIncoming ? Alignment.centerLeft : Alignment.centerRight,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.of(context).size.width * .72,
        ),
        child: Container(
          padding: isImage
              ? EdgeInsets.zero
              : EdgeInsets.symmetric(
                  horizontal: isRichBubble ? 10 : 14,
                  vertical: isRichBubble ? 10 : 10,
                ),
          decoration: BoxDecoration(
            color: isImage ? Colors.transparent : bubbleColor,
            borderRadius: BorderRadius.only(
              topLeft: const Radius.circular(18),
              topRight: const Radius.circular(18),
              bottomLeft: Radius.circular(isIncoming ? 6 : 18),
              bottomRight: Radius.circular(isIncoming ? 18 : 6),
            ),
            boxShadow: isImage
                ? null
                : [
                    BoxShadow(
                      color: colors.shadow,
                      blurRadius: 18,
                      offset: const Offset(0, 8),
                    ),
                  ],
          ),
          child: _buildMessageContent(
            message: message,
            isIncoming: isIncoming,
            colors: colors,
          ),
        ),
      ),
    );
  }

  Widget _buildMessageContent({
    required Chat message,
    required bool isIncoming,
    required _PersonalChatPalette colors,
  }) {
    final type = message.type;
    final mediaUrl = message.mediaUrl;
    if (message.isDeleted) {
      return Text(
        'Message deleted',
        style: TextStyle(
          color: colors.muted,
          fontSize: 15,
          fontStyle: FontStyle.italic,
        ),
      );
    }
    if (type == "image" && mediaUrl.trim().isNotEmpty) {
      return ChatImageBubble(
        imageUrl: mediaUrl,
        width: message.mediaWidth,
        height: message.mediaHeight,
      );
    }

    if (type == "voice" && mediaUrl.trim().isNotEmpty) {
      return ChatVoiceBubble(
        mediaUrl: mediaUrl,
        mediaPath: message.mediaPath,
        isIncoming: isIncoming,
        durationSeconds: message.durationSeconds,
      );
    }

    if (type == "location" &&
        message.latitude != null &&
        message.longitude != null) {
      return ChatLocationBubble(
        latitude: message.latitude!,
        longitude: message.longitude!,
        isIncoming: isIncoming,
      );
    }

    if (type == "file" && mediaUrl.trim().isNotEmpty) {
      return ChatFileBubble(
        fileUrl: mediaUrl,
        fileName: "",
        isIncoming: isIncoming,
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ChatMessageText(
          text: message.message,
          style: TextStyle(
            color: isIncoming ? colors.incomingInk : colors.outgoingInk,
            fontSize: 16,
            height: 1.28,
            fontWeight: FontWeight.w500,
          ),
          linkColor: isIncoming ? colors.accent : const Color(0xFFBFE3FF),
        ),
        if (message.isEdited)
          Padding(
            padding: EdgeInsets.only(top: 3),
            child: Text(
              'Edited',
              style: TextStyle(
                color: isIncoming
                    ? colors.muted
                    : colors.outgoingInk.withValues(alpha: .72),
                fontSize: 11,
              ),
            ),
          ),
      ],
    );
  }

  void _showMessageActions(ChatController model, Chat message) {
    if (!model.canModifyMessage(message)) {
      return;
    }
    Get.bottomSheet(
      _ChatActionSheet(
        children: [
          if (message.type == 'text' && !message.isDeleted)
            _ChatActionTile(
              icon: Icons.edit_rounded,
              label: 'Edit message',
              onTap: () {
                Get.back();
                _showEditMessageDialog(model, message);
              },
            ),
          _ChatActionTile(
            icon: Icons.delete_outline_rounded,
            label: 'Delete message',
            isDestructive: true,
            onTap: () {
              Get.back();
              model.deleteMessage(message);
            },
          ),
        ],
      ),
    );
  }

  void _showEditMessageDialog(ChatController model, Chat message) {
    final controller = TextEditingController(text: message.message);
    Get.dialog(
      AlertDialog(
        title: const Text('Edit message'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLines: null,
        ),
        actions: [
          TextButton(onPressed: () => Get.back(), child: const Text('Cancel')),
          TextButton(
            onPressed: () {
              final text = controller.text.trim();
              Get.back();
              model.editMessage(message, text);
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  Widget _buildMessageRow(BuildContext context, ChatController model, int index,
      _PersonalChatPalette colors) {
    final message = model.chatList[index];
    final isIncoming = message.sender == model.hostUsername;
    var showDate = index == 0;

    if (index > 0) {
      final previous = model.chatList[index - 1].dateTime;
      final currentDate = DateTime(
        message.dateTime.year,
        message.dateTime.month,
        message.dateTime.day,
      );
      final previousDate = DateTime(
        previous.year,
        previous.month,
        previous.day,
      );
      showDate = !currentDate.isAtSameMomentAs(previousDate);
    }

    return VisibilityDetector(
      key: Key(
          'personal-chat-${message.documentId.isEmpty ? index : message.documentId}'),
      onVisibilityChanged: (visibility) {
        if (isIncoming &&
            visibility.visibleFraction >= .25 &&
            ModalRoute.of(context)?.isCurrent == true) {
          model.markMessageSeen(message);
        }
      },
      child: Column(
        children: [
          if (showDate) _buildDateSeparator(message.dateTime, colors),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisAlignment:
                  isIncoming ? MainAxisAlignment.start : MainAxisAlignment.end,
              children: [
                if (isIncoming) ...[
                  _buildAvatar(model.hostImage, size: 28, colors: colors),
                  const SizedBox(width: 6),
                ],
                Flexible(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: isIncoming
                        ? CrossAxisAlignment.start
                        : CrossAxisAlignment.end,
                    children: [
                      GestureDetector(
                        onLongPress: () => _showMessageActions(model, message),
                        child: _buildMessageBubble(
                          context: context,
                          message: message,
                          isIncoming: isIncoming,
                          colors: colors,
                        ),
                      ),
                      if (!isIncoming && !message.isDeleted)
                        Padding(
                          padding: const EdgeInsets.only(top: 3, right: 5),
                          child: Text(
                            message.seenBy.contains(
                                    model.hostUsername.trim().toLowerCase())
                                ? 'Seen'
                                : 'Sent',
                            style: TextStyle(
                              color: message.seenBy.contains(
                                      model.hostUsername.trim().toLowerCase())
                                  ? colors.accent
                                  : colors.muted,
                              fontSize: 10,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                if (isIncoming) const SizedBox(width: 34),
                if (!isIncoming) const SizedBox(width: 42),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final model = Get.put(ChatController());
    final colors = _PersonalChatPalette.of(context);
    return Scaffold(
      backgroundColor: colors.canvas,
      appBar: _buildHeader(model, colors),
      body: Column(
        children: [
          Expanded(
            child: Obx(
              () => _PersonalChatBackground(
                path: model.backgroundPath.value,
                colors: colors,
                child: ListView.builder(
                  controller: model.scrollController,
                  padding: const EdgeInsets.only(top: 10, bottom: 12),
                  itemCount: model.chatList.length,
                  itemBuilder: (context, index) =>
                      _buildMessageRow(context, model, index, colors),
                ),
              ),
            ),
          ),
          Obx(() => model.isHostBlocked.value
              ? _BlockedBanner(
                  name: model.host.value,
                  colors: colors,
                  onUnblock: model.isBlockBusy.value
                      ? null
                      : () => _confirmBlockToggle(model),
                )
              : ChatComposerWidget(model: model)),
        ],
      ),
    );
  }

  Future<void> _confirmBlockToggle(ChatController model) async {
    final blocking = !model.isHostBlocked.value;
    final name = model.host.value;
    final confirmed = await Get.dialog<bool>(AlertDialog(
      title: Text(translate(
              blocking ? 'chat_block.block_title' : 'chat_block.unblock_title')
          .replaceAll('{name}', name)),
      content: Text(translate(blocking
          ? 'chat_block.block_message'
          : 'chat_block.unblock_message')),
      actions: [
        TextButton(
          onPressed: () => Get.back(result: false),
          child: Text(translate('chat_block.cancel')),
        ),
        TextButton(
          onPressed: () => Get.back(result: true),
          child: Text(
              translate(blocking ? 'chat_block.block' : 'chat_block.unblock')),
        ),
      ],
    ));
    if (confirmed != true) return;
    final error = await model.toggleBlockHost();
    showToast(error ??
        translate(blocking ? 'chat_block.blocked' : 'chat_block.unblocked'));
  }
}

/// Shown instead of the composer while the other person is blocked.
class _BlockedBanner extends StatelessWidget {
  const _BlockedBanner({
    required this.name,
    required this.colors,
    required this.onUnblock,
  });

  final String name;
  final _PersonalChatPalette colors;
  final VoidCallback? onUnblock;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Container(
        width: double.infinity,
        color: colors.surface,
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
        child: Row(
          children: [
            Icon(Icons.block_rounded, color: colors.muted, size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                translate('chat_block.banner').replaceAll('{name}', name),
                style: TextStyle(color: colors.muted, fontSize: 13),
              ),
            ),
            TextButton(
              onPressed: onUnblock,
              child: Text(translate('chat_block.unblock')),
            ),
          ],
        ),
      ),
    );
  }
}

class _PersonalChatPalette {
  final bool isDark;
  final Color canvas;
  final Color surface;
  final Color ink;
  final Color muted;
  final Color accent;
  final Color sentBubble;
  final Color receivedBubble;
  final Color outgoingInk;
  final Color incomingInk;
  final Color dateChip;
  final Color border;
  final Color shadow;
  final Color cloud;

  const _PersonalChatPalette({
    required this.isDark,
    required this.canvas,
    required this.surface,
    required this.ink,
    required this.muted,
    required this.accent,
    required this.sentBubble,
    required this.receivedBubble,
    required this.outgoingInk,
    required this.incomingInk,
    required this.dateChip,
    required this.border,
    required this.shadow,
    required this.cloud,
  });

  factory _PersonalChatPalette.of(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return dark
        ? const _PersonalChatPalette(
            isDark: true,
            canvas: Color(0xFF101A2A),
            surface: Color(0xFF172438),
            ink: Color(0xFFEAF0F8),
            muted: Color(0xFFA9B6C8),
            accent: Color(0xFF8AB4F8),
            sentBubble: Color(0xFF245B9E),
            receivedBubble: Color(0xFF202F43),
            outgoingInk: Color(0xFFFFFFFF),
            incomingInk: Color(0xFFEAF0F8),
            dateChip: Color(0xFF24344A),
            border: Color(0xFF304158),
            shadow: Color(0x44000000),
            cloud: Color(0xFF33445C),
          )
        : const _PersonalChatPalette(
            isDark: false,
            canvas: Color(0xFFF3F6FB),
            surface: Color(0xFFFFFFFF),
            ink: Color(0xFF17243A),
            muted: Color(0xFF68778D),
            accent: Color(0xFF1677D2),
            sentBubble: Color(0xFF1769AA),
            receivedBubble: Color(0xFFFFFFFF),
            outgoingInk: Color(0xFFFFFFFF),
            incomingInk: Color(0xFF1B293D),
            dateChip: Color(0xFFE8EEF6),
            border: Color(0xFFDDE5EF),
            shadow: Color(0x160D2746),
            cloud: Color(0xFFDCE8F5),
          );
  }
}

class _PersonalChatBackground extends StatelessWidget {
  final String path;
  final _PersonalChatPalette colors;
  final Widget child;

  const _PersonalChatBackground({
    required this.path,
    required this.colors,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final hasPhoto = path.trim().isNotEmpty && File(path).existsSync();
    return Stack(
      fit: StackFit.expand,
      children: [
        if (hasPhoto)
          DecoratedBox(
            decoration: BoxDecoration(
              image: DecorationImage(
                image: FileImage(File(path)),
                fit: BoxFit.cover,
                colorFilter: ColorFilter.mode(
                  colors.isDark
                      ? const Color(0xA6101A2A)
                      : const Color(0xBFF3F6FB),
                  BlendMode.srcOver,
                ),
              ),
            ),
          )
        else
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: colors.isDark
                    ? const [
                        Color(0xFF111D2E),
                        Color(0xFF172438),
                        Color(0xFF101A2A),
                      ]
                    : const [
                        Color(0xFFEDF3FA),
                        Color(0xFFF8FAFD),
                        Color(0xFFE8EFF7),
                      ],
              ),
            ),
          ),
        if (!hasPhoto)
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(painter: _CloudPatternPainter(colors.cloud)),
            ),
          ),
        child,
      ],
    );
  }
}

class _CloudPatternPainter extends CustomPainter {
  final Color color;
  const _CloudPatternPainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color.withValues(alpha: .28);
    for (var row = 0; row < 6; row++) {
      final y = row * 170.0 + 55;
      for (var col = 0; col < 3; col++) {
        final x = col * 160.0 + (row.isEven ? 25 : 95);
        canvas.drawCircle(Offset(x, y), 34, paint);
        canvas.drawCircle(Offset(x + 31, y - 12), 43, paint);
        canvas.drawCircle(Offset(x + 67, y + 2), 30, paint);
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(x - 1, y - 5, 70, 36),
            const Radius.circular(18),
          ),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _CloudPatternPainter oldDelegate) =>
      oldDelegate.color != color;
}

class _ChatActionSheet extends StatelessWidget {
  final List<Widget> children;

  const _ChatActionSheet({required this.children});

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Container(
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surface,
          border: Border(
              top: BorderSide(
                  color: Theme.of(context).colorScheme.outlineVariant)),
          borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
        ),
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 16),
        child: Column(mainAxisSize: MainAxisSize.min, children: children),
      ),
    );
  }
}

class _ChatActionTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool isDestructive;

  const _ChatActionTile({
    required this.icon,
    required this.label,
    required this.onTap,
    this.isDestructive = false,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = isDestructive ? scheme.error : scheme.onSurface;
    return ListTile(
      leading: Icon(icon, color: color),
      title: Text(label, style: TextStyle(color: color)),
      onTap: onTap,
    );
  }
}

class _HeaderActionButton extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final VoidCallback? onPressed;
  final String? tooltip;

  const _HeaderActionButton({
    required this.icon,
    required this.iconColor,
    required this.onPressed,
    this.tooltip,
  });

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      constraints: const BoxConstraints.tightFor(width: 42, height: 42),
      padding: EdgeInsets.zero,
      onPressed: onPressed,
      icon: Container(
        width: 34,
        height: 34,
        decoration: BoxDecoration(
          color: Theme.of(context).brightness == Brightness.dark
              ? const Color(0xFF24344A)
              : const Color(0xFFEAF0F7),
          borderRadius: BorderRadius.circular(17),
        ),
        child: Icon(icon, color: iconColor, size: 22),
      ),
    );
  }
}
