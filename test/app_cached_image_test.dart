import 'dart:io';

import 'package:cnattendance/widgets/app_cached_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    databaseFactory = databaseFactoryFfi;
    tempDir = await Directory.systemTemp.createTemp('app_cached_image_test');
  });

  tearDownAll(() async {
    if (tempDir.existsSync()) await tempDir.delete(recursive: true);
  });

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => tempDir.path,
    );
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      null,
    );
  });

  Future<void> pumpApp(WidgetTester tester, Widget child) async {
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: child)));
  }

  /// Pumps [child] and waits (in a real async zone) for the failing image
  /// request to settle, then renders the resulting frame. Tests get HTTP 400
  /// for every request, so the widget lands on its error state.
  Future<void> pumpFailingImage(WidgetTester tester, Widget child) async {
    await tester.runAsync(() async {
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: child)));
      await Future<void>.delayed(const Duration(milliseconds: 800));
    });
    await tester.pump();
  }

  testWidgets('empty url shows the error fallback without a network call',
      (tester) async {
    await pumpApp(tester, const AppCachedImage('', width: 80, height: 80));

    expect(find.byIcon(Icons.broken_image_outlined), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('null url shows the error fallback', (tester) async {
    await pumpApp(tester, const AppCachedImage(null));

    expect(find.byIcon(Icons.broken_image_outlined), findsOneWidget);
  });

  testWidgets('failed load falls back to the custom errorWidget',
      (tester) async {
    await pumpFailingImage(
      tester,
      const AppCachedImage(
        'https://example.invalid/avatar.png',
        width: 60,
        height: 60,
        errorWidget: Text('failed'),
      ),
    );

    expect(find.text('failed'), findsOneWidget);
    expect(find.byIcon(Icons.broken_image_outlined), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('failed load without a custom errorWidget shows the icon',
      (tester) async {
    await pumpFailingImage(
      tester,
      const AppCachedImage(
        'https://example.invalid/avatar.png',
        width: 60,
        height: 60,
      ),
    );

    expect(find.byIcon(Icons.broken_image_outlined), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('borderRadius clips the image', (tester) async {
    await pumpApp(
      tester,
      const AppCachedImage(
        '',
        width: 40,
        height: 40,
        borderRadius: BorderRadius.all(Radius.circular(8)),
      ),
    );

    final clip = tester.widget<ClipRRect>(find.byType(ClipRRect));
    expect(clip.borderRadius, const BorderRadius.all(Radius.circular(8)));
  });

  testWidgets('without borderRadius there is no ClipRRect', (tester) async {
    await pumpApp(tester, const AppCachedImage(''));

    expect(find.byType(ClipRRect), findsNothing);
  });

  testWidgets('semanticLabel wraps the image in Semantics', (tester) async {
    await pumpApp(
      tester,
      const AppCachedImage('', semanticLabel: 'employee avatar'),
    );

    expect(find.bySemanticsLabel('employee avatar'), findsOneWidget);
    expect(tester.getSemantics(find.bySemanticsLabel('employee avatar')).label,
        'employee avatar');
  });

  testWidgets('custom placeholder shows during load then yields to the error',
      (tester) async {
    await tester.runAsync(() async {
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: AppCachedImage(
            'https://example.invalid/slow.png',
            placeholder: Text('loading'),
          ),
        ),
      ));
      // The request has not settled yet: the placeholder owns the frame.
      expect(find.text('loading'), findsOneWidget);
      await Future<void>.delayed(const Duration(milliseconds: 800));
    });
    await tester.pump();

    expect(find.text('loading'), findsNothing);
    expect(find.byIcon(Icons.broken_image_outlined), findsOneWidget);
  });
}
