import 'dart:async';

import 'package:cnattendance/services/app_cache_service.dart';
import 'package:cnattendance/features/community/video_cache.dart';
import 'package:cnattendance/features/community/community_media.dart';
import 'package:cnattendance/theme/enterprise_theme.dart';
import 'package:cnattendance/utils/constant.dart';
import 'package:flutter/foundation.dart' show setEquals;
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
  CacheBreakdown _breakdown =
      const CacheBreakdown(imageBytes: 0, videoBytes: 0);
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
        onCacheChanged: _measure,
      ),
    );
  }
}

class _StorageCacheSheet extends StatefulWidget {
  const _StorageCacheSheet({
    required this.service,
    required this.breakdown,
    required this.working,
    required this.onClear,
    required this.onCacheChanged,
  });

  final AppCacheService service;
  final CacheBreakdown breakdown;
  final bool working;
  final Future<void> Function({required bool images, required bool videos})
      onClear;
  final VoidCallback onCacheChanged;

  @override
  State<_StorageCacheSheet> createState() => _StorageCacheSheetState();
}

class _StorageCacheSheetState extends State<_StorageCacheSheet> {
  late CacheBreakdown _breakdown = widget.breakdown;
  bool _working = false;

  bool get _isWorking => _working || widget.working;

  Future<void> _refresh() async {
    final breakdown = await widget.service.measure();
    if (!mounted) return;
    setState(() => _breakdown = breakdown);
    widget.onCacheChanged();
  }

  Future<void> _clear({required bool images, required bool videos}) async {
    if (_isWorking) return;
    setState(() => _working = true);
    try {
      await widget.onClear(images: images, videos: videos);
      await _refresh();
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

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
              onPressed: _isWorking ? null : onClear,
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
                        _isWorking ? null : () => Navigator.of(context).pop(),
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
              bytes: _breakdown.imageBytes,
              onClear: () => _clear(images: true, videos: false),
            ),
            row(
              icon: Icons.movie_rounded,
              label: translate('more_screen.storage_cache_videos'),
              bytes: _breakdown.videoBytes,
              onClear: () => _clear(images: false, videos: true),
            ),
            _OfflineVideoList(
                service: widget.service,
                working: _isWorking,
                onCacheChanged: _refresh),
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
                    AppCacheService.formatBytes(_breakdown.totalBytes),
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
                onPressed: _isWorking
                    ? null
                    : () => _clear(images: true, videos: true),
                icon: const Icon(Icons.delete_sweep_rounded, size: 18),
                label: Text(translate('more_screen.storage_cache_clear_all')),
              ),
            ),
            if (_isWorking)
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

class _OfflineVideoList extends StatefulWidget {
  const _OfflineVideoList({
    required this.service,
    required this.working,
    required this.onCacheChanged,
  });

  final AppCacheService service;
  final bool working;
  final VoidCallback onCacheChanged;

  @override
  State<_OfflineVideoList> createState() => _OfflineVideoListState();
}

class _OfflineVideoListState extends State<_OfflineVideoList> {
  List<OfflineVideoRecord> _videos = const [];
  bool _loading = true;
  Set<String> _readyVideoIds = const {};
  Timer? _reloadTimer;
  int _reloadRequest = 0;

  @override
  void initState() {
    super.initState();
    _readyVideoIds = _currentReadyVideoIds;
    widget.service.offlineVideoProgress.addListener(_onOfflineProgress);
    _reload();
  }

  @override
  void dispose() {
    widget.service.offlineVideoProgress.removeListener(_onOfflineProgress);
    _reloadTimer?.cancel();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant _OfflineVideoList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.service != widget.service) {
      oldWidget.service.offlineVideoProgress.removeListener(_onOfflineProgress);
      _reloadTimer?.cancel();
      _readyVideoIds = _currentReadyVideoIds;
      widget.service.offlineVideoProgress.addListener(_onOfflineProgress);
      _reload();
    }
    if (oldWidget.working && !widget.working) _reload();
  }

  Set<String> get _currentReadyVideoIds => {
        for (final entry in widget.service.offlineVideoProgress.value.entries)
          if (entry.value.ready) entry.key,
      };

  void _onOfflineProgress() {
    final readyIds = _currentReadyVideoIds;
    if (setEquals(readyIds, _readyVideoIds)) return;
    _readyVideoIds = readyIds;
    _reloadTimer?.cancel();
    _reloadTimer = Timer(const Duration(milliseconds: 100), () {
      _reload();
      widget.onCacheChanged();
    });
  }

  Future<void> _reload() async {
    final request = ++_reloadRequest;
    final videos = await widget.service.offlineVideos();
    if (!mounted || request != _reloadRequest) return;
    setState(() {
      _videos = videos;
      _loading = false;
    });
  }

  Future<void> _delete(OfflineVideoRecord video) async {
    final shouldDelete = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(translate('more_screen.video_cache_remove_title')),
        content: Text(translate('more_screen.video_cache_remove_message')),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(translate('server_status.cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(translate('more_screen.video_cache_remove')),
          ),
        ],
      ),
    );
    if (shouldDelete != true) return;
    await widget.service.deleteOfflineVideo(video.id);
    widget.onCacheChanged();
    await _reload();
  }

  Future<void> _play(OfflineVideoRecord video) async {
    if (!video.ready) return;
    await Navigator.of(context, rootNavigator: true).push<void>(
      MaterialPageRoute<void>(
        builder: (context) => Scaffold(
          backgroundColor: AppColors.black,
          appBar: AppBar(
            title:
                Text(video.title, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          body: Center(
            child: CommunityMedia(
              type: 'video',
              url: video.source.toString(),
              autoPlay: true,
              useVideoCache: true,
              loopVideo: false,
              rememberPlayback: false,
              allowFullscreen: true,
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.all(12),
        child: Center(
            child: SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2))),
      );
    }
    if (_videos.isEmpty) return const SizedBox.shrink();
    final enterprise = EnterpriseTheme.of(context);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 190),
      child: ListView.builder(
        shrinkWrap: true,
        itemCount: _videos.length,
        itemBuilder: (context, index) {
          final video = _videos[index];
          final downloadState = translate(video.ready
              ? 'more_screen.video_ready_offline'
              : 'more_screen.video_cache_partial');
          return ListTile(
            dense: true,
            onTap: video.ready ? () => _play(video) : null,
            leading: Icon(
              video.ready
                  ? Icons.offline_pin_rounded
                  : Icons.downloading_rounded,
              color: video.ready ? enterprise.primary : enterprise.mutedText,
              size: 21,
            ),
            title: Text(video.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: enterprise.text, fontSize: 12.5)),
            subtitle: Text(
              '$downloadState · ${AppCacheService.formatBytes(video.bytes)}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: enterprise.mutedText, fontSize: 10.5),
            ),
            trailing: IconButton(
              tooltip: translate('more_screen.video_cache_remove'),
              visualDensity: VisualDensity.compact,
              onPressed: widget.working ? null : () => _delete(video),
              icon: Icon(Icons.delete_outline_rounded,
                  color: enterprise.mutedText, size: 19),
            ),
          );
        },
      ),
    );
  }
}
