import 'package:geolocator/geolocator.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_translate/flutter_translate.dart';

import 'package:cnattendance/features/attendance/attendance_popup_video.dart';

Future<void> showLocationSettingsPrompt(
  BuildContext context, {
  required String message,
}) async {
  await showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      icon: const Icon(Icons.location_off_outlined),
      title: Text(translate('attendance_messages.location_required')),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420, maxHeight: 460),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(message),
              IssueGuideVideoSlot(
                message: message,
                forceLocation: true,
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () async {
            Navigator.pop(dialogContext);
            await Geolocator.openAppSettings();
          },
          child: Text(translate('attendance_messages.open_app_settings')),
        ),
        FilledButton(
          onPressed: () async {
            Navigator.pop(dialogContext);
            await Geolocator.openLocationSettings();
          },
          child: Text(translate('attendance_messages.open_location_settings')),
        ),
      ],
    ),
  );
}

class LocationStatus {
  Future<Position> determinePosition(String workspace,
      {bool forceHighAccuracy = false}) async {
    try {
      bool serviceEnabled;
      LocationPermission permission;

      // Test if location services are enabled.
      serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        // Location services are not enabled don't continue
        // accessing the position and request users of the
        // App to enable the location services.
        return Future.error(
            'Please enable your location, it seems to be turned off.');
      }

      permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
        if (permission == LocationPermission.denied) {
          // Permissions are denied, next time you could try
          // requesting permissions again (this is also where
          // Android's shouldShowRequestPermissionRationale
          // returned true. According to Android guidelines
          // your App should show an explanatory UI now.
          return Future.error('Location permissions are denied');
        }
      }

      if (permission == LocationPermission.deniedForever) {
        // Permissions are denied forever, handle appropriately.
        return Future.error(
            'Location permissions are permanently denied, we cannot request permissions. Please give permission and try again.');
      }

      /*if (workspace == "1") {
        return Position(
            longitude: 10.0,
            latitude: 10.0,
            timestamp: DateTime.now(),
            accuracy: 0,
            altitude: 0,
            heading: 0,
            speed: 0,
            speedAccuracy: 0,
            altitudeAccuracy: 0,
            headingAccuracy: 0);
      }*/

      if (!forceHighAccuracy) {
        final lastKnown = await Geolocator.getLastKnownPosition();
        if (lastKnown != null &&
            DateTime.now().difference(lastKnown.timestamp).inMinutes < 5) {
          if (lastKnown.isMocked) {
            return Future.error(
                'ប្រព័ន្ធបានរកឃើញការប្រើប្រាស់ Fake GPS / Mock Location! សូមបិទជាមុនសិន។');
          }
          return lastKnown;
        }
      }

      final LocationSettings locationSettings;
      if (forceHighAccuracy || workspace != "1") {
        locationSettings = const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 8),
          distanceFilter: 0,
        );
      } else {
        locationSettings = const LocationSettings(
          accuracy: LocationAccuracy.medium,
          timeLimit: Duration(seconds: 5),
          distanceFilter: 100,
        );
      }

      final Position position = await Geolocator.getCurrentPosition(
          locationSettings: locationSettings);

      if (position.isMocked) {
        return Future.error(
            'ប្រព័ន្ធបានរកឃើញការប្រើប្រាស់ Fake GPS / Mock Location! សូមបិទជាមុនសិន។');
      }

      return position;
    } catch (e) {
      if (kDebugMode) debugPrint(e.toString());
      if (e is String) return Future.error(e);
      return Future.error('Location can not be found');
    }
  }
}
