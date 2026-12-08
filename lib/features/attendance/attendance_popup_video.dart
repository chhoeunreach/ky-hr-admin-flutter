import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:cnattendance/features/community/community_api.dart';
import 'package:cnattendance/features/community/community_media.dart';
import 'package:cnattendance/theme/enterprise_theme.dart';

class AttendancePopupVideo {
  const AttendancePopupVideo({
    required this.id,
    required this.title,
    this.message,
    required this.triggerType,
    required this.offsetMinutes,
    required this.delaySeconds,
    required this.mediaType,
    required this.mediaUrl,
    this.playbackUrl,
    this.thumbnailUrl,
    this.durationSeconds,
    this.aspectRatio,
    required this.skipAfterSeconds,
    required this.autoClose,
  });

  final int id;
  final String title;
  final String? message;
  final String triggerType;
  final int offsetMinutes;
  final int delaySeconds;
  final String mediaType;
  final String mediaUrl;
  final String? playbackUrl;
  final String? thumbnailUrl;
  final int? durationSeconds;
  final double? aspectRatio;
  final int skipAfterSeconds;
  final bool autoClose;

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'message': message,
        'trigger_type': triggerType,
        'offset_minutes': offsetMinutes,
        'delay_seconds': delaySeconds,
        'media_type': mediaType,
        'media_url': mediaUrl,
        'playback_url': playbackUrl,
        'thumbnail_url': thumbnailUrl,
        'duration_seconds': durationSeconds,
        'aspect_ratio': aspectRatio,
        'skip_after_seconds': skipAfterSeconds,
        'auto_close': autoClose,
      };

  static AttendancePopupVideo? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final map = Map<String, dynamic>.from(raw);
    final mediaUrl = (map['media_url'] ?? '').toString().trim();
    if (mediaUrl.isEmpty) return null;

    int? parseInt(dynamic v) => v == null ? null : int.tryParse('$v');
    double? parseDouble(dynamic v) => v == null ? null : double.tryParse('$v');

    return AttendancePopupVideo(
      id: parseInt(map['id']) ?? 0,
      title: (map['title'] ?? '').toString().trim(),
      message: _optionalString(map['message']),
      triggerType: (map['trigger_type'] ?? '').toString().trim(),
      offsetMinutes: parseInt(map['offset_minutes']) ?? 0,
      delaySeconds: (parseInt(map['delay_seconds']) ?? 0).clamp(0, 86400),
      mediaType: (map['media_type'] ?? 'video').toString().trim().toLowerCase(),
      mediaUrl: mediaUrl,
      playbackUrl: _optionalString(map['playback_url']),
      thumbnailUrl: _optionalString(map['thumbnail_url']),
      durationSeconds: parseInt(map['duration_seconds']),
      aspectRatio: parseDouble(map['aspect_ratio']),
      skipAfterSeconds: (parseInt(map['skip_after_seconds']) ?? 0).clamp(0, 120),
      autoClose: map['auto_close'] == true || map['auto_close'] == 1,
    );
  }

  static String? _optionalString(dynamic value) {
    final text = value?.toString().trim() ?? '';
    return text.isEmpty ? null : text;
  }

  bool get isIssueGuide => triggerType.startsWith('issue_');

  String get triggerLabelKh => switch (triggerType) {
        'early_check_in' => 'មកលឿនមុនម៉ោង',
        'late_check_in' => 'មកយឺតក្រោយម៉ោង',
        'early_check_out' => 'ចេញមុនម៉ោង',
        'late_check_out' => 'ចេញក្រោយម៉ោង',
        'issue_location_disabled' => 'ណែនាំបើកទីតាំង / GPS',
        'issue_out_of_geofence' => 'ណែនាំពេលនៅក្រៅតំបន់',
        'issue_gps_accuracy' => 'ណែនាំពេល GPS ខ្សោយ',
        'issue_device_clock' => 'ណែនាំកែម៉ោងទូរស័ព្ទ (Auto Time)',
        'issue_wifi_bssid' => 'ណែនាំភ្ជាប់ Wi-Fi ការិយាល័យ',
        'issue_selfie_camera' => 'ណែនាំថត Selfie & កាមេរ៉ា',
        'issue_general_error' => 'វីដេអូណែនាំដោះស្រាយបញ្ហា',
        _ => 'វត្តមាន',
      };

  Color get accentColor => switch (triggerType) {
        'early_check_in' => const Color(0xFF059669),
        'late_check_in' => const Color(0xFFE11D48),
        'early_check_out' => const Color(0xFFD97706),
        'late_check_out' => const Color(0xFF2563EB),
        'issue_location_disabled' => const Color(0xFFE11D48),
        'issue_out_of_geofence' => const Color(0xFFD97706),
        'issue_gps_accuracy' => const Color(0xFF7C3AED),
        'issue_device_clock' => const Color(0xFFDB2777),
        'issue_wifi_bssid' => const Color(0xFF0284C7),
        'issue_selfie_camera' => const Color(0xFF9333EA),
        'issue_general_error' => const Color(0xFF0284C7),
        _ => const Color(0xFF0F766E),
      };

  IconData get triggerIcon => switch (triggerType) {
        'early_check_in' => Icons.wb_sunny_rounded,
        'late_check_in' => Icons.access_time_filled_rounded,
        'early_check_out' => Icons.directions_walk_rounded,
        'late_check_out' => Icons.nights_stay_rounded,
        'issue_location_disabled' => Icons.location_off_rounded,
        'issue_out_of_geofence' => Icons.wrong_location_rounded,
        'issue_gps_accuracy' => Icons.gps_off_rounded,
        'issue_device_clock' => Icons.schedule_rounded,
        'issue_wifi_bssid' => Icons.wifi_off_rounded,
        'issue_selfie_camera' => Icons.no_photography_rounded,
        'issue_general_error' => Icons.ondemand_video_rounded,
        _ => Icons.play_circle_fill_rounded,
      };
}

class AttendancePopupVideoPresenter {
  static const _prefsCacheKey = 'attendance_popup_videos_cache_v1';
  static bool _isPresenting = false;
  static bool _isPrecaching = false;
  static List<AttendancePopupVideo> _cachedRules = const [];

  @visibleForTesting
  static void setCachedRulesForTest(List<AttendancePopupVideo> rules) {
    _cachedRules = List<AttendancePopupVideo>.unmodifiable(rules);
  }

  /// Silently fetches active attendance popup video rules (including issue guide
  /// videos), persists them locally, and warms the disk cache for direct MP4s.
  static Future<void> precacheActiveVideos({CommunityApi? apiClient}) async {
    if (_isPrecaching) return;
    _isPrecaching = true;
    final api = apiClient ?? CommunityApi();
    try {
      final response =
          await api.request('GET', 'employees/attendance/popup-videos');
      final rawList = response['data'];
      if (rawList is! List) return;

      final parsed = <AttendancePopupVideo>[];
      for (final item in rawList) {
        final video = AttendancePopupVideo.fromJson(item);
        if (video == null) continue;
        parsed.add(video);
        if (video.mediaType != 'video') continue;
        final uri = communityMediaUri('video', video.mediaUrl);
        if (uri == null || uri.path.toLowerCase().endsWith('.m3u8')) continue;
        // getSingleFile reuses a valid cached copy; downloadFile would force a
        // fresh download of every video on each dashboard load.
        unawaited(
          DefaultCacheManager()
              .getSingleFile(uri.toString())
              .then<void>((_) {}, onError: (_) {}),
        );
      }

      _cachedRules = List<AttendancePopupVideo>.unmodifiable(parsed);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _prefsCacheKey,
        jsonEncode(parsed.map((v) => v.toJson()).toList()),
      );
    } catch (_) {
      // Optional precache must never block dashboard startup.
    } finally {
      api.dispose();
      _isPrecaching = false;
    }
  }

  static Future<void> _ensureRulesLoadedFromPrefs() async {
    if (_cachedRules.isNotEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsCacheKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! List) return;
      _cachedRules = decoded
          .map(AttendancePopupVideo.fromJson)
          .whereType<AttendancePopupVideo>()
          .toList(growable: false);
    } catch (_) {}
  }

  static AttendancePopupVideo? findIssueGuide(
    String message, {
    String? errorCode,
    bool forceLocation = false,
  }) {
    if (_cachedRules.isEmpty) return null;
    final preferredTypes = _resolveIssueTriggerTypes(
      message,
      errorCode: errorCode,
      forceLocation: forceLocation,
    );
    for (final trigger in preferredTypes) {
      for (final rule in _cachedRules) {
        if (rule.triggerType == trigger) {
          return rule;
        }
      }
    }
    return null;
  }

  static Future<AttendancePopupVideo?> findIssueGuideAsync(
    String message, {
    String? errorCode,
    bool forceLocation = false,
  }) async {
    await _ensureRulesLoadedFromPrefs();
    return findIssueGuide(
      message,
      errorCode: errorCode,
      forceLocation: forceLocation,
    );
  }

  static List<String> _resolveIssueTriggerTypes(
    String message, {
    String? errorCode,
    bool forceLocation = false,
  }) {
    final normalized = message.toLowerCase();
    if (errorCode == 'DEVICE_CLOCK_MISMATCH' ||
        normalized.contains('clock') ||
        normalized.contains('ម៉ោងលើទូរស័ព្ទ') ||
        normalized.contains('date & time')) {
      return const ['issue_device_clock', 'issue_general_error'];
    }
    if (errorCode == 'SELFIE_REQUIRED' ||
        normalized.contains('selfie') ||
        normalized.contains('camera') ||
        normalized.contains('កាមេរ៉ា')) {
      return const ['issue_selfie_camera', 'issue_general_error'];
    }
    if (errorCode == 'OUT_OF_GEOFENCE' ||
        normalized.contains('outside') ||
        normalized.contains('radius') ||
        normalized.contains('ក្រៅតំបន់') ||
        normalized.contains('ចម្ងាយ')) {
      return const ['issue_out_of_geofence', 'issue_general_error'];
    }
    if (errorCode == 'INSUFFICIENT_GPS_ACCURACY' ||
        normalized.contains('accuracy') ||
        normalized.contains('fake gps') ||
        normalized.contains('mock')) {
      return const ['issue_gps_accuracy', 'issue_general_error'];
    }
    if (normalized.contains('wifi') ||
        normalized.contains('wi-fi') ||
        normalized.contains('bssid') ||
        normalized.contains('router') ||
        normalized.contains('រ៉ោតទ័រ')) {
      return const ['issue_wifi_bssid', 'issue_general_error'];
    }
    if (forceLocation ||
        normalized.contains('location') ||
        normalized.contains('gps') ||
        normalized.contains('permission') ||
        normalized.contains('ទីតាំង')) {
      return const ['issue_location_disabled', 'issue_general_error'];
    }
    return const ['issue_general_error'];
  }

  /// Displays [video] after scanning attendance, honoring its configured delay.
  static Future<void> showIfPresent(
    BuildContext context,
    AttendancePopupVideo? video,
  ) async {
    if (video == null) return;
    final rootContext = Navigator.of(context, rootNavigator: true).context;

    if (video.delaySeconds > 0) {
      unawaited(_delayedShow(rootContext, video));
      return;
    }

    await _showNow(rootContext, video);
  }

  static Future<void> openFullscreenGuide(
    BuildContext context,
    AttendancePopupVideo video,
  ) async {
    final rootContext = Navigator.of(context, rootNavigator: true).context;
    await _showNow(rootContext, video);
  }

  static Future<void> _delayedShow(
    BuildContext rootContext,
    AttendancePopupVideo video,
  ) async {
    await Future<void>.delayed(Duration(seconds: video.delaySeconds));
    if (!rootContext.mounted) return;
    await _showNow(rootContext, video);
  }

  static Future<void> _showNow(
    BuildContext rootContext,
    AttendancePopupVideo video,
  ) async {
    if (_isPresenting || !rootContext.mounted) return;
    _isPresenting = true;
    try {
      await showDialog<void>(
        context: rootContext,
        barrierDismissible: video.skipAfterSeconds == 0,
        builder: (_) => _AttendanceVideoPopupDialog(video: video),
      );
    } finally {
      _isPresenting = false;
    }
  }
}

/// Compact inline video guide slot rendered inside error / location dialogs
/// whenever Admin has configured an issue guide video for that error type.
class IssueGuideVideoSlot extends StatefulWidget {
  const IssueGuideVideoSlot({
    super.key,
    required this.message,
    this.errorCode,
    this.forceLocation = false,
  });

  final String message;
  final String? errorCode;
  final bool forceLocation;

  @override
  State<IssueGuideVideoSlot> createState() => _IssueGuideVideoSlotState();
}

class _IssueGuideVideoSlotState extends State<IssueGuideVideoSlot> {
  AttendancePopupVideo? _guide;
  late final CommunityVideoMuteController _muteController =
      CommunityVideoMuteController(muted: false);

  @override
  void initState() {
    super.initState();
    _guide = AttendancePopupVideoPresenter.findIssueGuide(
      widget.message,
      errorCode: widget.errorCode,
      forceLocation: widget.forceLocation,
    );
    if (_guide == null) {
      _loadAsync();
    }
  }

  Future<void> _loadAsync() async {
    final resolved = await AttendancePopupVideoPresenter.findIssueGuideAsync(
      widget.message,
      errorCode: widget.errorCode,
      forceLocation: widget.forceLocation,
    );
    if (mounted && resolved != null) {
      setState(() => _guide = resolved);
    }
  }

  @override
  void dispose() {
    _muteController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final video = _guide;
    if (video == null) return const SizedBox.shrink();

    final theme = EnterpriseTheme.of(context);
    final accent = video.accentColor;

    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: accent.withValues(alpha: 0.3)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.ondemand_video_rounded, size: 17, color: accent),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  video.title.isNotEmpty
                      ? video.title
                      : 'វីដេអូណែនាំដោះស្រាយបញ្ហា',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.bold,
                    color: theme.text,
                  ),
                ),
              ),
              TextButton.icon(
                onPressed: () =>
                    AttendancePopupVideoPresenter.openFullscreenGuide(
                        context, video),
                icon: Icon(Icons.open_in_full_rounded, size: 14, color: accent),
                label: Text(
                  'ពង្រីក',
                  style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: accent),
                ),
                style: TextButton.styleFrom(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: CommunityMedia(
              type: video.mediaType,
              url: video.mediaUrl,
              playbackUrl: video.playbackUrl,
              thumbnailUrl: video.thumbnailUrl,
              durationSeconds: video.durationSeconds,
              aspectRatio: video.aspectRatio ?? (16 / 9),
              autoPlay: video.mediaType == 'video',
              useVideoCache: true,
              muteController:
                  video.mediaType == 'video' ? _muteController : null,
              loopVideo: true,
              rememberPlayback: false,
              allowFullscreen: true,
              previewFit: BoxFit.contain,
            ),
          ),
          if (video.message != null && video.message!.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              video.message!,
              style: TextStyle(
                fontSize: 11.5,
                color: theme.mutedText,
                height: 1.35,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _AttendanceVideoPopupDialog extends StatefulWidget {
  const _AttendanceVideoPopupDialog({required this.video});

  final AttendancePopupVideo video;

  @override
  State<_AttendanceVideoPopupDialog> createState() =>
      _AttendanceVideoPopupDialogState();
}

class _AttendanceVideoPopupDialogState
    extends State<_AttendanceVideoPopupDialog> {
  late final CommunityVideoMuteController _muteController =
      CommunityVideoMuteController(muted: false);

  Timer? _skipTimer;
  Timer? _autoCloseFallbackTimer;
  int _remainingSkipSeconds = 0;
  bool _closed = false;

  /// Time actually spent playing. Pauses and buffering stalls are excluded so
  /// auto-close only fires once the whole video has been watched.
  final Stopwatch _playedTime = Stopwatch();
  Duration? _videoDuration;

  @override
  void initState() {
    super.initState();
    _remainingSkipSeconds = widget.video.skipAfterSeconds;
    if (_remainingSkipSeconds > 0) {
      _skipTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (!mounted) {
          timer.cancel();
          return;
        }
        setState(() {
          _remainingSkipSeconds = (_remainingSkipSeconds - 1).clamp(0, 120);
        });
        if (_remainingSkipSeconds <= 0) {
          timer.cancel();
        }
      });
    }
  }

  @override
  void dispose() {
    _skipTimer?.cancel();
    _autoCloseFallbackTimer?.cancel();
    _muteController.dispose();
    super.dispose();
  }

  void _closeDialog() {
    if (_closed || !mounted) return;
    final route = ModalRoute.of(context);
    // While the video is open in fullscreen, that route sits above this
    // dialog; popping now would close the fullscreen player instead.
    if (route != null && !route.isCurrent) return;
    _closed = true;
    Navigator.of(context).pop();
  }

  bool get _autoCloseEnabled =>
      widget.video.autoClose && widget.video.mediaType == 'video';

  bool get _watchedToEnd {
    final duration = _videoDuration;
    if (duration == null || duration <= Duration.zero) return false;
    return _playedTime.elapsed >= duration - const Duration(milliseconds: 1500);
  }

  void _scheduleAutoCloseCheck() {
    _autoCloseFallbackTimer?.cancel();
    final duration = _videoDuration;
    if (duration == null || !_playedTime.isRunning) return;
    final remaining = duration - _playedTime.elapsed + const Duration(seconds: 1);
    _autoCloseFallbackTimer = Timer(
      remaining.isNegative ? Duration.zero : remaining,
      () {
        if (mounted && _watchedToEnd) _closeDialog();
      },
    );
  }

  void _handlePlayStateChanged(bool isPlaying) {
    if (!_autoCloseEnabled) return;
    if (isPlaying) {
      _playedTime.start();
      _scheduleAutoCloseCheck();
      return;
    }
    _playedTime.stop();
    _autoCloseFallbackTimer?.cancel();
    // A pause or buffering stall mid-video must not close the popup.
    if (_watchedToEnd) {
      Future<void>.delayed(const Duration(milliseconds: 350), _closeDialog);
    }
  }

  void _handleVideoDuration(Duration duration) {
    if (!_autoCloseEnabled || duration <= Duration.zero) return;
    if (_videoDuration == duration) return;
    _videoDuration = duration;
    _scheduleAutoCloseCheck();
  }

  @override
  Widget build(BuildContext context) {
    final theme = EnterpriseTheme.of(context);
    final video = widget.video;
    final accent = video.accentColor;
    final canClose = _remainingSkipSeconds <= 0;

    return PopScope(
      canPop: canClose,
      child: Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 24),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        backgroundColor: theme.cardBackground,
        child: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(20),
                        border:
                            Border.all(color: accent.withValues(alpha: 0.35)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(video.triggerIcon, size: 15, color: accent),
                          const SizedBox(width: 5),
                          Text(
                            video.triggerLabelKh,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: accent,
                            ),
                          ),
                          if (video.offsetMinutes > 0 && !video.isIssueGuide) ...[
                            const SizedBox(width: 5),
                            Text(
                              '• ${video.offsetMinutes} នាទី',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: accent,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const Spacer(),
                    if (canClose)
                      IconButton(
                        tooltip: 'បិទ',
                        onPressed: _closeDialog,
                        icon: Icon(Icons.close_rounded, color: theme.mutedText),
                        visualDensity: VisualDensity.compact,
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                if (video.title.isNotEmpty) ...[
                  Text(
                    video.title,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: theme.text,
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
                ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: CommunityMedia(
                    type: video.mediaType,
                    url: video.mediaUrl,
                    playbackUrl: video.playbackUrl,
                    thumbnailUrl: video.thumbnailUrl,
                    durationSeconds: video.durationSeconds,
                    aspectRatio: video.aspectRatio ?? (16 / 9),
                    autoPlay: video.mediaType == 'video',
                    useVideoCache: true,
                    muteController:
                        video.mediaType == 'video' ? _muteController : null,
                    loopVideo: !video.autoClose,
                    rememberPlayback: false,
                    allowFullscreen: true,
                    previewFit: BoxFit.contain,
                    onPlayStateChanged: _handlePlayStateChanged,
                    onVideoDuration: _handleVideoDuration,
                  ),
                ),
                if (video.message != null && video.message!.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: theme.contentSurface,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: theme.cardBorder),
                    ),
                    child: Text(
                      video.message!,
                      style: TextStyle(
                        fontSize: 13,
                        height: 1.4,
                        color: theme.text,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                SizedBox(
                  height: 44,
                  child: ElevatedButton(
                    onPressed: canClose ? _closeDialog : null,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: accent,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: Text(
                      canClose
                          ? 'យល់ព្រម / បិទ'
                          : 'អាចបិទបានក្នុង $_remainingSkipSeconds វិនាទី...',
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 14,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
