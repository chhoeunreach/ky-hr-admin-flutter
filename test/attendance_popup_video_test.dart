import 'package:cnattendance/data/source/network/model/attendancestatus/AttendanceStatusResponse.dart';
import 'package:cnattendance/features/attendance/attendance_popup_video.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AttendancePopupVideo', () {
    test('parses popup_video payload nested inside AttendanceStatusResponse', () {
      final response = AttendanceStatusResponse.fromJson({
        'status': true,
        'message': 'Check in successful',
        'status_code': 200,
        'data': {
          'check_in_at': '09:22 AM',
          'check_out_at': '-',
          'productive_time_in_min': 0,
          'popup_video': {
            'id': 7,
            'title': 'សូមមកឱ្យទាន់ពេលវេលា',
            'message': 'សូមប្រុងប្រយ័ត្នតាមផ្លូវពេលធ្វើដំណើរ។',
            'trigger_type': 'late_check_in',
            'offset_minutes': 22,
            'delay_seconds': 5,
            'media_type': 'video',
            'media_url': 'https://cdn.example.test/late.mp4',
            'skip_after_seconds': 3,
            'auto_close': true,
          },
        },
      });

      expect(response.popupVideo, isNotNull);
      expect(response.popupVideo!.id, 7);
      expect(response.popupVideo!.triggerType, 'late_check_in');
      expect(response.popupVideo!.triggerLabelKh, 'មកយឺតក្រោយម៉ោង');
      expect(response.popupVideo!.offsetMinutes, 22);
      expect(response.popupVideo!.delaySeconds, 5);
      expect(response.popupVideo!.skipAfterSeconds, 3);
      expect(response.popupVideo!.autoClose, isTrue);
    });

    test('returns null when popup_video is absent or media_url is empty', () {
      final absent = AttendanceStatusResponse.fromJson({
        'status': true,
        'message': 'ok',
        'status_code': 200,
        'data': {
          'check_in_at': '08:55 AM',
          'check_out_at': '-',
          'productive_time_in_min': 0,
        },
      });
      expect(absent.popupVideo, isNull);

      expect(
        AttendancePopupVideo.fromJson({'id': 1, 'media_url': '   '}),
        isNull,
      );
    });

    test('resolves issue guide video by error message or error code', () {
      AttendancePopupVideoPresenter.setCachedRulesForTest([
        const AttendancePopupVideo(
          id: 10,
          title: 'របៀបបើកទីតាំង GPS',
          triggerType: 'issue_location_disabled',
          offsetMinutes: 0,
          delaySeconds: 0,
          mediaType: 'video',
          mediaUrl: 'https://cdn.example.test/gps-guide.mp4',
          skipAfterSeconds: 0,
          autoClose: false,
        ),
        const AttendancePopupVideo(
          id: 11,
          title: 'ណែនាំពេលនៅក្រៅតំបន់',
          triggerType: 'issue_out_of_geofence',
          offsetMinutes: 0,
          delaySeconds: 0,
          mediaType: 'video',
          mediaUrl: 'https://cdn.example.test/geofence-guide.mp4',
          skipAfterSeconds: 0,
          autoClose: false,
        ),
        const AttendancePopupVideo(
          id: 12,
          title: 'ដំណោះស្រាយទូទៅ',
          triggerType: 'issue_general_error',
          offsetMinutes: 0,
          delaySeconds: 0,
          mediaType: 'video',
          mediaUrl: 'https://cdn.example.test/general-guide.mp4',
          skipAfterSeconds: 0,
          autoClose: false,
        ),
        const AttendancePopupVideo(
          id: 13,
          title: 'កែម៉ោងទូរស័ព្ទឱ្យត្រូវ Server',
          triggerType: 'issue_device_clock',
          offsetMinutes: 0,
          delaySeconds: 0,
          mediaType: 'video',
          mediaUrl: 'https://cdn.example.test/clock-guide.mp4',
          skipAfterSeconds: 0,
          autoClose: false,
        ),
        const AttendancePopupVideo(
          id: 14,
          title: 'ភ្ជាប់ Wi-Fi សាខា',
          triggerType: 'issue_wifi_bssid',
          offsetMinutes: 0,
          delaySeconds: 0,
          mediaType: 'video',
          mediaUrl: 'https://cdn.example.test/wifi-guide.mp4',
          skipAfterSeconds: 0,
          autoClose: false,
        ),
        const AttendancePopupVideo(
          id: 15,
          title: 'ណែនាំថត Selfie',
          triggerType: 'issue_selfie_camera',
          offsetMinutes: 0,
          delaySeconds: 0,
          mediaType: 'video',
          mediaUrl: 'https://cdn.example.test/selfie-guide.mp4',
          skipAfterSeconds: 0,
          autoClose: false,
        ),
      ]);

      final locationGuide = AttendancePopupVideoPresenter.findIssueGuide(
        'Please enable your location, it seems to be turned off.',
        forceLocation: true,
      );
      expect(locationGuide?.id, 10);

      final geofenceGuide = AttendancePopupVideoPresenter.findIssueGuide(
        'Outside workspace radius',
        errorCode: 'OUT_OF_GEOFENCE',
      );
      expect(geofenceGuide?.id, 11);

      final clockGuide = AttendancePopupVideoPresenter.findIssueGuide(
        'Device time is incorrect',
        errorCode: 'DEVICE_CLOCK_MISMATCH',
      );
      expect(clockGuide?.id, 13);

      final wifiGuide = AttendancePopupVideoPresenter.findIssueGuide(
        'Wrong router BSSID',
      );
      expect(wifiGuide?.id, 14);

      final selfieGuide = AttendancePopupVideoPresenter.findIssueGuide(
        'Selfie is required',
        errorCode: 'SELFIE_REQUIRED',
      );
      expect(selfieGuide?.id, 15);

      final fallbackGuide = AttendancePopupVideoPresenter.findIssueGuide(
        'Unknown attendance error',
      );
      expect(fallbackGuide?.id, 12);

      AttendancePopupVideoPresenter.setCachedRulesForTest(const []);
    });
  });
}
