import 'package:cnattendance/services/app_cache_service.dart';
import 'package:cnattendance/theme/enterprise_theme.dart';
import 'package:cnattendance/utils/constant.dart';
import 'package:flutter/material.dart';
import 'package:flutter_translate/flutter_translate.dart';
import 'package:cnattendance/core/theme/app_colors.dart';

/// More-screen row that shows how much storage the media caches use and lets
/// the user clear images and/or videos.
class StorageCacheTile extends StatefulWidget {
  const StorageCacheTile({super.key});

  @override
  State<StorageCacheTile> createState() => _StorageCacheTileState();
}

class _StorageCacheTileState extends State<StorageCacheTile> {
  final AppCacheService _service = AppCacheService.instance;
  CacheBreakdown _breakdown = const CacheBreakdown(imageBytes: 0, videoBytes: 0);
  bool _measuring = true;
  bool _working = false;

  @override
  void initState() {
    super.initState();
    _measure();
  }

  Future<void> _measure() async {
    final breakdown = await _service.measure();
    if (!mounted) return;
    setState(() {
      _breakdown = breakdown;
      _measuring = false;
    });
  }

  Future<void> _clear({required bool images, required bool videos}) async {
    if (_working) return;
    final confirmed = await _confirmClear(all: images && videos);
    if (confirmed != true || !mounted) return;
    setState(() => _working = true);
    try {
      if (images && videos) {
        _breakdown = await _service.clearAll();
      } else if (images) {
        await _service.clearImages();
        _breakdown = await _service.measure();
      } else {
        await _service.clearVideos();
        _breakdown = await _service.measure();
      }
      if (mounted) {
        setState(() {});
        showToast(translate('more_screen.storage_cache_cleared'));
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<bool?> _confirmClear({required bool all}) {
    return showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final enterprise = EnterpriseTheme.of(dialogContext);
        return AlertDialog(
          backgroundColor: enterprise.surface,
          title: Row(
            children: [
              Icon(Icons.delete_sweep_rounded,
                  color: enterprise.primary, size: 22),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  translate('more_screen.storage_cache_confirm_title'),
                  style: TextStyle(color: enterprise.text, fontSize: 16),
                ),
              ),
            ],
          ),
          content: Text(
            translate(all
                ? 'more_screen.storage_cache_confirm_all'
                : 'more_screen.storage_cache_confirm_message'),
            style: TextStyle(color: enterprise.text, fontSize: 13),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(translate('server_status.cancel')),
            ),
            ElevatedButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(translate('server_status.confirm')),
            ),
          ],
        );
      },
    );
  }

  String get _totalLabel {
    if (_measuring) return translate('more_screen.storage_cache_calculating');
    return AppCacheService.formatBytes(_breakdown.totalBytes);
  }

  @override
  Widget build(BuildContext context) {
    final enterprise = EnterpriseTheme.of(context);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: _working ? null : _showDetails,
        child: EnterpriseGlass(
          radius: 14,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          glowOpacity: 0.07,
          child: Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(11),
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [enterprise.primary, enterprise.accent],
                  ),
                  border: Border.all(
                    color: AppColors.white.withValues(alpha: 0.24),
                  ),
                ),
                child: const Icon(Icons.storage_rounded,
                    color: AppColors.white, size: 18),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      translate('more_screen.storage_cache'),
                      style: TextStyle(
                        color: enterprise.text,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      _working
                          ? translate('more_screen.storage_cache_clearing')
                          : _totalLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: enterprise.mutedText,
                        fontSize: 11.5,
                      ),
                    ),
                  ],
                ),
              ),
              if (_working)
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else
                Icon(Icons.chevron_right_rounded,
                    color: enterprise.mutedText, size: 19),
            ],
          ),
        ),
      ),
    );
  }

  void _showDetails() {
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      backgroundColor: EnterpriseTheme.of(context).surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.only(
          topLeft: Radius.circular(20),
          topRight: Radius.circular(20),
        ),
      ),
      builder: (sheetContext) => _StorageCacheSheet(
        service: _service,
        breakdown: _breakdown,
        working: _working,
        onClear: _clear,
      ),
    );
  }
}

class _StorageCacheSheet extends StatelessWidget {
  const _StorageCacheSheet({
    required this.service,
    required this.breakdown,
    required this.working,
    required this.onClear,
  });

  final AppCacheService service;
  final CacheBreakdown breakdown;
  final bool working;
  final Future<void> Function({required bool images, required bool videos})
      onClear;

  @override
  Widget build(BuildContext context) {
    final enterprise = EnterpriseTheme.of(context);

    Widget row({
      required IconData icon,
      required String label,
      required int bytes,
      required VoidCallback onClear,
    }) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: Row(
          children: [
            Icon(icon, color: enterprise.primary, size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                label,
                style: TextStyle(color: enterprise.text, fontSize: 14),
              ),
            ),
            Text(
              AppCacheService.formatBytes(bytes),
              style: TextStyle(color: enterprise.mutedText, fontSize: 13),
            ),
            const SizedBox(width: 8),
            TextButton(
              onPressed: working ? null : onClear,
              child: Text(translate('more_screen.storage_cache_clear')),
            ),
          ],
        ),
      );
    }

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 18, 16, 4),
              child: Row(
                children: [
                  Icon(Icons.storage_rounded,
                      color: enterprise.primary, size: 22),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      translate('more_screen.storage_cache'),
                      style: TextStyle(
                        color: enterprise.text,
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed:
                        working ? null : () => Navigator.of(context).pop(),
                    icon: Icon(Icons.close_rounded,
                        color: enterprise.mutedText, size: 20),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: Text(
                translate('more_screen.storage_cache_policy'),
                style: TextStyle(
                  color: enterprise.mutedText,
                  fontSize: 11.5,
                ),
              ),
            ),
            row(
              icon: Icons.image_rounded,
              label: translate('more_screen.storage_cache_images'),
              bytes: breakdown.imageBytes,
              onClear: () => onClear(images: true, videos: false),
            ),
            row(
              icon: Icons.movie_rounded,
              label: translate('more_screen.storage_cache_videos'),
              bytes: breakdown.videoBytes,
              onClear: () => onClear(images: false, videos: true),
            ),
            const Divider(height: 20, indent: 16, endIndent: 16),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      translate('more_screen.storage_cache_total'),
                      style: TextStyle(
                        color: enterprise.text,
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  Text(
                    AppCacheService.formatBytes(breakdown.totalBytes),
                    style: TextStyle(
                      color: enterprise.text,
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: ElevatedButton.icon(
                onPressed: working
                    ? null
                    : () => onClear(images: true, videos: true),
                icon: const Icon(Icons.delete_sweep_rounded, size: 18),
                label: Text(translate('more_screen.storage_cache_clear_all')),
              ),
            ),
            if (working)
              const Padding(
                padding: EdgeInsets.all(12),
                child: Center(
                  child: SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
