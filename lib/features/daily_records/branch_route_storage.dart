import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../../services/background_sync_manager.dart';
import 'branch_route_model.dart';
import 'daily_records_api.dart';

class BranchRouteStorage {
  static const String activeKey = 'active_branch_route';
  static const String historyKey = 'completed_branch_routes';

  static final ValueNotifier<BranchRoute?> activeRouteNotifier =
      ValueNotifier<BranchRoute?>(null);
  static final Set<String> _syncingRouteIds = {};
  static const int maxTrackPoints = 500;

  static Future<String> persistEvidenceImage(String sourcePath) async {
    final source = File(sourcePath);
    if (!await source.exists()) {
      throw FileSystemException('មិនអាចរករូបថតភស្តុតាងបានទេ', sourcePath);
    }

    final documents = await getApplicationDocumentsDirectory();
    final evidenceDirectory =
        Directory(p.join(documents.path, 'branch_route_evidence'));
    await evidenceDirectory.create(recursive: true);

    final target = File(
      p.join(
        evidenceDirectory.path,
        '${const Uuid().v4()}${p.extension(sourcePath)}',
      ),
    );
    return (await source.copy(target.path)).path;
  }

  static Future<BranchRoute?> getActiveRoute() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(activeKey);
      if (raw == null || raw.trim().isEmpty) {
        activeRouteNotifier.value = null;
        return null;
      }
      final route = BranchRoute.fromJson(raw);
      activeRouteNotifier.value = route;
      return route;
    } catch (e) {
      debugPrint('Error getting active route: $e');
      return null;
    }
  }

  static Future<void> saveActiveRoute(BranchRoute route) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      var routeToSave = route;
      final currentRaw = prefs.getString(activeKey);
      if (currentRaw != null) {
        try {
          final current = BranchRoute.fromJson(currentRaw);
          if (current.id == route.id) {
            final pointByTime = <int, RouteTrackPoint>{
              for (final point in current.trackPoints)
                point.recordedAt.toUtc().millisecondsSinceEpoch: point,
              for (final point in route.trackPoints)
                point.recordedAt.toUtc().millisecondsSinceEpoch: point,
            };
            final mergedPoints = pointByTime.values.toList()
              ..sort((a, b) => a.recordedAt.compareTo(b.recordedAt));
            if (mergedPoints.length > maxTrackPoints) {
              mergedPoints.removeRange(
                0,
                mergedPoints.length - maxTrackPoints,
              );
            }
            routeToSave = route.copyWith(
              trackPoints: mergedPoints,
              serverEntryId: route.serverEntryId ?? current.serverEntryId,
            );
          }
        } catch (_) {}
      }
      await prefs.setString(activeKey, routeToSave.toJson());
      activeRouteNotifier.value = routeToSave;
    } catch (e) {
      debugPrint('Error saving active route: $e');
    }
  }

  static Future<void> clearActiveRoute() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(activeKey);
      activeRouteNotifier.value = null;
    } catch (e) {
      debugPrint('Error clearing active route: $e');
    }
  }

  static Future<void> appendTrackPoint(
    String routeId,
    RouteTrackPoint point,
  ) async {
    final route = await getActiveRoute();
    if (route == null || route.id != routeId || !route.isProcessing) return;
    final points = [...route.trackPoints, point];
    if (points.length > maxTrackPoints) {
      points.removeRange(0, points.length - maxTrackPoints);
    }
    await saveActiveRoute(route.copyWith(trackPoints: points));
  }

  static Future<int?> ensureTrackingEntry(
    BranchRoute route,
    DailyRecordsApi api,
  ) async {
    if (route.serverEntryId != null) return route.serverEntryId;
    final startSelfie = _routeUploadFile(route.startSelfiePath, 'start_selfie');
    final response = await api.postWork(
      'work-records',
      _routePayload(route, status: 'ongoing'),
      files: [if (startSelfie != null) startSelfie],
    );
    final id = int.tryParse('${response['id'] ?? ''}');
    if (id == null) return null;
    final updated = route.copyWith(serverEntryId: id);
    if (route.isProcessing) await saveActiveRoute(updated);
    return id;
  }

  static Future<List<BranchRoute>> getRouteHistory() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final list = prefs.getStringList(historyKey);
      if (list == null) return [];
      return list.map((e) => BranchRoute.fromJson(e)).toList();
    } catch (e) {
      debugPrint('Error getting route history: $e');
      return [];
    }
  }

  static Future<void> saveToHistory(BranchRoute route) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final list = prefs.getStringList(historyKey) ?? [];
      final encoded = route.toJson();
      // Remove any existing copy with same ID
      list.removeWhere((item) {
        try {
          final decoded = jsonDecode(item);
          return decoded['id'] == route.id;
        } catch (_) {
          return false;
        }
      });
      list.insert(0, encoded);
      if (list.length > 50) {
        while (list.length > 50) {
          final oldestSyncedIndex = list.lastIndexWhere((item) {
            try {
              return BranchRoute.fromJson(item).isSynced;
            } catch (_) {
              return false;
            }
          });
          if (oldestSyncedIndex == -1) break;
          list.removeAt(oldestSyncedIndex);
        }
      }
      await prefs.setStringList(historyKey, list);
    } catch (e) {
      developer.log(
        'Could not save branch route history: $e',
        name: 'BranchRouteStorage',
        error: e,
      );
      rethrow;
    }
  }

  static Future<bool> syncRouteToServer(
    BranchRoute route,
    DailyRecordsApi api,
  ) async {
    if (!_syncingRouteIds.add(route.id)) return false;
    try {
      return await _uploadRoute(route, api);
    } catch (e) {
      developer.log(
        'Branch route remains queued for retry: $e',
        name: 'BranchRouteStorage',
        error: e,
      );
      try {
        await BackgroundSyncManager.instance.scheduleOneOffUpload();
      } catch (scheduleError, stackTrace) {
        developer.log(
          'Could not schedule branch route retry',
          name: 'BranchRouteStorage',
          error: scheduleError,
          stackTrace: stackTrace,
        );
      }
      return false;
    } finally {
      _syncingRouteIds.remove(route.id);
    }
  }

  static Future<bool> _uploadRoute(
    BranchRoute route,
    DailyRecordsApi api,
  ) async {
    final List<PlatformFile> uploadFiles = [];

    void addFileIfPresent(String? path, String prefix) {
      final file = _routeUploadFile(path, prefix);
      if (file != null) uploadFiles.add(file);
    }

    addFileIfPresent(route.startSelfiePath, 'start_selfie');
    addFileIfPresent(route.endSelfiePath, 'end_selfie');

    for (var i = 0; i < route.supportingPhotos.length; i++) {
      addFileIfPresent(route.supportingPhotos[i], 'support_photo_$i');
    }
    for (var i = 0; i < route.supportingFiles.length; i++) {
      addFileIfPresent(route.supportingFiles[i], 'support_file_$i');
    }

    for (var i = 0; i < route.checkpoints.length; i++) {
      final cp = route.checkpoints[i];
      for (var j = 0; j < cp.photoPaths.length; j++) {
        addFileIfPresent(cp.photoPaths[j], 'cp_${i}_photo_$j');
      }
    }

    final payload = _routePayload(route);
    final entryId = route.serverEntryId ?? await ensureTrackingEntry(route, api);
    if (entryId == null) throw StateError('Could not create Branch Route record.');
    payload['revision'] = 0;

    await api.postWork('work-records/$entryId', payload, files: uploadFiles);
    final syncedRoute = route.copyWith(isSynced: true, serverEntryId: entryId);
    await saveToHistory(syncedRoute);
    return true;
  }

  static PlatformFile? _routeUploadFile(String? path, String prefix) {
    if (path == null || path.trim().isEmpty) return null;
    final file = File(path);
    if (!file.existsSync()) {
      throw FileSystemException('រកមិនឃើញរូបថត/ឯកសារដែលបានរក្សាទុក', path);
    }
    return PlatformFile(
      path: path,
      name: '${prefix}_${file.uri.pathSegments.last}',
      size: file.lengthSync(),
    );
  }

  static Map<String, dynamic> _routePayload(
    BranchRoute route, {
    String? status,
  }) {
    final depTime = DateFormat('HH:mm').format(route.startTime);
    final arrTime = route.endTime != null
        ? DateFormat('HH:mm').format(route.endTime!)
        : depTime;
    final checkpointMaps = route.checkpoints.map((c) => c.toMap()).toList();
    return <String, dynamic>{
      'kind': 'activity',
      'request_id': route.id,
      'title': 'បេសកកម្មពី ${route.originBranch} ${route.targetBranches.isNotEmpty ? "ទៅ " + route.targetBranches.join(", ") : ""}',
      'activity_date': DateFormat('yyyy-MM-dd').format(route.startTime),
      'start_time': depTime,
      'end_time': arrTime,
      'body': route.finalSummary?.isNotEmpty == true
          ? route.finalSummary!
          : 'បេសកកម្ម៖ ${route.purpose}\nរយៈពេលសរុប៖ ${route.formattedDuration}',
      'fields': {
        'mission_type': 'branch_route',
        'route_id': route.id,
        'purpose': route.purpose,
        'origin_branch': route.originBranch,
        'target_branches': route.targetBranches.isEmpty
            ? [route.originBranch]
            : route.targetBranches,
        'mission_mode': route.missionMode,
        'departure_time': depTime,
        'arrival_time': arrTime,
        'status': status ?? route.status,
        'total_minutes': route.currentDuration.inMinutes,
        'formatted_duration': route.formattedDuration,
        'final_summary': route.finalSummary,
        'start_address': route.startAddress,
        if (route.startLatitude != null) 'start_latitude': route.startLatitude,
        if (route.startLongitude != null)
          'start_longitude': route.startLongitude,
        if (route.endLatitude != null) 'end_latitude': route.endLatitude,
        if (route.endLongitude != null) 'end_longitude': route.endLongitude,
        'checkpoints_count': route.checkpoints.length,
        'checkpoints_data': jsonEncode(checkpointMaps),
        'track_points_count': route.trackPoints.length,
        'track_points_data': jsonEncode(
          route.trackPoints.map((point) => point.toMap()).toList(),
        ),
        'supporting_links': route.supportingLinks,
      },
      'tags': ['#branch-route', '#mission'],
    };
  }

  static Future<int> syncPendingRoutes(DailyRecordsApi api) async {
    final pending =
        (await getRouteHistory()).where((route) => !route.isSynced).toList();
    pending.sort((a, b) => a.startTime.compareTo(b.startTime));
    if (pending.isEmpty) return 0;
    if (await syncRouteToServer(pending.first, api)) return 1;
    return 0;
  }
}
