import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:geolocator/geolocator.dart';
import 'package:cnattendance/utils/locationstatus.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:cnattendance/features/attendance/attendance_popup_video.dart';
import 'package:cnattendance/provider/dashboardprovider.dart';
import 'package:cnattendance/repositories/teamsheetrepository.dart';
import 'package:cnattendance/services/database_helper.dart';
import 'package:cnattendance/services/background_sync_manager.dart';
import 'package:cnattendance/services/delivery_action_sync_service.dart';
import 'package:cnattendance/data/source/datastore/preferences.dart';
import 'package:cnattendance/core/ky_security/ky_http.dart';
import 'package:cnattendance/theme/enterprise_theme.dart';
import 'package:cnattendance/utils/qr_scan_router.dart';
import 'package:cnattendance/widget/attendance_selfie_camera.dart';
import 'package:cnattendance/widget/customalertdialog.dart';
import 'package:cnattendance/widget/customqrscanner.dart';
import 'delivery_api.dart';
import 'delivery_model.dart';
import 'delivery_tracker_service.dart';
import 'internal_live_tracking_screen.dart';
import 'package:cnattendance/widgets/app_cached_image.dart';

class ActiveDeliveryScreen extends StatefulWidget {
  const ActiveDeliveryScreen({super.key, required this.delivery});

  final DeliveryModel delivery;

  @override
  State<ActiveDeliveryScreen> createState() => _ActiveDeliveryScreenState();
}

class _ActiveDeliveryScreenState extends State<ActiveDeliveryScreen> {
  late DeliveryModel _delivery;
  final _api = DeliveryApi();
  final _imagePicker = ImagePicker();

  Timer? _elapsedTimer;
  Timer? _queueStatusTimer;
  late final ValueNotifier<Duration> _elapsedNotifier;
  bool _isActionInProgress = false;
  bool _checkingQueueStatus = false;
  bool _hadQueuedAction = false;
  int _pendingActionCount = 0;

  // 6-Step Round-trip Lifecycle State for Branch Delivery
  bool _hasArrived = false;
  bool _hasHandedOver = false;
  bool _isReturning = false;
  bool _hasCheckedOutAtBranch = false;
  DateTime? _arrivedAt;

  List<Map<String, dynamic>> _branches = [];

  bool get _isBranchDelivery =>
      _delivery.deliveryType == 'branch' ||
      _delivery.destinationBranchName != null;

  String get _currentLegFromBranchName {
    const fromMarker = 'ចាកចេញពីសាខា៖ ';
    const toMarker = ' ទៅកាន់សាខា៖ ';
    final notes = _delivery.notes ?? '';
    final departureStart = notes.lastIndexOf(fromMarker);
    if (departureStart >= 0) {
      final fromStart = departureStart + fromMarker.length;
      final toStart = notes.indexOf(toMarker, fromStart);
      if (toStart > fromStart) {
        final branchName = notes.substring(fromStart, toStart).trim();
        if (branchName.isNotEmpty) return branchName;
      }
    }
    return _delivery.originAddress?.trim().isNotEmpty == true
        ? _delivery.originAddress!.trim()
        : 'សាខាចម្បង';
  }

  @override
  void initState() {
    super.initState();
    _delivery = widget.delivery;

    // Restore state from model if resuming
    final notes = _delivery.notes ?? '';
    _hasArrived = _delivery.status == 'arrived';
    final lastHandover = notes.lastIndexOf('ប្រគល់ទំនិញ');
    final lastDeparture = notes.lastIndexOf('ចាកចេញពីសាខា៖');
    _isReturning = _delivery.branchId != null &&
        _delivery.destinationBranchId == _delivery.branchId;
    _hasHandedOver = _hasArrived &&
        (_isReturning || (lastHandover > lastDeparture && lastHandover >= 0));

    _loadBranches();

    // Start timer using ValueNotifier to prevent full-screen rebuilds
    final start = _delivery.startedAt ?? DateTime.now();
    _elapsedNotifier =
        ValueNotifier<Duration>(DateTime.now().difference(start));
    _elapsedTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      _elapsedNotifier.value = DateTime.now().difference(start);
    });

    // Start the location stream only after the first frame so permission or
    // service errors can be shown without interrupting screen construction.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _ensureLocationTracking();
    });
    _refreshQueuedActionStatus();
    DeliveryActionSyncService.queuedActionRevision
        .addListener(_onQueuedActionAdded);
    _queueStatusTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      _refreshQueuedActionStatus();
    });
  }

  Future<void> _ensureLocationTracking() async {
    var started =
        await DeliveryTrackerService.instance.startTracking(_delivery.id);
    if (!mounted) return;
    final warning = DeliveryTrackerService.instance.trackingError.value;
    if (started && warning == null) return;
    final message = warning ?? 'មិនអាចចាប់ផ្ដើម live tracking បានទេ។';
    await showLocationSettingsPrompt(context, message: message);
    if (!mounted) return;
    started = await DeliveryTrackerService.instance.startTracking(_delivery.id);
    if (!mounted || started) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: Colors.orange.shade800,
        duration: const Duration(seconds: 5),
      ),
    );
  }

  @override
  void dispose() {
    _elapsedTimer?.cancel();
    _queueStatusTimer?.cancel();
    DeliveryActionSyncService.queuedActionRevision
        .removeListener(_onQueuedActionAdded);
    _elapsedNotifier.dispose();
    super.dispose();
  }

  Future<void> _refreshQueuedActionStatus() async {
    if (_checkingQueueStatus) return;
    _checkingQueueStatus = true;
    try {
      final userId = await Preferences().getUserId();
      final count = await DatabaseHelper.instance.getPendingDeliveryActionCount(
        userId: userId,
        deliveryId: _delivery.id,
      );
      if (!mounted) return;
      final hadQueue = _hadQueuedAction;
      setState(() {
        _pendingActionCount = count;
        if (count > 0) _hadQueuedAction = true;
      });
      if (hadQueue && count == 0) {
        _hadQueuedAction = false;
        await _refreshDeliveryAfterQueuedAction();
      }
    } catch (_) {
      // Queue visibility must not interfere with the delivery screen.
    } finally {
      _checkingQueueStatus = false;
    }
  }

  void _onQueuedActionAdded() {
    _hadQueuedAction = true;
    _refreshQueuedActionStatus();
  }

  Future<void> _refreshDeliveryAfterQueuedAction() async {
    try {
      final deliveries = await _api.getDeliveries(status: 'all');
      final updated = deliveries.where((item) => item.id == _delivery.id);
      if (updated.isEmpty || !mounted) return;
      final latest = updated.first;
      if (latest.status == 'delivered' || latest.status == 'cancelled') {
        if (!_isBranchDelivery) {
          final routes = await _api.getInternalActiveTracking();
          final routeIsActive = routes.any(
            (route) => '${route['delivery_id']}' == '${_delivery.id}',
          );
          if (routeIsActive && mounted) {
            await Navigator.of(context).pushReplacement(
              MaterialPageRoute(
                builder: (_) => const InternalLiveTrackingScreen(),
              ),
            );
            return;
          }
        }
        if (mounted && Navigator.of(context).canPop()) {
          Navigator.of(context).pop(latest);
        }
        return;
      }

      if (!mounted) return;
      setState(() {
        _delivery = latest;
        _hasArrived = latest.status == 'arrived';
        final notes = latest.notes ?? '';
        final handoverAt = notes.lastIndexOf('ប្រគល់ទំនិញ');
        final departureAt = notes.lastIndexOf('ចាកចេញពីសាខា៖');
        _hasHandedOver =
            _hasArrived && (handoverAt >= 0 && handoverAt > departureAt);
        _isReturning = latest.branchId != null &&
            latest.destinationBranchId == latest.branchId;
      });
    } catch (_) {
      // A failed refresh leaves the saved local action visible for retry.
    }
  }

  Future<void> _retryQueuedActions() async {
    try {
      final userId = await Preferences().getUserId();
      await DatabaseHelper.instance.retryFailedDeliveryActions(
        userId: userId,
        deliveryId: _delivery.id,
      );
      await BackgroundSyncManager.instance.scheduleOneOffUpload();
      await _refreshQueuedActionStatus();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('មិនអាចចាប់ផ្តើម sync ម្តងទៀតបានទេ។')),
      );
    }
  }

  Future<void> _loadBranches() async {
    try {
      final list = await _api.getBranches();
      if (list.isNotEmpty && mounted) {
        setState(() => _branches = list);
        return;
      }
    } catch (_) {}

    try {
      final res = await TeamSheetRepository().getTeam();
      final teamBranches = res.data.branch
          .where(
              (b) => b.name.trim().isNotEmpty && b.name.toLowerCase() != 'all')
          .map((b) => {
                'id': b.id,
                'name': b.name,
                'address': '',
                'phone': '',
              })
          .toList();
      if (teamBranches.isNotEmpty && mounted) {
        setState(() => _branches = teamBranches);
      }
    } catch (_) {}
  }

  String _formatDuration(Duration d) {
    final hours = d.inHours.toString().padLeft(2, '0');
    final minutes = (d.inMinutes % 60).toString().padLeft(2, '0');
    final seconds = (d.inSeconds % 60).toString().padLeft(2, '0');
    return '$hours:$minutes:$seconds';
  }

  Future<void> _callCustomer() async {
    final phone = _delivery.customerPhone.replaceAll(' ', '');
    if (phone.isEmpty) return;
    final uri = Uri.parse('tel:$phone');
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri);
    }
  }

  Future<void> _openGoogleMaps() async {
    String query = '';
    if (_delivery.destinationLatitude != null &&
        _delivery.destinationLongitude != null) {
      query =
          '${_delivery.destinationLatitude},${_delivery.destinationLongitude}';
    } else if (_delivery.destinationAddress != null &&
        _delivery.destinationAddress!.isNotEmpty) {
      query = Uri.encodeComponent(_delivery.destinationAddress!);
    } else {
      return;
    }

    final url =
        Uri.parse('https://www.google.com/maps/search/?api=1&query=$query');
    if (await canLaunchUrl(url)) {
      await launchUrl(url, mode: LaunchMode.externalApplication);
    }
  }

  Future<void> _copyTrackingLink() async {
    final link = _delivery.trackingUrl;
    if (link == null || link.isEmpty) return;

    await Clipboard.setData(ClipboardData(text: link));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('បានចម្លងតំណភ្ជាប់ជោគជ័យ (Copied live tracking link)'),
          backgroundColor: Colors.green,
          duration: Duration(seconds: 2),
        ),
      );
    }
  }

  Future<void> _shareToTelegram() async {
    final link = _delivery.trackingUrl;
    if (link == null || link.isEmpty) return;

    final msg = 'សូមតាមដានទីតាំងដឹកទំនិញរបស់អ្នកផ្ទាល់ (Live Tracking):\n$link';
    final imageUrls = <String>[
      ..._delivery.productPhotoUrls,
      _delivery.proofPhotoUrl ?? '',
      _delivery.completionSelfieUrl ?? '',
      _delivery.driverSelfieUrl ?? '',
    ].map((url) => url.trim()).where((url) => url.isNotEmpty).toSet();

    try {
      final files = <XFile>[];
      for (final imageUrl in imageUrls) {
        final uri = Uri.tryParse(imageUrl);
        if (uri == null ||
            (uri.scheme != 'http' && uri.scheme != 'https') ||
            uri.host.isEmpty) {
          continue;
        }

        final response = await KyHttp.get(uri);
        if (response.statusCode < 200 ||
            response.statusCode >= 300 ||
            response.bodyBytes.isEmpty) {
          continue;
        }

        final contentType =
            response.headers['content-type']?.split(';').first.trim() ?? '';
        final ext = _deliveryShareImageExtension(uri, contentType);
        final directory = await getTemporaryDirectory();
        final imageFile = File(
          '${directory.path}/delivery_${_delivery.id}_share.$ext',
        );
        await imageFile.writeAsBytes(response.bodyBytes, flush: true);
        files.add(XFile(
          imageFile.path,
          mimeType:
              contentType.startsWith('image/') ? contentType : 'image/$ext',
        ));
        break;
      }

      final renderBox = context.findRenderObject() as RenderBox?;
      final sharePositionOrigin = renderBox == null
          ? null
          : renderBox.localToGlobal(Offset.zero) & renderBox.size;
      if (files.isNotEmpty) {
        await Share.shareXFiles(
          files,
          text: msg,
          subject: 'ការតាមដានការដឹកជញ្ជូន KNEAYERNG',
          sharePositionOrigin: sharePositionOrigin,
        );
      } else {
        await Share.share(
          msg,
          subject: 'ការតាមដានការដឹកជញ្ជូន KNEAYERNG',
          sharePositionOrigin: sharePositionOrigin,
        );
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(imageUrls.isEmpty
                  ? 'No delivery photo is available; sharing the tracking link only.'
                  : 'Could not load a delivery photo; sharing the tracking link only.'),
            ),
          );
        }
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Unable to share delivery details: $error')),
        );
      }
    }
  }

  String _deliveryShareImageExtension(Uri uri, String contentType) {
    final pathExtension = uri.pathSegments.isEmpty
        ? ''
        : uri.pathSegments.last.split('.').last.toLowerCase();
    if (const {'jpg', 'jpeg', 'png', 'webp', 'gif'}.contains(pathExtension)) {
      return pathExtension == 'jpeg' ? 'jpg' : pathExtension;
    }
    switch (contentType.toLowerCase()) {
      case 'image/png':
        return 'png';
      case 'image/webp':
        return 'webp';
      case 'image/gif':
        return 'gif';
      default:
        return 'jpg';
    }
  }

  // ==========================================
  // STEP 3: ARRIVE AT DESTINATION BRANCH
  // ==========================================
  Future<void> _handleArrivedAtBranch() async {
    if (_branches.isEmpty) {
      await _loadBranches();
    }

    final selectedBranchId = _delivery.destinationBranchId;
    if (selectedBranchId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content:
              Text('កំណត់ត្រានេះមិនមានសាខាគោលដៅទេ។ សូមកែសម្រួលការដឹកជញ្ជូន។'),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }
    final returningToOrigin = _isReturning &&
        _delivery.branchId != null &&
        selectedBranchId == _delivery.branchId;

    final confirmedBranch = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        final theme = EnterpriseTheme.of(sheetContext);
        return SafeArea(
          bottom: true,
          child: StatefulBuilder(
            builder: (sheetContext, _) {
              final selectedBranchData = _branches.firstWhere(
                (b) => b['id'] == selectedBranchId,
                orElse: () => {},
              );
              final branchAddress =
                  selectedBranchData['address']?.toString().trim() ?? '';
              final hasBranchAddress = branchAddress.isNotEmpty &&
                  !const {'n/a', 'na', 'null', '-', 'មិនមាន'}
                      .contains(branchAddress.toLowerCase());

              return Container(
                padding: EdgeInsets.only(
                  bottom: MediaQuery.of(sheetContext).viewInsets.bottom +
                      MediaQuery.of(sheetContext).padding.bottom +
                      16,
                  top: 18,
                  left: 18,
                  right: 18,
                ),
                decoration: BoxDecoration(
                  color: theme.cardBackground,
                  borderRadius:
                      const BorderRadius.vertical(top: Radius.circular(24)),
                ),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Center(
                        child: Container(
                          width: 40,
                          height: 4,
                          decoration: BoxDecoration(
                            color: theme.mutedText.withValues(alpha: 0.3),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          CircleAvatar(
                            backgroundColor: Colors.purple.shade100,
                            radius: 18,
                            child: Icon(Icons.storefront_rounded,
                                color: Colors.purple.shade800, size: 20),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  returningToOrigin
                                      ? 'មកដល់សាខាដើម និងបញ្ចប់ការដឹក'
                                      : 'មកដល់ និងប្រគល់អីវ៉ាន់',
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.bold,
                                    color: theme.text,
                                  ),
                                ),
                                Text(
                                  returningToOrigin
                                      ? 'បញ្ជាក់ការមកដល់ និងបញ្ចប់ការដឹកក្នុងសកម្មភាពតែមួយ'
                                      : 'បញ្ជាក់សាខា និងប្រគល់អីវ៉ាន់ក្នុងសកម្មភាពតែមួយ',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: theme.mutedText,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),

                      Text(
                        'សាខាគោលដៅ (Destination Branch)',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: theme.text,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 14),
                        decoration: BoxDecoration(
                          color: theme.contentSurface,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: theme.cardBorder),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.location_city_rounded,
                                color: Colors.purple),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                selectedBranchData['name']?.toString() ??
                                    _delivery.destinationBranchName ??
                                    'សាខាគោលដៅ',
                                style: TextStyle(
                                  color: theme.text,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),

                      // Branch Details Preview
                      if (selectedBranchData.isNotEmpty) ...[
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: Colors.purple.withValues(alpha: 0.06),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                                color: Colors.purple.withValues(alpha: 0.2)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  const Icon(Icons.check_circle,
                                      size: 14, color: Colors.purple),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      selectedBranchData['name']?.toString() ??
                                          '',
                                      style: const TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.bold,
                                        color: Colors.purple,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              if (hasBranchAddress) ...[
                                const SizedBox(height: 4),
                                Text(
                                  branchAddress,
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: theme.mutedText,
                                  ),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(height: 10),
                      ],

                      // Server Time Banner
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 8),
                        decoration: BoxDecoration(
                          color: Colors.purple.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                              color: Colors.purple.withValues(alpha: 0.2)),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.access_time_rounded,
                                size: 16, color: Colors.purple),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'ម៉ោងមកដល់៖ ${DateFormat('hh:mm:ss a').format(DateTime.now())}',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: theme.text,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        returningToOrigin
                            ? 'ថត Selfie ម្តង ដើម្បីកត់ត្រាមកដល់សាខាដើម និងបញ្ចប់ការដឹកជញ្ជូន។'
                            : 'ថត Selfie ម្តង ដើម្បីកត់ត្រាមកដល់ និងប្រគល់អីវ៉ាន់រួមគ្នា។ បន្ទាប់មកអាចស្កែនវត្តមាន ឬចេញបន្តបាន។',
                        style: TextStyle(
                            fontSize: 11, color: theme.mutedText, height: 1.3),
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton(
                              onPressed: () =>
                                  Navigator.pop(sheetContext, null),
                              style: OutlinedButton.styleFrom(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 12),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                              child: const Text('ត្រឡប់ក្រោយ'),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: ElevatedButton.icon(
                              onPressed: () => Navigator.pop(
                                sheetContext,
                                {
                                  'branch_id': selectedBranchId,
                                  'branch_data': selectedBranchData,
                                },
                              ),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: Colors.purple.shade700,
                                foregroundColor: Colors.white,
                                padding:
                                    const EdgeInsets.symmetric(vertical: 12),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                              icon: const Icon(Icons.check_rounded, size: 18),
                              label: Text(
                                returningToOrigin
                                    ? 'មកដល់ និងបញ្ចប់ការដឹក'
                                    : 'មកដល់ និងប្រគល់អីវ៉ាន់',
                                style: TextStyle(fontWeight: FontWeight.bold),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        );
      },
    );

    if (confirmedBranch == null || !mounted) return;

    final arrivalSelfie = await _captureActionSelfie('មកដល់សាខា');
    if (arrivalSelfie == null || !mounted) return;

    final targetBranchId = confirmedBranch['branch_id'] as int?;
    final completesAtOrigin = _isReturning &&
        _delivery.branchId != null &&
        targetBranchId == _delivery.branchId;
    final branchName = confirmedBranch['branch_data']?['name']?.toString() ??
        'សាខាដែលបានជ្រើសរើស';

    setState(() => _isActionInProgress = true);

    try {
      Position? currentPos;
      try {
        currentPos = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.high,
            timeLimit: Duration(seconds: 6),
          ),
        );
      } catch (_) {}
      // Same rule as attendance check-in: never accept a mocked position.
      if (currentPos != null && currentPos.isMocked) {
        throw 'ប្រព័ន្ធបានរកឃើញការប្រើប្រាស់ Fake GPS / Mock Location! សូមបិទជាមុនសិន។';
      }

      final updatedDelivery = await _api.arriveAtBranch(
        deliveryId: _delivery.id,
        arrivalSelfie: arrivalSelfie,
        handoverGoods: !completesAtOrigin,
        completeDelivery: completesAtOrigin,
        destinationBranchId: targetBranchId,
        latitude: currentPos?.latitude,
        longitude: currentPos?.longitude,
      );

      if (mounted) {
        if (completesAtOrigin) {
          await DeliveryTrackerService.instance.stopTracking();
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content:
                  Text('🏁 បានមកដល់សាខាដើម $branchName និងបញ្ចប់ការដឹកជញ្ជូន!'),
              backgroundColor: Colors.green.shade700,
            ),
          );
          Navigator.of(context).pop(updatedDelivery);
          return;
        }
        setState(() {
          _delivery = updatedDelivery;
          _hasArrived = true;
          _hasHandedOver = true;
          _arrivedAt = DateTime.now();
        });

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
                '🎉 បានកត់ត្រាមកដល់ និងប្រគល់អីវ៉ាន់នៅ $branchName ជោគជ័យ!'),
            backgroundColor: Colors.green.shade700,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('មិនអាចកត់ត្រាការមកដល់បានទេ៖ $e'),
              backgroundColor: Colors.red.shade700),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isActionInProgress = false);
      }
    }
  }

  // ==========================================
  // STEP 3 (CONT.): SCAN ATTENDANCE QR CODE
  // ==========================================
  Future<void> _scanAttendanceQr({String attendanceStatus = 'checkIn'}) async {
    final branchName = _delivery.destinationBranchName ?? 'សាខាគោលដៅ';
    final result = await showCustomQrScanner(
      context,
      title: 'ស្កែន QR វត្តមាននៅ $branchName',
    );
    if (result == null || result.trim().isEmpty || !mounted) return;

    final route = QrScanRouter.classify(result);
    if (!route.isAttendance) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
                'កូដ QR នេះមិនមែនសម្រាប់កត់ត្រាវត្តមានទេ (Invalid QR Code)'),
            backgroundColor: Colors.orange,
          ),
        );
      }
      return;
    }

    EasyLoading.show(
      status: 'កំពុងផ្ទៀងផ្ទាត់វត្តមាន...',
      maskType: EasyLoadingMaskType.black,
    );

    try {
      final provider = context.read<DashboardProvider>();

      File? selfie;
      if (provider.isAttendanceSelfieEnabled) {
        EasyLoading.dismiss(animation: false);
        try {
          selfie = await Navigator.of(context).push<File>(
            MaterialPageRoute(
              fullscreenDialog: true,
              builder: (_) => const AttendanceSelfieCamera(),
            ),
          );
        } catch (_) {}

        if (selfie == null && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('តម្រូវអោយថតរូប Selfie ដើម្បីបញ្ជាក់វត្តមាន'),
              backgroundColor: Colors.orange,
            ),
          );
          return;
        }

        EasyLoading.show(
          status: 'កំពុងផ្ទៀងផ្ទាត់វត្តមាន...',
          maskType: EasyLoadingMaskType.black,
        );
      }

      final response = await provider.verifyAttendanceApi(
        route.attendanceType,
        'វត្តមានពេលដឹកទំនិញដល់ $branchName',
        identifier: route.payload,
        attendanceStatus: attendanceStatus,
        attendanceSelfie: selfie,
      );

      if (mounted) {
        if (response.status && attendanceStatus == 'checkOut') {
          setState(() => _hasCheckedOutAtBranch = true);
        }
        await showDialog<void>(
          context: context,
          builder: (ctx) => Dialog(
            child: CustomAlertDialog(response.message),
          ),
        );
        if (response.popupVideo != null && mounted) {
          await AttendancePopupVideoPresenter.showIfPresent(
            context,
            response.popupVideo,
          );
        }
      }
    } catch (e) {
      if (mounted) {
        showDialog(
          context: context,
          builder: (ctx) => Dialog(
            child: CustomAlertDialog(
              'បរាជ័យក្នុងការស្កែនវត្តមាន៖ $e',
              showIssueGuide: true,
            ),
          ),
        );
      }
    } finally {
      EasyLoading.dismiss(animation: true);
    }
  }

  // ==========================================
  // STEP 4: HANDOVER GOODS AT BRANCH
  // ==========================================
  Future<void> _showHandoverSheet() async {
    XFile? pickedPhoto;
    final noteController = TextEditingController();

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        final theme = EnterpriseTheme.of(sheetContext);
        return SafeArea(
          bottom: true,
          child: StatefulBuilder(
            builder: (sheetContext, setSheetState) {
              return Container(
                padding: EdgeInsets.only(
                  bottom: MediaQuery.of(sheetContext).viewInsets.bottom +
                      MediaQuery.of(sheetContext).padding.bottom +
                      16,
                  top: 18,
                  left: 18,
                  right: 18,
                ),
                decoration: BoxDecoration(
                  color: theme.cardBackground,
                  borderRadius:
                      const BorderRadius.vertical(top: Radius.circular(24)),
                ),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Center(
                        child: Container(
                          width: 40,
                          height: 4,
                          decoration: BoxDecoration(
                            color: theme.mutedText.withValues(alpha: 0.3),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          CircleAvatar(
                            backgroundColor: Colors.blue.shade100,
                            radius: 18,
                            child: Icon(Icons.inventory_2_rounded,
                                color: Colors.blue.shade800, size: 20),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'ប្រគល់អីវ៉ាន់នៅសាខា (Handover Goods)',
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.bold,
                                    color: theme.text,
                                  ),
                                ),
                                Text(
                                  'ថតរូបទំនិញ ឬអ្នកទទួលទំនិញនៅសាខាគោលដៅ',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: theme.mutedText,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.close),
                            onPressed: () => Navigator.pop(sheetContext),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),

                      // Photo preview or picker
                      if (pickedPhoto != null)
                        Stack(
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(12),
                              child: Image.file(
                                File(pickedPhoto!.path),
                                height: 150,
                                width: double.infinity,
                                fit: BoxFit.cover,
                              ),
                            ),
                            Positioned(
                              top: 8,
                              right: 8,
                              child: InkWell(
                                onTap: () =>
                                    setSheetState(() => pickedPhoto = null),
                                child: const CircleAvatar(
                                  radius: 14,
                                  backgroundColor: Colors.black54,
                                  child: Icon(Icons.close,
                                      size: 16, color: Colors.white),
                                ),
                              ),
                            ),
                          ],
                        )
                      else
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: () async {
                                  final img = await _imagePicker.pickImage(
                                    source: ImageSource.camera,
                                    imageQuality: 75,
                                    maxWidth: 1600,
                                    maxHeight: 1600,
                                  );
                                  if (img != null) {
                                    setSheetState(() => pickedPhoto = img);
                                  }
                                },
                                icon: const Icon(Icons.camera_alt_outlined),
                                label: const Text('ថតរូប (Camera)'),
                                style: OutlinedButton.styleFrom(
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 12),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: () async {
                                  final img = await _imagePicker.pickImage(
                                    source: ImageSource.gallery,
                                    imageQuality: 75,
                                    maxWidth: 1600,
                                    maxHeight: 1600,
                                  );
                                  if (img != null) {
                                    setSheetState(() => pickedPhoto = img);
                                  }
                                },
                                icon: const Icon(Icons.photo_library_outlined),
                                label: const Text('កម្រងរូប (Gallery)'),
                                style: OutlinedButton.styleFrom(
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 12),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      const SizedBox(height: 12),

                      TextField(
                        controller: noteController,
                        maxLines: 2,
                        decoration: InputDecoration(
                          hintText:
                              'កំណត់ចំណាំបន្ថែម (ឧ. ប្រគល់ជូនលោក... បុគ្គលិកស្តុក)',
                          filled: true,
                          fillColor: theme.contentSurface,
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 10),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide: BorderSide(color: theme.cardBorder),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),

                      SizedBox(
                        width: double.infinity,
                        height: 48,
                        child: ElevatedButton.icon(
                          onPressed: () async {
                            Navigator.pop(sheetContext);
                            await _handleHandoverSubmit(
                              photo: pickedPhoto,
                              notes: noteController.text.trim(),
                            );
                          },
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.blue.shade700,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          icon:
                              const Icon(Icons.check_circle_outline, size: 20),
                          label: const Text(
                            'បញ្ជាក់ការប្រគល់អីវ៉ាន់រួចរាល់',
                            style: TextStyle(
                                fontSize: 14.5, fontWeight: FontWeight.bold),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }

  Future<void> _handleHandoverSubmit({
    XFile? photo,
    String? notes,
  }) async {
    setState(() => _isActionInProgress = true);
    try {
      final updated = await _api.handoverGoods(
        deliveryId: _delivery.id,
        proofPhoto: photo,
        notes: notes,
      );
      if (mounted) {
        setState(() {
          _delivery = updated;
          _hasHandedOver = true;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('📦 បានកត់ត្រាការប្រគល់អីវ៉ាន់ជូនសាខាជោគជ័យ!'),
            backgroundColor: Colors.green,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('មិនអាចកត់ត្រាការប្រគល់អីវ៉ាន់បានទេ៖ $e'),
              backgroundColor: Colors.red.shade700),
        );
      }
    } finally {
      if (mounted) setState(() => _isActionInProgress = false);
    }
  }

  // ==========================================
  // STEP 5: DEPART FROM DESTINATION BRANCH
  // ==========================================
  Future<void> _handleDepartBranch() async {
    if (_branches.isEmpty) await _loadBranches();
    if (!mounted) return;
    int? selectedNextBranchId; // -1 means return to the origin branch.
    final currentBranchId = _delivery.destinationBranchId;
    final currentBranchName =
        _delivery.destinationBranchName ?? _delivery.customerName;
    final nextBranches = _branches.where((branch) {
      final branchId = int.tryParse('${branch['id']}');
      return branchId != null && branchId != currentBranchId;
    }).toList();
    final nextBranchId = await showDialog<int>(
      context: context,
      builder: (ctx) {
        final theme = EnterpriseTheme.of(ctx);
        return StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            backgroundColor: theme.cardBackground,
            title: const Text('ចាកចេញពីសាខា',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('ចេញពី៖ $currentBranchName'),
                const SizedBox(height: 8),
                const Text('ជ្រើសទីតាំងបន្ទាប់ដែលត្រូវទៅ។'),
                const SizedBox(height: 8),
                DropdownButtonFormField<int>(
                  initialValue: selectedNextBranchId,
                  isExpanded: true,
                  hint: const Text('ជ្រើសសាខាបន្ទាប់'),
                  items: [
                    const DropdownMenuItem<int>(
                      value: -1,
                      child: Text('ត្រឡប់ទៅសាខាដើម'),
                    ),
                    ...nextBranches.map((branch) => DropdownMenuItem<int>(
                          value: int.parse('${branch['id']}'),
                          child: Text(branch['name']?.toString() ?? 'សាខា'),
                        )),
                  ],
                  onChanged: (value) =>
                      setDialogState(() => selectedNextBranchId = value),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('បោះបង់'),
              ),
              ElevatedButton(
                onPressed: selectedNextBranchId == null
                    ? null
                    : () => Navigator.pop(ctx, selectedNextBranchId!),
                style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.indigo.shade600,
                    foregroundColor: Colors.white),
                child: const Text('បញ្ជាក់ចាកចេញ'),
              ),
            ],
          ),
        );
      },
    );

    if (nextBranchId == null || !mounted) return;
    final departureSelfie = await _captureActionSelfie('ចាកចេញពីសាខា');
    if (departureSelfie == null || !mounted) return;
    final isReturningToOrigin = nextBranchId == -1;
    final nextBranch = isReturningToOrigin
        ? null
        : _branches.firstWhere((b) => b['id'] == nextBranchId,
            orElse: () => {});
    final originBranch = _branches.firstWhere(
      (branch) => int.tryParse('${branch['id']}') == _delivery.branchId,
      orElse: () => {},
    );
    final originBranchName = originBranch['name']?.toString() ??
        _delivery.originAddress ??
        'សាខាដើម';

    setState(() => _isActionInProgress = true);
    try {
      Position? currentPos;
      try {
        currentPos = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.high,
            timeLimit: Duration(seconds: 6),
          ),
        );
      } catch (_) {}
      // Same rule as attendance check-in: never accept a mocked position.
      if (currentPos != null && currentPos.isMocked) {
        throw 'ប្រព័ន្ធបានរកឃើញការប្រើប្រាស់ Fake GPS / Mock Location! សូមបិទជាមុនសិន។';
      }

      final updated = await _api.departBranch(
        deliveryId: _delivery.id,
        departureSelfie: departureSelfie,
        nextBranchId: isReturningToOrigin ? null : nextBranchId,
        latitude: currentPos?.latitude,
        longitude: currentPos?.longitude,
      );

      if (mounted) {
        setState(() {
          _delivery = updated.copyWith(
            destinationBranchId:
                isReturningToOrigin ? _delivery.branchId : nextBranchId,
            destinationBranchName: isReturningToOrigin
                ? originBranchName
                : nextBranch?['name']?.toString(),
          );
          _isReturning = isReturningToOrigin;
          _hasArrived = false;
          _hasHandedOver = false;
          _hasCheckedOutAtBranch = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('🚀 បានកត់ត្រាការចាកចេញពីសាខា។'),
            backgroundColor: Colors.indigo,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('មិនអាចកត់ត្រាការចាកចេញបានទេ៖ $e'),
            backgroundColor: Colors.orange.shade800,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isActionInProgress = false);
    }
  }

  Future<XFile?> _captureActionSelfie(String action) async {
    try {
      final selfieFile =
          await Navigator.of(context, rootNavigator: true).push<File>(
        MaterialPageRoute(
          fullscreenDialog: true,
          builder: (_) => const AttendanceSelfieCamera(),
        ),
      );
      if (selfieFile == null && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('ត្រូវថត Selfie ដើម្បីបញ្ជាក់ $action។')),
        );
      }
      return selfieFile == null ? null : XFile(selfieFile.path);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('មិនអាចបើកកាមេរ៉ាបាន៖ $error')),
        );
      }
      return null;
    }
  }

  // ==========================================
  // STEP 6: ARRIVE AT ORIGIN & COMPLETE
  // ==========================================
  Future<void> _showReturnCompleteSheet() async {
    final noteController = TextEditingController();

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        final theme = EnterpriseTheme.of(sheetContext);
        return SafeArea(
          bottom: true,
          child: Container(
            padding: EdgeInsets.only(
              bottom: MediaQuery.of(sheetContext).viewInsets.bottom +
                  MediaQuery.of(sheetContext).padding.bottom +
                  16,
              top: 18,
              left: 18,
              right: 18,
            ),
            decoration: BoxDecoration(
              color: theme.cardBackground,
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(24)),
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: theme.mutedText.withValues(alpha: 0.3),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      CircleAvatar(
                        backgroundColor: Colors.green.shade100,
                        radius: 18,
                        child: Icon(Icons.check_circle_rounded,
                            color: Colors.green.shade800, size: 20),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _hasCheckedOutAtBranch
                                  ? 'បញ្ចប់បេសកកម្មដឹកតាមសាខា'
                                  : 'មកដល់សាខាដើម និងបញ្ចប់ការដឹក',
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.bold,
                                color: theme.text,
                              ),
                            ),
                            Text(
                              _hasCheckedOutAtBranch
                                  ? 'ថតរូប Selfie ដើម្បីបញ្ជាក់ការបញ្ចប់បេសកកម្ម'
                                  : 'ថតរូប Selfie បញ្ជាក់ការមកដល់សាខាដើមវិញ',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: theme.mutedText,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close),
                        onPressed: () => Navigator.pop(sheetContext),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.green.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                          color: Colors.green.withValues(alpha: 0.2)),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.camera_front_rounded,
                            size: 20, color: Colors.green),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'ពេលចុចបញ្ជាក់ កាមេរ៉ាមុខនឹងបើកដើម្បីថត Selfie អ្នកដឹកបញ្ចប់ការដឹកជញ្ជូន។',
                            style: TextStyle(
                              fontSize: 12,
                              color: theme.text,
                              height: 1.3,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: noteController,
                    maxLines: 2,
                    decoration: InputDecoration(
                      hintText: 'កំណត់ចំណាំបញ្ចប់ការដឹក (ស្រេចចិត្ត)',
                      filled: true,
                      fillColor: theme.contentSurface,
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 10),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide(color: theme.cardBorder),
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  SizedBox(
                    width: double.infinity,
                    height: 50,
                    child: ElevatedButton.icon(
                      onPressed: () async {
                        final selfie =
                            await _captureActionSelfie('បញ្ចប់ការដឹកជញ្ជូន');
                        if (selfie == null || !sheetContext.mounted) return;

                        Navigator.pop(sheetContext);
                        await _completeDelivery(
                          completionSelfie: selfie,
                          notes: noteController.text.trim(),
                        );
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.green.shade600,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      icon: const Icon(Icons.flag_rounded, size: 20),
                      label: const Text(
                        'ថតរូប Selfie & បញ្ចប់ការដឹកជញ្ជូន',
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  // ==========================================
  // CUSTOMER DELIVERY: COMPLETE SHEET
  // ==========================================
  Future<void> _showCustomerCompleteSheet() async {
    XFile? pickedPhoto;
    final noteController = TextEditingController();

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => SafeArea(
        top: false,
        bottom: true,
        child: StatefulBuilder(
          builder: (ctx, setSheetState) {
            final theme = EnterpriseTheme.of(ctx);
            return Container(
              padding: EdgeInsets.only(
                bottom: MediaQuery.of(ctx).viewInsets.bottom +
                    MediaQuery.of(ctx).padding.bottom +
                    16,
                top: 20,
                left: 18,
                right: 18,
              ),
              decoration: BoxDecoration(
                color: theme.contentSurface,
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(24)),
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Text(
                          '📦 ប្រគល់អីវ៉ាន់ជូនអតិថិជន',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const Spacer(),
                        IconButton(
                          icon: const Icon(Icons.close),
                          onPressed: () => Navigator.pop(ctx),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'ថតរូបទំនិញ ឬទីតាំងប្រគល់ជូនអតិថិជន (Proof of Delivery)',
                      style: TextStyle(fontSize: 12, color: Colors.grey),
                    ),
                    const SizedBox(height: 12),

                    // Photo preview / select
                    if (pickedPhoto != null)
                      Stack(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: Image.file(
                              File(pickedPhoto!.path),
                              height: 150,
                              width: double.infinity,
                              fit: BoxFit.cover,
                            ),
                          ),
                          Positioned(
                            top: 8,
                            right: 8,
                            child: InkWell(
                              onTap: () =>
                                  setSheetState(() => pickedPhoto = null),
                              child: const CircleAvatar(
                                radius: 14,
                                backgroundColor: Colors.black54,
                                child: Icon(Icons.close,
                                    size: 16, color: Colors.white),
                              ),
                            ),
                          ),
                        ],
                      )
                    else
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () async {
                                final img = await _imagePicker.pickImage(
                                  source: ImageSource.camera,
                                  imageQuality: 75,
                                  maxWidth: 1600,
                                  maxHeight: 1600,
                                );
                                if (img != null) {
                                  setSheetState(() => pickedPhoto = img);
                                }
                              },
                              icon: const Icon(Icons.camera_alt_outlined),
                              label: const Text('ថតរូប (Camera)'),
                              style: OutlinedButton.styleFrom(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 12),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () async {
                                final img = await _imagePicker.pickImage(
                                  source: ImageSource.gallery,
                                  imageQuality: 75,
                                  maxWidth: 1600,
                                  maxHeight: 1600,
                                );
                                if (img != null) {
                                  setSheetState(() => pickedPhoto = img);
                                }
                              },
                              icon: const Icon(Icons.photo_library_outlined),
                              label: const Text('កម្រងរូប (Gallery)'),
                              style: OutlinedButton.styleFrom(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 12),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    const SizedBox(height: 12),

                    TextField(
                      controller: noteController,
                      maxLines: 2,
                      decoration: InputDecoration(
                        hintText: 'កំណត់ចំណាំបន្ថែម (ឧ. ប្រគល់ជូនសន្តិសុខ)',
                        filled: true,
                        fillColor: theme.cardBackground,
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 10),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide(color: theme.cardBorder),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'ពេលចុចបញ្ជាក់ កាមេរ៉ាមុខនឹងបើកដើម្បីថត Selfie អ្នកដឹក។',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: theme.mutedText,
                      ),
                    ),
                    const SizedBox(height: 16),

                    SizedBox(
                      width: double.infinity,
                      height: 50,
                      child: ElevatedButton(
                        onPressed: () async {
                          final selfie = await _captureActionSelfie(
                              'ប្រគល់អីវ៉ាន់ជូនអតិថិជន');
                          if (selfie == null || !ctx.mounted) return;

                          Navigator.pop(ctx);
                          await _completeDelivery(
                            photo: pickedPhoto,
                            completionSelfie: selfie,
                            notes: noteController.text.trim(),
                          );
                        },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.green.shade600,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        child: const Text(
                          'បញ្ជាក់ការប្រគល់អីវ៉ាន់ (Confirm Handover)',
                          style: TextStyle(
                              fontSize: 14.5, fontWeight: FontWeight.bold),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  // ==========================================
  // COMPLETE API CALL
  // ==========================================
  Future<void> _completeDelivery({
    XFile? photo,
    required XFile completionSelfie,
    String? notes,
  }) async {
    setState(() => _isActionInProgress = true);
    try {
      final updated = await _api.completeDelivery(
        deliveryId: _delivery.id,
        proofPhoto: photo,
        completionSelfie: completionSelfie,
        notes: notes,
      );

      // Branch missions end at their origin. Customer deliveries keep internal
      // employee tracking active for the return/next assignment; public tracking
      // is independently closed by the backend when the order is delivered.
      if (_isBranchDelivery) {
        await DeliveryTrackerService.instance.stopTracking();
      }

      if (mounted) {
        if (!_isBranchDelivery) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                  'បានប្រគល់អីវ៉ាន់រួច។ ជ្រើសទៅសាខាបន្ទាប់ ឬត្រឡប់សាខាដើម។'),
              backgroundColor: Colors.green,
            ),
          );
          await Navigator.of(context).pushReplacement(
            MaterialPageRoute(
              builder: (_) => const InternalLiveTrackingScreen(),
            ),
          );
          return;
        }
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('🎉 ការដឹកជញ្ជូនត្រូវបានបញ្ចប់ដោយជោគជ័យ!'),
            backgroundColor: Colors.green,
          ),
        );
        Navigator.of(context).pop(updated);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e'), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) setState(() => _isActionInProgress = false);
    }
  }

  Future<void> _cancelDelivery() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('បោះបង់ការដឹកជញ្ជូន?'),
        content: const Text('តើអ្នកពិតជាចង់បោះបង់ការដឹកជញ្ជូននេះមែនទេ?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('មិនបោះបង់'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            child: const Text('បោះបង់', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    setState(() => _isActionInProgress = true);
    try {
      await _api.cancelDelivery(deliveryId: _delivery.id);
      await DeliveryTrackerService.instance.stopTracking();

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('ការដឹកជញ្ជូនត្រូវបានបោះបង់')),
        );
        Navigator.of(context).pop();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e'), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) setState(() => _isActionInProgress = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = EnterpriseTheme.of(context);
    final surface = theme.contentSurface;
    final primary = theme.primary;

    return Scaffold(
      backgroundColor: surface,
      appBar: AppBar(
        title: Text(
          _delivery.trackingCode.isNotEmpty
              ? _delivery.trackingCode
              : 'ការដឹកជញ្ជូន (Active Delivery)',
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
        ),
        actions: [
          IconButton(
            tooltip: 'បោះបង់',
            icon: const Icon(Icons.cancel_outlined, color: Colors.red),
            onPressed: _isActionInProgress ? null : _cancelDelivery,
          ),
        ],
        elevation: 0.5,
      ),
      body: SafeArea(
        top: false,
        bottom: true,
        minimum: const EdgeInsets.only(bottom: 16),
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Status & Timer Header Card (Compact & Optimized)
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: _isReturning
                        ? [Colors.indigo.shade800, Colors.deepPurple.shade600]
                        : (_hasHandedOver
                            ? [Colors.blue.shade700, Colors.teal.shade600]
                            : (_hasArrived
                                ? [Colors.teal.shade700, Colors.green.shade600]
                                : [primary, primary.withValues(alpha: 0.85)])),
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(14),
                  boxShadow: [
                    BoxShadow(
                      color: (_isReturning
                              ? Colors.indigo
                              : (_hasHandedOver
                                  ? Colors.blue
                                  : (_hasArrived ? Colors.teal : primary)))
                          .withValues(alpha: 0.25),
                      blurRadius: 8,
                      offset: const Offset(0, 3),
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.2),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        _isReturning
                            ? Icons.departure_board_rounded
                            : (_hasHandedOver
                                ? Icons.inventory_2_rounded
                                : (_hasArrived
                                    ? Icons.storefront_rounded
                                    : Icons.two_wheeler_rounded)),
                        color: Colors.white,
                        size: 24,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _isReturning
                                ? 'កំពុងត្រឡប់ទៅសាខាដើម (Returning)'
                                : (_hasHandedOver
                                    ? 'បានប្រគល់អីវ៉ាន់រួចរាល់ (Handed Over)'
                                    : (_hasArrived
                                        ? 'បានមកដល់សាខា (Arrived)'
                                        : 'កំពុងធ្វើដំណើរ (In Transit)')),
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.bold,
                              fontSize: 14.5,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Row(
                            children: [
                              Icon(
                                  _hasArrived
                                      ? Icons.check_circle_outline
                                      : Icons.timer_outlined,
                                  color: Colors.white70,
                                  size: 14),
                              const SizedBox(width: 4),
                              ValueListenableBuilder<Duration>(
                                valueListenable: _elapsedNotifier,
                                builder: (context, elapsed, _) {
                                  return Text(
                                    _hasArrived
                                        ? (_arrivedAt != null
                                            ? 'ម៉ោងមកដល់៖ ${DateFormat('hh:mm:ss a').format(_arrivedAt!)}'
                                            : 'បានមកដល់សាខាគោលដៅ')
                                        : 'រយៈពេល៖ ${_formatDuration(elapsed)}',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  );
                                },
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              if (_pendingActionCount > 0) ...[
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 8),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
                  decoration: BoxDecoration(
                    color: Colors.orange.shade50,
                    border: Border.all(color: Colors.orange.shade200),
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.cloud_upload_outlined,
                          size: 19, color: Colors.orange.shade800),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'មានសកម្មភាព $_pendingActionCount មិនទាន់ sync។ សូមកុំធ្វើសកម្មភាពដដែលម្ដងទៀត។',
                          style: TextStyle(
                            color: Colors.orange.shade900,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: 'សាក sync ម្តងទៀត',
                        onPressed: _retryQueuedActions,
                        icon: Icon(Icons.refresh_rounded,
                            size: 19, color: Colors.orange.shade900),
                      ),
                    ],
                  ),
                ),
              ],

              // ==========================================
              // BRANCH TRANSFER ROUTE & INFO
              // ==========================================
              if (_isBranchDelivery) ...[
                // Compact Route Flow
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: Colors.purple.shade50.withValues(alpha: 0.8),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: Colors.purple.shade200),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.alt_route_rounded,
                              color: Colors.purple.shade800, size: 18),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              _isReturning
                                  ? 'ផ្លូវត្រឡប់ទៅសាខាដើម (Return Route)'
                                  : 'ផ្លូវដឹកឆ្លងសាខា (Branch Transfer Route)',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.bold,
                                color: Colors.purple.shade900,
                              ),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: Colors.green.withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.verified_user_rounded,
                                    size: 11, color: Colors.green),
                                SizedBox(width: 3),
                                Text(
                                  'Geofence Whitelisted',
                                  style: TextStyle(
                                    fontSize: 9,
                                    fontWeight: FontWeight.bold,
                                    color: Colors.green,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          // Origin box
                          Expanded(
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 6),
                              decoration: BoxDecoration(
                                color: theme.cardBackground,
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: theme.cardBorder),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Icon(
                                        _isReturning
                                            ? Icons.location_on_outlined
                                            : Icons.storefront_rounded,
                                        size: 12,
                                        color: Colors.blue,
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        'ចេញពីសាខា',
                                        style: TextStyle(
                                          fontSize: 9.5,
                                          color: theme.mutedText,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    _currentLegFromBranchName,
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.bold,
                                      color: theme.text,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ],
                              ),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            child: Icon(Icons.arrow_forward_rounded,
                                color: Colors.purple.shade700, size: 18),
                          ),
                          // Destination box
                          Expanded(
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 6),
                              decoration: BoxDecoration(
                                color: theme.cardBackground,
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                    color:
                                        Colors.purple.withValues(alpha: 0.3)),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Icon(
                                        _isReturning
                                            ? Icons.storefront_rounded
                                            : Icons.business_rounded,
                                        size: 12,
                                        color: Colors.purple.shade700,
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        _isReturning
                                            ? 'សាខាដើម (គោលដៅ)'
                                            : 'សាខាគោលដៅ',
                                        style: TextStyle(
                                          fontSize: 9.5,
                                          color: Colors.purple.shade700,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    _delivery.destinationBranchName != null &&
                                            _delivery.destinationBranchName!
                                                .isNotEmpty
                                        ? _delivery.destinationBranchName!
                                        : (_hasArrived
                                            ? _delivery.customerName
                                            : 'ជ្រើសរើសពេលមកដល់'),
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.bold,
                                      color: theme.text,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),

                // Destination Branch Details & Attendance Card
                if (_hasArrived) ...[
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: theme.cardBackground,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                          color: Colors.purple.withValues(alpha: 0.3)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            CircleAvatar(
                              radius: 18,
                              backgroundColor: Colors.purple.shade100,
                              child: Icon(Icons.business_rounded,
                                  color: Colors.purple.shade800, size: 20),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'សាខាដែលបានមកដល់ (Arrived Branch)',
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      color: theme.mutedText,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  Text(
                                    _delivery.destinationBranchName != null &&
                                            _delivery.destinationBranchName!
                                                .isNotEmpty
                                        ? _delivery.destinationBranchName!
                                        : _delivery.customerName,
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 14,
                                      color: theme.text,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (_delivery.customerPhone.isNotEmpty)
                              IconButton.filled(
                                onPressed: _callCustomer,
                                icon: const Icon(Icons.phone, size: 16),
                                style: IconButton.styleFrom(
                                  backgroundColor: Colors.green.shade600,
                                  foregroundColor: Colors.white,
                                ),
                              ),
                          ],
                        ),
                        if (_delivery.destinationAddress != null &&
                            _delivery.destinationAddress!.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              const Icon(Icons.location_on,
                                  color: Colors.red, size: 15),
                              const SizedBox(width: 4),
                              Expanded(
                                child: Text(
                                  _delivery.destinationAddress!,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: theme.mutedText,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              TextButton.icon(
                                onPressed: _openGoogleMaps,
                                icon: const Icon(Icons.map, size: 14),
                                label: const Text('Maps',
                                    style: TextStyle(fontSize: 11)),
                                style: TextButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 6, vertical: 2),
                                  minimumSize: Size.zero,
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                              ),
                            ],
                          ),
                        ],
                        const SizedBox(height: 8),

                        // STEP 3: ATTENDANCE SCAN SECTION
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: Colors.purple.withValues(alpha: 0.05),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                                color: Colors.purple.withValues(alpha: 0.2)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Row(
                                children: [
                                  Icon(Icons.qr_code_scanner_rounded,
                                      size: 16, color: Colors.purple),
                                  SizedBox(width: 6),
                                  Text(
                                    'ស្កែនវត្តមាននៅសាខា',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold,
                                      color: Colors.purple,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              SizedBox(
                                width: double.infinity,
                                child: ElevatedButton.icon(
                                  onPressed: _scanAttendanceQr,
                                  icon: const Icon(Icons.qr_code_scanner,
                                      size: 18),
                                  label: const Text(
                                    'ស្កែន QR វត្តមាន',
                                    style: TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.bold),
                                  ),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: Colors.purple.shade700,
                                    foregroundColor: Colors.white,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    padding:
                                        const EdgeInsets.symmetric(vertical: 9),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 8),
                              SizedBox(
                                width: double.infinity,
                                child: OutlinedButton.icon(
                                  onPressed: _hasCheckedOutAtBranch
                                      ? null
                                      : () => _scanAttendanceQr(
                                          attendanceStatus: 'checkOut'),
                                  icon: const Icon(Icons.logout_rounded),
                                  label: Text(_hasCheckedOutAtBranch
                                      ? 'បានស្កែនចេញរួចរាល់'
                                      : 'ស្កែនចេញនៅសាខានេះ'),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
              ] else ...[
                // ==========================================
                // CUSTOMER CONTACT BOX
                // ==========================================
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: theme.cardBackground,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: theme.cardBorder),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const CircleAvatar(
                            radius: 18,
                            backgroundColor: Colors.blue,
                            child: Icon(Icons.person,
                                color: Colors.white, size: 20),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _delivery.customerName,
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 14,
                                    color: theme.text,
                                  ),
                                ),
                                if (_delivery.customerPhone.isNotEmpty)
                                  Text(
                                    _delivery.customerPhone,
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: theme.mutedText,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          if (_delivery.customerPhone.isNotEmpty)
                            ElevatedButton.icon(
                              onPressed: _callCustomer,
                              style: ElevatedButton.styleFrom(
                                backgroundColor: Colors.green.shade600,
                                foregroundColor: Colors.white,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 6),
                              ),
                              icon: const Icon(Icons.phone, size: 15),
                              label: const Text('ខល',
                                  style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 12)),
                            ),
                        ],
                      ),
                      if (_delivery.destinationAddress != null &&
                          _delivery.destinationAddress!.isNotEmpty) ...[
                        const Divider(height: 16),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Icon(Icons.location_on,
                                color: Colors.red, size: 16),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                _delivery.destinationAddress!,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: theme.text,
                                  height: 1.3,
                                ),
                              ),
                            ),
                            TextButton.icon(
                              onPressed: _openGoogleMaps,
                              icon: const Icon(Icons.map, size: 14),
                              label: const Text('Maps',
                                  style: TextStyle(fontSize: 11)),
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 6, vertical: 2),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 10),
              ],

              // ==========================================
              // PRODUCT PHOTOS (COMPACT)
              // ==========================================
              if (_delivery.productPhotoUrls.isNotEmpty) ...[
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: theme.cardBackground,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: theme.cardBorder),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'រូបភាពទំនិញដឹកជញ្ជូន (${_delivery.productPhotoUrls.length})',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.bold,
                          color: theme.text,
                        ),
                      ),
                      const SizedBox(height: 8),
                      SizedBox(
                        height: 56,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          itemCount: _delivery.productPhotoUrls.length,
                          separatorBuilder: (_, __) => const SizedBox(width: 8),
                          itemBuilder: (context, idx) {
                            final url = _delivery.productPhotoUrls[idx];
                            return ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: AppCachedImage(
                                url,
                                width: 56,
                                height: 56,
                                fit: BoxFit.cover,
                                errorWidget: Container(
                                  width: 56,
                                  height: 56,
                                  color: Colors.grey.shade200,
                                  child:
                                      const Icon(Icons.broken_image, size: 20),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
              ],

              // ==========================================
              // LIVE TRACKING LINK CARD (COMPACT)
              // ==========================================
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.amber.shade50.withValues(alpha: 0.6),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.amber.shade200),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.share_location_rounded,
                            color: Colors.amber.shade900, size: 18),
                        const SizedBox(width: 6),
                        Text(
                          'តំណភ្ជាប់ផ្ញើជូនអតិថិជន (Live Tracking)',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 12.5,
                            color: Colors.amber.shade900,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      _delivery.trackingUrl ??
                          'https://.../track/live/${_delivery.trackingToken}',
                      style: TextStyle(
                        fontSize: 11,
                        color: Colors.grey.shade800,
                        decoration: TextDecoration.underline,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: _copyTrackingLink,
                            icon: const Icon(Icons.copy_rounded, size: 14),
                            label: const Text('ចម្លង Link',
                                style: TextStyle(fontSize: 11.5)),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.blue.shade800,
                              side: BorderSide(color: Colors.blue.shade300),
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: ElevatedButton.icon(
                            onPressed: _shareToTelegram,
                            icon: const Icon(Icons.send_rounded, size: 14),
                            label: const Text('ផ្ញើ Telegram',
                                style: TextStyle(fontSize: 11.5)),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF229ED9),
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),

              // ==========================================
              // ORDER METADATA TABLE (COMPACT)
              // ==========================================
              if (!_isBranchDelivery)
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: theme.cardBackground,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: theme.cardBorder),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'ព័ត៌មានបន្ថែមនៃការដឹកជញ្ជូន',
                        style: TextStyle(
                            fontWeight: FontWeight.bold, fontSize: 12),
                      ),
                      const SizedBox(height: 8),
                      _metaRow(
                        'ប្រភេទការដឹក',
                        _isBranchDelivery
                            ? 'ដឹកតាមសាខា (Branch Transfer)'
                            : 'ដឹកជូនអតិថិជន (Customer)',
                        theme,
                      ),
                      if (_delivery.destinationBranchName != null &&
                          _delivery.destinationBranchName!.isNotEmpty)
                        _metaRow('សាខាគោលដៅ', _delivery.destinationBranchName!,
                            theme),
                      _metaRow('លេខកូដដឹក', _delivery.trackingCode, theme),
                      if (_delivery.notes != null &&
                          _delivery.notes!.isNotEmpty)
                        _metaRow('កំណត់ចំណាំ', _delivery.notes!, theme),
                    ],
                  ),
                ),
              const SizedBox(height: 12),

              // ==========================================
              // DYNAMIC ACTION BUTTONS (6-STEP LIFECYCLE)
              // ==========================================
              if (_isBranchDelivery) ...[
                // CASE 1: Still in transit to branch (Step 2 -> 3)
                if (!_hasArrived) ...[
                  SizedBox(
                    width: double.infinity,
                    height: 50,
                    child: ElevatedButton.icon(
                      onPressed:
                          _isActionInProgress ? null : _handleArrivedAtBranch,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.purple.shade700,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        elevation: 2,
                      ),
                      icon: const Icon(Icons.flag_rounded, size: 20),
                      label: Text(
                        _isReturning
                            ? '🏁 មកដល់សាខាដើម និងបញ្ចប់ការដឹក'
                            : '🚩 មកដល់ និងប្រគល់អីវ៉ាន់នៅសាខា',
                        style: const TextStyle(
                            fontSize: 14.5, fontWeight: FontWeight.bold),
                      ),
                    ),
                  ),
                ]
                // CASE 2: Arrived, ready to handover goods (Step 4)
                else if (!_hasHandedOver) ...[
                  SizedBox(
                    width: double.infinity,
                    height: 50,
                    child: ElevatedButton.icon(
                      onPressed:
                          _isActionInProgress ? null : _showHandoverSheet,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.blue.shade700,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        elevation: 2,
                      ),
                      icon: const Icon(Icons.inventory_2_rounded, size: 20),
                      label: const Text(
                        '📦 ប្រគល់អីវ៉ាន់នៅសាខា (Handover Goods)',
                        style: TextStyle(
                            fontSize: 14.5, fontWeight: FontWeight.bold),
                      ),
                    ),
                  ),
                ]
                // CASE 3: Goods handed over, ready to depart branch (Step 5)
                else if (_hasCheckedOutAtBranch) ...[
                  if (!_isReturning) ...[
                    SizedBox(
                      width: double.infinity,
                      height: 50,
                      child: ElevatedButton.icon(
                        onPressed:
                            _isActionInProgress ? null : _handleDepartBranch,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.indigo.shade700,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12)),
                        ),
                        icon: const Icon(Icons.departure_board_rounded),
                        label: const Text('🚀 ចេញបន្តទៅសាខាបន្ទាប់'),
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],
                  SizedBox(
                    width: double.infinity,
                    height: 50,
                    child: ElevatedButton.icon(
                      onPressed:
                          _isActionInProgress ? null : _showReturnCompleteSheet,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.green.shade600,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12)),
                      ),
                      icon: const Icon(Icons.task_alt_rounded),
                      label: const Text('🏁 បញ្ចប់បេសកកម្ម'),
                    ),
                  ),
                ]
                // CASE 3: Goods handed over, ready to depart branch (Step 5)
                else if (!_isReturning) ...[
                  SizedBox(
                    width: double.infinity,
                    height: 50,
                    child: ElevatedButton.icon(
                      onPressed:
                          _isActionInProgress ? null : _handleDepartBranch,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.indigo.shade700,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        elevation: 2,
                      ),
                      icon: const Icon(Icons.departure_board_rounded, size: 20),
                      label: const Text(
                        '🚀 ចាកចេញពីសាខា (Depart Branch)',
                        style: TextStyle(
                            fontSize: 14.5, fontWeight: FontWeight.bold),
                      ),
                    ),
                  ),
                ]
                // CASE 4: Returning, arrive back at origin & finish (Step 6)
                else ...[
                  SizedBox(
                    width: double.infinity,
                    height: 50,
                    child: ElevatedButton.icon(
                      onPressed:
                          _isActionInProgress ? null : _showReturnCompleteSheet,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.green.shade600,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        elevation: 2,
                      ),
                      icon: const Icon(Icons.flag_circle_rounded, size: 22),
                      label: const Text(
                        '🏁 មកដល់សាខាដើម និងបញ្ចប់ការដឹក',
                        style: TextStyle(
                            fontSize: 14.5, fontWeight: FontWeight.bold),
                      ),
                    ),
                  ),
                ],
              ] else ...[
                // Customer Delivery Action
                SizedBox(
                  width: double.infinity,
                  height: 50,
                  child: ElevatedButton.icon(
                    onPressed:
                        _isActionInProgress ? null : _showCustomerCompleteSheet,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.green.shade600,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      elevation: 2,
                    ),
                    icon: const Icon(Icons.check_circle_outline, size: 20),
                    label: const Text(
                      'ប្រគល់អីវ៉ាន់ជូនអតិថិជន (Handover Goods)',
                      style: TextStyle(
                          fontSize: 14.5, fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _metaRow(String label, String value, EnterpriseTheme theme) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: TextStyle(fontSize: 11.5, color: theme.mutedText)),
          Text(value,
              style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: theme.text)),
        ],
      ),
    );
  }
}
