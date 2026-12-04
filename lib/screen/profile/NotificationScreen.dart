import 'package:cnattendance/provider/notificationcontroller.dart';
import 'package:cnattendance/widget/notification/notificationlist.dart';
import 'package:cnattendance/widget/notification/notification_back_button.dart';
import 'package:cnattendance/widget/radialDecoration.dart';
import 'package:flutter/material.dart';
import 'package:flutter_translate/flutter_translate.dart';
import 'package:get/get.dart';

class NotificationScreen extends StatefulWidget {
  @override
  State<NotificationScreen> createState() => _NotificationScreenState();
}

class _NotificationScreenState extends State<NotificationScreen> {
  late final NotificationController model;

  @override
  void initState() {
    super.initState();
    model = Get.isRegistered<NotificationController>()
        ? Get.find<NotificationController>()
        : Get.put(NotificationController(), permanent: true);

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await model.ensureLoaded();
      await model.syncAppIconBadge();
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Container(
      decoration: RadialDecoration(),
      child: Scaffold(
          backgroundColor: theme.scaffoldBackgroundColor,
          appBar: AppBar(
            elevation: 0,
            scrolledUnderElevation: 0,
            surfaceTintColor: Colors.transparent,
            foregroundColor: colors.onSurface,
            backgroundColor: colors.surface,
            automaticallyImplyLeading: false,
            leadingWidth: 56,
            leading: const NotificationBackButton(),
            title: Text(translate('notification_screen.notifications'),
                style: TextStyle(
                    color: colors.onSurface, fontWeight: FontWeight.w700)),
          ),
          body: RefreshIndicator(
              color: colors.primary,
              backgroundColor: colors.surface,
              onRefresh: () {
                return model.refreshNotifications();
              },
              child: NotificationList())),
    );
  }
}
