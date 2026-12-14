import 'package:cnattendance/provider/leavecalendarcontroller.dart';
import 'package:cnattendance/widget/leavecalendar/BirthdayListview.dart';
import 'package:cnattendance/widget/leavecalendar/HolidayListview.dart';
import 'package:cnattendance/widget/leavecalendar/LeaveCalendarView.dart';
import 'package:cnattendance/widget/leavecalendar/LeaveListview.dart';
import 'package:cnattendance/widget/profile/calendartoggle.dart';
import 'package:cnattendance/widget/radialDecoration.dart';
import 'package:flutter/material.dart';
import 'package:flutter_translate/flutter_translate.dart';
import 'package:get/get.dart';
import 'package:cnattendance/theme/enterprise_theme.dart';

class LeaveCalendarScreen extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final model = Get.put(LeaveCalendarController());
    final theme = EnterpriseTheme.of(context);
    return Container(
      decoration: RadialDecoration(),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          title: Text(translate('leave_calendar_screen.leave_calendar'),
              style: TextStyle(color: theme.text, fontWeight: FontWeight.w700)),
          iconTheme: IconThemeData(color: theme.text),
          elevation: 0,
          actions: [
            Padding(
              padding: const EdgeInsets.all(8.0),
              child: Tooltip(
                  textStyle: TextStyle(color: theme.text),
                  decoration: BoxDecoration(
                    color: theme.contentSurface,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  message: "⏱️ -> Time Leave ",
                  child: Icon(Icons.info)),
            )
          ],
          backgroundColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
        ),
        body: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
          child: Obx(
            () => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  decoration: BoxDecoration(
                    color: theme.contentSurface,
                    borderRadius: BorderRadius.circular(22),
                    border: Border.all(color: theme.cardBorder),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(
                            alpha: theme.isDark ? .20 : .07),
                        blurRadius: 16,
                        offset: const Offset(0, 5),
                      ),
                    ],
                  ),
                  padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
                  child: LeaveCalendarView(),
                ),
                const SizedBox(height: 18),
                Container(
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: theme.contentSurface,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: theme.cardBorder),
                  ),
                  padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
                  child: CalendarToggle(),
                ),
                const SizedBox(height: 14),
                model.toggleValue.value == 0
                    ? LeaveListView()
                    : SizedBox.shrink(),
                model.toggleValue.value == 1
                    ? HolidayListView()
                    : SizedBox.shrink(),
                model.toggleValue.value == 2
                    ? BirthdayListView()
                    : SizedBox.shrink(),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
