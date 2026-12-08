import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import 'community_strings.dart';

class FlashSlideshow extends StatefulWidget {
  const FlashSlideshow({
    super.key,
    required this.images,
    this.maxImageHeight = 240,
  });

  final List<Uri> images;
  final double maxImageHeight;

  @override
  State<FlashSlideshow> createState() => _FlashSlideshowState();
}

class _FlashSlideshowState extends State<FlashSlideshow> {
  Timer? _timer;
  bool? _playing;
  int _index = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _playing ??= !MediaQuery.disableAnimationsOf(context);
    _syncTimer();
  }

  void _syncTimer() {
    _timer?.cancel();
    if (_playing == true &&
        widget.images.length > 1 &&
        TickerMode.valuesOf(context).enabled) {
      _timer = Timer.periodic(const Duration(seconds: 5), (_) => _advance(1));
    }
  }

  @override
  void didUpdateWidget(covariant FlashSlideshow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.images.length != widget.images.length) {
      final count = widget.images.length;
      _index = count == 0 ? 0 : _index.clamp(0, count - 1);
      _syncTimer();
    }
  }

  void _advance(int offset, {bool manual = false}) {
    if (widget.images.isEmpty) return;
    setState(() {
      _index = (_index + offset) % widget.images.length;
      if (manual) _playing = false;
    });
    if (manual) _syncTimer();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final count = widget.images.length;
    if (count == 0) {
      return Text(communityText('Media unavailable'));
    }
    final playing = _playing == true;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: widget.maxImageHeight),
            child: AspectRatio(
              aspectRatio: 4 / 3,
              child: ColoredBox(
                color: colors.surfaceContainerHighest,
                child: CachedNetworkImage(
                  imageUrl: widget.images[_index].toString(),
                  fit: BoxFit.contain,
                  placeholder: (_, __) =>
                      const Center(child: CircularProgressIndicator()),
                  errorWidget: (_, __, ___) => Center(
                    child: Text(
                      communityText('Image could not be loaded.'),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        if (count > 1)
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                tooltip: communityText('Previous slide'),
                onPressed: () => _advance(-1, manual: true),
                icon: const Icon(Icons.chevron_left),
              ),
              Flexible(
                child: Text(
                  '${_index + 1} / $count',
                  textAlign: TextAlign.center,
                ),
              ),
              IconButton(
                tooltip: communityText('Next slide'),
                onPressed: () => _advance(1, manual: true),
                icon: const Icon(Icons.chevron_right),
              ),
              IconButton(
                tooltip: communityText(
                  playing ? 'Pause slideshow' : 'Play slideshow',
                ),
                onPressed: () {
                  setState(() => _playing = !playing);
                  _syncTimer();
                },
                icon: Icon(playing ? Icons.pause : Icons.play_arrow),
              ),
            ],
          ),
      ],
    );
  }
}
