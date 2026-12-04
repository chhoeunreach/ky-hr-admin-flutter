import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

class ChatMessageText extends StatefulWidget {
  final String text;
  final TextStyle style;
  final Color linkColor;

  const ChatMessageText({
    super.key,
    required this.text,
    required this.style,
    required this.linkColor,
  });

  @override
  State<ChatMessageText> createState() => _ChatMessageTextState();
}

class _ChatMessageTextState extends State<ChatMessageText> {
  final Map<String, TapGestureRecognizer> _recognizers = {};

  @override
  void didUpdateWidget(covariant ChatMessageText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text) _disposeRecognizers();
  }

  void _disposeRecognizers() {
    for (final recognizer in _recognizers.values) {
      recognizer.dispose();
    }
    _recognizers.clear();
  }

  TapGestureRecognizer _recognizerFor(String url) =>
      _recognizers.putIfAbsent(
        url,
        () => TapGestureRecognizer()
          ..onTap = () {
            final uri = Uri.tryParse(url);
            if (uri != null &&
                (uri.scheme == 'https' || uri.scheme == 'http') &&
                uri.host.isNotEmpty) {
              launchUrl(uri, mode: LaunchMode.externalApplication);
            }
          },
      );

  List<InlineSpan> _messageSpans() {
    final spans = <InlineSpan>[];
    final urlPattern = RegExp(r'https?://[^\s<>()]+', caseSensitive: false);
    var cursor = 0;
    for (final match in urlPattern.allMatches(widget.text)) {
      var urlEnd = match.end;
      while (urlEnd > match.start &&
          '.,;:!?'.contains(widget.text[urlEnd - 1])) {
        urlEnd--;
      }
      if (urlEnd <= match.start) continue;
      if (match.start > cursor) {
        spans.add(TextSpan(text: widget.text.substring(cursor, match.start)));
      }
      final url = widget.text.substring(match.start, urlEnd);
      spans.add(TextSpan(
        text: url,
        style: widget.style.copyWith(
          color: widget.linkColor,
          decoration: TextDecoration.underline,
          decorationColor: widget.linkColor.withValues(alpha: .75),
        ),
        recognizer: _recognizerFor(url),
      ));
      cursor = urlEnd;
    }
    if (cursor < widget.text.length) {
      spans.add(TextSpan(text: widget.text.substring(cursor)));
    }
    if (spans.isEmpty) spans.add(TextSpan(text: widget.text));
    return spans;
  }

  @override
  Widget build(BuildContext context) => RichText(
        text: TextSpan(style: widget.style, children: _messageSpans()),
      );

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }
}
