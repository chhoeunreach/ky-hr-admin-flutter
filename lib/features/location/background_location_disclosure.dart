import 'package:flutter/material.dart';
import 'package:flutter_translate/flutter_translate.dart';
import 'package:get/get.dart';

/// Features that ask for "Allow all the time" location access.
enum BackgroundLocationPurpose { delivery, branchRoute }

/// Prominent disclosure required by Google Play before the app requests
/// background location. It must appear before the system permission prompt
/// and say what is collected, why, and that it continues while the app is
/// closed or not in use.
///
/// Returns true only when the employee taps Continue. Without a visible
/// screen the request is treated as declined, so the system prompt never
/// appears without this disclosure first.
Future<bool> showBackgroundLocationDisclosure(
    BackgroundLocationPurpose purpose) async {
  if (Get.context == null) return false;
  final message = switch (purpose) {
    BackgroundLocationPurpose.delivery =>
      'background_location.delivery_message',
    BackgroundLocationPurpose.branchRoute =>
      'background_location.branch_route_message',
  };
  final accepted = await Get.dialog<bool>(
    AlertDialog(
      icon: const Icon(Icons.share_location_rounded),
      title: Text(translate('background_location.title')),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(translate(message)),
            const SizedBox(height: 12),
            Text(translate('background_location.notification_note')),
            const SizedBox(height: 12),
            Text(translate('background_location.settings_hint')),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Get.back(result: false),
          child: Text(translate('background_location.decline')),
        ),
        FilledButton(
          onPressed: () => Get.back(result: true),
          child: Text(translate('background_location.accept')),
        ),
      ],
    ),
    barrierDismissible: false,
  );
  return accepted ?? false;
}
