import 'package:cached_network_image/cached_network_image.dart';
import 'package:cnattendance/model/attachment.dart';
import 'package:cnattendance/screen/projectscreen/projectdetailscreen/projectdetailcontroller.dart';
import 'package:cnattendance/widgets/app_cached_image.dart';
import 'package:flutter/material.dart';
import 'package:gallery_image_viewer/gallery_image_viewer.dart';
import 'package:get/get.dart';
import 'package:cnattendance/core/theme/app_colors.dart';

class ItemListBottom extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final ProjectDetailController model = Get.find();
    final attachments = <Attachment>[];

    for (var attachment in model.project.value.attachment) {
      if (attachment.type == "image") {
        attachments.add(attachment);
      }
    }

    return Container(
      padding: EdgeInsets.all(5),
      child: GridView.count(
        crossAxisCount: 2,
        crossAxisSpacing: 5.0,
        mainAxisSpacing: 5.0,
        children: List.generate(attachments.length, (index) {
          final attachment = attachments[index];
          return GestureDetector(
              onTap: () {
                final imageProvider = CachedNetworkImageProvider(attachment.url);
                showImageViewer(context, imageProvider,
                    swipeDismissible: true, onViewerDismissed: () {});
              },
              child: Stack(children: [
                AppCachedImage(
                  attachment.url,
                  width: double.infinity,
                  height: double.infinity,
                  fit: BoxFit.cover,
                ),
                Positioned(
                    bottom: 10,
                    right: 10,
                    child: GestureDetector(
                      onTap: () async {
                        model.launchUrls(attachment.url);
                      },
                      child: Card(
                        elevation: 0,
                        color: AppColors.blueAccent,
                        shape: CircleBorder(),
                        child: Padding(
                          padding: const EdgeInsets.all(8.0),
                          child: Icon(
                            Icons.download,
                            color: AppColors.white,
                          ),
                        ),
                      ),
                    ))
              ]));
        }),
      ),
    );
  }
}
