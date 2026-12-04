import 'dart:async';
import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:cnattendance/core/ky_security/ky_http.dart';
import 'package:cnattendance/data/source/datastore/preferences.dart';
import 'package:cnattendance/utils/constant.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:cnattendance/core/theme/app_colors.dart';

class ChatVoiceBubble extends StatefulWidget {
  final String mediaUrl;
  final String mediaPath;
  final bool isIncoming;
  final bool lightIncoming;
  final int? durationSeconds;

  const ChatVoiceBubble({
    super.key,
    required this.mediaUrl,
    this.mediaPath = '',
    required this.isIncoming,
    this.lightIncoming = false,
    this.durationSeconds,
  });

  @override
  State<ChatVoiceBubble> createState() => _ChatVoiceBubbleState();
}

class _ChatVoiceBubbleState extends State<ChatVoiceBubble> {
  final AudioPlayer _audioPlayer = AudioPlayer();
  StreamSubscription<void>? _completeSubscription;
  StreamSubscription<Duration>? _positionSubscription;
  StreamSubscription<Duration>? _durationSubscription;
  StreamSubscription<PlayerState>? _playerStateSubscription;
  bool _isPlaying = false;
  bool _isLoading = false;
  Duration _position = Duration.zero;
  Duration? _audioDuration;

  static final AudioContext _voiceAudioContext = AudioContext(
    android: const AudioContextAndroid(
      contentType: AndroidContentType.speech,
      usageType: AndroidUsageType.media,
      audioFocus: AndroidAudioFocus.gainTransient,
    ),
    iOS: AudioContextIOS(
      category: AVAudioSessionCategory.playback,
    ),
  );

  @override
  void initState() {
    super.initState();
    _audioPlayer.setReleaseMode(ReleaseMode.stop);
    _completeSubscription = _audioPlayer.onPlayerComplete.listen((_) {
      if (!mounted) {
        return;
      }
      setState(() {
        _isPlaying = false;
        _position = Duration.zero;
      });
    });
    _positionSubscription = _audioPlayer.onPositionChanged.listen((position) {
      if (!mounted) {
        return;
      }
      setState(() {
        _position = position;
      });
    });
    _durationSubscription = _audioPlayer.onDurationChanged.listen((duration) {
      if (!mounted) {
        return;
      }
      setState(() {
        _audioDuration = duration;
      });
    });
    _playerStateSubscription =
        _audioPlayer.onPlayerStateChanged.listen((state) {
      if (!mounted) {
        return;
      }
      if (state == PlayerState.stopped || state == PlayerState.completed) {
        setState(() {
          _isPlaying = false;
          if (state == PlayerState.completed) {
            _position = Duration.zero;
          }
        });
      }
    });
  }

  @override
  void dispose() {
    _completeSubscription?.cancel();
    _positionSubscription?.cancel();
    _durationSubscription?.cancel();
    _playerStateSubscription?.cancel();
    _audioPlayer.dispose();
    super.dispose();
  }

  Future<void> _togglePlayback() async {
    if (_isPlaying) {
      await _audioPlayer.pause();
      setState(() {
        _isPlaying = false;
      });
      return;
    }

    try {
      if (mounted) {
        setState(() {
          _isLoading = true;
        });
      }
      final playbackUrls =
          await _playbackUrls(widget.mediaUrl, widget.mediaPath);
      if (playbackUrls.isEmpty) {
        throw const FormatException('Voice message URL is empty');
      }
      late final ({Uint8List bytes, String? mimeType}) audio;
      Object? lastDownloadError;
      var downloaded = false;
      for (final playbackUrl in playbackUrls) {
        try {
          audio = await _downloadAudio(playbackUrl);
          downloaded = true;
          break;
        } catch (error) {
          lastDownloadError = error;
          debugPrint('[VOICE_PLAYBACK] source failed: $error');
        }
      }
      if (!downloaded) {
        throw lastDownloadError ??
            const FormatException('Voice media could not be downloaded');
      }
      await _audioPlayer
          .play(
            BytesSource(audio.bytes, mimeType: audio.mimeType),
            ctx: _voiceAudioContext,
            mode: PlayerMode.mediaPlayer,
          )
          .timeout(const Duration(seconds: 12));
      if (!mounted) {
        return;
      }
      setState(() {
        _isPlaying = true;
        _isLoading = false;
      });
    } catch (error, stackTrace) {
      debugPrint('[VOICE_PLAYBACK] failed: $error');
      debugPrintStack(stackTrace: stackTrace);
      await _audioPlayer.stop();
      if (!mounted) {
        return;
      }
      setState(() {
        _isPlaying = false;
        _isLoading = false;
      });
      showToast(_playbackErrorMessage(error));
    }
  }

  Future<({Uint8List bytes, String? mimeType})> _downloadAudio(
      String url) async {
    final uri = Uri.parse(url);
    final appUri = Uri.tryParse((await Preferences().getAppUrl()).trim());
    final token = await Preferences().getToken();
    final response = await KyHttp.get(
      uri,
      headers: {
        'Accept': 'audio/*, application/octet-stream;q=0.9, */*;q=0.8',
        if (token.trim().isNotEmpty &&
            appUri != null &&
            appUri.scheme == uri.scheme &&
            appUri.host == uri.host &&
            appUri.port == uri.port)
          'Authorization': 'Bearer $token',
      },
      timeout: const Duration(seconds: 30),
    );
    if (response.statusCode != HttpStatus.ok &&
        response.statusCode != HttpStatus.partialContent) {
      throw HttpException(
        'Voice download failed with HTTP ${response.statusCode}',
        uri: uri,
      );
    }
    if (response.bodyBytes.isEmpty) {
      throw const FormatException('Voice message is empty');
    }

    final responseMime =
        response.headers['content-type']?.split(';').first.trim().toLowerCase();
    if (responseMime != null &&
        (responseMime == 'text/html' ||
            responseMime == 'application/json' ||
            responseMime.startsWith('text/'))) {
      throw FormatException(
        'Voice URL returned a non-audio response ($responseMime)',
      );
    }

    final extension = uri.path.toLowerCase().split('.').last;
    final mimeType =
        responseMime == null || responseMime == 'application/octet-stream'
            ? switch (extension) {
                'm4a' || 'mp4' => 'audio/mp4',
                'mp3' => 'audio/mpeg',
                'wav' => 'audio/wav',
                'aac' => 'audio/aac',
                'ogg' || 'oga' => 'audio/ogg',
                'webm' => 'audio/webm',
                _ => null,
              }
            : responseMime;
    return (bytes: response.bodyBytes, mimeType: mimeType);
  }

  @override
  Widget build(BuildContext context) {
    final foreground = widget.isIncoming && widget.lightIncoming
        ? const Color(0xFF60718A)
        : AppColors.white;
    final secondary = widget.isIncoming && widget.lightIncoming
        ? const Color(0xFF77849A)
        : AppColors.white;
    final playBackground =
        widget.isIncoming ? AppColors.customFF1684F8 : AppColors.custom26000000;
    const playForeground = AppColors.white;
    final activeColor = widget.isIncoming && widget.lightIncoming
        ? const Color(0xFF1677D2)
        : AppColors.white;
    final progress = _playbackProgress();

    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 210, maxWidth: 260),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: _togglePlayback,
            child: Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: playBackground,
                shape: BoxShape.circle,
              ),
              child: _isLoading
                  ? const Padding(
                      padding: EdgeInsets.all(9),
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: AppColors.white,
                      ),
                    )
                  : Icon(
                      _isPlaying
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded,
                      color: playForeground,
                      size: 25,
                    ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: SizedBox(
              height: 30,
              child: _Waveform(
                baseColor: foreground,
                activeColor: activeColor,
                isPlaying: _isPlaying,
                progress: progress,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Text(
            _formatDuration(_displaySeconds()),
            style: TextStyle(
              color: secondary,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  double _playbackProgress() {
    final duration = _audioDuration ??
        (widget.durationSeconds == null
            ? null
            : Duration(seconds: widget.durationSeconds!));
    if (duration == null || duration.inMilliseconds <= 0) {
      return 0;
    }

    return (_position.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0);
  }

  int _displaySeconds() {
    if (_isPlaying && _position.inSeconds > 0) {
      return _position.inSeconds;
    }

    final duration = _audioDuration;
    if (duration != null && duration.inSeconds > 0) {
      return duration.inSeconds;
    }

    final fallback = widget.durationSeconds;
    return fallback == null || fallback <= 0 ? 0 : fallback;
  }

  String _formatDuration(int totalSeconds) {
    final minutes = totalSeconds ~/ 60;
    final seconds = totalSeconds % 60;
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }

  Future<List<String>> _playbackUrls(String value, String mediaPath) async {
    final url = value.trim();
    final path = mediaPath.trim();
    final resolvedFromPath = await _resolveUrlFromMediaPath(path);
    final originalUrl = await _resolveOriginalUrl(url);
    final resolvedFromUrl = await _repairAudioUrl(url);
    final candidates = <String>[
      // Try the server-provided URL unchanged first. Some backends expose
      // voice files through a route whose path resembles a storage path; URL
      // rewriting those routes can turn a working link into a 404.
      if (originalUrl.isNotEmpty) originalUrl,
      if (resolvedFromUrl.isNotEmpty) resolvedFromUrl,
      if (resolvedFromPath.isNotEmpty) resolvedFromPath,
    ];
    final uniqueCandidates = candidates.toSet().toList();
    for (final candidate in uniqueCandidates) {
      final uri = Uri.tryParse(candidate);
      if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
        throw FormatException('Voice message URL is invalid: $candidate');
      }
      if (defaultTargetPlatform == TargetPlatform.iOS &&
          uri.scheme == 'http') {
        throw const FormatException(
          'iOS blocked insecure voice URL. Please use HTTPS media URLs.',
        );
      }
    }
    return uniqueCandidates.map(Uri.encodeFull).toList();
  }

  Future<String> _resolveOriginalUrl(String value) async {
    if (value.trim().isEmpty) return '';
    final parsed = Uri.tryParse(value.trim());
    if (parsed == null) return '';
    if (parsed.hasScheme && parsed.host.isNotEmpty) return parsed.toString();

    final appUri = Uri.tryParse((await Preferences().getAppUrl()).trim());
    if (appUri == null || !appUri.hasScheme || appUri.host.isEmpty) return '';
    return appUri.resolve(value.trim()).toString();
  }

  Future<String> _repairAudioUrl(String value) async {
    final url = value.trim();
    if (url.isEmpty) {
      return '';
    }

    final appUrl = (await Preferences().getAppUrl()).trim();
    final appUri = Uri.tryParse(appUrl);
    if (appUri == null || !appUri.hasScheme || appUri.host.isEmpty) return '';
    final parsed = Uri.tryParse(url);
    if (parsed == null) return '';
    final uri = parsed.hasScheme ? parsed : appUri.resolve(url);
    if (!uri.hasScheme || uri.host.isEmpty) return '';

    final path = uri.path.trim().toLowerCase();
    if (path.isEmpty || path == '/' || path.endsWith('.html')) {
      return '';
    }

    if (appUri.host != uri.host) {
      return url;
    }

    final origPath = uri.path.trim();
    if (origPath.startsWith('/storage/')) {
      return url;
    }

    final lowerPath = origPath.toLowerCase();
    if (lowerPath.startsWith('/chat/voice/') ||
        lowerPath.startsWith('chat/voice/') ||
        lowerPath.startsWith('/chat/audio/') ||
        lowerPath.startsWith('chat/audio/') ||
        lowerPath.contains('/voice/') ||
        lowerPath.contains('/audio/')) {
      final normalizedPath =
          origPath.startsWith('/') ? '/storage$origPath' : '/storage/$origPath';
      return uri.replace(path: normalizedPath).toString();
    }

    return url;
  }

  Future<String> _resolveUrlFromMediaPath(String mediaPath) async {
    if (mediaPath.isEmpty) {
      return '';
    }

    final baseUrl = await Preferences().getAppUrl();
    final baseUri = Uri.tryParse(baseUrl);
    if (baseUri == null) {
      return mediaPath;
    }

    if (mediaPath.startsWith('http://') || mediaPath.startsWith('https://')) {
      return mediaPath;
    }

    final normalizedPath = mediaPath.startsWith('/storage/')
        ? mediaPath
        : mediaPath.startsWith('storage/')
            ? '/$mediaPath'
            : '/storage/${mediaPath.replaceFirst(RegExp(r'^/+'), '')}';
    return baseUri.resolve(normalizedPath).toString();
  }

  String _playbackErrorMessage(Object error) {
    final message = error.toString();
    if (message.contains('insecure voice URL')) {
      return 'Voice cannot play on iOS because the media URL is not HTTPS.';
    }
    if (message.contains('TimeoutException')) {
      return 'Voice message took too long to load.';
    }
    if (message.contains('HTTP 401') || message.contains('HTTP 403')) {
      return 'You do not have permission to play this voice message.';
    }
    if (message.contains('HTTP 404')) {
      return 'This voice message is no longer available.';
    }
    if (error is FormatException && message.contains('non-audio response')) {
      return 'The voice message link did not return an audio file.';
    }
    return 'Unable to play this voice message.';
  }
}

class _Waveform extends StatelessWidget {
  final Color baseColor;
  final Color activeColor;
  final bool isPlaying;
  final double progress;

  const _Waveform({
    required this.baseColor,
    required this.activeColor,
    required this.isPlaying,
    required this.progress,
  });

  @override
  Widget build(BuildContext context) {
    const heights = <double>[
      10,
      18,
      25,
      16,
      28,
      20,
      13,
      24,
      29,
      17,
      22,
      12,
      27,
      19,
      15,
      24,
      28,
      14,
      20,
      26,
      12,
      18,
    ];

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        for (var index = 0; index < heights.length; index++)
          AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            width: 3,
            height: isPlaying && index.isEven
                ? (heights[index] + 4).clamp(8.0, 30.0)
                : heights[index],
            decoration: BoxDecoration(
              color: index / heights.length <= progress
                  ? activeColor
                  : baseColor.withValues(alpha: index.isEven ? .72 : .48),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
      ],
    );
  }
}
