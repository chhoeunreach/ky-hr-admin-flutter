import 'package:cnattendance/provider/notificationcontroller.dart';
import 'package:cnattendance/widget/notification/notificationcard.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

class NotificationList extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final NotificationController model = Get.find();
    final colors = Theme.of(context).colorScheme;
    return Obx(
      () {
        if (model.isInitialLoading.value && model.notificationList.isEmpty) {
          return Center(
            child: CircularProgressIndicator(color: colors.primary),
          );
        }

        if (model.errorMessage.value.isNotEmpty &&
            model.notificationList.isEmpty) {
          return _NotificationStateView(
            icon: Icons.cloud_off_rounded,
            title: 'Could not load notifications',
            message: model.errorMessage.value,
          );
        }

        if (model.notificationList.isEmpty) {
          return const _NotificationStateView(
            icon: Icons.notifications_none_rounded,
            title: 'You’re all caught up',
            message: 'New notifications will appear here.',
          );
        }

        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: ListView.builder(
              primary: false,
              controller: model.controller,
              itemCount: model.notificationList.length +
                  (model.isLoadingMore.value ? 1 : 0),
              itemBuilder: (ctx, index) {
                if (index >= model.notificationList.length) {
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Center(
                      child: CircularProgressIndicator(color: colors.primary),
                    ),
                  );
                }

                return NotificationCard(
                  notification: model.notificationList[index],
                );
              }),
        );
      },
    );
  }
}

class _NotificationStateView extends StatelessWidget {
  final IconData icon;
  final String title;
  final String message;

  const _NotificationStateView({
    required this.icon,
    required this.title,
    required this.message,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      children: [
        SizedBox(
          height: MediaQuery.sizeOf(context).height * .62,
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 76,
                    height: 76,
                    decoration: BoxDecoration(
                      color: colors.primary.withValues(alpha: .10),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(icon, size: 36, color: colors.primary),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    title,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: colors.onSurface,
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    message,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: colors.onSurface.withValues(alpha: .68),
                      fontSize: 14,
                      height: 1.45,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
