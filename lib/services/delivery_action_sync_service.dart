import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';

import 'package:cnattendance/core/ky_security/ky_http.dart';
import 'package:cnattendance/data/source/datastore/preferences.dart';
import 'package:cnattendance/services/database_helper.dart';
import 'package:cnattendance/utils/constant.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

class DeliveryActionQueuedException implements Exception {
  const DeliveryActionQueuedException();

  @override
  String toString() =>
      'បានរក្សាទុកសកម្មភាពលើទូរសព្ទ។ វានឹង sync ពេលអ៊ីនធឺណិតត្រឡប់មកវិញ។';
}

class DeliveryActionSyncService {
  static final ValueNotifier<int> queuedActionRevision = ValueNotifier<int>(0);
  DeliveryActionSyncService({
    DatabaseHelper? database,
    Preferences? preferences,
    http.Client? client,
  })  : _database = database ?? DatabaseHelper.instance,
        _preferences = preferences ?? Preferences(),
        _client = client ?? http.Client();

  final DatabaseHelper _database;
  final Preferences _preferences;
  final http.Client _client;
  static const Uuid _uuid = Uuid();

  Future<int> queue({
    required String action,
    required String endpointPath,
    required int deliveryId,
    required String requestId,
    required Map<String, String> fields,
    required Map<String, XFile> files,
  }) async {
    final userId = await _preferences.getUserId();
    final token = await _preferences.getToken();
    if (userId <= 0 || token.trim().isEmpty) {
      throw StateError('ត្រូវចូលគណនីមុនពេលរក្សាទុកសកម្មភាពដឹកជញ្ជូន។');
    }

    final appUrl = Uri.parse(await _preferences.getAppUrl());
    final copiedFiles = <String, Map<String, String>>{};
    final docs = await getApplicationDocumentsDirectory();
    final queueDir = Directory(p.join(docs.path, 'delivery_action_queue'));
    await queueDir.create(recursive: true);

    try {
      for (final entry in files.entries) {
        final source = File(entry.value.path);
        if (!await source.exists()) {
          throw FileSystemException('ភស្តុតាងមិនមានលើទូរសព្ទទេ', source.path);
        }
        final originalName = entry.value.name.isNotEmpty
            ? entry.value.name
            : p.basename(source.path);
        final extension = p.extension(originalName);
        final target = p.join(
          queueDir.path,
          '${_uuid.v4()}$extension',
        );
        await source.copy(target);
        copiedFiles[entry.key] = {'path': target, 'name': originalName};
      }

      final id = await _database.insertDeliveryAction(
        offlineRequestId: requestId,
        userId: userId,
        serverOrigin: appUrl.origin,
        action: action,
        endpointPath: endpointPath,
        deliveryId: deliveryId,
        fieldsJson: jsonEncode(fields),
        filesJson: jsonEncode(copiedFiles),
      );
      queuedActionRevision.value++;
      return id;
    } catch (_) {
      for (final file in copiedFiles.values) {
        await _deleteFile(file['path']!);
      }
      rethrow;
    }
  }

  Future<int> processPendingActions() async {
    await _database.resetStuckDeliveryActions();
    final records = await _database.getPendingDeliveryActions();
    final blockedDeliveries = <int>{};
    var completed = 0;

    for (final record in records) {
      final deliveryId = record.deliveryId;
      if (deliveryId == null || blockedDeliveries.contains(deliveryId))
        continue;
      if (record.status == 'failed') {
        blockedDeliveries.add(deliveryId);
        continue;
      }

      final userId = await _preferences.getUserId();
      final appUrl = Uri.tryParse(await _preferences.getAppUrl());
      if (record.userId != userId ||
          appUrl == null ||
          record.serverOrigin != appUrl.origin) {
        // Never send one user's saved delivery action using another account
        // or a different company's server configuration.
        blockedDeliveries.add(deliveryId);
        continue;
      }

      if (!await _database.markDeliveryActionAsUploading(record.id)) continue;
      final outcome = await _upload(record, appUrl);
      if (outcome.success) {
        final files = _decodeFiles(record.filesJson);
        for (final file in files.values) {
          await _deleteFile(file['path']!);
        }
        await _database.deleteDeliveryAction(record.id);
        completed++;
      } else if (outcome.retryable) {
        await _database.retryDeliveryAction(record.id, outcome.message);
        blockedDeliveries.add(deliveryId);
      } else {
        await _database.failDeliveryAction(record.id, outcome.message);
        blockedDeliveries.add(deliveryId);
      }
    }
    return completed;
  }

  Future<_DeliveryUploadResult> _upload(
    DeliveryActionUploadRecord record,
    Uri appUrl,
  ) async {
    try {
      final token = await _preferences.getToken();
      if (token.trim().isEmpty) {
        return const _DeliveryUploadResult.retry('ត្រូវចូលគណនីវិញដើម្បី sync។');
      }

      final directory =
          appUrl.path.endsWith('/') ? appUrl.path : '${appUrl.path}/';
      final uri = appUrl.replace(
        path: '$directory${Constant.API_URL}/v1/delivery${record.endpointPath}',
      );
      final fields = jsonDecode(record.fieldsJson) as Map<String, dynamic>;
      final files = _decodeFiles(record.filesJson);
      final request = http.MultipartRequest('POST', uri)
        ..headers.addAll({
          'Accept': 'application/json',
          'Authorization': 'Bearer $token',
          'X-Offline-Request-Id': record.offlineRequestId,
        });
      for (final entry in fields.entries) {
        request.fields[entry.key] = '${entry.value}';
      }
      for (final entry in files.entries) {
        final path = entry.value['path']!;
        if (!await File(path).exists()) {
          return _DeliveryUploadResult.failed(
              'រកមិនឃើញឯកសារភស្តុតាងដែលបានរក្សាទុក។');
        }
        request.files.add(await http.MultipartFile.fromPath(
          entry.key,
          path,
          filename: entry.value['name'],
        ));
      }

      final response = await KyHttp.sendMultipart(request, client: _client)
          .then(http.Response.fromStream)
          .timeout(const Duration(seconds: 60));
      if (response.statusCode >= 200 && response.statusCode < 300) {
        return const _DeliveryUploadResult.success();
      }
      final message = _responseMessage(response.body, response.statusCode);
      if (response.statusCode >= 500 ||
          response.statusCode == 408 ||
          response.statusCode == 429 ||
          response.statusCode == 401 ||
          response.statusCode == 403) {
        return _DeliveryUploadResult.retry(message);
      }
      return _DeliveryUploadResult.failed(message);
    } on SocketException catch (error) {
      return _DeliveryUploadResult.retry(error.message);
    } on HttpException catch (error) {
      return _DeliveryUploadResult.retry(error.message);
    } on HandshakeException catch (error) {
      return _DeliveryUploadResult.retry(error.message);
    } on FormatException catch (error) {
      return _DeliveryUploadResult.failed(error.message);
    } catch (error, stackTrace) {
      developer.log('Delivery action sync failed: $error',
          name: 'DeliveryActionSync', error: error, stackTrace: stackTrace);
      return _DeliveryUploadResult.retry(error.toString());
    }
  }

  Map<String, Map<String, String>> _decodeFiles(String source) {
    final decoded = jsonDecode(source) as Map<String, dynamic>;
    return decoded.map((key, value) => MapEntry(
          key,
          Map<String, String>.from(value as Map),
        ));
  }

  String _responseMessage(String body, int statusCode) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map && decoded['message'] != null) {
        return decoded['message'].toString();
      }
    } catch (_) {}
    return 'Server returned $statusCode';
  }

  Future<void> _deleteFile(String path) async {
    try {
      final file = File(path);
      if (await file.exists()) await file.delete();
    } catch (error) {
      developer.log('Could not delete queued delivery file: $error',
          name: 'DeliveryActionSync');
    }
  }
}

class _DeliveryUploadResult {
  const _DeliveryUploadResult._(this.success, this.retryable, this.message);

  const _DeliveryUploadResult.success() : this._(true, false, '');
  const _DeliveryUploadResult.retry(String message)
      : this._(false, true, message);
  const _DeliveryUploadResult.failed(String message)
      : this._(false, false, message);

  final bool success;
  final bool retryable;
  final String message;
}
