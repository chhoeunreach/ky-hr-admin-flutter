import 'package:cnattendance/features/attendance/attendance_popup_video.dart';

import 'AttendanceStatus.dart';

class AttendanceStatusResponse {
  AttendanceStatusResponse({
    required this.status,
    required this.message,
    required this.statusCode,
    required this.data,
    this.popupVideo,
  });

  factory AttendanceStatusResponse.fromJson(dynamic json) {
    final dataMap = json is Map ? json['data'] : null;
    final rawPopup =
        (dataMap is Map ? dataMap['popup_video'] : null) ??
            (json is Map ? json['popup_video'] : null);
    return AttendanceStatusResponse(
      status: json['status'],
      message: json['message'],
      statusCode: json['status_code'],
      data: AttendanceStatus.fromJson(dataMap),
      popupVideo: AttendancePopupVideo.fromJson(rawPopup),
    );
  }

  bool status;
  String message;
  int statusCode;
  AttendanceStatus data;
  AttendancePopupVideo? popupVideo;

  Map<String, dynamic> toJson() {
    final map = <String, dynamic>{};
    map['status'] = status;
    map['message'] = message;
    map['status_code'] = statusCode;
    map['data'] = data.toJson();
    return map;
  }
}
