import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

/// App-wide cached image widget.
///
/// Replaces ad-hoc `Image.network` / `NetworkImage` usage so every remote
/// image gets disk caching (via `DefaultCacheManager`), a consistent
/// placeholder/error treatment, and a decode width capped to the laid-out
/// size to bound memory.
class AppCachedImage extends StatelessWidget {
  const AppCachedImage(
    this.url, {
    super.key,
    this.width,
    this.height,
    this.fit = BoxFit.cover,
    this.alignment = Alignment.center,
    this.borderRadius,
    this.memCacheWidth,
    this.color,
    this.colorBlendMode,
    this.placeholder,
    this.errorWidget,
    this.fadeInDuration = const Duration(milliseconds: 200),
    this.keepOldImageOnUrlChange = true,
    this.semanticLabel,
    this.headers,
  });

  /// Remote URL. Empty/null shows the error state without a network call.
  final String? url;
  final double? width;
  final double? height;
  final BoxFit fit;
  final Alignment alignment;
  final BorderRadius? borderRadius;

  /// Overrides the automatic decode-width cap (physical pixels).
  final int? memCacheWidth;
  final Color? color;
  final BlendMode? colorBlendMode;
  final Widget? placeholder;
  final Widget? errorWidget;
  final Duration fadeInDuration;
  final bool keepOldImageOnUrlChange;
  final String? semanticLabel;
  final Map<String, String>? headers;

  int? _resolvedMemCacheWidth(BuildContext context) {
    if (memCacheWidth != null) return memCacheWidth;
    final logicalWidth = width ?? MediaQuery.sizeOf(context).width;
    if (logicalWidth <= 0) return null;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    // Cap at 2048 physical pixels: beyond that the visual gain is nil but the
    // decode cost keeps growing.
    return (logicalWidth * dpr).round().clamp(1, 2048);
  }

  Widget _fallback(BuildContext context) {
    if (errorWidget != null) return errorWidget!;
    return _PlainBox(
      width: width,
      height: height,
      child: Icon(
        Icons.broken_image_outlined,
        size: 22,
        color: Theme.of(context).colorScheme.outline,
      ),
    );
  }

  Widget _loading(BuildContext context) {
    if (placeholder != null) return placeholder!;
    return _PlainBox(
      width: width,
      height: height,
      child: const SizedBox(
        width: 18,
        height: 18,
        child: CircularProgressIndicator(strokeWidth: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasUrl = url != null && url!.trim().isNotEmpty;
    final Widget image;
    if (hasUrl) {
      image = CachedNetworkImage(
        imageUrl: url!,
        width: width,
        height: height,
        fit: fit,
        alignment: alignment,
        color: color,
        colorBlendMode: colorBlendMode,
        memCacheWidth: _resolvedMemCacheWidth(context),
        fadeInDuration: fadeInDuration,
        fadeOutDuration: const Duration(milliseconds: 100),
        useOldImageOnUrlChange: keepOldImageOnUrlChange,
        httpHeaders: headers,
        placeholder: (_, __) => _loading(context),
        errorWidget: (_, __, ___) => _fallback(context),
      );
    } else {
      image = _fallback(context);
    }

    final label = semanticLabel;
    final child = label != null
        ? Semantics(image: true, label: label, child: image)
        : image;

    final radius = borderRadius;
    if (radius == null) return child;
    return ClipRRect(borderRadius: radius, child: child);
  }
}

class _PlainBox extends StatelessWidget {
  const _PlainBox({this.width, this.height, required this.child});

  final double? width;
  final double? height;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: height,
      alignment: Alignment.center,
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: child,
    );
  }
}
