import 'dart:math' as math;
import 'dart:io';
import 'dart:ui';

import 'package:cnattendance/model/app_appearance_config.dart';
import 'package:cnattendance/theme/app_theme_mode.dart';
import 'package:cnattendance/theme/royal_colors.dart';
import 'package:cnattendance/theme/royal_blue_day_theme.dart';
import 'package:cnattendance/theme/enterprise_theme.dart';
import 'package:cnattendance/theme/theme_provider.dart';
import 'package:cnattendance/widgets/app_cached_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:provider/provider.dart';
import 'package:cnattendance/core/theme/app_colors.dart';

class PremiumBackground extends StatefulWidget {
  final Widget child;
  final String? imageBackground;

  /// Pins the original deep-navy backdrop regardless of the active theme so
  /// screens with fixed light foregrounds (e.g. the login form) stay readable.
  final bool brandBackdrop;

  const PremiumBackground({
    Key? key,
    required this.child,
    this.brandBackdrop = false,
    this.imageBackground,
  }) : super(key: key);

  @override
  State<PremiumBackground> createState() => _PremiumBackgroundState();
}

class _PremiumBackgroundState extends State<PremiumBackground> {
  static const _worldMapProvider = AssetImage('assets/images/world_map.png');

  // Fixed midpoint of the old perpetual animation: keeps the same look as a
  // single frame instead of repainting + re-blurring the whole screen at
  // 60fps forever, which was driving sustained high GPU/CPU usage and heat.
  static const double _staticProgress = 0.5;

  /// Set when the admin-delivered background fails to load so the screen
  /// falls back to the normal themed layers instead of a blank backdrop.
  bool _serverBackgroundFailed = false;
  String? _activeBackgroundUrl;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final theme = EnterpriseTheme.of(context);
    final customBackground = Provider.of<ThemeProvider?>(context, listen: false)
        ?.backgroundFor(theme.mode);
    if (!widget.brandBackdrop &&
        (widget.imageBackground != null || customBackground != null)) {
      return;
    }
    if (!theme.isKhmerHeritage && !theme.isRoyalBlueGold) {
      precacheImage(_worldMapProvider, context);
    }
  }

  Widget _imageBackground(Widget image) => Stack(
        children: [
          Positioned.fill(
            child: IgnorePointer(child: image),
          ),
          widget.child,
        ],
      );

  Widget _serverBackground(AppAppearanceConfig appearance) {
    final url = appearance.backgroundUrl!;
    final image = appearance.isSvgBackground
        ? SvgPicture.network(
            url,
            alignment: Alignment.center,
            fit: BoxFit.cover,
            excludeFromSemantics: true,
          )
        : AppCachedImage(
            url,
            alignment: Alignment.center,
            fit: BoxFit.cover,
            keepOldImageOnUrlChange: true,
            errorWidget: _ServerBackgroundFallback(
              onFailed: () {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted && !_serverBackgroundFailed) {
                    setState(() => _serverBackgroundFailed = true);
                  }
                });
              },
            ),
          );
    return _imageBackground(image);
  }

  @override
  Widget build(BuildContext context) {
    final enterprise = EnterpriseTheme.of(context);
    final appearance = context.watch<ThemeProvider?>()?.serverAppearance;
    if (_activeBackgroundUrl != appearance?.backgroundUrl) {
      _activeBackgroundUrl = appearance?.backgroundUrl;
      _serverBackgroundFailed = false;
    }
    // A screen-provided background is an explicit local choice. Keep it
    // scoped to that screen instead of allowing global appearance settings to
    // replace it (Home supplies this only for Day Mode).
    if (!widget.brandBackdrop && widget.imageBackground != null) {
      final asset = widget.imageBackground!;
      final image = asset.toLowerCase().endsWith('.svg')
          ? SvgPicture.asset(
              asset,
              alignment: Alignment.center,
              fit: BoxFit.cover,
              excludeFromSemantics: true,
            )
          : Image.asset(
              asset,
              alignment: Alignment.center,
              fit: BoxFit.cover,
              excludeFromSemantics: true,
              gaplessPlayback: true,
            );
      return _imageBackground(image);
    }
    if (!widget.brandBackdrop &&
        appearance != null &&
        appearance.hasCustomBackground &&
        !_serverBackgroundFailed) {
      return _serverBackground(appearance);
    }
    final customBackground =
        context.watch<ThemeProvider?>()?.backgroundFor(enterprise.mode);
    if (!widget.brandBackdrop && customBackground != null) {
      return _imageBackground(
        Image.file(
          File(customBackground),
          alignment: Alignment.center,
          fit: BoxFit.cover,
          excludeFromSemantics: true,
          gaplessPlayback: true,
        ),
      );
    }
    if (enterprise.isRoyalDay && !widget.brandBackdrop) {
      return Stack(
        children: [
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(gradient: enterprise.pageGradient),
                child: SvgPicture.asset(
                  '$royalDayAssets/backgrounds/dashboard_wave.svg',
                  alignment: Alignment.bottomCenter,
                  fit: BoxFit.fitWidth,
                  excludeFromSemantics: true,
                ),
              ),
            ),
          ),
          widget.child,
        ],
      );
    }
    final cleanDay = enterprise.mode == AppThemeMode.light &&
        (Provider.of<ThemeProvider?>(context)?.dayModeClean ?? true);
    final recipe = widget.brandBackdrop
        ? _PremiumBackgroundRecipe.branded
        : _PremiumBackgroundRecipe.forMode(enterprise.mode, cleanDay: cleanDay);
    return Stack(
      children: [
        RepaintBoundary(
          child: _AnimatedPremiumLayers(
            enterprise: enterprise,
            recipe: recipe,
            progress: _staticProgress,
          ),
        ),
        if (recipe.mapOpacity > 0)
          Positioned.fill(
            child: RepaintBoundary(
              child: Opacity(
                opacity: recipe.mapOpacity,
                child: Image(
                  image: _worldMapProvider,
                  fit: BoxFit.cover,
                  color: recipe.mapTint,
                  colorBlendMode: BlendMode.softLight,
                  filterQuality: FilterQuality.low,
                  gaplessPlayback: true,
                ),
              ),
            ),
          ),
        if (!enterprise.isRoyalBlueGold)
          Positioned.fill(child: _BlurEffectsLayer(recipe: recipe)),
        widget.child,
      ],
    );
  }
}

/// Reports a failed server-background load exactly once, then renders nothing.
class _ServerBackgroundFallback extends StatelessWidget {
  const _ServerBackgroundFallback({required this.onFailed});

  final VoidCallback onFailed;

  @override
  Widget build(BuildContext context) {
    onFailed();
    return const SizedBox.shrink();
  }
}

class EnterpriseBackground extends StatelessWidget {
  final Widget child;

  const EnterpriseBackground({Key? key, required this.child}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return PremiumBackground(child: child);
  }
}

class _AnimatedPremiumLayers extends StatelessWidget {
  final EnterpriseTheme enterprise;
  final _PremiumBackgroundRecipe recipe;
  final double progress;

  const _AnimatedPremiumLayers({
    required this.enterprise,
    required this.recipe,
    required this.progress,
  });

  @override
  Widget build(BuildContext context) {
    final begin = enterprise.isRoyalBlueGold
        ? Alignment.topCenter
        : Alignment.lerp(
            Alignment.topLeft,
            Alignment.topRight,
            progress,
          )!;
    final end = enterprise.isRoyalBlueGold
        ? Alignment.bottomCenter
        : Alignment.lerp(
            Alignment.bottomRight,
            Alignment.bottomLeft,
            progress,
          )!;
    final glowShift = (progress - 0.5) * 2;

    return Stack(
      children: [
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: enterprise.layout.background != null
                  ? enterprise.pageGradient
                  : LinearGradient(
                      begin: begin,
                      end: end,
                      colors: recipe.gradientColors,
                      stops: const [0, 0.34, 0.70, 1],
                    ),
            ),
          ),
        ),
        Positioned.fill(
          child: CustomPaint(
            painter: _GlowPainter(
              topLeft: recipe.topLeftGlow,
              topRight: recipe.topRightGlow,
              center: recipe.centerGlow,
              shift: glowShift,
            ),
          ),
        ),
        Positioned.fill(
          child: CustomPaint(
            painter: _ThemeDetailPainter(
              recipe: recipe,
              progress: progress,
            ),
          ),
        ),
        Positioned.fill(
          child: CustomPaint(
            painter: _CitySkylinePainter(
              color: recipe.skylineColor,
              accentColor: recipe.skylineAccentColor,
            ),
          ),
        ),
      ],
    );
  }
}

class _GlowPainter extends CustomPainter {
  final Color topLeft;
  final Color topRight;
  final Color center;
  final double shift;

  const _GlowPainter({
    required this.topLeft,
    required this.topRight,
    required this.center,
    required this.shift,
  });

  @override
  void paint(Canvas canvas, Size size) {
    void drawGlow(Offset centerPoint, double radius, Color color) {
      final rect = Rect.fromCircle(center: centerPoint, radius: radius);
      final paint = Paint()
        ..shader = RadialGradient(
          colors: [color, color.withValues(alpha: 0)],
        ).createShader(rect);
      canvas.drawCircle(centerPoint, radius, paint);
    }

    drawGlow(
      Offset(size.width * (0.14 + shift * 0.04), size.height * 0.12),
      size.shortestSide * 0.74,
      topLeft,
    );
    drawGlow(
      Offset(size.width * (0.88 - shift * 0.05), size.height * 0.18),
      size.shortestSide * 0.64,
      topRight,
    );
    drawGlow(
      Offset(size.width * (0.52 + shift * 0.03), size.height * 0.52),
      size.shortestSide * 0.76,
      center,
    );
  }

  @override
  bool shouldRepaint(covariant _GlowPainter oldDelegate) {
    return oldDelegate.topLeft != topLeft ||
        oldDelegate.topRight != topRight ||
        oldDelegate.center != center ||
        oldDelegate.shift != shift;
  }
}

class _ThemeDetailPainter extends CustomPainter {
  final _PremiumBackgroundRecipe recipe;
  final double progress;

  const _ThemeDetailPainter({
    required this.recipe,
    required this.progress,
  });

  @override
  void paint(Canvas canvas, Size size) {
    _drawWaves(canvas, size);
    _drawParticles(canvas, size);
    _drawModeDetails(canvas, size);
  }

  void _drawWaves(Canvas canvas, Size size) {
    final wavePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.3
      ..strokeCap = StrokeCap.round
      ..color = recipe.waveColor;
    final yBase = size.height * recipe.waveY;
    for (var i = 0; i < 7; i++) {
      final path = Path();
      final offset = (progress * size.width * 0.12) + (i * 18);
      path.moveTo(-40, yBase + i * 13);
      for (var x = -40.0; x <= size.width + 40; x += 36) {
        final t = (x + offset) / size.width;
        final y = yBase +
            i * 13 +
            (recipe.waveAmplitude *
                size.height *
                0.10 *
                (0.7 + i * 0.05) *
                (0.5 - (t - 0.5).abs()));
        path.quadraticBezierTo(
          x + 18,
          y - recipe.waveAmplitude * 22,
          x + 36,
          y,
        );
      }
      canvas.drawPath(
        path,
        wavePaint..color = recipe.waveColor.withValues(alpha: 0.18 + i * 0.022),
      );
    }
  }

  void _drawParticles(Canvas canvas, Size size) {
    for (var i = 0; i < recipe.particleCount; i++) {
      final x = ((i * 97) % 1000) / 1000 * size.width;
      final y = ((i * 151) % 1000) / 1000 * size.height;
      final radius = 1.2 + (i % 5) * 0.8;
      final paint = Paint()
        ..color = recipe.particleColor.withValues(alpha: 0.14 + (i % 4) * 0.04)
        ..style = PaintingStyle.fill;
      canvas.drawCircle(
        Offset(x + (progress - 0.5) * (i % 3) * 18, y),
        radius,
        paint,
      );
    }
  }

  void _drawModeDetails(Canvas canvas, Size size) {
    switch (recipe.detailStyle) {
      case _BackgroundDetailStyle.none:
        return;
      case _BackgroundDetailStyle.goldLines:
        _drawGoldLines(canvas, size);
        return;
      case _BackgroundDetailStyle.glassPanels:
        _drawGlassPanels(canvas, size);
        return;
      case _BackgroundDetailStyle.hex:
        _drawHex(canvas, size);
        return;
      case _BackgroundDetailStyle.leaves:
        _drawLeaves(canvas, size);
        return;
      case _BackgroundDetailStyle.flowers:
        _drawFlowers(canvas, size);
        return;
      case _BackgroundDetailStyle.bubbles:
        _drawBubbles(canvas, size);
        return;
    }
  }

  void _drawGoldLines(Canvas canvas, Size size) {
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..color = recipe.detailColor.withValues(alpha: 0.38);
    for (var i = 0; i < 5; i++) {
      final path = Path()
        ..moveTo(0, size.height * (0.62 + i * 0.035))
        ..cubicTo(
          size.width * 0.35,
          size.height * (0.44 + i * 0.02),
          size.width * 0.65,
          size.height * (0.88 - i * 0.025),
          size.width,
          size.height * (0.58 + i * 0.018),
        );
      canvas.drawPath(path, paint);
    }
  }

  void _drawGlassPanels(Canvas canvas, Size size) {
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1
      ..color = recipe.detailColor.withValues(alpha: 0.36);
    final fill = Paint()
      ..style = PaintingStyle.fill
      ..color = AppColors.white.withValues(alpha: 0.055);
    for (final rect in [
      Rect.fromLTWH(size.width * 0.60, size.height * 0.10, 92, 72),
      Rect.fromLTWH(size.width * 0.73, size.height * 0.42, 74, 110),
      Rect.fromLTWH(size.width * 0.14, size.height * 0.64, 92, 86),
    ]) {
      final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(16));
      canvas.drawRRect(rrect, fill);
      canvas.drawRRect(rrect, paint);
    }
  }

  void _drawHex(Canvas canvas, Size size) {
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = recipe.detailColor.withValues(alpha: 0.28);
    for (var row = 0; row < 5; row++) {
      for (var col = 0; col < 4; col++) {
        final center = Offset(
          size.width * 0.78 + col * 22,
          size.height * 0.58 + row * 20,
        );
        final path = Path();
        for (var i = 0; i < 6; i++) {
          final angle = 3.14159 / 3 * i;
          final p = Offset(
            center.dx + 10 * math.cos(angle),
            center.dy + 10 * math.sin(angle),
          );
          if (i == 0) {
            path.moveTo(p.dx, p.dy);
          } else {
            path.lineTo(p.dx, p.dy);
          }
        }
        path.close();
        canvas.drawPath(path, paint);
      }
    }
  }

  void _drawLeaves(Canvas canvas, Size size) {
    final paint = Paint()
      ..style = PaintingStyle.fill
      ..color = recipe.detailColor.withValues(alpha: 0.32);
    for (var i = 0; i < 9; i++) {
      final rect = Rect.fromCenter(
        center: Offset(
            size.width * (0.12 + i * 0.055), size.height * (0.82 - i * 0.025)),
        width: 20,
        height: 42,
      );
      canvas.save();
      canvas.translate(rect.center.dx, rect.center.dy);
      canvas.rotate(-0.8 + i * 0.18);
      canvas.drawOval(
          Rect.fromCenter(
              center: Offset.zero, width: rect.width, height: rect.height),
          paint);
      canvas.restore();
    }
  }

  void _drawFlowers(Canvas canvas, Size size) {
    final paint = Paint()
      ..style = PaintingStyle.fill
      ..color = recipe.detailColor.withValues(alpha: 0.18);
    for (var flower = 0; flower < 3; flower++) {
      final center = Offset(size.width * (0.76 + flower * 0.08),
          size.height * (0.74 + flower * 0.06));
      for (var i = 0; i < 8; i++) {
        canvas.save();
        canvas.translate(center.dx, center.dy);
        canvas.rotate(i * 0.785);
        canvas.drawOval(
            Rect.fromCenter(
                center: const Offset(0, -18), width: 18, height: 42),
            paint);
        canvas.restore();
      }
      canvas.drawCircle(center, 12,
          paint..color = recipe.detailColor.withValues(alpha: 0.26));
    }
  }

  void _drawBubbles(Canvas canvas, Size size) {
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = recipe.detailColor.withValues(alpha: 0.24);
    for (var i = 0; i < 12; i++) {
      canvas.drawCircle(
        Offset(size.width * ((i * 0.17) % 1),
            size.height * (0.18 + ((i * 0.11) % 0.62))),
        8 + (i % 5) * 6,
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _ThemeDetailPainter oldDelegate) {
    return oldDelegate.recipe != recipe || oldDelegate.progress != progress;
  }
}

class _CitySkylinePainter extends CustomPainter {
  final Color color;
  final Color accentColor;

  const _CitySkylinePainter({
    required this.color,
    required this.accentColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final baseY = size.height * 0.29;
    final paint = Paint()..style = PaintingStyle.fill;
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = accentColor.withValues(alpha: 0.32);

    final buildings = <Rect>[
      Rect.fromLTWH(size.width * 0.72, baseY + 22, 20, 96),
      Rect.fromLTWH(size.width * 0.76, baseY - 12, 28, 130),
      Rect.fromLTWH(size.width * 0.81, baseY + 8, 24, 110),
      Rect.fromLTWH(size.width * 0.86, baseY - 36, 34, 154),
      Rect.fromLTWH(size.width * 0.92, baseY + 18, 22, 100),
    ];

    for (final rect in buildings) {
      final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(3));
      canvas.drawRRect(rrect, paint..color = color);
      canvas.drawRRect(rrect, stroke);
      for (var y = rect.top + 14; y < rect.bottom - 8; y += 14) {
        canvas.drawLine(
          Offset(rect.left + 4, y),
          Offset(rect.right - 4, y),
          stroke..color = accentColor.withValues(alpha: 0.16),
        );
      }
    }

    final towerPath = Path()
      ..moveTo(size.width * 0.66, baseY + 118)
      ..lineTo(size.width * 0.70, baseY - 52)
      ..lineTo(size.width * 0.74, baseY + 118)
      ..close();
    canvas.drawPath(towerPath, paint..color = color.withValues(alpha: 0.75));
    canvas.drawPath(
        towerPath, stroke..color = accentColor.withValues(alpha: 0.26));
  }

  @override
  bool shouldRepaint(covariant _CitySkylinePainter oldDelegate) {
    return oldDelegate.color != color || oldDelegate.accentColor != accentColor;
  }
}

class _BlurEffectsLayer extends StatelessWidget {
  final _PremiumBackgroundRecipe recipe;

  const _BlurEffectsLayer({required this.recipe});

  @override
  Widget build(BuildContext context) {
    return BackdropFilter(
      filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              recipe.blurTop,
              Colors.transparent,
              recipe.blurBottom,
            ],
          ),
        ),
      ),
    );
  }
}

enum _BackgroundDetailStyle {
  none,
  goldLines,
  glassPanels,
  hex,
  leaves,
  flowers,
  bubbles,
}

class _PremiumBackgroundRecipe {
  final List<Color> gradientColors;
  final Color mapTint;
  final double mapOpacity;
  final Color topLeftGlow;
  final Color topRightGlow;
  final Color centerGlow;
  final Color waveColor;
  final double waveY;
  final double waveAmplitude;
  final Color particleColor;
  final int particleCount;
  final _BackgroundDetailStyle detailStyle;
  final Color detailColor;
  final Color skylineColor;
  final Color skylineAccentColor;
  final Color blurTop;
  final Color blurBottom;

  const _PremiumBackgroundRecipe({
    required this.gradientColors,
    required this.mapTint,
    required this.mapOpacity,
    required this.topLeftGlow,
    required this.topRightGlow,
    required this.centerGlow,
    required this.waveColor,
    required this.waveY,
    required this.waveAmplitude,
    required this.particleColor,
    required this.particleCount,
    required this.detailStyle,
    required this.detailColor,
    required this.skylineColor,
    required this.skylineAccentColor,
    required this.blurTop,
    required this.blurBottom,
  });

  static final _PremiumBackgroundRecipe branded = _recipe(
    colors: const [
      AppColors.customFF04122E,
      AppColors.customFF0B2F6B,
      AppColors.customFF1E5BB8,
      AppColors.customFFA8C8F0,
    ],
    mapTint: AppColors.customFF5EB1FF,
    mapOpacity: 0.12,
    glow: AppColors.customFF0066FF,
    accent: AppColors.customFF5EB1FF,
    wave: AppColors.customFF3D8BFF,
    detail: _BackgroundDetailStyle.bubbles,
    detailColor: AppColors.customFF7DD3FF,
    light: true,
  );

  static _PremiumBackgroundRecipe forMode(AppThemeMode mode,
      {bool cleanDay = true}) {
    switch (mode) {
      case AppThemeMode.light:
        if (cleanDay) {
          return _recipe(
            colors: const [
              Color(0xfff8fafc),
              Color(0xfff8fafc),
              Color(0xfff1f5f9),
              Color(0xfff1f5f9),
            ],
            mapTint: Colors.transparent,
            mapOpacity: 0.0,
            glow: Colors.transparent,
            accent: const Color(0xff2563eb),
            wave: Colors.transparent,
            detail: _BackgroundDetailStyle.none,
            detailColor: Colors.transparent,
            light: true,
          );
        }
        return _recipe(
          colors: const [
            Color(0xfff8fafc),
            Color(0xfff1f5f9),
            Color(0xffeef4fb),
            Color(0xffe2e8f0),
          ],
          mapTint: const Color(0xff2563eb),
          mapOpacity: 0.04,
          glow: const Color(0xffe0e7ff),
          accent: const Color(0xff2563eb),
          wave: AppColors.white,
          detail: _BackgroundDetailStyle.bubbles,
          detailColor: const Color(0xfff1f5f9),
          light: true,
        );
      case AppThemeMode.dark:
        return _recipe(
          colors: const [
            AppColors.customFF020617,
            AppColors.customFF06143A,
            AppColors.customFF020B25,
            AppColors.customFF01030A,
          ],
          mapTint: AppColors.customFF1D4ED8,
          mapOpacity: 0.12,
          glow: AppColors.customFF2563EB,
          accent: AppColors.customFF60A5FA,
          wave: AppColors.customFF2563EB,
          detail: _BackgroundDetailStyle.bubbles,
          detailColor: AppColors.customFF3B82F6,
        );
      case AppThemeMode.kyEnterprise:
        return _recipe(
          colors: const [
            AppColors.customFF03122F,
            AppColors.customFF062B66,
            AppColors.customFF031A43,
            AppColors.customFF010814,
          ],
          mapTint: AppColors.customFF0EA5FF,
          mapOpacity: 0.12,
          glow: AppColors.customFF0369FF,
          accent: AppColors.customFFFBBF24,
          wave: AppColors.customFFF59E0B,
          detail: _BackgroundDetailStyle.goldLines,
          detailColor: AppColors.customFFFBBF24,
        );
      case AppThemeMode.neoGlass:
        return _recipe(
          colors: const [
            AppColors.customFF160A3A,
            AppColors.customFF3B168F,
            AppColors.customFF11146C,
            AppColors.customFF09051F,
          ],
          mapTint: AppColors.customFFA78BFA,
          mapOpacity: 0.11,
          glow: AppColors.customFF7C3AED,
          accent: AppColors.customFF38BDF8,
          wave: AppColors.customFFA855F7,
          detail: _BackgroundDetailStyle.glassPanels,
          detailColor: AppColors.customFFC4B5FD,
        );
      case AppThemeMode.premiumGradient:
        return _recipe(
          colors: const [
            AppColors.customFF021A24,
            AppColors.customFF0E7490,
            AppColors.customFF1D4ED8,
            AppColors.customFF010E14,
          ],
          mapTint: AppColors.customFF00F5D4,
          mapOpacity: 0.16,
          glow: AppColors.customFF06B6D4,
          accent: AppColors.customFF00F5D4,
          wave: AppColors.customFF06B6D4,
          detail: _BackgroundDetailStyle.bubbles,
          detailColor: AppColors.customFF67E8F9,
        );
      case AppThemeMode.amoled:
        return _recipe(
          colors: const [
            AppColors.black,
            AppColors.customFF031407,
            AppColors.black,
            AppColors.black,
          ],
          mapTint: AppColors.successToken,
          mapOpacity: 0.12,
          glow: AppColors.customFF16A34A,
          accent: AppColors.customFF4ADE80,
          wave: AppColors.successToken,
          detail: _BackgroundDetailStyle.hex,
          detailColor: AppColors.successToken,
        );
      case AppThemeMode.sunset:
        return _recipe(
          colors: const [
            AppColors.customFFFFF7ED,
            AppColors.customFFFFD29F,
            AppColors.customFFFF8A1C,
            AppColors.customFFFFF1D6,
          ],
          mapTint: AppColors.customFFF97316,
          mapOpacity: 0.11,
          glow: AppColors.customFFFFEDD5,
          accent: AppColors.customFFFB923C,
          wave: AppColors.white,
          detail: _BackgroundDetailStyle.bubbles,
          detailColor: AppColors.customFFFFFBEB,
          light: true,
        );
      case AppThemeMode.oceanBlue:
        return _recipe(
          colors: const [
            AppColors.customFF021526,
            AppColors.customFF075985,
            AppColors.customFF0369A1,
            AppColors.customFF020617,
          ],
          mapTint: AppColors.customFF38BDF8,
          mapOpacity: 0.12,
          glow: AppColors.customFF0284C7,
          accent: AppColors.customFF22D3EE,
          wave: AppColors.customFF38BDF8,
          detail: _BackgroundDetailStyle.bubbles,
          detailColor: AppColors.customFF7DD3FC,
        );
      case AppThemeMode.forestGreen:
        return _recipe(
          colors: const [
            AppColors.customFF02140A,
            AppColors.emerald900,
            AppColors.customFF052E16,
            AppColors.customFF010704,
          ],
          mapTint: AppColors.successToken,
          mapOpacity: 0.12,
          glow: AppColors.customFF16A34A,
          accent: AppColors.customFF4ADE80,
          wave: AppColors.successToken,
          detail: _BackgroundDetailStyle.leaves,
          detailColor: AppColors.customFF4ADE80,
        );
      case AppThemeMode.royalPurple:
        return _recipe(
          colors: const [
            AppColors.customFF180733,
            AppColors.customFF4C1D95,
            AppColors.customFF2E1065,
            AppColors.customFF090018,
          ],
          mapTint: AppColors.customFFC084FC,
          mapOpacity: 0.12,
          glow: AppColors.customFF9333EA,
          accent: AppColors.customFFD946EF,
          wave: AppColors.customFFC084FC,
          detail: _BackgroundDetailStyle.bubbles,
          detailColor: AppColors.customFFD8B4FE,
        );
      case AppThemeMode.copperBrown:
        return _recipe(
          colors: const [
            AppColors.customFF170703,
            AppColors.customFF431407,
            AppColors.customFF7C2D12,
            AppColors.customFF090302,
          ],
          mapTint: AppColors.customFFF97316,
          mapOpacity: 0.11,
          glow: AppColors.customFFC2410C,
          accent: AppColors.customFFFDBA74,
          wave: AppColors.customFFFB923C,
          detail: _BackgroundDetailStyle.hex,
          detailColor: AppColors.customFFF97316,
        );
      case AppThemeMode.rosePink:
        return _recipe(
          colors: const [
            AppColors.customFF880E4F,
            AppColors.customFFC2185B,
            AppColors.materialPink,
            AppColors.customFFAD1457,
          ],
          mapTint: AppColors.customFFF8BBD0,
          mapOpacity: 0.12,
          glow: AppColors.materialPink,
          accent: AppColors.customFFFF80AB,
          wave: AppColors.customFFF8BBD0,
          detail: _BackgroundDetailStyle.flowers,
          detailColor: AppColors.customFFFF80AB,
        );
      case AppThemeMode.royalBlueDay:
      case AppThemeMode.royalBlueGoldKhmerDay:
      case AppThemeMode.royalBlueGold:
        return _recipe(
          colors: RoyalColors.background,
          mapTint: RoyalColors.skyBlue,
          mapOpacity: 0,
          glow: RoyalColors.electricBlue,
          accent: RoyalColors.gold,
          wave: RoyalColors.darkGold,
          detail: _BackgroundDetailStyle.flowers,
          detailColor: RoyalColors.gold,
        );
      case AppThemeMode.khmerHeritage:
        return _recipe(
          colors: const [
            AppColors.customFF611B35,
            AppColors.customFF390F24,
            AppColors.customFF2C0A1A,
            AppColors.customFF210814,
          ],
          mapTint: AppColors.customFFE3B877,
          mapOpacity: 0,
          glow: AppColors.customFF862B48,
          accent: AppColors.customFFEDC478,
          wave: AppColors.customFF943F58,
          detail: _BackgroundDetailStyle.flowers,
          detailColor: AppColors.customFFE3B877,
        );
    }
  }

  static _PremiumBackgroundRecipe _recipe({
    required List<Color> colors,
    required Color mapTint,
    required double mapOpacity,
    required Color glow,
    required Color accent,
    required Color wave,
    required _BackgroundDetailStyle detail,
    required Color detailColor,
    bool light = false,
  }) {
    return _PremiumBackgroundRecipe(
      gradientColors: colors,
      mapTint: mapTint,
      mapOpacity: mapOpacity,
      topLeftGlow: glow.withValues(alpha: light ? 0.30 : 0.22),
      topRightGlow: accent.withValues(alpha: light ? 0.28 : 0.20),
      centerGlow: wave.withValues(alpha: light ? 0.22 : 0.14),
      waveColor: wave,
      waveY: light ? 0.67 : 0.62,
      waveAmplitude: light ? 0.92 : 1.0,
      particleColor: accent,
      particleCount: light ? 18 : 28,
      detailStyle: detail,
      detailColor: detailColor,
      skylineColor: accent.withValues(alpha: light ? 0.08 : 0.10),
      skylineAccentColor: detailColor,
      blurTop: AppColors.white.withValues(alpha: light ? 0.10 : 0.02),
      blurBottom: AppColors.black.withValues(alpha: light ? 0.05 : 0.24),
    );
  }
}
