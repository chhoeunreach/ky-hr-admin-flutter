import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

@immutable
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

@immutable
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

/// Persistent cache for immutable HLS playlists and transport stream segments.
/// A loopback server lets native players reuse downloads, including offline.
class CommunityVideoCache {
  CommunityVideoCache(
      {Directory? directory,
      this.maxBytes,
      this.minimumFreeBytes = 512 * 1024 * 1024,
      this.maxAge = const Duration(days: 7)})
      : _directory = directory;

  static final instance = CommunityVideoCache();
  static const _storageChannel = MethodChannel('cnattendance/device_storage');
  final int? maxBytes;
  final int minimumFreeBytes;
  final Duration maxAge;
  Directory? _directory;
  final _client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  final _roots = <String, Uri>{};
  final _pending = <String, Future<File>>{};
  final _offlineDownloads = <String, Future<void>>{};
  final _queuedAutomaticDownloads = <String, Completer<bool>>{};
  final _videoFiles = <String, Set<String>>{};
  final _videoSources = <String, String>{};
  final _videoTitles = <String, String>{};
  final _videoReady = <String>{};
  final _cancelledOfflineDownloads = <String>{};
  final ValueNotifier<Map<String, OfflineVideoProgress>> offlineProgress =
      ValueNotifier(const {});
  final _token = List.generate(24, (_) => Random.secure().nextInt(256))
      .map((n) => n.toRadixString(16).padLeft(2, '0'))
      .join();
  HttpServer? _server;
  Future<void>? _starting;
  Future<void>? _trimming;
  Future<void>? _indexLoading;
  Future<void> _indexWrites = Future.value();
  Future<void> _automaticDownloadTail = Future.value();
  bool _closed = false;
  bool _clearing = false;
  bool _legacyCleanupDone = false;

  static bool _fileName(String name) =>
      RegExp(r'^(?:master|[0-9]+)\.m3u8$|^[0-9]+_[0-9]+\.ts$').hasMatch(name);

  String videoId(Uri source) =>
      sha256.convert(utf8.encode(source.resolve('.').toString())).toString();

  Future<void> _loadIndex() async {
    if (_indexLoading != null) {
      await _indexLoading;
      return;
    }
    final task = () async {
      try {
        final file =
            File('${(await _resolveDirectory()).path}/offline-index.json');
        if (!await file.exists()) return;
        final data = jsonDecode(await file.readAsString());
        if (data is! Map) return;
        for (final entry in (data['videos'] as Map? ?? const {}).entries) {
          final id = entry.key.toString();
          final value = entry.value;
          if (value is! Map) continue;
          _videoFiles[id] = (value['files'] as List? ?? const [])
              .map((name) => name.toString())
              .toSet();
          final storedSource = Uri.tryParse(value['source']?.toString() ?? '');
          final source = storedSource != null &&
                  !storedSource.path.endsWith('/master.m3u8') &&
                  storedSource.path.endsWith('/')
              ? storedSource.resolve('master.m3u8')
              : storedSource;
          _videoSources[id] = source?.toString() ?? '';
          _videoTitles[id] = value['title']?.toString() ?? 'Video';
          if (value['ready'] == true) {
            _videoReady.add(id);
            _setProgress(id, const OfflineVideoProgress(ready: true));
          }
        }
      } catch (_) {
        // A damaged index must not prevent cached files from playing.
      }
    }();
    _indexLoading = task;
    await task;
  }

  void _setProgress(String id, OfflineVideoProgress progress) {
    offlineProgress.value = {...offlineProgress.value, id: progress};
  }

  Future<void> _saveIndex() async {
    if (_videoFiles.isEmpty) {
      _indexWrites = _indexWrites.catchError((_) {}).then((_) async {
        try {
          final file =
              File('${(await _resolveDirectory()).path}/offline-index.json');
          if (await file.exists()) await file.delete();
        } catch (_) {}
      });
      await _indexWrites;
      return;
    }
    final snapshot = {
      'videos': {
        for (final id in _videoFiles.keys)
          id: {
            'files': _videoFiles[id]!.toList(),
            'source': _videoSources[id],
            'title': _videoTitles[id],
            'ready': _videoReady.contains(id),
          }
      }
    };
    _indexWrites = _indexWrites.catchError((_) {}).then((_) async {
      try {
        final file =
            File('${(await _resolveDirectory()).path}/offline-index.json');
        final temporary = File('${file.path}.part');
        await temporary.writeAsString(jsonEncode(snapshot), flush: true);
        await temporary.rename(file.path);
      } catch (_) {
        // Index persistence is best effort; media remains playable in cache.
      }
    });
    await _indexWrites;
  }

  Future<void> _trackFile(String id, Uri uri) async {
    await _loadIndex();
    final filename = _path(uri).uri.pathSegments.last;
    final files = _videoFiles.putIfAbsent(id, () => <String>{});
    if (!files.add(filename)) return;
    _videoSources.putIfAbsent(
        id, () => _roots[id]?.resolve('master.m3u8').toString() ?? '');
    _videoTitles.putIfAbsent(id, () => 'Video ${id.substring(0, 8)}');
    // Persist the source/title once. Segment lists are checkpointed after an
    // offline download completes to avoid synchronous metadata I/O per segment.
    if (files.length == 1) await _saveIndex();
  }

  Future<List<OfflineVideoRecord>> offlineVideos() async {
    await _resolveDirectory();
    await _loadIndex();
    final records = <OfflineVideoRecord>[];
    for (final id in _videoFiles.keys.toList()) {
      final files = _videoFiles[id];
      if (files == null) continue;
      var bytes = 0;
      final names = Set<String>.from(files);
      final source = Uri.tryParse(_videoSources[id] ?? '');
      if (source != null) names.addAll(await _indexedFilesForSource(source));
      for (final name in names) {
        try {
          bytes += await File('${_directory!.path}/$name').length();
        } on FileSystemException {
          // A user may remove files outside the app.
        }
      }
      if (source == null || !_videoFiles.containsKey(id)) continue;
      records.add(OfflineVideoRecord(
        id: id,
        title: _videoTitles[id] ?? 'Video ${id.substring(0, 8)}',
        source: source,
        ready: _videoReady.contains(id),
        bytes: bytes,
      ));
    }
    records
        .sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
    return records;
  }

  Future<void> deleteOfflineVideo(String id) async {
    await _resolveDirectory();
    await _loadIndex();
    _cancelledOfflineDownloads.add(id);
    _queuedAutomaticDownloads.remove(id)?.complete(false);
    final active = _offlineDownloads[id];
    if (active != null) await active;
    final names = _videoFiles.remove(id) ?? <String>{};
    final source = Uri.tryParse(_videoSources[id] ?? '');
    if (source != null) names.addAll(await _indexedFilesForSource(source));
    _videoReady.remove(id);
    _videoSources.remove(id);
    _videoTitles.remove(id);
    final stillOwned = _videoFiles.values.expand((files) => files).toSet();
    for (final name in names.difference(stillOwned)) {
      try {
        await File('${_directory!.path}/$name').delete();
      } on FileSystemException {
        // A missing file is already cleared.
      }
    }
    offlineProgress.value = {...offlineProgress.value}..remove(id);
    await _saveIndex();
    _cancelledOfflineDownloads.remove(id);
  }

  Future<Set<String>> _indexedFilesForSource(Uri source) async {
    final root =
        source.path.endsWith('/master.m3u8') ? source.resolve('.') : source;
    final names = <String>{};
    Future<String?> readCached(Uri uri) async {
      final file = _path(uri);
      if (!await file.exists()) return null;
      names.add(file.uri.pathSegments.last);
      return file.readAsString();
    }

    try {
      final master = await readCached(root.resolve('master.m3u8'));
      if (master == null) return names;
      final variants = master
          .split('\n')
          .map((line) => line.trim())
          .where((line) => RegExp(r'^[0-9]+\.m3u8$').hasMatch(line));
      for (final variant in variants) {
        final playlist = await readCached(root.resolve(variant));
        if (playlist == null) continue;
        for (final segment in playlist
            .split('\n')
            .map((line) => line.trim())
            .where((line) => RegExp(r'^[0-9]+_[0-9]+\.ts$').hasMatch(line))) {
          final file = _path(root.resolve(segment));
          if (await file.exists()) names.add(file.uri.pathSegments.last);
        }
      }
    } catch (_) {
      // The index still provides a safe best-effort delete path.
    }
    return names;
  }

  bool supportsOffline(Uri source) =>
      ['http', 'https'].contains(source.scheme) &&
      source.host.isNotEmpty &&
      source.userInfo.isEmpty &&
      !source.hasQuery &&
      source.path.startsWith('/storage/video-streams/') &&
      source.path.endsWith('/master.m3u8');

  Future<Uri> playbackUri(Uri source) async {
    if (_closed || !supportsOffline(source)) return source;
    try {
      await (_starting ??= _start());
      if (_closed) return source;
      final root = source.resolve('.');
      final id = videoId(source);
      await _loadIndex();
      _roots[id] = root;
      return _local(id, 'master.m3u8');
    } catch (_) {
      _starting = null;
      return source; // Cache failures must not prevent native network playback.
    }
  }

  Future<void> _start() async {
    final directory = await _resolveDirectory();
    await directory.create(recursive: true);
    unawaited(_removeLegacyTempCache());
    if (_closed) return;
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server!.listen((request) => unawaited(_serve(request)));
    if (maxBytes != null) unawaited(_trim());
  }

  /// Downloads every HLS rendition and segment so a completed video can play
  /// from disk when the device is offline. The immutable stream URLs make these
  /// files safe to keep until the user clears the cache.
  Future<void> downloadForOffline(Uri source,
      {String? title, bool automatic = false}) async {
    if (_closed || _clearing || !supportsOffline(source)) return;
    final key = videoId(source);
    if (_cancelledOfflineDownloads.contains(key) || _videoReady.contains(key)) {
      return;
    }
    final pending = _offlineDownloads[key];
    if (pending != null) {
      if (!automatic) _queuedAutomaticDownloads.remove(key)?.complete(true);
      await pending;
      return;
    }
    final complete = Completer<void>();
    _offlineDownloads[key] = complete.future;
    try {
      var manuallyRequested = !automatic;
      if (automatic) {
        final previous = _automaticDownloadTail;
        final startEarly = Completer<bool>();
        _queuedAutomaticDownloads[key] = startEarly;
        _automaticDownloadTail = previous.then((_) => complete.future);
        manuallyRequested =
            await Future.any([previous.then((_) => false), startEarly.future]);
        _queuedAutomaticDownloads.remove(key);
      }
      if (_closed || _clearing || _cancelledOfflineDownloads.contains(key)) {
        return;
      }
      final local = await playbackUri(source);
      if (_closed ||
          _clearing ||
          _cancelledOfflineDownloads.contains(key) ||
          _videoReady.contains(key)) {
        return;
      }
      if (local == source) {
        if (!manuallyRequested) return;
        throw StateError('Offline video cache is unavailable.');
      }
      if (!manuallyRequested) {
        final cachedBytes = await sizeBytes();
        if (cachedBytes >= await _storageAwareLimit(cachedBytes)) return;
      }
      _checkDownloadActive(key);
      _videoFiles.putIfAbsent(key, () => <String>{});
      _videoSources[key] = source.toString();
      if (title != null && title.trim().isNotEmpty) {
        _videoTitles[key] = title.trim();
      }
      _setProgress(key, const OfflineVideoProgress(downloading: true));
      await _downloadOfflineRenditions(source.resolve('.'), key);
      _checkDownloadActive(key);
      _videoReady.add(key);
      await _saveIndex();
      _setProgress(key, const OfflineVideoProgress(ready: true));
    } catch (_) {
      // A partial offline download must never interrupt video playback.
      if (_closed || _clearing || _cancelledOfflineDownloads.contains(key)) {
        return;
      }
      final current = offlineProgress.value[key];
      await _saveIndex();
      _setProgress(
          key,
          OfflineVideoProgress(
            completedSegments: current?.completedSegments ?? 0,
            totalSegments: current?.totalSegments ?? 0,
            failed: true,
          ));
    } finally {
      _offlineDownloads.remove(key);
      complete.complete();
    }
  }

  void _checkDownloadActive(String owner) {
    if (_closed || _clearing || _cancelledOfflineDownloads.contains(owner)) {
      throw StateError('Offline video download cancelled.');
    }
  }

  Future<void> _downloadOfflineRenditions(Uri root, String owner) async {
    final master = await _file(root.resolve('master.m3u8'), owner: owner);
    final variants = (await master.readAsString())
        .split('\n')
        .map((line) => line.trim())
        .where((line) => RegExp(r'^[0-9]+\.m3u8$').hasMatch(line))
        .toSet();
    if (variants.isEmpty) throw const FormatException('Empty master playlist');
    final allSegments = <Uri>[];
    for (final variant in variants) {
      _checkDownloadActive(owner);
      final playlist = await _file(root.resolve(variant), owner: owner);
      final lines = (await playlist.readAsString())
          .split('\n')
          .map((line) => line.trim())
          .toList();
      final segments = lines
          .where((line) => RegExp(r'^[0-9]+_[0-9]+\.ts$').hasMatch(line))
          .map(root.resolve)
          .toList();
      if (segments.isEmpty || !lines.contains('#EXT-X-ENDLIST')) {
        throw const FormatException('Incomplete media playlist');
      }
      allSegments.addAll(segments);
    }
    var completed = 0;
    _setProgress(
        owner,
        OfflineVideoProgress(
          downloading: true,
          totalSegments: allSegments.length,
        ));
    for (final segment in allSegments) {
      _checkDownloadActive(owner);
      await _file(segment, owner: owner);
      completed++;
      _setProgress(
          owner,
          OfflineVideoProgress(
            downloading: true,
            completedSegments: completed,
            totalSegments: allSegments.length,
          ));
    }
  }

  /// Resolves the cache directory without starting the local server so storage
  /// settings can measure or clear it before any playback.
  Future<Directory> _resolveDirectory() async {
    if (_directory != null) return _directory!;
    final base = await getApplicationSupportDirectory();
    _directory = Directory('${base.path}/hrky-video-cache-v2');
    return _directory!;
  }

  /// The cache used to live in the temp directory, which the OS may purge at
  /// any time. Drop leftovers from that location once we have moved to the
  /// application-support directory.
  Future<void> _removeLegacyTempCache() async {
    if (_legacyCleanupDone) return;
    _legacyCleanupDone = true;
    try {
      final legacy = Directory(
          '${(await getTemporaryDirectory()).path}/hrky-video-cache-v1');
      if (await legacy.exists()) await legacy.delete(recursive: true);
    } catch (_) {
      /* Best effort: a stale temp copy must never break playback. */
    }
  }

  /// Bytes currently occupied by cached playlists and segments.
  Future<int> sizeBytes() async {
    try {
      final directory = await _resolveDirectory();
      var total = 0;
      await for (final entry in directory.list(followLinks: false)) {
        if (entry is File) {
          if (entry.path.endsWith('/offline-index.json')) continue;
          try {
            total += (await entry.stat()).size;
          } on FileSystemException {
            /* Raced with a trim or an in-flight rename. */
          }
        }
      }
      return total;
    } catch (_) {
      return 0;
    }
  }

  /// Deletes every cached byte while keeping the local server usable; the next
  /// playback simply re-downloads from the network.
  Future<void> clear() async {
    if (_clearing) return;
    _clearing = true;
    try {
      final directory = await _resolveDirectory();
      for (final id in _offlineDownloads.keys.toList()) {
        await deleteOfflineVideo(id);
      }
      await for (final entry in directory.list(followLinks: false)) {
        if (entry is! File) continue;
        try {
          await entry.delete();
        } on FileSystemException {
          /* Already gone or held by an in-flight download. */
        }
      }
      _videoFiles.clear();
      _videoSources.clear();
      _videoTitles.clear();
      _videoReady.clear();
      offlineProgress.value = const {};
      await _saveIndex();
    } catch (_) {
      /* An unavailable cache must never interrupt the app. */
    } finally {
      _clearing = false;
    }
  }

  Uri _local(String id, String name) => Uri(
      scheme: 'http',
      host: '127.0.0.1',
      port: _server!.port,
      path: '/$_token/$id/$name');

  Future<void> _serve(HttpRequest request) async {
    final response = request.response;
    try {
      final parts = request.uri.pathSegments;
      if (!['GET', 'HEAD'].contains(request.method) ||
          parts.length != 3 ||
          parts[0] != _token ||
          !_roots.containsKey(parts[1]) ||
          !_fileName(parts[2])) {
        response.statusCode = HttpStatus.notFound;
        return;
      }
      final uri = _roots[parts[1]]!.resolve(parts[2]);
      final manifest = parts[2].endsWith('.m3u8');
      response.headers.set(HttpHeaders.contentTypeHeader,
          manifest ? 'application/vnd.apple.mpegurl' : 'video/mp2t');
      response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
      final range = request.headers.value(HttpHeaders.rangeHeader);
      // Stream uncached segments through as they arrive, preserving network timing.
      // Simultaneous requests wait for the same download instead of spending data twice.
      if (!manifest && request.method == 'GET' && range == null) {
        final cached = await _cached(uri);
        if (cached != null) {
          await _trackFile(parts[1], uri);
          await _sendFile(response, cached);
        } else if (_pending.containsKey(uri.toString())) {
          final file = await _pending[uri.toString()]!;
          await _trackFile(parts[1], uri);
          await _sendFile(response, file);
        } else {
          final task = _download(uri, response: response);
          _pending[uri.toString()] = task;
          try {
            await task;
            await _trackFile(parts[1], uri);
          } finally {
            _pending.remove(uri.toString());
          }
        }
      } else {
        final file = await _file(uri, owner: parts[1]);
        if (manifest) {
          final bytes =
              utf8.encode(_rewrite(await file.readAsString(), parts[1]));
          response.contentLength = bytes.length;
          if (request.method != 'HEAD') response.add(bytes);
        } else {
          await _sendFile(response, file,
              range: range, head: request.method == 'HEAD');
        }
      }
    } catch (_) {
      // The native player's existing stream-error handler switches to the original.
      try {
        response.statusCode = HttpStatus.badGateway;
      } catch (_) {}
    } finally {
      try {
        await response.close();
      } catch (_) {}
    }
  }

  String _rewrite(String text, String id) {
    if (!text.startsWith('#EXTM3U'))
      throw const FormatException('Invalid playlist');
    return text.split('\n').map((raw) {
      final line = raw.trim();
      if (line.isEmpty) return line;
      if (line.startsWith('#')) {
        // Our generated MPEG-TS VOD has no encryption keys, maps or external URIs.
        if (line.contains('URI='))
          throw const FormatException('Unsupported playlist');
        return line;
      }
      if (!_fileName(line))
        throw const FormatException('Unexpected segment URL');
      return _local(id, line).toString();
    }).join('\n');
  }

  File _path(Uri uri) => File(
      '${_directory!.path}/${sha256.convert(utf8.encode(uri.toString()))}.cache');

  Future<File?> _cached(Uri uri) async {
    final file = _path(uri);
    try {
      final stat = await file.stat();
      if (stat.type != FileSystemEntityType.file) return null;
      if (maxBytes != null &&
          DateTime.now().difference(stat.modified) > maxAge) {
        await file.delete();
        return null;
      }
      await file.setLastModified(DateTime.now());
      return file;
    } on FileSystemException {
      return null;
    }
  }

  Future<File> _file(Uri uri, {String? owner}) async {
    final cached = await _cached(uri);
    if (cached != null) {
      if (owner != null) await _trackFile(owner, uri);
      return cached;
    }
    if (maxBytes != null) await _trim();
    final key = uri.toString();
    final pending = _pending[key];
    if (pending != null) {
      final file = await pending;
      if (owner != null) await _trackFile(owner, uri);
      return file;
    }
    final task = _download(uri);
    _pending[key] = task;
    try {
      final file = await task;
      if (owner != null) await _trackFile(owner, uri);
      return file;
    } finally {
      _pending.remove(key);
    }
  }

  Future<File> _download(Uri uri, {HttpResponse? response}) async {
    final file = _path(uri);
    final partial = File('${file.path}.part');
    IOSink? sink;
    try {
      final request =
          await _client.getUrl(uri).timeout(const Duration(seconds: 15));
      request.followRedirects = false;
      final upstream =
          await request.close().timeout(const Duration(seconds: 20));
      if (upstream.statusCode != HttpStatus.ok) {
        await upstream.listen(null).cancel();
        throw const HttpException('Video download failed');
      }
      final limit = uri.path.endsWith('.m3u8') ? 1024 * 1024 : 8 * 1024 * 1024;
      final expectedLength = upstream.compressionState ==
              HttpClientResponseCompressionState.decompressed
          ? -1
          : upstream.contentLength;
      if (expectedLength > limit) {
        await upstream.listen(null).cancel();
        throw const HttpException('Video segment too large');
      }
      if (response != null) {
        response.bufferOutput = false;
        if (expectedLength >= 0) response.contentLength = expectedLength;
      }
      sink = partial.openWrite();
      var length = 0;
      await for (final chunk in upstream.timeout(const Duration(seconds: 30))) {
        length += chunk.length;
        if (length > limit)
          throw const HttpException('Video segment too large');
        sink.add(chunk);
        response?.add(chunk);
      }
      if (length == 0 || (expectedLength >= 0 && length != expectedLength)) {
        throw const HttpException('Incomplete video segment');
      }
      await sink.close();
      sink = null;
      if (uri.path.endsWith('.m3u8') &&
          !(await partial.readAsString()).startsWith('#EXTM3U')) {
        throw const FormatException('Invalid playlist');
      }
      await partial.rename(file.path);
      if (maxBytes != null) unawaited(_trim());
      return file;
    } finally {
      await sink?.close();
      if (await partial.exists()) await partial.delete();
    }
  }

  Future<void> _sendFile(HttpResponse response, File file,
      {String? range, bool head = false}) async {
    final length = await file.length();
    var start = 0;
    var end = length;
    response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
    if (range != null) {
      final match = RegExp(r'^bytes=(\d*)-(\d*)$').firstMatch(range);
      if (match == null || (match[1]!.isEmpty && match[2]!.isEmpty)) {
        response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        return;
      }
      if (match[1]!.isEmpty) {
        start = max(0, length - int.parse(match[2]!));
      } else {
        start = int.parse(match[1]!);
        if (match[2]!.isNotEmpty) end = min(length, int.parse(match[2]!) + 1);
      }
      if (start >= end) {
        response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        response.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$length');
        return;
      }
      response.statusCode = HttpStatus.partialContent;
      response.headers.set(
          HttpHeaders.contentRangeHeader, 'bytes $start-${end - 1}/$length');
    }
    response.contentLength = end - start;
    if (!head) await response.addStream(file.openRead(start, end));
  }

  Future<void> _trim() {
    if (_trimming != null) return _trimming!;
    final task = _trimFiles();
    _trimming = task;
    return task.whenComplete(() => _trimming = null);
  }

  Future<void> _trimFiles() async {
    try {
      final entries = <MapEntry<File, FileStat>>[];
      await for (final entry in _directory!.list()) {
        if (entry is File && entry.path.endsWith('.part')) {
          if (DateTime.now().difference((await entry.stat()).modified) >
              const Duration(hours: 1)) {
            await entry.delete();
          }
        }
        if (entry is File && entry.path.endsWith('.cache')) {
          entries.add(MapEntry(entry, await entry.stat()));
        }
      }
      entries.sort((a, b) => a.value.modified.compareTo(b.value.modified));
      var total = entries.fold<int>(0, (sum, entry) => sum + entry.value.size);
      final maxCacheBytes = await _storageAwareLimit(total);
      for (final entry in entries) {
        if (total <= maxCacheBytes &&
            DateTime.now().difference(entry.value.modified) <= maxAge) continue;
        try {
          await entry.key.delete();
          total -= entry.value.size;
        } on FileSystemException {/* Another read/trim may have removed it. */}
      }
    } on FileSystemException {
      /* Full/unavailable cache must not interrupt playback. */
    }
  }

  Future<int> _storageAwareLimit(int cachedBytes) async {
    final fixedLimit = maxBytes;
    if (fixedLimit != null) return fixedLimit;
    try {
      final info = await _storageChannel
          .invokeMapMethod<String, Object?>('getStorageInfo');
      final available = (info?['availableBytes'] as num?)?.toInt();
      final total = (info?['totalBytes'] as num?)?.toInt() ?? 0;
      if (available == null || available < 0 || total <= 0) {
        return 2 * 1024 * 1024 * 1024;
      }
      // Use available device storage as the cache budget while preserving at
      // least 512 MB or 10% of the device capacity for normal app use.
      final reserve = max(minimumFreeBytes, total ~/ 10).toInt();
      return max(0, available + cachedBytes - reserve).toInt();
    } catch (_) {
      // Cache policy errors must never block playback.
      return 2 * 1024 * 1024 * 1024;
    }
  }

  Future<void> flush() async {
    await Future.wait(_pending.values.toList().map((task) async {
      try {
        await task;
      } catch (_) {/* Failed downloads are never committed. */}
    }));
    await _trimming;
    await _indexWrites;
  }

  Future<void> close() async {
    _closed = true;
    for (final cancelled in _queuedAutomaticDownloads.values) {
      cancelled.complete(false);
    }
    await _server?.close(force: true);
    _client.close(force: true);
    await Future.wait(_offlineDownloads.values.toList());
    await flush();
  }
}
