import 'dart:async';
import 'dart:io';

import 'package:cnattendance/widget/attendance_selfie_camera.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:url_launcher/url_launcher.dart';

import 'delivery_api.dart';
import 'delivery_tracker_service.dart';

class InternalLiveTrackingScreen extends StatefulWidget {
  const InternalLiveTrackingScreen({super.key});

  @override
  State<InternalLiveTrackingScreen> createState() =>
      _InternalLiveTrackingScreenState();
}

class _InternalLiveTrackingScreenState
    extends State<InternalLiveTrackingScreen> {
  final DeliveryApi _api = DeliveryApi();
  List<Map<String, dynamic>> _routes = [];
  bool _loading = true;
  bool _failed = false;
  bool _refreshing = false;
  int? _busyRouteId;
  Timer? _refreshTimer;

  @override
  void initState() {
    super.initState();
    _refresh();
    _refreshTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      _refresh(showLoading: false);
    });
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    super.dispose();
  }

  Future<void> _refresh({bool showLoading = true}) async {
    if (_refreshing) return;
    _refreshing = true;
    if (showLoading && mounted) setState(() => _loading = true);
    try {
      final routes = await _api.getInternalActiveTracking();
      if (!mounted) return;
      setState(() {
        _routes = routes;
        _loading = false;
        _failed = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _failed = true;
      });
    } finally {
      _refreshing = false;
    }
  }

  Future<void> _openMap(double? latitude, double? longitude) async {
    if (latitude == null || longitude == null) return;
    final uri = Uri.https('maps.google.com', '/', {
      'q': '$latitude,$longitude',
    });
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Future<void> _resumeTracking(int deliveryId) async {
    setState(() => _busyRouteId = deliveryId);
    try {
      final started =
          await DeliveryTrackerService.instance.startTracking(deliveryId);
      if (!started) {
        throw StateError(DeliveryTrackerService.instance.trackingError.value ??
            'GPS location permission is required.');
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('បានបន្តផ្ញើទីតាំងរបស់អ្នក។')),
        );
      }
      await _refresh(showLoading: false);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('មិនអាចបន្ត tracking បានទេ៖ $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _busyRouteId = null);
    }
  }

  Future<void> _finishReturn(int deliveryId) async {
    setState(() => _busyRouteId = deliveryId);
    try {
      final selfie = await _captureSelfie();
      if (selfie == null) return;
      await _api.stopInternalTracking(
        deliveryId: deliveryId,
        completionSelfie: selfie,
      );
      if (DeliveryTrackerService.instance.activeDeliveryId == deliveryId) {
        await DeliveryTrackerService.instance.stopTracking();
      }
      await _refresh(showLoading: false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('បានបញ្ចប់ tracking ដំណើរត្រឡប់។')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('មិនអាចបញ្ចប់ tracking បានទេ៖ $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _busyRouteId = null);
    }
  }

  Future<XFile?> _captureSelfie() async {
    final file = await Navigator.of(context, rootNavigator: true).push<File>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => const AttendanceSelfieCamera(),
      ),
    );
    return file == null ? null : XFile(file.path);
  }

  Future<void> _departToNextBranch(int deliveryId) async {
    try {
      final branches = await _api.getInternalTrackingBranches();
      if (!mounted) return;
      int? selectedBranchId;
      final branchId = await showDialog<int>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (dialogContext, setDialogState) => AlertDialog(
            title: const Text('ទៅសាខាបន្ទាប់'),
            content: DropdownButtonFormField<int>(
              initialValue: selectedBranchId,
              isExpanded: true,
              hint: const Text('ជ្រើសសាខា'),
              items: branches
                  .map((branch) => DropdownMenuItem<int>(
                        value: int.tryParse('${branch['id']}'),
                        child: Text(branch['name']?.toString() ?? 'សាខា'),
                      ))
                  .where((item) => item.value != null)
                  .toList(),
              onChanged: (value) =>
                  setDialogState(() => selectedBranchId = value),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('បោះបង់'),
              ),
              ElevatedButton(
                onPressed: selectedBranchId == null
                    ? null
                    : () => Navigator.pop(dialogContext, selectedBranchId),
                child: const Text('បន្ត'),
              ),
            ],
          ),
        ),
      );
      if (branchId == null || !mounted) return;
      final selfie = await _captureSelfie();
      if (selfie == null || !mounted) return;
      await _changeInternalRoute(
        deliveryId: deliveryId,
        action: 'depart_branch',
        destinationBranchId: branchId,
        selfie: selfie,
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('មិនអាចជ្រើសសាខាបន្ទាប់បានទេ៖ $error')),
        );
      }
    }
  }

  Future<void> _returnToOrigin(int deliveryId) async {
    final selfie = await _captureSelfie();
    if (selfie == null || !mounted) return;
    await _changeInternalRoute(
      deliveryId: deliveryId,
      action: 'return_to_origin',
      selfie: selfie,
    );
  }

  Future<void> _changeInternalRoute({
    required int deliveryId,
    required String action,
    required XFile selfie,
    int? destinationBranchId,
  }) async {
    setState(() => _busyRouteId = deliveryId);
    try {
      await _api.updateInternalTrackingRoute(
        deliveryId: deliveryId,
        action: action,
        selfie: selfie,
        destinationBranchId: destinationBranchId,
      );
      await _refresh(showLoading: false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(action == 'return_to_origin'
                ? 'បានកត់ត្រាចេញត្រឡប់ទៅសាខាដើម។'
                : 'បានកត់ត្រាចេញទៅសាខាបន្ទាប់។'),
          ),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('មិនអាចកត់ត្រាទិសដៅបានទេ៖ $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _busyRouteId = null);
    }
  }

  String _lastSeen(Map<String, dynamic> route) {
    final raw = route['last_ping_at']?.toString();
    if (raw == null || raw.isEmpty) return 'មិនទាន់មានទីតាំងថ្មី';
    final time = DateTime.tryParse(raw)?.toLocal();
    if (time == null) return 'មិនទាន់មានទីតាំងថ្មី';
    final age = DateTime.now().difference(time);
    if (age.inSeconds < 60) return 'បាន update ${age.inSeconds} វិនាទីមុន';
    if (age.inMinutes < 60) return 'បាន update ${age.inMinutes} នាទីមុន';
    return 'បាន update ${age.inHours} ម៉ោងមុន';
  }

  Widget _buildRouteCard(Map<String, dynamic> route) {
    final id = int.tryParse('${route['delivery_id']}');
    final isMine = route['is_mine'] == true;
    final status = route['status']?.toString() ?? '';
    final isReturning = status == 'returning';
    final lat = (route['latitude'] as num?)?.toDouble();
    final lng = (route['longitude'] as num?)?.toDouble();
    final stale = route['location_is_stale'] == true;
    final tracking = DeliveryTrackerService.instance;
    final isLocallyTracking = id != null &&
        tracking.isTracking.value &&
        tracking.activeDeliveryId == id;

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  backgroundColor: isReturning
                      ? Colors.orange.withValues(alpha: 0.15)
                      : Colors.green.withValues(alpha: 0.15),
                  child: Icon(
                    isReturning
                        ? Icons.directions_bike_rounded
                        : Icons.local_shipping_rounded,
                    color: isReturning ? Colors.orange.shade800 : Colors.green,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        route['driver_name']?.toString() ?? 'បុគ្គលិក',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      Text(
                        route['status_label']?.toString() ?? 'កំពុងបំពេញការងារ',
                        style: TextStyle(
                          fontSize: 12,
                          color: isReturning
                              ? Colors.orange.shade800
                              : Colors.green.shade700,
                        ),
                      ),
                    ],
                  ),
                ),
                if (stale)
                  const Tooltip(
                    message: 'ទីតាំងមិនទាន់ update ថ្មី',
                    child: Icon(Icons.location_disabled, color: Colors.grey),
                  )
                else
                  const Icon(Icons.circle, size: 10, color: Colors.green),
              ],
            ),
            const SizedBox(height: 8),
            Text('កូដដឹក៖ ${route['tracking_code'] ?? '-'}'),
            if ((route['origin_branch']?.toString().isNotEmpty ?? false))
              Text('សាខាដើម៖ ${route['origin_branch']}'),
            Text(
              '${_lastSeen(route)}${stale ? ' · ទីតាំងចាស់' : ' · ផ្ទាល់'}',
              style: TextStyle(
                fontSize: 11,
                color: stale ? Colors.orange.shade800 : Colors.green.shade700,
              ),
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                if (lat != null && lng != null)
                  TextButton.icon(
                    onPressed: () => _openMap(lat, lng),
                    icon: const Icon(Icons.map_outlined, size: 18),
                    label: const Text('មើលក្នុង Maps'),
                  ),
                const Spacer(),
                if (isMine && id != null) ...[
                  if (!isLocallyTracking)
                    TextButton(
                      onPressed:
                          _busyRouteId == id ? null : () => _resumeTracking(id),
                      child: const Text('បន្ត tracking'),
                    ),
                ],
              ],
            ),
            if (isMine &&
                id != null &&
                (status == 'handover_complete' || status == 'to_branch')) ...[
              const Divider(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  OutlinedButton.icon(
                    onPressed: _busyRouteId == id
                        ? null
                        : () => _departToNextBranch(id),
                    icon: const Icon(Icons.storefront_rounded, size: 17),
                    label: const Text('ទៅសាខាបន្ទាប់'),
                  ),
                  OutlinedButton.icon(
                    onPressed:
                        _busyRouteId == id ? null : () => _returnToOrigin(id),
                    icon: const Icon(Icons.home_rounded, size: 17),
                    label: const Text('ត្រឡប់សាខាដើម'),
                  ),
                ],
              ),
            ],
            if (isMine && id != null && isReturning) ...[
              const Divider(height: 12),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed:
                      _busyRouteId == id ? null : () => _finishReturn(id),
                  icon: const Icon(Icons.flag_rounded),
                  label: const Text('មកដល់សាខាដើម និងបញ្ចប់ដំណើរ'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Live Tracking បុគ្គលិក'),
        actions: [
          IconButton(
            onPressed: () => _refresh(),
            icon: const Icon(Icons.refresh),
            tooltip: 'ធ្វើបច្ចុប្បន្នភាព',
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _failed
                ? ListView(
                    children: const [
                      SizedBox(height: 100),
                      Center(child: Text('មិនអាចទាញយកទីតាំងបុគ្គលិកបានទេ។')),
                    ],
                  )
                : _routes.isEmpty
                    ? ListView(
                        children: const [
                          SizedBox(height: 100),
                          Icon(Icons.location_searching, size: 42),
                          SizedBox(height: 12),
                          Center(
                              child: Text('មិនមានបុគ្គលិកកំពុង tracking ទេ។')),
                        ],
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.all(12),
                        itemCount: _routes.length,
                        itemBuilder: (_, index) =>
                            _buildRouteCard(_routes[index]),
                      ),
      ),
    );
  }
}
