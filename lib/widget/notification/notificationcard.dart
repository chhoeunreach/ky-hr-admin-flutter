import 'package:cnattendance/features/home_highlights/home_highlight_open_screen.dart';
import 'package:cnattendance/screen/general/generalscreen.dart';
import 'package:cnattendance/model/notification.dart' as app_notification;
import 'package:cnattendance/provider/notificationcontroller.dart';
import 'package:cnattendance/screen/profile/notice_detail_screen.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:text_sizer_plus/text_sizer_plus.dart';

class NotificationCard extends StatelessWidget {
  final app_notification.Notification notification;

  NotificationCard({required this.notification});

  @override
  Widget build(BuildContext context) {
    final controller = Get.find<NotificationController>();
    final colors = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(
          color: notification.isRead
              ? colors.outlineVariant.withValues(alpha: .65)
              : colors.primary.withValues(alpha: .45),
        ),
      ),
      elevation: isDark ? 0 : 1,
      shadowColor: colors.shadow,
      color: notification.isRead
          ? colors.surface
          : colors.primary.withValues(alpha: isDark ? .16 : .07),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: () async {
          await controller.markNotificationAsRead(notification);
          final type = notification.type.trim().toLowerCase();
          final noticeId = notification.notificationForId;

          if (type == 'home_highlight' && noticeId > 0) {
            Get.to(() => HomeHighlightOpenScreen(id: noticeId));
            return;
          }

          if (type == 'notice' && noticeId > 0) {
            Get.to(() => NoticeDetailScreen(
                  notice: app_notification.Notification(
                    id: noticeId,
                    title: notification.title,
                    description: notification.description,
                    month: notification.month,
                    day: notification.day,
                    date: notification.date,
                    isRead: notification.isRead,
                    type: notification.type,
                    notificationForId: noticeId,
                  ),
                ));
            return;
          }

          Get.to(GeneralScreen(), arguments: {
            "id": notification.id,
            "notice_id": noticeId,
            "title": notification.title,
            "message": notification.description,
            "date": notification.date.toIso8601String(),
            "type": type,
            ...notification.appUpdate,
          });
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 62,
                height: 62,
                margin: const EdgeInsets.all(5),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      colors.primary,
                      colors.primary.withValues(alpha: .82),
                    ],
                  ),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      notification.day,
                      style: TextStyle(
                        color: colors.onPrimary,
                        fontSize: 20,
                        height: 1.05,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 5),
                      child: TextSizerPlus(
                        notification.month,
                        maxLines: 1,
                        style: TextStyle(
                          color: colors.onPrimary.withValues(alpha: .88),
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(8.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      Text(
                        maxLines: 1,
                        softWrap: true,
                        notification.title,
                        style: TextStyle(
                          color: colors.onSurface,
                          fontSize: 15,
                          fontWeight: notification.isRead
                              ? FontWeight.w600
                              : FontWeight.w700,
                        ),
                      ),
                      const SizedBox(
                        height: 6,
                      ),
                      Text(
                        overflow: TextOverflow.ellipsis,
                        maxLines: 2,
                        softWrap: true,
                        notification.description,
                        style: TextStyle(
                          color: colors.onSurface.withValues(alpha: .70),
                          fontSize: 13,
                          height: 1.3,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (!notification.isRead)
                Padding(
                  padding: const EdgeInsets.only(right: 10, top: 12),
                  child: Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: colors.primary,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
