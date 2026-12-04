import 'package:cnattendance/services/deep_link_service.dart';
import 'package:cnattendance/utils/constant.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('social post links point at the canonical /p/{id} route', () {
    expect(Constant.socialPostUrl(42), 'https://hr.kytech.info/p/42');
    expect(Constant.socialPostUrl('7'), 'https://hr.kytech.info/p/7');
  });

  test('share links resolve to a post id and everything else is ignored', () {
    expect(
        DeepLinkService.postIdFrom(Uri.parse('https://hr.kytech.info/p/42')),
        42);
    expect(
        DeepLinkService.postIdFrom(
            Uri.parse('https://hr.kytech.info/social-feed/7')),
        7);
    expect(
        DeepLinkService.postIdFrom(
            Uri.parse('https://hr.rvstechsolution.com/p/99')),
        99);
    expect(DeepLinkService.postIdFrom(Uri.parse('https://hr.kytech.info/p/')),
        isNull);
    expect(
        DeepLinkService.postIdFrom(Uri.parse('https://hr.kytech.info/p/abc')),
        isNull);
    expect(
        DeepLinkService.postIdFrom(
            Uri.parse('https://hr.kytech.info/profile')),
        isNull);
    expect(
        DeepLinkService.postIdFrom(
            Uri.parse('https://hr.kytech.info/api/social-feed/1')),
        isNull);
  });

  test('the landing page custom scheme resolves to a post id', () {
    expect(DeepLinkService.postIdFrom(Uri.parse('kneayerng://p/42')), 42);
    expect(
        DeepLinkService.postIdFrom(Uri.parse('kneayerng://social-feed/7')), 7);
    expect(DeepLinkService.postIdFrom(Uri.parse('kneayerng://42')), 42);
    expect(DeepLinkService.postIdFrom(Uri.parse('kneayerng://p/')), isNull);
    expect(DeepLinkService.postIdFrom(Uri.parse('kneayerng://p/abc')), isNull);
    expect(DeepLinkService.postIdFrom(Uri.parse('otherapp://p/42')), isNull);
  });
}
