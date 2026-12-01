import 'dart:io';

import 'package:cnattendance/features/community/video_cache.dart';
import 'package:cnattendance/services/app_cache_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late Directory imageDir;
  late Directory videoDir;
  late AppCacheService service;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('app_cache_service_test');
    imageDir = Directory('${tempDir.path}/libCachedImageData');
    await imageDir.create(recursive: true);
    videoDir = Directory('${tempDir.path}/hrky-video-cache-v2');
    await videoDir.create(recursive: true);
    // Fresh instance per test: the shared singleton caches its directory.
    service = AppCacheService(videoCache: CommunityVideoCache(directory: videoDir));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async {
        if (call.method == 'getTemporaryDirectory') return tempDir.path;
        if (call.method == 'getApplicationSupportDirectory') {
          return tempDir.path;
        }
        if (call.method == 'getApplicationDocumentsDirectory') {
          return tempDir.path;
        }
        return null;
      },
    );
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      null,
    );
    if (tempDir.existsSync()) await tempDir.delete(recursive: true);
  });

  test('formatBytes renders human readable sizes', () {
    expect(AppCacheService.formatBytes(0), '0 B');
    expect(AppCacheService.formatBytes(-5), '0 B');
    expect(AppCacheService.formatBytes(512), '512 B');
    expect(AppCacheService.formatBytes(2048), '2.0 KB');
    expect(AppCacheService.formatBytes(1024 * 1024), '1.0 MB');
    expect(AppCacheService.formatBytes(15 * 1024 * 1024), '15.0 MB');
    expect(AppCacheService.formatBytes(3 * 1024 * 1024 * 1024), '3.0 GB');
  });

  test('measure reports image cache bytes from disk', () async {
    await File('${imageDir.path}/a.cache').writeAsBytes(List.filled(1000, 1));
    await File('${imageDir.path}/b.cache').writeAsBytes(List.filled(24, 1));

    final breakdown = await service.measure();

    expect(breakdown.imageBytes, 1024);
    expect(breakdown.videoBytes, 0);
    expect(breakdown.totalBytes, 1024);
  });

  test('measure tolerates a missing image cache directory', () async {
    await imageDir.delete(recursive: true);

    final breakdown = await service.measure();

    expect(breakdown.imageBytes, 0);
    expect(breakdown.totalBytes, 0);
  });

  test('clearImages removes image files from disk', () async {
    await File('${imageDir.path}/a.cache').writeAsBytes(List.filled(10, 1));
    await File('${imageDir.path}/b.cache').writeAsBytes(List.filled(10, 1));
    expect((await service.measure()).imageBytes, 20);

    await service.clearImages();

    expect((await service.measure()).imageBytes, 0);
    expect(imageDir.listSync(), isEmpty);
  });

  test('clearAll empties every cache and reports zero', () async {
    await File('${imageDir.path}/a.cache').writeAsBytes(List.filled(10, 1));
    await File('${videoDir.path}/v.cache').writeAsBytes(List.filled(10, 1));

    final after = await service.clearAll();

    expect(after.imageBytes, 0);
    expect(after.videoBytes, 0);
    expect(after.totalBytes, 0);
  });
}
