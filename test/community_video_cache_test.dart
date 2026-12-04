import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cnattendance/features/community/video_cache_io.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  // Use real HTTP for the loopback server in this test suite.
  HttpOverrides.global = null;
  const connectivityChannel =
      MethodChannel('dev.fluttercommunity.plus/connectivity');
  const connectivityEvents =
      EventChannel('dev.fluttercommunity.plus/connectivity_status');
  late Directory directory;
  late HttpServer upstream;
  late HttpClient client;
  late CommunityVideoCache cache;
  late Uri source;
  late Map<String, int> requests;
  late bool broken;
  late bool gzipManifest;
  late List<String> connections;
  Completer<void>? releaseChunk;
  Completer<void>? firstChunkSent;
  String? blockedVideo;
  MockStreamHandlerEventSink? networkEvents;

  setUp(() async {
    connections = ['wifi'];
    messenger.setMockMethodCallHandler(
        connectivityChannel, (_) async => connections);
    networkEvents = null;
    messenger.setMockStreamHandler(
      connectivityEvents,
      MockStreamHandler.inline(onListen: (_, events) {
        networkEvents = events;
      }),
    );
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
      } else if (name.endsWith('.ts') || name.endsWith('.mp4')) {
        if (broken) {
          request.response.statusCode = 503;
        } else {
          request.response.contentLength = 4096;
          if (name.endsWith('.mp4')) {
            request.response.headers.contentType = ContentType('video', 'mp4');
          }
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
    messenger.setMockMethodCallHandler(connectivityChannel, null);
    if (releaseChunk != null && !releaseChunk!.isCompleted)
      releaseChunk!.complete();
    await cache.close();
    messenger.setMockStreamHandler(connectivityEvents, null);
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

  test('a direct upload reports byte progress and serves offline ranges',
      () async {
    final upload = source.replace(path: '/storage/community/clip.mp4');
    final id = cache.videoId(upload);
    final other = upload.resolve('other.mp4');
    expect(cache.videoId(other), isNot(id));
    expect(await cache.playbackUri(upload), upload);
    expect(requests, isEmpty);

    releaseChunk = Completer<void>();
    final halfway = Completer<OfflineVideoProgress>();
    void onProgress() {
      final status = cache.offlineProgress.value[id];
      if (status?.completedBytes == 2048 && !halfway.isCompleted) {
        halfway.complete(status);
      }
    }

    cache.offlineProgress.addListener(onProgress);
    final download = cache.downloadForOffline(upload, title: 'MP4 clip');
    final progress = await halfway.future.timeout(const Duration(seconds: 5));
    expect(progress.fraction, .5);
    expect(progress.hasProgress, isTrue);
    expect(await cache.playbackUri(upload), upload);
    releaseChunk!.complete();
    await download;
    cache.offlineProgress.removeListener(onProgress);

    await cache.close();
    await upstream.close(force: true);
    cache = CommunityVideoCache(directory: directory);
    final item = (await cache.offlineVideos()).single;
    expect(item.source, upload);
    expect(item.ready, isTrue);
    final local = await cache.playbackUri(item.source);
    expect(local.path, endsWith('/video.mp4'));
    expect(await get(local, range: 'bytes=2048-2057', status: 206),
        List.filled(10, 1));
    expect(await get(local), List.filled(4096, 1));
    expect(requests['clip.mp4'], 1);
    await cache.deleteOfflineVideo(id);
    expect(await cache.sizeBytes(), 0);
    expect(await cache.playbackUri(upload), upload);
  });

  test('a direct automatic download waits for Wi-Fi before transferring',
      () async {
    final upload = source.replace(path: '/storage/community/clip.mp4');
    final id = cache.videoId(upload);
    connections = ['mobile'];
    await cache.downloadForOffline(upload, automatic: true);
    expect(requests, isEmpty);
    expect(cache.offlineProgress.value[id]?.waitingForWifi, isTrue);

    connections = ['wifi'];
    await cache.downloadForOffline(upload, automatic: true);
    expect(cache.offlineProgress.value[id]?.ready, isTrue);
    expect(requests['clip.mp4'], 1);
    expect(await cache.playbackUri(upload), isNot(upload));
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

  test('only manual downloads start over mobile data', () async {
    connections = ['mobile'];
    await cache.downloadForOffline(source, automatic: true);
    expect(requests, isEmpty);
    expect(cache.offlineProgress.value[cache.videoId(source)]?.waitingForWifi,
        isTrue);

    await cache.downloadForOffline(source);
    expect(cache.offlineProgress.value[cache.videoId(source)]?.ready, isTrue);
    expect(requests['144_00001.ts'], 1);
  });

  test('automatic downloads stop requesting segments after Wi-Fi drops',
      () async {
    releaseChunk = Completer<void>();
    firstChunkSent = Completer<void>();
    final download = cache.downloadForOffline(source, automatic: true);
    await firstChunkSent!.future.timeout(const Duration(seconds: 5));

    connections = ['mobile'];
    releaseChunk!.complete();
    await download;

    expect(requests['144_00000.ts'], 1);
    expect(requests['144_00001.ts'], isNull);
    expect(cache.offlineProgress.value[cache.videoId(source)]?.ready, isFalse);

    final ready = Completer<void>();
    final id = cache.videoId(source);
    void onProgress() {
      if (cache.offlineProgress.value[id]?.ready == true &&
          !ready.isCompleted) {
        ready.complete();
      }
    }

    cache.offlineProgress.addListener(onProgress);
    addTearDown(() => cache.offlineProgress.removeListener(onProgress));
    connections = ['wifi'];
    networkEvents!.success(connections);
    await ready.future.timeout(const Duration(seconds: 5));
    expect(requests['144_00000.ts'], 1);
    expect(requests['144_00001.ts'], 1);
    expect(cache.offlineProgress.value[cache.videoId(source)]?.ready, isTrue);
  });

  test('a Wi-Fi download waiting on mobile survives a cache restart', () async {
    connections = ['mobile'];
    await cache.downloadForOffline(source,
        automatic: true, title: 'Waiting clip');
    await cache.close();
    cache = CommunityVideoCache(directory: directory);
    final id = cache.videoId(source);
    expect((await cache.offlineVideos()).single.title, 'Waiting clip');
    expect(cache.offlineProgress.value[id]?.waitingForWifi, isTrue);
    expect(requests, isEmpty);

    final ready = Completer<void>();
    void onProgress() {
      if (cache.offlineProgress.value[id]?.ready == true &&
          !ready.isCompleted) {
        ready.complete();
      }
    }

    cache.offlineProgress.addListener(onProgress);
    addTearDown(() => cache.offlineProgress.removeListener(onProgress));
    connections = ['wifi'];
    networkEvents!.success(connections);
    await ready.future.timeout(const Duration(seconds: 5));
    expect(requests['144_00001.ts'], 1);
  });

  test('a missing cached segment clears Ready offline and permits repair',
      () async {
    await cache.downloadForOffline(source);
    await cache.close();
    final segment = source.resolve('144_00001.ts');
    final name = sha256.convert(utf8.encode(segment.toString()));
    await File('${directory.path}/$name.cache').delete();
    cache = CommunityVideoCache(directory: directory);
    await cache.playbackUri(source);

    final id = cache.videoId(source);
    expect(cache.offlineProgress.value[id]?.ready, isFalse);
    expect((await cache.offlineVideos()).single.ready, isFalse);
    expect(requests['144_00001.ts'], 1);

    await cache.downloadForOffline(source);
    expect(cache.offlineProgress.value[id]?.ready, isTrue);
    expect(requests['144_00000.ts'], 1);
    expect(requests['144_00001.ts'], 2);
  });

  test('the automatic cache evicts the least recently played automatic video',
      () async {
    await cache.close();
    cache = CommunityVideoCache(directory: directory, maxAutomaticBytes: 17000);
    final manual =
        source.replace(path: '/storage/video-streams/v2/manual/master.m3u8');
    final older =
        source.replace(path: '/storage/video-streams/v2/older/master.m3u8');
    final newest =
        source.replace(path: '/storage/video-streams/v2/newest/master.m3u8');
    await cache.downloadForOffline(manual);
    await cache.downloadForOffline(source, automatic: true);
    await cache.downloadForOffline(older, automatic: true);

    // Reopen the cache to check that download ownership survives a restart.
    await cache.close();
    cache = CommunityVideoCache(directory: directory, maxAutomaticBytes: 17000);
    await cache.downloadForOffline(source, automatic: true);
    await cache.downloadForOffline(newest, automatic: true);

    final records = await cache.offlineVideos();
    expect(records.map((video) => video.source),
        unorderedEquals([source, manual, newest]));
    expect(records.every((video) => video.ready), isTrue);
    expect(
        records
            .where((video) => video.source != manual)
            .fold<int>(0, (bytes, video) => bytes + video.bytes),
        lessThanOrEqualTo(17000));
  });

  test('a video larger than the automatic budget can still be saved manually',
      () async {
    await cache.close();
    cache = CommunityVideoCache(directory: directory, maxAutomaticBytes: 5000);
    await cache.downloadForOffline(source, automatic: true);
    expect(cache.offlineProgress.value[cache.videoId(source)]?.ready, isFalse);
    expect(await cache.sizeBytes(), 0);

    await cache.downloadForOffline(source);
    expect((await cache.offlineVideos()).single.ready, isTrue);
  });

  test('a manual tap can proceed during an automatic Wi-Fi check', () async {
    final checkStarted = Completer<void>();
    final connection = Completer<List<String>>();
    messenger.setMockMethodCallHandler(connectivityChannel, (_) {
      checkStarted.complete();
      return connection.future;
    });

    final automatic = cache.downloadForOffline(source, automatic: true);
    await checkStarted.future.timeout(const Duration(seconds: 5));
    final manual = cache.downloadForOffline(source);
    connection.complete(['mobile']);
    await Future.wait([automatic, manual]);

    expect(cache.offlineProgress.value[cache.videoId(source)]?.ready, isTrue);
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
