import 'package:cached_network_image/cached_network_image.dart';
import 'package:cnattendance/model/attachment.dart';
import 'package:cnattendance/widgets/app_cached_image.dart';
import 'package:flutter/material.dart';
import 'package:gallery_image_viewer/gallery_image_viewer.dart';
import 'package:cnattendance/core/theme/app_colors.dart';

class ItemListBottom extends StatelessWidget {
  final List<Attachment> attachments;

  ItemListBottom(this.attachments);
  @override
  Widget build(BuildContext context) {
    final attachList = <Attachment>[];
    for (var attach in attachments) {
      if (attach.type == "image") {
        attachList.add(attach);
      }
    }
    return Container(
      padding: EdgeInsets.all(5),
      child: GridView.count(
        crossAxisCount: 2,
        crossAxisSpacing: 5.0,
        mainAxisSpacing: 5.0,
        children: List.generate(attachList.length, (index) {
          final Attachment item = attachList[index];
          return GestureDetector(
              onTap: () {
                final imageProvider = CachedNetworkImageProvider(item.url);
                showImageViewer(context, imageProvider,
                    swipeDismissible: true, onViewerDismissed: () {});
              },
              child: Stack(children: [
                AppCachedImage(
                  item.url,
                  width: double.infinity,
                  fit: BoxFit.cover,
                ),
                Positioned(
                    bottom: 10,
                    right: 10,
                    child: GestureDetector(
                      onTap: () {},
                      child: Card(
                        elevation: 0,
                        color: AppColors.black,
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
