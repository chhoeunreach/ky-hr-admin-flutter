import 'dart:convert';

import 'package:cnattendance/utils/app_update_payload.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  final apk = Uri.parse('https://hr.kytech.info/downloads/app.apk');
  final testFlight = Uri.parse('https://testflight.apple.com/join/abc');
  const package = 'com.kneayerng.hrms';

  Uri resolve(Uri uri, {required bool isIOS, String? installer}) =>
      storeCompliantUpdateUri(uri,
          isIOS: isIOS, installerStore: installer, packageName: package);

  test('Google Play installs never open an APK download', () {
    expect(resolve(apk, isIOS: false, installer: 'com.android.vending'),
        Uri.parse('https://play.google.com/store/apps/details?id=$package'));
  });

  test('Google Play installs keep a configured Play link', () {
    final play = Uri.parse(
        'https://play.google.com/store/apps/details?id=$package&hl=km');
    expect(resolve(play, isIOS: false, installer: 'com.android.vending'), play);
  });

  test('sideloaded APKs keep the server link', () {
    expect(resolve(apk, isIOS: false, installer: null), apk);
    expect(
        resolve(apk,
            isIOS: false, installer: 'com.google.android.packageinstaller'),
        apk);
  });

  test('App Store installs never open TestFlight', () {
    final result = resolve(testFlight, isIOS: true, installer: 'com.apple');
    expect(result.host, isNot('testflight.apple.com'));
    final store = Uri.parse('https://apps.apple.com/app/id123');
    expect(resolve(store, isIOS: true, installer: 'com.apple'), store);
  });

  test('TestFlight builds keep the TestFlight link', () {
    expect(resolve(testFlight, isIOS: true, installer: 'com.apple.testflight'),
        testFlight);
  });

  test('App Store listing is found from the bundle ID', () async {
    final client = MockClient((request) async {
      expect(request.url.queryParameters['bundleId'], 'com.kneayerng.kycheck');
      return http.Response(
          jsonEncode({
            'results': [
              {'trackViewUrl': 'https://apps.apple.com/kh/app/ky-checkin/id42'}
            ]
          }),
          200);
    });
    expect(await appStoreListingUri('com.kneayerng.kycheck', client: client),
        Uri.parse('https://apps.apple.com/kh/app/ky-checkin/id42'));
  });

  test('App Store lookup ignores missing or foreign results', () async {
    final empty = MockClient(
        (_) async => http.Response(jsonEncode({'results': []}), 200));
    expect(await appStoreListingUri('x', client: empty), isNull);
    final foreign = MockClient((_) async => http.Response(
        jsonEncode({
          'results': [
            {'trackViewUrl': 'https://evil.example/app'}
          ]
        }),
        200));
    expect(await appStoreListingUri('x', client: foreign), isNull);
  });
}
