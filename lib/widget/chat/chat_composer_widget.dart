import 'package:cnattendance/provider/chatcontroller.dart';
import 'package:cnattendance/widget/chat/chat_emoji_picker.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:cnattendance/core/theme/app_colors.dart';

class ChatComposerWidget extends StatelessWidget {
  final ChatController model;

  const ChatComposerWidget({
    super.key,
    required this.model,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Obx(
      () => Container(
        color: colors.surface,
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 12),
        child: SafeArea(
          top: false,
          child: model.isRecording.value || model.hasPendingVoiceRecording.value
              ? _RecordingControls(model: model, dark: dark)
              : _MessageControls(model: model, dark: dark),
        ),
      ),
    );
  }
}

class _MessageControls extends StatelessWidget {
  final ChatController model;
  final bool dark;

  const _MessageControls({required this.model, required this.dark});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Obx(
      () => Row(
        children: [
          _ComposerAttachmentMenu(
            model: model,
            color: colors.primary,
            backgroundColor:
                dark ? const Color(0xFF24344A) : const Color(0xFFEAF0F7),
          ),
          const SizedBox(width: 6),
          _ComposerIconButton(
            icon: Icons.photo_camera_rounded,
            onPressed: model.isUploading.value ? null : model.pickAndSendPhoto,
            color: colors.primary,
            backgroundColor:
                dark ? const Color(0xFF24344A) : const Color(0xFFEAF0F7),
          ),
          const SizedBox(width: 6),
          _ComposerIconButton(
            icon: Icons.mic_rounded,
            onPressed:
                model.isUploading.value ? null : model.startVoiceRecording,
            color: colors.primary,
            backgroundColor:
                dark ? const Color(0xFF24344A) : const Color(0xFFEAF0F7),
          ),
          const SizedBox(width: 6),
          _ComposerIconButton(
            icon: Icons.location_on_rounded,
            onPressed:
                model.isUploading.value ? null : model.sendCurrentLocation,
            color: colors.primary,
            backgroundColor:
                dark ? const Color(0xFF24344A) : const Color(0xFFEAF0F7),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: TextFormField(
              autofocus: false,
              maxLines: 4,
              minLines: 1,
              keyboardType: TextInputType.multiline,
              style: TextStyle(color: colors.onSurface, fontSize: 16),
              controller: model.chatController,
              cursorColor: AppColors.customFF0084FF,
              decoration: InputDecoration(
                hintText: 'Message...',
                hintStyle: TextStyle(
                  color: colors.onSurface.withValues(alpha: .55),
                  fontSize: 16,
                ),
                suffixIcon: IconButton(
                  tooltip: 'Add emoji',
                  onPressed: () => showChatEmojiPicker(
                    context,
                    model.chatController,
                  ),
                  icon: Icon(
                    Icons.sentiment_satisfied_alt_rounded,
                    color: colors.onSurface.withValues(alpha: .65),
                    size: 25,
                  ),
                ),
                suffixIconConstraints: const BoxConstraints(
                  minWidth: 48,
                  minHeight: 44,
                ),
                border: OutlineInputBorder(
                  borderSide: BorderSide(color: colors.outlineVariant),
                  borderRadius: BorderRadius.circular(24),
                ),
                enabledBorder: OutlineInputBorder(
                  borderSide: BorderSide(color: colors.outlineVariant),
                  borderRadius: BorderRadius.circular(24),
                ),
                focusedBorder: OutlineInputBorder(
                  borderSide: BorderSide(color: colors.primary, width: 1.2),
                  borderRadius: BorderRadius.circular(24),
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
                filled: true,
                fillColor:
                    dark ? const Color(0xFF1C2A3E) : const Color(0xFFF2F5F9),
              ),
            ),
          ),
          const SizedBox(width: 8),
          _SendButton(
            isLoading: model.isUploading.value,
            onPressed: model.isUploading.value
                ? null
                : () {
                    if (model.chatController.text.trim().isNotEmpty) {
                      model.sendMessage(model.chatController.text.trim());
                    }
                  },
          ),
        ],
      ),
    );
  }
}

class _ComposerAttachmentMenu extends StatelessWidget {
  final ChatController model;
  final Color color;
  final Color backgroundColor;

  const _ComposerAttachmentMenu({
    required this.model,
    required this.color,
    required this.backgroundColor,
  });

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      tooltip: 'Attachments',
      enabled: !model.isUploading.value,
      color: Theme.of(context).colorScheme.surface,
      onSelected: (action) {
        if (action == 'file') {
          model.pickAndSendFile();
        } else if (action == 'tracking') {
          model.sendActiveTrackingLink();
        }
      },
      itemBuilder: (context) => const [
        PopupMenuItem(
          value: 'file',
          child: ListTile(
            dense: true,
            leading: Icon(Icons.insert_drive_file_outlined),
            title: Text('File'),
          ),
        ),
        PopupMenuItem(
          value: 'tracking',
          child: ListTile(
            dense: true,
            leading: Icon(Icons.local_shipping_outlined),
            title: Text('Live tracking link'),
          ),
        ),
      ],
      child: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: model.isUploading.value
              ? backgroundColor.withValues(alpha: .65)
              : backgroundColor,
          shape: BoxShape.circle,
        ),
        child: Icon(
          Icons.attach_file_rounded,
          color: model.isUploading.value
              ? color.withValues(alpha: .45)
              : color,
          size: 22,
        ),
      ),
    );
  }
}

class _RecordingControls extends StatelessWidget {
  final ChatController model;
  final bool dark;

  const _RecordingControls({required this.model, required this.dark});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Obx(
      () => Row(
        children: [
          _ComposerIconButton(
            icon: Icons.close_rounded,
            color: AppColors.dangerToken,
            backgroundColor: dark ? const Color(0xFF402A32) : const Color(0xFFFCEBEC),
            onPressed:
                model.isUploading.value ? null : model.cancelVoiceRecording,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Container(
              height: 46,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
              color: dark ? const Color(0xFF1C2A3E) : const Color(0xFFF2F5F9),
                borderRadius: BorderRadius.circular(24),
              border: Border.all(color: colors.outlineVariant),
              ),
              child: Row(
                children: [
                  Icon(
                    model.isRecording.value ? Icons.mic : Icons.check_circle,
                    color: AppColors.dangerToken,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    _formatDuration(model.recordingSeconds.value),
                    style: TextStyle(
                      color: colors.onSurface,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const Spacer(),
                  if (model.isRecording.value)
                    IconButton(
                      constraints:
                          const BoxConstraints.tightFor(width: 34, height: 34),
                      padding: EdgeInsets.zero,
                      onPressed: model.isUploading.value
                          ? null
                          : model.stopVoiceRecording,
                      icon: const Icon(
                        Icons.stop_circle,
                        color: AppColors.dangerToken,
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          _SendButton(
            isLoading: model.isUploading.value,
            onPressed:
                model.isUploading.value ? null : model.sendVoiceRecording,
          ),
        ],
      ),
    );
  }

  String _formatDuration(int totalSeconds) {
    final minutes = totalSeconds ~/ 60;
    final seconds = totalSeconds % 60;
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }
}

class _ComposerIconButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback? onPressed;
  final Color color;
  final Color backgroundColor;

  const _ComposerIconButton({
    required this.icon,
    required this.onPressed,
    this.color = AppColors.customFF48A7FF,
    this.backgroundColor = AppColors.customFF102246,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: onPressed,
      child: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: backgroundColor,
          shape: BoxShape.circle,
        ),
        child: Icon(
          icon,
          color: onPressed == null ? colors.onSurface.withValues(alpha: .35) : color,
          size: 22,
        ),
      ),
    );
  }
}

class _SendButton extends StatelessWidget {
  final bool isLoading;
  final VoidCallback? onPressed;

  const _SendButton({
    required this.isLoading,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(21),
      onTap: onPressed,
      child: Container(
        width: 42,
        height: 42,
        decoration: BoxDecoration(
          color: onPressed == null && !isLoading
              ? colors.primary.withValues(alpha: .55)
              : colors.primary,
          shape: BoxShape.circle,
          boxShadow: [
            BoxShadow(
              color: colors.primary.withValues(alpha: .28),
              blurRadius: 16,
              offset: Offset(0, 6),
            ),
          ],
        ),
        child: Center(
          child: isLoading
              ? SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: colors.onPrimary,
                  ),
                )
              : Icon(Icons.send_rounded,
                  color: colors.onPrimary, size: 21),
        ),
      ),
    );
  }
}
