import 'package:flutter/material.dart';

const _chatEmojis = <String>[
  '😀', '😃', '😄', '😁', '😆', '😅', '😂',
  '🙂', '🙃', '😉', '😊', '😍', '🥰', '😘',
  '😎', '🤩', '🥳', '🤗', '🤔', '😴', '😭',
  '😡', '👍', '👎', '👏', '🙌', '🙏', '💪',
  '❤️', '🧡', '💛', '💚', '💙', '✨', '🎉',
  '🔥', '💯', '✅', '🎂', '☕', '🌹', '👋',
];

Future<void> showChatEmojiPicker(
  BuildContext context,
  TextEditingController controller,
) {
  final colors = Theme.of(context).colorScheme;
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: colors.surface,
    showDragHandle: true,
    builder: (sheetContext) => SafeArea(
      child: SizedBox(
        height: 300,
        child: GridView.count(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
          crossAxisCount: 7,
          children: [
            for (final emoji in _chatEmojis)
              InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () {
                  _insertEmoji(controller, emoji);
                  Navigator.of(sheetContext).pop();
                },
                child: Center(
                  child: Text(emoji, style: const TextStyle(fontSize: 26)),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

void _insertEmoji(TextEditingController controller, String emoji) {
  final value = controller.value;
  final selection = value.selection;
  final start = selection.isValid ? selection.start : value.text.length;
  final end = selection.isValid ? selection.end : value.text.length;
  final text = value.text.replaceRange(start, end, emoji);
  final cursor = start + emoji.length;
  controller.value = TextEditingValue(
    text: text,
    selection: TextSelection.collapsed(offset: cursor),
  );
}
