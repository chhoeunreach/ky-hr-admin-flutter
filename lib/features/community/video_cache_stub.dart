import 'package:flutter/foundation.dart';

class OfflineVideoProgress {
  const OfflineVideoProgress({
    this.downloading = false,
    this.ready = false,
    this.completedSegments = 0,
    this.totalSegments = 0,
    this.completedBytes = 0,
    this.totalBytes = 0,
    this.failed = false,
    this.waitingForWifi = false,
  });

  final bool downloading;
  final bool ready;
  final int completedSegments;
  final int totalSegments;
  final int completedBytes;
  final int totalBytes;
  final bool failed;
  final bool waitingForWifi;

  bool get hasProgress => totalBytes > 0 || totalSegments > 0;

  double get fraction {
    if (ready) return 1;
    if (totalBytes > 0) return (completedBytes / totalBytes).clamp(0.0, 1.0);
    if (totalSegments > 0) {
      return (completedSegments / totalSegments).clamp(0.0, 1.0);
    }
    return 0;
  }
}

class OfflineVideoRecord {
  const OfflineVideoRecord({
    required this.id,
    required this.title,
    required this.source,
    required this.ready,
    required this.bytes,
  });

  final String id;
  final String title;
  final Uri source;
  final bool ready;
  final int bytes;
}

class CommunityVideoCache {
  static final instance = CommunityVideoCache();
  final ValueNotifier<Map<String, OfflineVideoProgress>> offlineProgress =
      ValueNotifier(const {});
  String videoId(Uri source) => source.toString();
  bool supportsOffline(Uri source) => false;
  Future<Uri> playbackUri(Uri source) async => source;
  Future<void> downloadForOffline(Uri source,
      {String? title, bool automatic = false}) async {}
  Future<List<OfflineVideoRecord>> offlineVideos() async => const [];
  Future<void> deleteOfflineVideo(String id) async {}
  Future<int> sizeBytes() async => 0;
  Future<void> clear() async {}
}
