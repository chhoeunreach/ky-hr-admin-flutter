import 'package:cnattendance/provider/leavecalendarcontroller.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';
import 'package:nepali_english_calendar/nepali_english_calendar.dart';
import 'package:nepali_utils/nepali_utils.dart';
import 'package:table_calendar/table_calendar.dart';
import 'package:cnattendance/theme/enterprise_theme.dart';

class LeaveCalendarView extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final LeaveCalendarController model = Get.find();
    final theme = EnterpriseTheme.of(context);
    return Container(
        width: MediaQuery.of(context).size.width,
        padding: const EdgeInsets.all(10),
        child: Obx(
          () =>
              model.isAd.value
                  ? englishCalendar(model, theme)
                  : nepaliCalendar(model, theme),
        ));
  }

  TableCalendar englishCalendar(LeaveCalendarController model, EnterpriseTheme theme) {
    return TableCalendar(
      daysOfWeekStyle: DaysOfWeekStyle(
          weekdayStyle:
              TextStyle(color: theme.mutedText, fontWeight: FontWeight.w700),
          weekendStyle:
              TextStyle(color: theme.mutedText, fontWeight: FontWeight.w700)),
      headerStyle: HeaderStyle(
          titleTextStyle: TextStyle(
              color: theme.text, fontSize: 16, fontWeight: FontWeight.w800),
          formatButtonTextStyle: TextStyle(color: theme.text),
          formatButtonDecoration: BoxDecoration(
            color: theme.primary.withValues(alpha: .10),
            borderRadius: BorderRadius.circular(10),
          ),
          leftChevronIcon: Icon(
            Icons.chevron_left_rounded,
            color: theme.primary,
          ),
          rightChevronIcon: Icon(
            Icons.chevron_right_rounded,
            color: theme.primary,
          )),
      calendarStyle: CalendarStyle(
          defaultTextStyle: TextStyle(color: theme.text),
          weekendTextStyle: TextStyle(color: theme.text, fontWeight: FontWeight.w600),
          outsideTextStyle: TextStyle(color: theme.mutedText.withValues(alpha: .45)),
          todayDecoration: BoxDecoration(
              color: theme.accent.withValues(alpha: .18), shape: BoxShape.circle),
          todayTextStyle: TextStyle(color: theme.text, fontWeight: FontWeight.w800),
          selectedDecoration: BoxDecoration(
              color: theme.primary, shape: BoxShape.circle),
          selectedTextStyle: TextStyle(color: Colors.white, fontWeight: FontWeight.w800),
          markerDecoration: BoxDecoration(
              color: theme.accent,
              borderRadius: const BorderRadius.all(Radius.circular(20)))),
      daysOfWeekHeight: 36,
      rowHeight: 44,
      eventLoader: (day) {
        final inputDate = day;
        final outputFormat = DateFormat('yyyy-MM-dd');
        final outputDate = outputFormat.format(inputDate);
        if (model.employeeLeaveList.containsKey(outputDate)) {
          return model.employeeLeaveList[outputDate] ?? [];
        } else {
          return [];
        }
      },
      currentDay: model.current.value,
      firstDay:
          DateTime.utc(model.current.value.year, model.currentMonth.value, 01),
      lastDay: DateTime.utc(model.current.value.add(Duration(days: 60)).year,
          model.nextMonth.value, 30),
      focusedDay: model.selected.value,
      selectedDayPredicate: (day) {
        return isSameDay(model.selected.value, day);
      },
      onDaySelected: (selectedDay, focusedDay) {
        model.selected.value = selectedDay;
        model.getLeaveByDate(model.selected.value);
      },
    );
  }

  Stack nepaliCalendar(LeaveCalendarController model, EnterpriseTheme theme) {
    return Stack(
      children: [
        NepaliCalendar(
          initialCalendarMode: DatePickerMode.day,
          language: NepaliUtils(),
          monthYearPickerStyle: TextStyle(
              color: theme.text,
              fontWeight: FontWeight.bold,
              fontSize: 24),
          //Color to left right button
          rightLeftButtonColor: theme.primary,
          //Styles to Week Row
          weekHeaderStyle: TextStyle(
              color: theme.mutedText,
              fontWeight: FontWeight.bold,
              fontSize: 15),
          firstDate: NepaliDateTime(
              NepaliDateTime.now().year, NepaliDateTime.now().month),
          lastDate: NepaliDateTime(
              NepaliDateTime.now().year, NepaliDateTime.now().month, 32),
          onDateChanged: (date) {
            model.selected.value = date.toDateTime();
            model.getLeaveByDate(model.selected.value);
          },
          dayBuilder: (dayToBuild) {
            final inputDate = dayToBuild.toDateTime();
            final outputFormat = DateFormat('yyyy-MM-dd');
            final outputDate = outputFormat.format(inputDate);
            if (model.employeeLeaveList.containsKey(outputDate)) {
              return Stack(
                children: <Widget>[
                  Center(
                    child: Text(
                      NepaliUtils().language == Language.english
                          ? '${dayToBuild.day}'
                          : NepaliUnicode.convert('${dayToBuild.day}'),
                      style: TextStyle(color: theme.text, fontWeight: FontWeight.w700),
                    ),
                  ),
                  Positioned(
                      bottom: 0,
                      right: 0,
                      left: 0,
                      child: Icon(
                        Icons.circle,
                        size: 10,
                        color: theme.accent,
                      ))
                ],
              );
            } else {
              return Stack(
                children: <Widget>[
                  Center(
                    child: Text(
                      NepaliUtils().language == Language.english
                          ? '${dayToBuild.day}'
                          : NepaliUnicode.convert('${dayToBuild.day}'),
                      style: TextStyle(color: theme.mutedText),
                    ),
                  ),
                ],
              );
            }
          },
          selectedDayDecoration: BoxDecoration(
            color: theme.primary,
            shape: BoxShape.circle,
          ),
          todayDecoration: BoxDecoration(
            color: theme.accent,
            shape: BoxShape.circle,
          ),
          initialDate: model.selected.value.toNepaliDateTime(),
        ),
        Container(
          height: 60,
          width: Get.size.width,
          color: Colors.transparent,
        ),
      ],
    );
  }
}
