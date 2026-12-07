import 'dart:async';
import 'dart:io';

import 'package:cnattendance/features/attendance/attendance_popup_video.dart';
import 'package:cnattendance/provider/dashboardprovider.dart';
import 'package:cnattendance/services/attendance_sync_service.dart';
import 'package:cnattendance/utils/attendance_verify_feedback.dart';
import 'package:cnattendance/widget/customalertdialog.dart';
import 'package:cnattendance/widget/radialDecoration.dart';
import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_translate/flutter_translate.dart';
import 'package:provider/provider.dart';
import 'package:cnattendance/widget/buttonborder.dart';
import 'package:flutter/foundation.dart';
import 'package:cnattendance/core/theme/app_colors.dart';

class NoteBottomSheet extends StatefulWidget {
  final String identifier;
  final String type;
  final File? attendanceSelfie;
  final bool returnNote;

  /// `checkIn` / `checkOut` from home Scan In / Scan Out; empty = auto.
  final String attendanceStatus;

  NoteBottomSheet(
    this.identifier,
    this.type, {
    this.attendanceSelfie,
    this.returnNote = false,
    this.attendanceStatus = '',
  });

  @override
  State<StatefulWidget> createState() => NoteBottomSheetState();
}

class NoteBottomSheetState extends State<NoteBottomSheet> {
  bool isEnabled = true;
  bool isLoading = false;

  void onAttendanceVerify(String type, String identifier) async {
    final provider = context.read<DashboardProvider>();
    final syncService = AttendanceSyncService();
    final offlineRequestId = syncService.createOfflineRequestId();
    final recordedAt = DateTime.now();
    final rootContext = Navigator.of(context, rootNavigator: true).context;
    try {
      setState(() {
        EasyLoading.show(
            status: translate('attendance_messages.verifying'),
            maskType: EasyLoadingMaskType.black);
      });
      final response = await provider.verifyAttendanceApi(
        type,
        "",
        identifier: identifier,
        attendanceStatus: widget.attendanceStatus,
        attendanceSelfie: widget.attendanceSelfie,
        offlineRequestId: offlineRequestId,
        recordedAt: recordedAt,
      );
      if (!mounted) return;
      setState(() {
        EasyLoading.dismiss(animation: true);
      });
      await showDialog<void>(
        context: rootContext,
        builder: (context) {
          return Dialog(
            child: CustomAlertDialog(response.message),
          );
        },
      );
      if (response.popupVideo != null && rootContext.mounted) {
        await AttendancePopupVideoPresenter.showIfPresent(
          rootContext,
          response.popupVideo,
        );
      }
    } catch (e) {
      final message = e.toString();
      if (_isOfflineQueueableError(e)) {
        await _queueOfflineAttendance(
          syncService: syncService,
          provider: provider,
          type: type,
          identifier: identifier,
          note: "",
          attendanceStatus: widget.attendanceStatus,
          offlineRequestId: offlineRequestId,
          recordedAt: recordedAt,
        );
        if (!mounted) return;
        setState(() {
          EasyLoading.dismiss(animation: true);
          showDialog(
            context: rootContext,
            builder: (context) {
              return Dialog(
                child: CustomAlertDialog(
                  translate('attendance_messages.saved_offline'),
                ),
              );
            },
          );
        });
        return;
      }
      final extra = await provider.buildWorkspaceDistanceInfoIfNeeded(message);
      if (!mounted) return;
      setState(() {
        EasyLoading.dismiss(animation: true);
        showDialog(
          context: rootContext,
          builder: (context) {
            return Dialog(
              child: CustomAlertDialog(
                attendanceVerifyFailureMessage(
                    extra == null ? message : '$message\n\n$extra'),
                showIssueGuide: true,
              ),
            );
          },
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = Provider.of<DashboardProvider>(context, listen: false);
    return PopScope(
      canPop: !isLoading,
      child: Container(
        decoration: RadialDecoration(),
        padding: EdgeInsets.only(
            top: 20,
            right: 20,
            left: 20,
            bottom: (MediaQuery.of(context).viewInsets.bottom) + 10),
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    "${translate('home_screen.check_in')} / ${translate('home_screen.check_out')}",
                    style: TextStyle(fontSize: 18, color: AppColors.white),
                  ),
                  IconButton(
                      onPressed: () {
                        Navigator.pop(context);
                      },
                      icon: const Icon(
                        Icons.close,
                        size: 20,
                        color: AppColors.white,
                      )),
                ],
              ),
              Visibility(
                visible: provider.isNoteEnabled,
                child: TextField(
                  controller: provider.noteController,
                  textAlignVertical: TextAlignVertical.top,
                  maxLines: 3,
                  onTapOutside: (event) {
                    final FocusScopeNode currentFocus = FocusScope.of(context);
                    if (!currentFocus.hasPrimaryFocus &&
                        currentFocus.focusedChild != null) {
                      FocusManager.instance.primaryFocus?.unfocus();
                    }
                  },
                  style: TextStyle(color: AppColors.white),
                  //editing controller of this TextField
                  cursorColor: AppColors.white,
                  keyboardType: TextInputType.multiline,
                  decoration: InputDecoration(
                    hintText: translate('home_screen.note'),
                    hintStyle: TextStyle(color: AppColors.white),
                    labelStyle: TextStyle(color: AppColors.white),
                    fillColor: AppColors.white24,
                    filled: true,
                    enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.only(
                            topLeft: Radius.circular(10),
                            topRight: Radius.circular(0),
                            bottomLeft: Radius.circular(0),
                            bottomRight: Radius.circular(10))),
                    focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.only(
                            topLeft: Radius.circular(10),
                            topRight: Radius.circular(0),
                            bottomLeft: Radius.circular(0),
                            bottomRight: Radius.circular(10))),
                    focusedErrorBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.only(
                            topLeft: Radius.circular(10),
                            topRight: Radius.circular(0),
                            bottomLeft: Radius.circular(0),
                            bottomRight: Radius.circular(10))),
                    errorBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.only(
                            topLeft: Radius.circular(10),
                            topRight: Radius.circular(0),
                            bottomLeft: Radius.circular(0),
                            bottomRight: Radius.circular(10))),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(top: 8.0),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.only(right: 5),
                        child: TextButton(
                            style: TextButton.styleFrom(
                                backgroundColor: AppColors.customFF036EB7,
                                shape: ButtonBorder()),
                            onPressed: () async {
                              if (widget.returnNote) {
                                Navigator.pop(
                                    context, provider.noteController.text);
                                return;
                              }
                              final syncService = AttendanceSyncService();
                              final offlineRequestId =
                                  syncService.createOfflineRequestId();
                              final recordedAt = DateTime.now();
                              final rootContext =
                                  Navigator.of(context, rootNavigator: true)
                                      .context;
                              try {
                                isLoading = true;
                                setState(() {
                                  EasyLoading.show(
                                      status: translate(
                                          'attendance_messages.verifying'),
                                      maskType: EasyLoadingMaskType.black);
                                });
                                final status =
                                    await provider.getCheckInStatus();
                                if (status) {
                                  final response =
                                      await provider.verifyAttendanceApi(
                                    widget.type,
                                    provider.noteController.text,
                                    identifier: widget.identifier,
                                    attendanceStatus: widget.attendanceStatus,
                                    attendanceSelfie: widget.attendanceSelfie,
                                    offlineRequestId: offlineRequestId,
                                    recordedAt: recordedAt,
                                  );
                                  isEnabled = true;
                                  if (!mounted) {
                                    return;
                                  }
                                  setState(() {
                                    EasyLoading.dismiss(animation: true);
                                    Navigator.pop(context);
                                    isLoading = false;
                                  });
                                  await showDialog<void>(
                                    context: rootContext,
                                    builder: (context) {
                                      return Dialog(
                                        child: CustomAlertDialog(
                                            response.message),
                                      );
                                    },
                                  );
                                  if (response.popupVideo != null &&
                                      rootContext.mounted) {
                                    await AttendancePopupVideoPresenter
                                        .showIfPresent(
                                      rootContext,
                                      response.popupVideo,
                                    );
                                  }
                                }
                              } catch (e) {
                                if (kDebugMode) debugPrint(e.toString());
                                final message = e.toString();
                                if (_isOfflineQueueableError(e)) {
                                  await _queueOfflineAttendance(
                                    syncService: syncService,
                                    provider: provider,
                                    type: widget.type,
                                    identifier: widget.identifier,
                                    note: provider.noteController.text,
                                    attendanceStatus: widget.attendanceStatus,
                                    offlineRequestId: offlineRequestId,
                                    recordedAt: recordedAt,
                                  );
                                  if (!mounted) return;
                                  setState(() {
                                    EasyLoading.dismiss(animation: true);
                                    Navigator.pop(context);
                                    isLoading = false;
                                  });
                                  provider.noteController.clear();
                                  showDialog(
                                    context: rootContext,
                                    builder: (context) {
                                      return Dialog(
                                        child: CustomAlertDialog(
                                          translate(
                                              'attendance_messages.saved_offline'),
                                        ),
                                      );
                                    },
                                  );
                                  return;
                                }
                                final extra = await provider
                                    .buildWorkspaceDistanceInfoIfNeeded(
                                        message);
                                if (!mounted) return;
                                setState(() {
                                  EasyLoading.dismiss(animation: true);
                                  Navigator.pop(context);
                                  isLoading = false;
                                });
                                showDialog(
                                  context: rootContext,
                                  builder: (context) {
                                    return Dialog(
                                      child: CustomAlertDialog(
                                        attendanceVerifyFailureMessage(
                                            extra == null
                                                ? message
                                                : '$message\n\n$extra'),
                                        showIssueGuide: true,
                                      ),
                                    );
                                  },
                                );
                              }
                            },
                            child: Container(
                              padding: const EdgeInsets.symmetric(vertical: 10),
                              child: Text(
                                translate('create_salary_screen.submit'),
                                style: TextStyle(color: AppColors.white),
                              ),
                            )),
                      ),
                    ),
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.only(left: 5),
                        child: TextButton(
                            style: TextButton.styleFrom(
                                backgroundColor: AppColors.customFF036EB7,
                                shape: ButtonBorder()),
                            onPressed: () {
                              Navigator.pop(context);
                            },
                            child: Container(
                              padding: const EdgeInsets.symmetric(vertical: 10),
                              child: Text(
                                translate('common.go_back'),
                                style: TextStyle(color: AppColors.white),
                              ),
                            )),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  bool _isOfflineQueueableError(Object error) {
    if (error is SocketException || error is TimeoutException) {
      return true;
    }

    final message = error.toString().toLowerCase();
    return message.contains("failed host lookup") ||
        message.contains("connection refused") ||
        message.contains("connection timed out") ||
        message.contains("network is unreachable") ||
        message.contains("software caused connection abort") ||
        message.contains("connection reset");
  }

  Future<void> _queueOfflineAttendance({
    required AttendanceSyncService syncService,
    required DashboardProvider provider,
    required String type,
    required String identifier,
    required String note,
    String attendanceStatus = '',
    required String offlineRequestId,
    required DateTime recordedAt,
  }) async {
    await provider.getCheckInStatus();
    await syncService.queueAttendance(
      attendanceType: type,
      identifier: identifier,
      attendanceStatusType: attendanceStatus,
      note: note,
      latitude: provider.locationStatus['latitude'].toString(),
      longitude: provider.locationStatus['longitude'].toString(),
      routerBssid: "",
      selfie: widget.attendanceSelfie,
      offlineRequestId: offlineRequestId,
      recordedAt: recordedAt,
    );
  }
}
