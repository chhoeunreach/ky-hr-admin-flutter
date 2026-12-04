import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:cnattendance/features/community/social_feed_screen.dart';
import 'package:flutter/foundation.dart';
import 'package:get/get.dart';

/// Opens shareable https:// links (Android App Links / iOS Universal Links)
/// straight to the matching social feed post.
///
/// Cold start is the tricky case: the OS can hand us the link before the
/// splash screen has decided whether a session exists. Links are therefore
/// buffered in [_pendingPostId] until the dashboard calls [markReady], which
/// only happens once the user is authenticated.
class DeepLinkService {
  DeepLinkService._();

  static final DeepLinkService instance = DeepLinkService._();

  final AppLinks _links = AppLinks();
  StreamSubscription<Uri>? _subscription;

  int? _pendingPostId;
  bool _ready = false;
  int? _lastOpenedPostId;
  DateTime? _lastOpenedAt;

  /// Starts listening for links. Safe to call more than once.
  Future<void> initialize() async {
    if (_subscription != null) return;
    _subscription = _links.uriLinkStream.listen(
      _onUri,
      onError: (Object error) =>
          debugPrint('Deep link stream failed: $error'),
    );
    try {
      final initial = await _links.getInitialLink();
      if (initial != null) _onUri(initial);
    } catch (error) {
      debugPrint('Initial deep link failed: $error');
    }
  }

  /// Called once the dashboard is showing an authenticated session. Drains any
  /// link that arrived while the app was starting up.
  void markReady() {
    if (_ready) return;
    _ready = true;
    _flush();
  }

  void _onUri(Uri uri) {
    final postId = postIdFrom(uri);
    if (postId == null) return;
    final now = DateTime.now();
    // Android and iOS can deliver the same link twice (stream + initial link).
    if (_lastOpenedPostId == postId &&
        _lastOpenedAt != null &&
        now.difference(_lastOpenedAt!) < const Duration(seconds: 3)) {
      return;
    }
    _pendingPostId = postId;
    _flush();
  }

  void _flush() {
    final postId = _pendingPostId;
    if (!_ready || postId == null) return;
    _pendingPostId = null;
    _lastOpenedPostId = postId;
    _lastOpenedAt = DateTime.now();
    // Let the dashboard finish its first frame so the push lands on a
    // settled navigator instead of interrupting its build.
    Future<void>.delayed(Duration.zero, () {
      try {
        Get.to<void>(() => SocialPostDetailScreen(postId: postId));
      } catch (error) {
        debugPrint('Deep link navigation failed: $error');
      }
    });
  }

  /// Extracts a post id from a share link.
  ///
  /// * `https://hr.kytech.info/p/{id}` — the shared link (App/Universal Links)
  /// * `kneayerng://p/{id}` — the landing page's "Open in App" fallback
  /// * `social-feed/{id}` — the legacy path form
  ///
  /// Returns null for anything else.
  static int? postIdFrom(Uri uri) {
    final segments =
        uri.pathSegments.where((segment) => segment.isNotEmpty).toList();
    final scheme = uri.scheme.toLowerCase();

    if (scheme == 'http' || scheme == 'https') {
      if (segments.length != 2 || !_postRoutes.contains(segments[0])) {
        return null;
      }
      return int.tryParse(segments[1]);
    }

    if (!_customSchemes.contains(scheme)) return null;
    // kneayerng://p/{id} keeps the route in the host and the id in the path.
    final route = uri.host.toLowerCase();
    if (_postRoutes.contains(route) && segments.length == 1) {
      return int.tryParse(segments.first);
    }
    // Short form kneayerng://{id}.
    if (route.isNotEmpty && segments.isEmpty) return int.tryParse(route);
    return null;
  }

  static const _postRoutes = {'p', 'social-feed'};
  static const _customSchemes = {'kneayerng'};
}
