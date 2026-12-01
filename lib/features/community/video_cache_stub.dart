class CommunityVideoCache {
  static final instance = CommunityVideoCache();
  Future<Uri> playbackUri(Uri source) async => source;
  Future<int> sizeBytes() async => 0;
  Future<void> clear() async {}
}
