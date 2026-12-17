import 'package:cnattendance/features/location/background_location_disclosure.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_translate/flutter_translate.dart';
import 'package:get/get.dart';

Future<Future<bool>> _open(WidgetTester tester) async {
  await tester.pumpWidget(const GetMaterialApp(home: Scaffold()));
  final result =
      showBackgroundLocationDisclosure(BackgroundLocationPurpose.delivery);
  await tester.pumpAndSettle();
  return result;
}

void main() {
  setUpAll(() => Localization.load(<String, dynamic>{}));

  testWidgets('declines without a screen so no prompt appears undisclosed',
      (tester) async {
    expect(
      await showBackgroundLocationDisclosure(
          BackgroundLocationPurpose.branchRoute),
      isFalse,
    );
  });

  testWidgets('continue accepts the disclosure', (tester) async {
    final result = await _open(tester);
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();
    expect(await result, isTrue);
  });

  testWidgets('decline rejects and the dialog cannot be dismissed outside',
      (tester) async {
    final result = await _open(tester);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.tap(find.byType(TextButton));
    await tester.pumpAndSettle();
    expect(await result, isFalse);
  });
}
