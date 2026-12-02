import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cnattendance/features/community/video_cache_io.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory directory;
  late HttpServer upstream;
  late HttpClient client;
  late CommunityVideoCache cache;
  late Uri source;
  late Map<String, int> requests;
  late bool broken;
  late bool gzipManifest;
  Completer<void>? releaseChunk;
  Completer<void>? firstChunkSent;
  String? blockedVideo;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('hrky-video-cache-test');
    requests = {};
    broken = false;
    gzipManifest = false;
    releaseChunk = null;
    firstChunkSent = null;
    blockedVideo = null;
    upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    source = Uri.parse(
        'http://127.0.0.1:${upstream.port}/storage/video-streams/v2/abc/master.m3u8');
    upstream.listen((request) async {
      final name = request.uri.pathSegments.last;
      requests[name] = (requests[name] ?? 0) + 1;
      if (name == 'master.m3u8') {
        final bytes = utf8
            .encode('#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=190000\n144.m3u8\n');
        if (gzipManifest) {
          final compressed = gzip.encode(bytes);
          request.response.headers.set('Content-Encoding', 'gzip');
          request.response.contentLength = compressed.length;
          request.response.add(compressed);
        } else {
          request.response.add(bytes);
        }
      } else if (name == '144.m3u8') {
        request.response.write(
            '#EXTM3U\n#EXT-X-TARGETDURATION:2\n#EXTINF:2,\n144_00000.ts\n#EXTINF:2,\n144_00001.ts\n#EXT-X-ENDLIST\n');
      } else if (name.endsWith('.ts')) {
        if (broken) {
          request.response.statusCode = 503;
        } else {
          request.response.contentLength = 4096;
          final value = name.contains('00001') ? 2 : 1;
          if (releaseChunk != null &&
              (blockedVideo == null ||
                  request.uri.pathSegments.contains(blockedVideo))) {
            request.response.bufferOutput = false;
            request.response.add(List.filled(2048, value));
            await request.response.flush();
            if (firstChunkSent?.isCompleted == false) {
              firstChunkSent!.complete();
            }
            await releaseChunk!.future;
            request.response.add(List.filled(2048, value));
          } else {
            request.response.add(List.filled(4096, value));
          }
        }
      } else {
        request.response.statusCode = 404;
      }
      await request.response.close();
    });
    client = HttpClient();
    cache = CommunityVideoCache(directory: directory);
  });

  tearDown(() async {
    if (releaseChunk != null && !releaseChunk!.isCompleted)
      releaseChunk!.complete();
    await cache.close();
    client.close(force: true);
    await upstream.close(force: true);
    await directory.delete(recursive: true);
  });

  Future<List<int>> get(Uri uri, {String? range, int status = 200}) async {
    final request = await client.getUrl(uri);
    if (range != null) request.headers.set('Range', range);
    final response = await request.close();
    expect(response.statusCode, status);
    return response.fold<List<int>>([], (bytes, chunk) => bytes..addAll(chunk));
  }

  test(
      'rewrites playlists locally and reuses segments after restarting the cache',
      () async {
    var local = await cache.playbackUri(source);
    var master = utf8.decode(await get(local));
    final variant = Uri.parse(
        master.split('\n').firstWhere((line) => line.startsWith('http')));
    final playlist = utf8.decode(await get(variant));
    final segment = Uri.parse(
        playlist.split('\n').firstWhere((line) => line.startsWith('http')));
    expect(segment.host, '127.0.0.1');
    expect(segment.port, local.port);
    expect(await get(segment), List.filled(4096, 1));
    expect(await get(segment), List.filled(4096, 1));
    expect(requests['144_00000.ts'], 1);
    await cache.close();
    cache = CommunityVideoCache(directory: directory);
    local = await cache.playbackUri(source);
    master = utf8.decode(await get(local));
    expect(master, contains(':${local.port}/'));
    final again = local.resolve('144_00000.ts');
    expect(await get(again), List.filled(4096, 1));
    expect(requests['master.m3u8'], 1);
    expect(requests['144_00000.ts'], 1);
  });

  test('automatic downloads replay after restart with the origin offline',
      () async {
    await cache.downloadForOffline(source, automatic: true);
    expect(requests['master.m3u8'], 1);
    expect(requests['144.m3u8'], 1);
    expect(requests['144_00000.ts'], 1);
    expect(requests['144_00001.ts'], 1);

    // Once all media files are downloaded, playback is served from disk even
    // when every subsequent request to the origin would fail.
    await cache.close();
    await upstream.close(force: true);
    cache = CommunityVideoCache(directory: directory);
    final savedVideos = await cache.offlineVideos();
    expect(savedVideos, hasLength(1));
    expect(savedVideos.single.source.path, endsWith('/master.m3u8'));
    final local = await cache.playbackUri(savedVideos.single.source);
    final id = cache.videoId(source);
    expect(cache.offlineProgress.value[id]?.ready, isTrue);
    final master = utf8.decode(await get(local));
    final variant = Uri.parse(
        master.split('\n').firstWhere((line) => line.startsWith('http')));
    final playlist = utf8.decode(await get(variant));
    final segments = playlist
        .split('\n')
        .where((line) => line.startsWith('http'))
        .map(Uri.parse)
        .toList();
    expect(segments, hasLength(2));
    expect(await get(segments[0]), List.filled(4096, 1));
    expect(await get(segments[1]), List.filled(4096, 2));
    expect(requests['master.m3u8'], 1);
    expect(requests['144.m3u8'], 1);
    expect(requests['144_00000.ts'], 1);
    expect(requests['144_00001.ts'], 1);
  });

  test('automatic downloads queue and a queued video can be removed', () async {
    releaseChunk = Completer<void>();
    firstChunkSent = Completer<void>();
    final first = cache.downloadForOffline(source, automatic: true);
    await firstChunkSent!.future.timeout(const Duration(seconds: 5));
    final partial = (await cache.offlineVideos()).single;
    expect(partial.source, source);
    expect(partial.ready, isFalse);

    final removedSource =
        source.replace(path: '/storage/video-streams/v2/removed/master.m3u8');
    final nextSource =
        source.replace(path: '/storage/video-streams/v2/next/master.m3u8');
    final removed = cache.downloadForOffline(removedSource, automatic: true);
    final next = cache.downloadForOffline(nextSource, automatic: true);
    await cache
        .deleteOfflineVideo(cache.videoId(removedSource))
        .timeout(const Duration(seconds: 5));
    await removed;
    expect(requests['master.m3u8'], 1);

    releaseChunk!.complete();
    await Future.wait([first, next]);
    expect(requests['master.m3u8'], 2);
    expect((await cache.offlineVideos()).map((video) => video.source),
        unorderedEquals([source, nextSource]));
  });

  test('an interrupted automatic download can be retried', () async {
    broken = true;
    await cache.downloadForOffline(source, automatic: true);
    final id = cache.videoId(source);
    expect(cache.offlineProgress.value[id]?.failed, isTrue);
    expect((await cache.offlineVideos()).single.ready, isFalse);

    broken = false;
    await cache.downloadForOffline(source, automatic: true);
    expect((await cache.offlineVideos()).single.ready, isTrue);
    expect(requests['master.m3u8'], 1);
  });

  test('manual download starts a queued video without downloading it twice',
      () async {
    blockedVideo = 'abc';
    releaseChunk = Completer<void>();
    firstChunkSent = Completer<void>();
    final first = cache.downloadForOffline(source, automatic: true);
    await firstChunkSent!.future.timeout(const Duration(seconds: 5));

    final nextSource =
        source.replace(path: '/storage/video-streams/v2/next/master.m3u8');
    final queued = cache.downloadForOffline(nextSource, automatic: true);
    await cache
        .downloadForOffline(nextSource)
        .timeout(const Duration(seconds: 5));
    await queued;
    expect(
        cache.offlineProgress.value[cache.videoId(nextSource)]?.ready, isTrue);
    expect(cache.offlineProgress.value[cache.videoId(source)]?.downloading,
        isTrue);
    expect(requests['master.m3u8'], 2);

    releaseChunk!.complete();
    await first;
  });

  test('default cache keeps downloaded segments beyond its former expiry',
      () async {
    final local = await cache.playbackUri(source);
    await get(local.resolve('144_00000.ts'));
    await cache.flush();
    await for (final entry in directory.list()) {
      if (entry is File && entry.path.endsWith('.cache')) {
        await entry
            .setLastModified(DateTime.now().subtract(const Duration(days: 30)));
      }
    }

    expect(await get(local.resolve('144_00000.ts')), List.filled(4096, 1));
    expect(requests['144_00000.ts'], 1);
  });

  test('offline downloads report progress and can be removed per video',
      () async {
    await cache.downloadForOffline(source, title: 'Training clip');
    final id = cache.videoId(source);
    expect(cache.offlineProgress.value[id]?.ready, isTrue);
    expect(cache.offlineProgress.value[id]?.fraction, 1);

    final records = await cache.offlineVideos();
    expect(records, hasLength(1));
    expect(records.single.title, 'Training clip');
    expect(records.single.ready, isTrue);
    expect(records.single.bytes, greaterThan(0));
    expect(records.single.source.path, endsWith('/master.m3u8'));

    await cache.deleteOfflineVideo(id);
    expect(await cache.offlineVideos(), isEmpty);
    expect(cache.offlineProgress.value.containsKey(id), isFalse);
    expect(await cache.sizeBytes(), 0);
    expect(await directory.list().toList(), isEmpty);
  });

  test('gzip playlists are decoded and cached using the uncompressed length',
      () async {
    gzipManifest = true;
    final local = await cache.playbackUri(source);
    expect(utf8.decode(await get(local)), contains('144.m3u8'));
    expect(utf8.decode(await get(local)), startsWith('#EXTM3U'));
    expect(requests['master.m3u8'], 1);
  });

  test('first segment bytes stream before the entire download completes',
      () async {
    releaseChunk = Completer<void>();
    final segment = (await cache.playbackUri(source)).resolve('144_00000.ts');
    final response = await (await client.getUrl(segment)).close();
    final chunks = StreamIterator<List<int>>(response);
    expect(await chunks.moveNext().timeout(const Duration(seconds: 5)), isTrue);
    expect(chunks.current, List.filled(2048, 1));
    releaseChunk!.complete();
    while (await chunks.moveNext()) {}
    await cache.flush();
    expect(await get(segment), List.filled(4096, 1));
    expect(requests['144_00000.ts'], 1);
  });

  test('concurrent segment requests share a download and support byte ranges',
      () async {
    final local = await cache.playbackUri(source);
    final segment = local.resolve('144_00000.ts');
    final results = await Future.wait([get(segment), get(segment)]);
    expect(results.first, results.last);
    expect(requests['144_00000.ts'], 1);
    expect(await get(segment, range: 'bytes=10-19', status: 206),
        List.filled(10, 1));
    expect(
        await get(segment, range: 'bytes=-5', status: 206), List.filled(5, 1));
    await get(segment, range: 'bytes=99999-', status: 416);
    expect(requests['144_00000.ts'], 1);
  });

  test('failed segments are not cached and retry can recover', () async {
    final segment = (await cache.playbackUri(source)).resolve('144_00000.ts');
    broken = true;
    await get(segment, status: 502);
    expect(await directory.list().toList(), isEmpty);
    broken = false;
    expect(await get(segment), List.filled(4096, 1));
    expect(requests['144_00000.ts'], 2);
  });

  test('cache expiry downloads fresh bytes and disk usage stays bounded',
      () async {
    await cache.close();
    cache = CommunityVideoCache(directory: directory, maxBytes: 5000);
    final local = await cache.playbackUri(source);
    await get(local.resolve('144_00000.ts'));
    await cache.flush();
    await for (final file in directory.list()) {
      if (file is File && file.path.endsWith('.cache'))
        await file
            .setLastModified(DateTime.now().subtract(const Duration(days: 8)));
    }
    await get(local.resolve('144_00000.ts'));
    expect(requests['144_00000.ts'], 2);
    await get(local.resolve('144_00001.ts'));
    await cache.close();
    var size = 0;
    await for (final file in directory.list()) {
      size += (await file.stat()).size;
    }
    expect(size, lessThanOrEqualTo(5000));
  });

  test(
      'local server rejects unregistered routes and unrelated sources bypass it',
      () async {
    final local = await cache.playbackUri(source);
    await get(local.replace(path: '/wrong-token/144_00000.ts'), status: 404);
    await get(local.resolve('secret.txt'), status: 404);
    expect(requests, isEmpty);
    final remote = Uri.parse('https://elsewhere.test/video.mp4');
    expect(await cache.playbackUri(remote), remote);
    expect(await cache.playbackUri(source.replace(query: 'signed=secret')),
        source.replace(query: 'signed=secret'));
  });

  test('sizeBytes reports cached bytes and clear empties the cache', () async {
    expect(await cache.sizeBytes(), 0);
    final local = await cache.playbackUri(source);
    await get(local.resolve('144_00000.ts'));
    await get(local.resolve('144_00001.ts'));
    await cache.flush();
    expect(await cache.sizeBytes(), greaterThan(0));

    await cache.clear();

    expect(await cache.sizeBytes(), 0);
    expect(await directory.list().toList(), isEmpty);
    // The local server stays usable after a clear.
    expect(await get(local.resolve('144_00000.ts')), List.filled(4096, 1));
    expect(requests['144_00000.ts'], 2);
  });

  test('sizeBytes returns 0 when the directory is unavailable', () async {
    await cache.close();
    cache = CommunityVideoCache(
        directory: Directory('${directory.path}/missing-subdir'));
    expect(await cache.sizeBytes(), 0);
  });
}
