import 'package:cnattendance/provider/profileprovider.dart';
import 'package:cnattendance/theme/enterprise_theme.dart';
import 'package:cnattendance/widget/cartTitle.dart';
import 'package:flutter/material.dart';
import 'package:flutter_translate/flutter_translate.dart';
import 'package:provider/provider.dart';

class CompanyDetail extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final profile = Provider.of<ProfileProvider>(context).profile;
    final enterprise = EnterpriseTheme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      width: double.infinity,
      child: Card(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: enterprise.cardBorder),
        ),
        color: enterprise.cardBackground,
        elevation: enterprise.isDark ? 0 : 2,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CardTitle(translate('profile_screen.job_position'), profile.post),
              CardTitle(translate('profile_screen.branch'), profile.branch),
              CardTitle(
                  translate('profile_screen.department'), profile.department),
              CardTitle(translate('profile_screen.employment_type'),
                  profile.employment_type),
              CardTitle(translate('profile_screen.first_joining_date'),
                  profile.firstJoinedDate),
              CardTitle(translate('profile_screen.current_joining_date'),
                  profile.currentJoinedDate),
              if (profile.totalEmploymentDays.isNotEmpty)
                CardTitle(translate('profile_screen.total_employed_days'),
                    profile.totalEmploymentDays),
              if (profile.employmentHistoryMayBeIncomplete)
                Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  child: Text(
                    translate('profile_screen.legacy_history_note'),
                    style: TextStyle(color: enterprise.text, fontSize: 12),
                  ),
                ),
              if (profile.employmentPeriods.length > 1 ||
                  (profile.employmentPeriods.isNotEmpty &&
                      !profile.employmentPeriods.any(
                          (period) => period['is_current'] == 'true'))) ...[
                Padding(
                  padding: const EdgeInsets.only(left: 8, top: 10, bottom: 4),
                  child: Text(
                    translate('profile_screen.employment_history'),
                    style: TextStyle(
                      color: enterprise.text,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                for (final period in profile.employmentPeriods)
                  Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    child: Text(
                      "${period['start_date'] ?? ''} — ${(period['is_current'] == 'true') ? translate('profile_screen.current') : (period['end_date']?.isNotEmpty == true ? period['end_date']! : '—')}",
                      style: TextStyle(color: enterprise.text),
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
