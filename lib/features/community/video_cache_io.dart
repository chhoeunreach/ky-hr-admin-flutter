import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:path_provider/path_provider.dart';

@immutable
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
      this.maxAutomaticBytes = 512 * 1024 * 1024,
      this.minimumFreeBytes = 512 * 1024 * 1024,
      this.maxAge = const Duration(days: 7)})
      : _directory = directory;

  static final instance = CommunityVideoCache();
  static const _storageChannel = MethodChannel('cnattendance/device_storage');
  final int? maxBytes;
  final int maxAutomaticBytes;
  final int minimumFreeBytes;
  final Duration maxAge;
  Directory? _directory;
  final _client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  final _roots = <String, Uri>{};
  final _directSources = <String, Uri>{};
  final _pending = <String, Future<File>>{};
  final _offlineDownloads = <String, Future<void>>{};
  final _queuedAutomaticDownloads = <String, Completer<bool>>{};
  final _videoFiles = <String, Set<String>>{};
  final _videoSources = <String, String>{};
  final _videoTitles = <String, String>{};
  final _videoReady = <String>{};
  final _automaticAccess = <String, int>{};
  final _manualDownloads = <String>{};
  final _waitingForWifi = <String>{};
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
  StreamSubscription<List<ConnectivityResult>>? _wifiSubscription;
  AppLifecycleListener? _wifiLifecycle;
  bool _closed = false;
  bool _clearing = false;
  bool _legacyCleanupDone = false;

  static bool _fileName(String name) =>
      RegExp(r'^(?:master|[0-9]+)\.m3u8$|^[0-9]+_[0-9]+\.ts$').hasMatch(name);

  static bool _isHls(Uri source) =>
      source.path.startsWith('/storage/video-streams/') &&
      source.path.endsWith('/master.m3u8');

  static const _videoContentTypes = {
    'mp4': 'video/mp4',
    'mov': 'video/quicktime',
    'm4v': 'video/mp4',
    'webm': 'video/webm',
  };

  static String _extension(Uri source) =>
      source.path.split('.').last.toLowerCase();

  String videoId(Uri source) => sha256
      .convert(utf8
          .encode((_isHls(source) ? source.resolve('.') : source).toString()))
      .toString();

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
          final automaticAccess = value['automaticAccess'];
          if (automaticAccess is int) _automaticAccess[id] = automaticAccess;
          if (value['manual'] == true ||
              (value['ready'] == true && automaticAccess is! int)) {
            _manualDownloads.add(id);
          }
          if (value['ready'] == true) {
            _videoReady.add(id);
          } else if (source != null &&
              supportsOffline(source) &&
              value['waitingForWifi'] == true) {
            _waitingForWifi.add(id);
            _setProgress(id, const OfflineVideoProgress(waitingForWifi: true));
          }
        }
      } catch (_) {
        // A damaged index must not prevent cached files from playing.
      }
    }();
    _indexLoading = task;
    await task;
    if (_waitingForWifi.isNotEmpty) {
      _watchWifi();
      unawaited(_resumeWaitingDownloads());
    }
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
            'automaticAccess': _automaticAccess[id],
            'manual': _manualDownloads.contains(id),
            'waitingForWifi': _waitingForWifi.contains(id),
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
    if (_clearing || _cancelledOfflineDownloads.contains(id)) return;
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
      final ready = await _verifyReady(id, source);
      if (!_videoFiles.containsKey(id)) continue;
      records.add(OfflineVideoRecord(
        id: id,
        title: _videoTitles[id] ?? 'Video ${id.substring(0, 8)}',
        source: source,
        ready: ready,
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
    final queued = _queuedAutomaticDownloads.remove(id);
    if (queued != null && !queued.isCompleted) queued.complete(false);
    final active = _offlineDownloads[id];
    if (active != null) await active;
    await _removeOfflineVideo(id);
    _cancelledOfflineDownloads.remove(id);
  }

  Future<void> _removeOfflineVideo(String id) async {
    final names = _videoFiles.remove(id) ?? <String>{};
    final source = Uri.tryParse(_videoSources[id] ?? '');
    if (source != null) names.addAll(await _indexedFilesForSource(source));
    _videoReady.remove(id);
    _directSources.remove(id);
    _automaticAccess.remove(id);
    _manualDownloads.remove(id);
    _waitingForWifi.remove(id);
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
  }

  Future<Set<String>> _indexedFilesForSource(Uri source) async {
    if (!_isHls(source)) {
      final file = _path(source);
      return await file.exists() ? {file.uri.pathSegments.last} : {};
    }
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

  bool supportsOffline(Uri source) {
    if (!['http', 'https'].contains(source.scheme) ||
        source.host.isEmpty ||
        source.userInfo.isNotEmpty ||
        source.hasFragment) return false;

    // HLS downloads expect a stable master playlist whose child playlists and
    // segments are resolved relative to the same directory. Query-signed HLS
    // links need per-request credentials propagated to each child, so leave
    // those to the native player instead of showing a button that cannot work.
    if (_isHls(source)) return !source.hasQuery;

    // Direct media URLs can be signed with query parameters. Keep the full URL
    // as the cache identity and request target so those upload links remain
    // downloadable. HTTPS video files can live on a CDN; plain HTTP is only
    // accepted for this app's own uploaded media routes.
    final uploadedHttp = source.scheme == 'http' &&
        (source.path.startsWith('/storage/community/') ||
            source.path.startsWith('/storage/stories/'));
    return (source.scheme == 'https' || uploadedHttp) &&
        _videoContentTypes.containsKey(_extension(source));
  }

  Future<Uri> playbackUri(Uri source) async {
    if (_closed || !supportsOffline(source)) return source;
    if (!_isHls(source)) {
      await _loadIndex();
      if (!_videoReady.contains(videoId(source))) return source;
    }
    final local = await _registerPlaybackSource(source);
    if (local == null ||
        (!_isHls(source) && !_videoReady.contains(videoId(source)))) {
      return source;
    }
    return local;
  }

  Future<Uri?> _registerPlaybackSource(Uri source) async {
    if (_closed || !supportsOffline(source)) return null;
    try {
      await (_starting ??= _start());
      if (_closed) return null;
      final id = videoId(source);
      await _loadIndex();
      await _verifyReady(id, source);
      if (_isHls(source)) {
        _roots[id] = source.resolve('.');
        return _local(id, 'master.m3u8');
      }
      if (_videoReady.contains(id)) _directSources[id] = source;
      return _local(id, 'video.${_extension(source)}');
    } catch (_) {
      _starting = null;
      return null;
    }
  }

  Future<void> _start() async {
    final directory = await _resolveDirectory();
    await directory.create(recursive: true);
    unawaited(_removeLegacyTempCache());
    if (_closed) return;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    if (_closed) {
      await server.close(force: true);
      return;
    }
    _server = server;
    server.listen((request) => unawaited(_serve(request)));
    if (maxBytes != null) unawaited(_trim());
  }

  /// Downloads a community upload or all its HLS renditions for offline playback.
  Future<void> downloadForOffline(Uri source,
      {String? title, bool automatic = false}) async {
    if (_closed || _clearing || !supportsOffline(source)) return;
    final key = videoId(source);
    if (_cancelledOfflineDownloads.contains(key)) return;
    final pending = _offlineDownloads[key];
    if (pending != null) {
      final queued = _queuedAutomaticDownloads[key];
      if (!automatic && queued != null && !queued.isCompleted) {
        queued.complete(true);
      }
      await pending;
      return;
    }
    final complete = Completer<void>();
    _offlineDownloads[key] = complete.future;
    var manuallyRequested = !automatic;
    try {
      if (automatic) {
        final previous = _automaticDownloadTail;
        final startEarly = Completer<bool>();
        _queuedAutomaticDownloads[key] = startEarly;
        _automaticDownloadTail = previous.then((_) => complete.future);
        manuallyRequested =
            await Future.any([previous.then((_) => false), startEarly.future]);
      }
      if (_closed || _clearing || _cancelledOfflineDownloads.contains(key)) {
        return;
      }
      final local = await _registerPlaybackSource(source);
      if (_closed || _clearing || _cancelledOfflineDownloads.contains(key)) {
        return;
      }
      if (_videoReady.contains(key)) {
        if (_automaticAccess.containsKey(key)) {
          if (manuallyRequested ||
              _queuedAutomaticDownloads[key]?.isCompleted == true) {
            _automaticAccess.remove(key);
            _manualDownloads.add(key);
          } else {
            _automaticAccess[key] = DateTime.now().millisecondsSinceEpoch;
          }
          await _saveIndex();
        }
        return;
      }
      var wifiAvailable = true;
      if (!manuallyRequested) {
        if (local != null) wifiAvailable = await _hasWifi();
        final queued = _queuedAutomaticDownloads[key];
        if (queued != null && queued.isCompleted) {
          manuallyRequested = await queued.future;
        }
        if (!manuallyRequested && local == null) return;
      }
      _queuedAutomaticDownloads.remove(key);
      _checkDownloadActive(key);
      if (local == null) {
        throw StateError('Offline video cache is unavailable.');
      }
      _videoFiles.putIfAbsent(key, () => <String>{});
      _videoSources[key] = source.toString();
      if (title != null && title.trim().isNotEmpty) {
        _videoTitles[key] = title.trim();
      }
      if (manuallyRequested) {
        _automaticAccess.remove(key);
        _manualDownloads.add(key);
        _waitingForWifi.remove(key);
        await _saveIndex();
      } else {
        if (!_manualDownloads.contains(key)) {
          _automaticAccess[key] = DateTime.now().millisecondsSinceEpoch;
        }
        if (!wifiAvailable) throw const _WifiUnavailable();
      }
      _setProgress(key, const OfflineVideoProgress(downloading: true));
      if (_isHls(source)) {
        await _downloadOfflineRenditions(source.resolve('.'), key,
            wifiOnly: !manuallyRequested);
      } else {
        await _downloadOfflineFile(source, key, wifiOnly: !manuallyRequested);
      }
      if (!await _hasOfflineFiles(source)) {
        throw const FormatException('Incomplete offline download');
      }
      _checkDownloadActive(key);
      _waitingForWifi.remove(key);
      _videoReady.add(key);
      await _saveIndex();
      _setProgress(key, const OfflineVideoProgress(ready: true));
    } catch (error) {
      // A partial offline download must never interrupt video playback.
      if (_closed || _clearing || _cancelledOfflineDownloads.contains(key)) {
        return;
      }
      final current = offlineProgress.value[key];
      final waiting = !manuallyRequested &&
          (error is _WifiUnavailable ||
              (error is! _AutomaticStorageFull && !await _hasWifi()));
      if (_closed || _clearing || _cancelledOfflineDownloads.contains(key)) {
        return;
      }
      if (waiting) {
        _waitingForWifi.add(key);
        _watchWifi();
      } else {
        _waitingForWifi.remove(key);
      }
      if (error is _AutomaticStorageFull) {
        _cancelledOfflineDownloads.add(key);
        try {
          await _removeOfflineVideo(key);
        } finally {
          _cancelledOfflineDownloads.remove(key);
        }
      }
      await _saveIndex();
      _setProgress(
          key,
          OfflineVideoProgress(
            completedSegments: current?.completedSegments ?? 0,
            totalSegments: current?.totalSegments ?? 0,
            completedBytes: current?.completedBytes ?? 0,
            totalBytes: current?.totalBytes ?? 0,
            failed: !waiting,
            waitingForWifi: waiting,
          ));
    } finally {
      _queuedAutomaticDownloads.remove(key);
      _offlineDownloads.remove(key);
      complete.complete();
      if (_waitingForWifi.contains(key)) unawaited(_resumeWaitingDownloads());
    }
  }

  void _watchWifi() {
    if (_closed) return;
    _wifiLifecycle ??= AppLifecycleListener(
      onResume: () => unawaited(_resumeWaitingDownloads()),
    );
    _wifiSubscription ??= Connectivity().onConnectivityChanged.listen(
      (results) {
        if (results.contains(ConnectivityResult.wifi)) {
          unawaited(_resumeWaitingDownloads());
        }
      },
      onError: (Object _) {},
    );
  }

  Future<void> _resumeWaitingDownloads() async {
    if (_closed || _clearing || _waitingForWifi.isEmpty || !await _hasWifi()) {
      return;
    }
    for (final id in _waitingForWifi.toList()) {
      if (_offlineDownloads.containsKey(id)) continue;
      final source = Uri.tryParse(_videoSources[id] ?? '');
      if (source != null) {
        unawaited(downloadForOffline(source,
            title: _videoTitles[id], automatic: true));
      }
    }
  }

  Future<bool> _hasWifi() async {
    try {
      final results = await Connectivity().checkConnectivity();
      return results.contains(ConnectivityResult.wifi);
    } catch (_) {
      return false;
    }
  }

  void _checkDownloadActive(String owner) {
    if (_closed || _clearing || _cancelledOfflineDownloads.contains(owner)) {
      throw StateError('Offline video download cancelled.');
    }
  }

  Future<void> _downloadOfflineFile(Uri source, String owner,
      {required bool wifiOnly}) async {
    final budget = _automaticAccess.containsKey(owner)
        ? await _automaticBudget(owner)
        : null;
    final file = _path(source);
    final cachedBytes = await file.exists() ? await file.length() : 0;
    if (cachedBytes > 0) {
      if (budget != null) {
        budget.videoBytes = cachedBytes;
        budget.remaining -= cachedBytes;
        await _enforceAutomaticBudget(budget);
      }
    } else {
      final wifiCheck = Stopwatch()..start();
      var lastWifiCheckBytes = 0;
      var previousBytes = 0;
      var previousPercent = -1;
      await _download(source, onProgress: (bytes, total) async {
        _checkDownloadActive(owner);
        if (wifiOnly &&
            (bytes == 0 ||
                bytes - lastWifiCheckBytes >= 256 * 1024 ||
                wifiCheck.elapsedMilliseconds >= 500)) {
          if (!await _hasWifi()) throw const _WifiUnavailable();
          wifiCheck.reset();
          lastWifiCheckBytes = bytes;
          _checkDownloadActive(owner);
        }
        if (budget != null) {
          if (bytes == 0 && total > maxAutomaticBytes) {
            throw const _AutomaticStorageFull();
          }
          final received = bytes - previousBytes;
          budget.videoBytes = bytes;
          budget.remaining -= received;
          budget.deviceRemaining -= received;
          await _enforceAutomaticBudget(budget);
        }
        previousBytes = bytes;
        final percent = total > 0 ? (100 * bytes / total).round() : -1;
        if (percent != previousPercent) {
          previousPercent = percent;
          _setProgress(
              owner,
              OfflineVideoProgress(
                downloading: true,
                completedBytes: bytes,
                totalBytes: total,
              ));
        }
      });
    }
    await _trackFile(owner, source);
  }

  Future<void> _downloadOfflineRenditions(Uri root, String owner,
      {required bool wifiOnly}) async {
    final budget = _automaticAccess.containsKey(owner)
        ? await _automaticBudget(owner)
        : null;
    Future<File> getFile(Uri uri) async {
      if (wifiOnly && !await _hasWifi()) {
        throw const _WifiUnavailable();
      }
      _checkDownloadActive(owner);
      final alreadyCached = budget != null && await _path(uri).exists();
      final file = await _file(uri, owner: owner);
      if (budget != null) {
        final bytes = await file.length();
        budget.videoBytes += bytes;
        budget.remaining -= bytes;
        if (!alreadyCached) budget.deviceRemaining -= bytes;
        await _enforceAutomaticBudget(budget);
      }
      return file;
    }

    final allSegments = await _offlineSegments(root, getFile);
    var completed = 0;
    _setProgress(
        owner,
        OfflineVideoProgress(
          downloading: true,
          totalSegments: allSegments.length,
        ));
    for (final segment in allSegments) {
      await getFile(segment);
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

  Future<Set<Uri>> _offlineSegments(
      Uri root, Future<File> Function(Uri) getFile) async {
    final master = await getFile(root.resolve('master.m3u8'));
    final variants = _playlistEntries(
        await master.readAsString(), RegExp(r'^[0-9]+\.m3u8$'));
    final allSegments = <Uri>{};
    for (final variant in variants) {
      final playlist = await getFile(root.resolve(variant));
      final segments = _playlistEntries(
          await playlist.readAsString(), RegExp(r'^[0-9]+_[0-9]+\.ts$'),
          requireEnd: true);
      allSegments.addAll(segments.map(root.resolve));
    }
    return allSegments;
  }

  Set<String> _playlistEntries(String text, RegExp name,
      {bool requireEnd = false}) {
    final lines = text.split('\n').map((line) => line.trim()).toList();
    final entries =
        lines.where((line) => line.isNotEmpty && !line.startsWith('#')).toSet();
    if (lines.first != '#EXTM3U' ||
        lines.any((line) => line.startsWith('#') && line.contains('URI=')) ||
        entries.isEmpty ||
        !entries.every(name.hasMatch) ||
        (requireEnd && !lines.contains('#EXT-X-ENDLIST'))) {
      throw const FormatException('Invalid offline video playlist');
    }
    return entries;
  }

  Future<bool> _verifyReady(String id, Uri source) async {
    if (!_videoReady.contains(id)) return false;
    if (!await _hasOfflineFiles(source)) {
      _invalidateReady(id);
      return false;
    }
    if (!_videoReady.contains(id)) return false;
    if (offlineProgress.value[id]?.ready != true) {
      _setProgress(id, const OfflineVideoProgress(ready: true));
    }
    return true;
  }

  Future<bool> _hasOfflineFiles(Uri source) async {
    if (!supportsOffline(source)) return false;
    Future<File> readFile(Uri uri) async {
      final file = _path(uri);
      if (await file.length() == 0) {
        throw const FormatException('Empty cached video file');
      }
      return file;
    }

    try {
      if (!_isHls(source)) {
        await readFile(source);
        return true;
      }
      final segments =
          (await _offlineSegments(source.resolve('.'), readFile)).toList();
      const batchSize = 32;
      for (var index = 0; index < segments.length; index += batchSize) {
        await Future.wait(segments.skip(index).take(batchSize).map(readFile));
      }
    } catch (_) {
      return false;
    }
    return true;
  }

  void _invalidateReady(String id) {
    if (!_videoReady.remove(id)) return;
    _setProgress(id, const OfflineVideoProgress(failed: true));
    unawaited(_saveIndex());
  }

  Future<_AutomaticDownloadBudget> _automaticBudget(String owner) async {
    final cachedBytes = await sizeBytes();
    final budget = _AutomaticDownloadBudget(
      remaining: maxAutomaticBytes,
      deviceRemaining: (await _storageAwareLimit(cachedBytes)) - cachedBytes,
    );
    final otherVideos = _automaticAccess.entries.toList()
      ..sort((a, b) => a.value.compareTo(b.value));
    for (final entry in otherVideos) {
      final id = entry.key;
      if (id == owner) continue;
      final names = {...?_videoFiles[id]};
      final source = Uri.tryParse(_videoSources[id] ?? '');
      if (source != null && !_videoReady.contains(id)) {
        names.addAll(await _indexedFilesForSource(source));
      }
      var bytes = 0;
      for (final name in names) {
        try {
          bytes += await File('${_directory!.path}/$name').length();
        } on FileSystemException {
          // A concurrent deletion may already have released the storage.
        }
      }
      budget.remaining -= bytes;
      if (!_offlineDownloads.containsKey(id) && bytes > 0) {
        budget.candidates.add((id: id, accessedAt: entry.value, bytes: bytes));
      }
    }
    return budget;
  }

  Future<void> _enforceAutomaticBudget(_AutomaticDownloadBudget budget) async {
    if (budget.videoBytes > maxAutomaticBytes) {
      throw const _AutomaticStorageFull();
    }
    while (budget.remaining < 0 || budget.deviceRemaining < 0) {
      if (budget.candidates.isEmpty) throw const _AutomaticStorageFull();
      final candidate = budget.candidates.removeAt(0);
      if (_automaticAccess[candidate.id] != candidate.accessedAt ||
          _offlineDownloads.containsKey(candidate.id)) continue;
      _cancelledOfflineDownloads.add(candidate.id);
      try {
        await _removeOfflineVideo(candidate.id);
      } finally {
        _cancelledOfflineDownloads.remove(candidate.id);
      }
      budget.remaining += candidate.bytes;
      budget.deviceRemaining += candidate.bytes;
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
      _directSources.clear();
      _automaticAccess.clear();
      _manualDownloads.clear();
      _waitingForWifi.clear();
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
          parts[0] != _token) {
        response.statusCode = HttpStatus.notFound;
        return;
      }
      final range = request.headers.value(HttpHeaders.rangeHeader);
      final direct = _directSources[parts[1]];
      if (direct != null && parts[2] == 'video.${_extension(direct)}') {
        final file =
            _videoReady.contains(parts[1]) ? await _cached(direct) : null;
        if (file == null) {
          _invalidateReady(parts[1]);
          response.statusCode = HttpStatus.notFound;
          return;
        }
        response.headers.set(HttpHeaders.contentTypeHeader,
            _videoContentTypes[_extension(direct)]!);
        response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
        await _sendFile(response, file,
            range: range, head: request.method == 'HEAD');
        return;
      }
      if (!_roots.containsKey(parts[1]) || !_fileName(parts[2])) {
        response.statusCode = HttpStatus.notFound;
        return;
      }
      final uri = _roots[parts[1]]!.resolve(parts[2]);
      final manifest = parts[2].endsWith('.m3u8');
      response.headers.set(HttpHeaders.contentTypeHeader,
          manifest ? 'application/vnd.apple.mpegurl' : 'video/mp2t');
      response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
      // Stream uncached segments through as they arrive, preserving network timing.
      // Simultaneous requests wait for the same download instead of spending data twice.
      if (!manifest && request.method == 'GET' && range == null) {
        final cached = await _cached(uri);
        if (cached != null) {
          await _trackFile(parts[1], uri);
          await _sendFile(response, cached);
        } else if (_pending.containsKey(uri.toString())) {
          _invalidateReady(parts[1]);
          final file = await _pending[uri.toString()]!;
          await _trackFile(parts[1], uri);
          await _sendFile(response, file);
        } else {
          _invalidateReady(parts[1]);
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
    if (owner != null) _invalidateReady(owner);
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

  Future<File> _download(Uri uri,
      {HttpResponse? response,
      Future<void> Function(int bytes, int total)? onProgress}) async {
    final file = _path(uri);
    final partial = File('${file.path}.part');
    IOSink? sink;
    try {
      final upstream = await _openDownloadResponse(uri);
      if (upstream.statusCode != HttpStatus.ok) {
        await upstream.listen(null).cancel();
        throw const HttpException('Video download failed');
      }
      const megabyte = 1024 * 1024;
      final direct = onProgress != null;
      final limit = (direct
              ? 2048
              : uri.path.endsWith('.m3u8')
                  ? 1
                  : 8) *
          megabyte;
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
      if (direct) {
        final contentType = upstream.headers.contentType?.mimeType;
        if (contentType != null &&
            !contentType.startsWith('video/') &&
            contentType != 'application/octet-stream') {
          await upstream.listen(null).cancel();
          throw const FormatException('Expected a video file');
        }
      }
      sink = partial.openWrite();
      var length = 0;
      var lastFlush = 0;
      await for (final chunk in upstream.timeout(const Duration(seconds: 30))) {
        if (direct && length == 0) await onProgress(0, expectedLength);
        length += chunk.length;
        if (length > limit)
          throw const HttpException('Video segment too large');
        if (direct) await onProgress(length, expectedLength);
        sink.add(chunk);
        response?.add(chunk);
        if (direct && length - lastFlush >= megabyte) {
          await sink.flush();
          lastFlush = length;
        }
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

  Future<HttpClientResponse> _openDownloadResponse(Uri source) async {
    var uri = source;
    for (var redirects = 0; redirects <= 5; redirects++) {
      final request =
          await _client.getUrl(uri).timeout(const Duration(seconds: 15));
      request.followRedirects = false;
      final response =
          await request.close().timeout(const Duration(seconds: 20));
      if (![301, 302, 303, 307, 308].contains(response.statusCode)) {
        return response;
      }
      final location = response.headers.value(HttpHeaders.locationHeader);
      if (redirects == 5 || location == null || location.isEmpty) {
        await response.drain<void>();
        throw const HttpException('Video download redirect failed');
      }
      final destination = uri.resolve(location);
      await response.drain<void>();
      final sameOrigin = destination.origin == uri.origin;
      if (!['http', 'https'].contains(destination.scheme) ||
          destination.host.isEmpty ||
          destination.userInfo.isNotEmpty ||
          destination.hasFragment ||
          (!sameOrigin && destination.scheme != 'https')) {
        throw const HttpException('Video download redirect is not allowed');
      }
      uri = destination;
    }
    throw const HttpException('Too many video download redirects');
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
    if (_closed) return;
    _closed = true;
    _wifiLifecycle?.dispose();
    await _wifiSubscription?.cancel();
    for (final cancelled in _queuedAutomaticDownloads.values) {
      if (!cancelled.isCompleted) cancelled.complete(false);
    }
    await _server?.close(force: true);
    _client.close(force: true);
    await Future.wait(_offlineDownloads.values.toList());
    await flush();
  }
}

class _WifiUnavailable implements Exception {
  const _WifiUnavailable();
}

class _AutomaticStorageFull implements Exception {
  const _AutomaticStorageFull();
}

class _AutomaticDownloadBudget {
  _AutomaticDownloadBudget(
      {required this.remaining, required this.deviceRemaining});

  int remaining;
  int deviceRemaining;
  int videoBytes = 0;
  final candidates = <({String id, int accessedAt, int bytes})>[];
}
