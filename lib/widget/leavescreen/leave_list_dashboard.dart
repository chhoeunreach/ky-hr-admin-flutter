import 'package:cnattendance/provider/leaveprovider.dart';
import 'package:cnattendance/widget/leave_row.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

class LeaveListDashboard extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final leaveData = Provider.of<LeaveProvider>(context, listen: true);
    final leaves = leaveData.leaveList;
    if (leaves.isNotEmpty) {
      return GridView.builder(
          primary: false,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: leaves.length,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              mainAxisExtent: 28 + MediaQuery.textScalerOf(context).scale(60),
              mainAxisSpacing: 6,
              crossAxisSpacing: 6),
          itemBuilder: (ctx, i) => ChangeNotifierProvider.value(
                value: leaves[i],
                child: LeaveRow(leaves[i].id, leaves[i].name,
                    leaves[i].allocated, leaves[i].total.toString()),
              ));
    } else {
      return const Padding(
        padding: EdgeInsets.all(12),
        child: CircularProgressIndicator(),
      );
    }
  }
}
