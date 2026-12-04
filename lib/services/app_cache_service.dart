import 'package:cnattendance/features/community/video_cache.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:path_provider/path_provider.dart';
import 'dart:io';

/// Aggregate sizes of every on-device media cache the app owns.
class CacheBreakdown {
  const CacheBreakdown({required this.imageBytes, required this.videoBytes});

  final int imageBytes;
  final int videoBytes;

  int get totalBytes => imageBytes + videoBytes;
}

/// Single entry point for measuring and clearing the app's caches.
///
/// Covers the image disk cache used by [CachedNetworkImage]
/// (`DefaultCacheManager`), its in-memory counterpart, and the community HLS
/// video cache. Every failure degrades to "0 bytes / no-op" so cache hygiene
/// can never break the UI.
class AppCacheService {
  AppCacheService({CommunityVideoCache? videoCache})
      : _videoCache = videoCache ?? CommunityVideoCache.instance;

  static final AppCacheService instance = AppCacheService();

  final CommunityVideoCache _videoCache;

  static const String _imageCacheDirName = DefaultCacheManager.key;

  /// Current usage split by cache type.
  Future<CacheBreakdown> measure() async {
    final results = await Future.wait([_imageBytes(), _videoBytes()]);
    return CacheBreakdown(imageBytes: results[0], videoBytes: results[1]);
  }

  /// Deletes downloaded images from disk and evicts decoded images from
  /// memory. The next image display re-downloads.
  Future<void> clearImages() async {
    try {
      await DefaultCacheManager().emptyCache();
    } catch (error) {
      if (kDebugMode)
        debugPrint('AppCacheService: image cache clear failed: $error');
    }
    try {
      final directory = await _imageCacheDirectory();
      if (directory != null) {
        await for (final entry in directory.list(followLinks: false)) {
          if (entry is File) {
            try {
              await entry.delete();
            } on FileSystemException {
              /* Already removed by the store above. */
            }
          }
        }
      }
    } catch (error) {
      if (kDebugMode) debugPrint('AppCacheService: image sweep failed: $error');
    }
    try {
      imageCache.clear();
      imageCache.clearLiveImages();
    } catch (error) {
      if (kDebugMode)
        debugPrint('AppCacheService: memory image clear failed: $error');
    }
  }

  /// Deletes cached video playlists/segments. Playback re-downloads on demand.
  Future<void> clearVideos() async {
    try {
      await _videoCache.clear();
    } catch (error) {
      if (kDebugMode)
        debugPrint('AppCacheService: video cache clear failed: $error');
    }
  }

  Future<List<OfflineVideoRecord>> offlineVideos() =>
      _videoCache.offlineVideos();

  ValueListenable<Map<String, OfflineVideoProgress>> get offlineVideoProgress =>
      _videoCache.offlineProgress;

  Future<void> deleteOfflineVideo(String id) =>
      _videoCache.deleteOfflineVideo(id);

  /// Clears every cache type and returns the refreshed breakdown.
  Future<CacheBreakdown> clearAll() async {
    await Future.wait([clearImages(), clearVideos()]);
    return measure();
  }

  Future<int> _imageBytes() async {
    try {
      final directory = await _imageCacheDirectory();
      if (directory == null) return 0;
      var total = 0;
      await for (final entry in directory.list(followLinks: false)) {
        if (entry is File) {
          try {
            total += (await entry.stat()).size;
          } on FileSystemException {
            /* Raced with a concurrent clear. */
          }
        }
      }
      return total;
    } catch (error) {
      if (kDebugMode)
        debugPrint('AppCacheService: image measure failed: $error');
      return 0;
    }
  }

  Future<int> _videoBytes() async {
    try {
      return await _videoCache.sizeBytes();
    } catch (error) {
      if (kDebugMode)
        debugPrint('AppCacheService: video measure failed: $error');
      return 0;
    }
  }

  /// Mirrors `IOFileSystem` in flutter_cache_manager: `<tmp>/<cache key>`.
  Future<Directory?> _imageCacheDirectory() async {
    if (kIsWeb) return null;
    final base = await getTemporaryDirectory();
    final directory = Directory('${base.path}/$_imageCacheDirName');
    if (!await directory.exists()) return null;
    return directory;
  }

  /// Human readable size, e.g. `842 KB`, `12.4 MB`.
  static String formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    const units = ['B', 'KB', 'MB', 'GB', 'TB'];
    var value = bytes.toDouble();
    var unit = 0;
    while (value >= 1024 && unit < units.length - 1) {
      value /= 1024;
      unit++;
    }
    final decimals = unit == 0 || value >= 100 ? 0 : 1;
    return '${value.toStringAsFixed(decimals)} ${units[unit]}';
  }
}
