import 'dart:convert';
import 'dart:io';

import 'package:cnattendance/utils/app_device_info.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';

const _androidFallbackUrl = 'https://hr.kneayerng.com';
const _iosFallbackUrl = 'https://testflight.apple.com/join/hPG4ZA38';
const _androidKeys = ['android_url', 'android_download_url', 'play_store_url'];
const _iosKeys = [
  'ios_url',
  'ios_download_url',
  'app_store_url',
  'apple_store_url'
];
const _genericKeys = ['download_url', 'url'];

Map<String, String> appUpdateMetadata(Map data) {
  final metadata = <String, String>{};
  for (final key in const [
    'action',
    'target_version',
    'latest_version',
    'min_required_version',
    'min_version',
    'force_update',
    ..._androidKeys,
    ..._iosKeys,
    ..._genericKeys,
  ]) {
    final value = data[key]?.toString().trim() ?? '';
    if (value.isNotEmpty) metadata[key] = value;
  }
  return metadata;
}

bool isAppUpdateNotification(Map data, {String legacyText = ''}) {
  final type = data['type']?.toString().trim().toLowerCase() ?? '';
  if (type == 'app_update' || type == 'version_update') return true;
  if (data['action']?.toString().trim().toLowerCase() == 'app_update')
    return true;
  if (['target_version', 'latest_version'].any(
    (key) => data[key]?.toString().trim().isNotEmpty ?? false,
  )) {
    return true;
  }
  if (type.isNotEmpty && type != 'general') return false;
  final text = legacyText.toLowerCase();
  return [
    'app update',
    'new version',
    'update available',
    'អាប់ដេត',
    'កំណែថ្មី'
  ].any(text.contains);
}

String appUpdateTargetVersion(Map data) =>
    (data['target_version'] ?? data['latest_version'] ?? '').toString().trim();

String appUpdateMinimumVersion(Map data) =>
    (data['min_required_version'] ?? data['min_version'] ?? '')
        .toString()
        .trim();

bool isForcedAppUpdate(Map data, String currentVersion) {
  final minimum = appUpdateMinimumVersion(data);
  if (minimum.isNotEmpty &&
      AppDeviceInfo.isVersionOlder(currentVersion, minimum)) {
    return true;
  }
  final flag = data['force_update']?.toString().trim().toLowerCase();
  final target = appUpdateTargetVersion(data);
  return (flag == '1' || flag == 'true' || flag == 'yes') &&
      (target.isEmpty || AppDeviceInfo.isVersionOlder(currentVersion, target));
}

Uri? _httpUri(String? value) {
  final uri = Uri.tryParse(value?.trim() ?? '');
  return uri != null &&
          (uri.scheme == 'https' || uri.scheme == 'http') &&
          uri.host.isNotEmpty
      ? uri
      : null;
}

Uri? configuredAppUpdateUri(Map data, {bool? isIOS}) {
  final keys =
      (isIOS ?? Platform.isIOS) ? _iosKeys : [..._androidKeys, ..._genericKeys];
  for (final key in keys) {
    final uri = _httpUri(data[key]?.toString());
    if (uri != null) return uri;
  }
  return null;
}

Uri appUpdateDownloadUri(String? url, {bool? isIOS}) =>
    _httpUri(url) ??
    Uri.parse(
        (isIOS ?? Platform.isIOS) ? _iosFallbackUrl : _androidFallbackUrl);

/// Installers whose apps may only update through that store.
const _googlePlayInstallers = {
  'com.android.vending',
  'com.google.android.feedback'
};
const _appStoreInstaller = 'com.apple';
const _appStoreHosts = {'apps.apple.com', 'itunes.apple.com'};

/// App Store ID for the App Store page, e.g. --dart-define=KY_APP_STORE_ID=1234567890.
const _appStoreId = String.fromEnvironment('KY_APP_STORE_ID');

/// Keeps store installs on their store's update path.
///
/// Google Play forbids Play apps from updating outside Play (Device and
/// Network Abuse policy), and an App Store app must not send users to
/// TestFlight or another download page. Sideloaded APKs and TestFlight builds
/// keep the server-configured link.
Uri storeCompliantUpdateUri(
  Uri configured, {
  required bool isIOS,
  required String? installerStore,
  required String packageName,
}) {
  if (!isIOS && _googlePlayInstallers.contains(installerStore)) {
    if (configured.host == 'play.google.com') return configured;
    return Uri.https(
        'play.google.com', '/store/apps/details', {'id': packageName});
  }
  if (isIOS && installerStore == _appStoreInstaller) {
    if (_appStoreHosts.contains(configured.host)) return configured;
    return _appStoreId.isNotEmpty
        ? Uri.https('apps.apple.com', '/app/id$_appStoreId')
        : _appStoreHome;
  }
  return configured;
}

/// [storeCompliantUpdateUri] for the running app.
Future<Uri> resolveAppUpdateLaunchUri(Uri configured,
    {http.Client? client}) async {
  try {
    final info = await PackageInfo.fromPlatform();
    final uri = storeCompliantUpdateUri(
      configured,
      isIOS: Platform.isIOS,
      installerStore: info.installerStore,
      packageName: info.packageName,
    );
    if (uri == _appStoreHome) {
      return await appStoreListingUri(info.packageName, client: client) ?? uri;
    }
    return uri;
  } catch (_) {
    return configured;
  }
}

final _appStoreHome = Uri.parse('itms-apps://apps.apple.com/');

/// Finds this app's App Store page from its bundle ID when no App Store ID
/// was built in, so Update opens the app's own listing.
Future<Uri?> appStoreListingUri(String bundleId, {http.Client? client}) async {
  final httpClient = client ?? http.Client();
  try {
    final response = await httpClient
        .get(Uri.https('itunes.apple.com', '/lookup', {'bundleId': bundleId}))
        .timeout(const Duration(seconds: 5));
    if (response.statusCode != 200) return null;
    final results = (jsonDecode(response.body) as Map)['results'];
    final url = results is List && results.isNotEmpty && results.first is Map
        ? (results.first as Map)['trackViewUrl']?.toString()
        : null;
    final uri = Uri.tryParse(url ?? '');
    return uri != null && _appStoreHosts.contains(uri.host) ? uri : null;
  } catch (_) {
    return null;
  } finally {
    if (client == null) httpClient.close();
  }
}
