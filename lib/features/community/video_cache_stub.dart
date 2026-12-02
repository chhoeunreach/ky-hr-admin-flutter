import 'package:flutter/foundation.dart';

class OfflineVideoProgress {
  const OfflineVideoProgress({
    this.downloading = false,
    this.ready = false,
    this.completedSegments = 0,
    this.totalSegments = 0,
    this.failed = false,
  });

  final bool downloading;
  final bool ready;
  final int completedSegments;
  final int totalSegments;
  final bool failed;

  double get fraction => ready
      ? 1
      : totalSegments == 0
          ? 0
          : (completedSegments / totalSegments).clamp(0.0, 1.0);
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
