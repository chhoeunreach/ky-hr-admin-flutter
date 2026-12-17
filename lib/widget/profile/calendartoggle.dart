import 'package:cnattendance/provider/leavecalendarcontroller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_translate/flutter_translate.dart';
import 'package:get/get.dart';
import 'package:toggle_switch/toggle_switch.dart';
import 'package:cnattendance/theme/enterprise_theme.dart';

class CalendarToggle extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final LeaveCalendarController model = Get.find();
    final theme = EnterpriseTheme.of(context);
    return Obx(
      () => Center(
        child: ToggleSwitch(
          activeBgColor: [theme.primary],
          activeFgColor: Colors.white,
          inactiveFgColor: theme.mutedText,
          inactiveBgColor: theme.primary.withValues(alpha: .06),
          borderColor: [theme.cardBorder],
          borderWidth: 1,
          cornerRadius: 14,
          minWidth: 94,
          minHeight: 42,
          totalSwitches: 3,
          initialLabelIndex: model.toggleValue.value,
          animate: true,
          animationDuration: 220,
          fontSize: 12,
          customTextStyles: const [
            TextStyle(fontWeight: FontWeight.w700),
            TextStyle(fontWeight: FontWeight.w700),
            TextStyle(fontWeight: FontWeight.w700),
          ],
          onToggle: (index) {
            model.changeToggle(index ?? 0);
          },
          labels: [
            translate('common.leave'),
            translate('common.holiday'),
            translate('common.birthday')
          ],
        ),
      ),
    );
  }
}
