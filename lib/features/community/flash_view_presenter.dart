import 'community_strings.dart';
import 'package:cnattendance/data/source/datastore/preferences.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:cnattendance/provider/dashboardprovider.dart';
import 'community_api.dart';
import 'community_media.dart';
import 'flash_slideshow.dart';
import 'package:cnattendance/core/theme/app_colors.dart';

class FlashViewPresenter {
  static final Set<String> _sessionSeen = {};
  static bool _presenting = false;

  static Future<bool> showPending(BuildContext context,
      {CommunityApi? apiClient, int? flashViewId}) async {
    if (_presenting ||
        (flashViewId == null &&
            context.read<DashboardProvider>().features['flash_view.view'] !=
                '1')) {
      return false;
    }
    _presenting = true;
    final api = apiClient ?? CommunityApi();
    var presented = false;
    try {
      final preferences = Preferences();
      final account =
          '${await preferences.getUserId()}:${(await preferences.getToken()).hashCode}';
      final response = await api.request('GET',
          flashViewId == null ? 'flash-views' : 'flash-views?id=$flashViewId');
      // The collection endpoint returns a list. Some older deployments and
      // notification-specific responses return the requested item directly.
      // Treat both shapes as one item list so a valid push does not silently
      // fall through after opening an otherwise empty dialog route.
      final rawData = response['data'];
      final items = rawData is List
          ? rawData
          : rawData is Map
              ? [rawData]
              : const <dynamic>[];
      for (final raw in items) {
        if (!context.mounted) break;
        if (raw is! Map) continue;
        final item = Map<String, dynamic>.from(raw);
        final key = '$account:${item['id']}:${item['revision']}';
        if (_sessionSeen.contains(key)) continue;
        if (flashViewId == null &&
            context.read<DashboardProvider>().features['flash_view.view'] !=
                '1') break;
        presented = true;
        final dismissed = await showDialog<bool>(
          context: context,
          barrierDismissible: true,
          builder: (_) => _FlashViewDialog(item: item),
        );
        // Back and tapping outside are escape routes if malformed media makes
        // the popup content unusable. Treat either as a dismissal as well.
        if (dismissed != false) {
          _sessionSeen.add(key);
          try {
            await api.request('POST', 'flash-views/${item['id']}/acknowledge',
                data: {'revision': item['revision']});
          } catch (_) {
            // The popup may appear again next session if dismissal could not sync.
          }
        }
      }
    } catch (_) {
      // Optional announcements must never prevent dashboard use.
    } finally {
      api.dispose();
      _presenting = false;
    }
    return presented;
  }
}

class _FlashViewDialog extends StatefulWidget {
  const _FlashViewDialog({required this.item});

  final Map<String, dynamic> item;

  @override
  State<_FlashViewDialog> createState() => _FlashViewDialogState();
}

class _FlashViewDialogState extends State<_FlashViewDialog> {
  late final CommunityVideoMuteController _muteController =
      CommunityVideoMuteController(muted: false);

  @override
  void dispose() {
    _muteController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final isBirthday = item['birthday_company_id'] != null;
    final type = _text(item['media_type']).toLowerCase();
    final body = _text(item['body'] ?? item['message'] ?? item['description']);
    final isVideo = const {'video', 'youtube', 'facebook'}.contains(type);
    final isVisual = isVideo || type == 'image' || type == 'slideshow';
    final icon = isBirthday
        ? Icons.cake_outlined
        : switch (type) {
            'document' => Icons.description_outlined,
            'video' || 'youtube' || 'facebook' => Icons.play_circle_outline,
            'slideshow' => Icons.photo_library_outlined,
            _ => Icons.bolt,
          };
    final link = communityMediaUri('link', _text(item['link_url']));
    final captionAfterMedia = isVisual || isBirthday;
    final Widget media;

    if (type == 'slideshow') {
      final slides = (item['slides'] as List? ?? const [])
          .whereType<Map>()
          .map((slide) =>
              communityMediaUri('image', '${slide['media_url'] ?? ''}'))
          .whereType<Uri>()
          .toList();
      media = FlashSlideshow(images: slides);
    } else {
      media = CommunityMedia(
        type: type,
        url: _text(item['media_url']),
        playbackUrl: _optionalText(item['playback_url']),
        thumbnailUrl: _optionalText(item['thumbnail_url']),
        durationSeconds: item['duration_seconds'],
        aspectRatio: item['aspect_ratio'],
        autoPlay: type == 'video',
        muteController: type == 'video' ? _muteController : null,
        loopVideo: !isBirthday,
        rememberPlayback: !isBirthday,
        allowFullscreen: isVideo,
        previewFit: BoxFit.contain,
      );
    }

    return AlertDialog(
      title: Row(children: [
        Icon(icon, color: AppColors.amber),
        const SizedBox(width: 8),
        Expanded(
            child: Text(_text(item['title']).isEmpty
                ? communityText('Flash alert')
                : _text(item['title']))),
      ]),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!captionAfterMedia && body.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(body),
                ),
              if (!isVisual && body.isEmpty && link == null)
                Text(communityText('No additional details are available.')),
              media,
              if (captionAfterMedia && body.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(body),
                ),
              if (link != null)
                TextButton(
                  onPressed: () =>
                      launchUrl(link, mode: LaunchMode.externalApplication),
                  child: Text(
                      '${item['link_label'] ?? communityText('Learn more')}'),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(communityText('Close')),
        ),
      ],
    );
  }

  String _text(Object? value) => value?.toString().trim() ?? '';

  String? _optionalText(Object? value) {
    final text = _text(value);
    return text.isEmpty ? null : text;
  }
}
