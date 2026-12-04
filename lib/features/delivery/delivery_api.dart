import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cnattendance/core/ky_security/ky_http.dart';
import 'package:cnattendance/data/source/datastore/preferences.dart';
import 'package:cnattendance/features/delivery/delivery_model.dart';
import 'package:cnattendance/services/background_sync_manager.dart';
import 'package:cnattendance/services/delivery_action_sync_service.dart';
import 'package:cnattendance/utils/constant.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:uuid/uuid.dart';

class DeliveryApiException implements Exception {
  final String message;
  final int? statusCode;
  const DeliveryApiException(this.message, {this.statusCode});

  @override
  String toString() => message;
}

class DeliveryApi {
  static const Duration _actionUploadTimeout = Duration(seconds: 15);

  DeliveryApi({Preferences? preferences, http.Client? client})
      : _preferences = preferences ?? Preferences(),
        _transport = client ?? _client;

  static final http.Client _client = http.Client();
  final Preferences _preferences;
  final http.Client _transport;
  final DeliveryActionSyncService _actionSync = DeliveryActionSyncService();

  Future<Uri> _buildUri(String path, [Map<String, String>? query]) async {
    final base = Uri.parse(await _preferences.getAppUrl());
    final directory = base.path.endsWith('/') ? base.path : '${base.path}/';
    return base.replace(
      path: '$directory${Constant.API_URL}/v1/delivery$path',
      queryParameters: query,
    );
  }

  Future<Map<String, String>> _headers({String? offlineRequestId}) async => {
        'Accept': 'application/json',
        'Authorization': 'Bearer ${await _preferences.getToken()}',
        if (offlineRequestId != null) 'X-Offline-Request-Id': offlineRequestId,
      };

  Future<http.Response> _sendOrQueue({
    required String action,
    required String endpointPath,
    required int deliveryId,
    required String requestId,
    required Map<String, String> fields,
    required Map<String, XFile> files,
    required Future<http.Response> Function() send,
  }) async {
    try {
      final response = await send();
      final code = response.statusCode;
      if (code >= 500 || code == 408 || code == 429) {
        await _queueAction(
          action: action,
          endpointPath: endpointPath,
          deliveryId: deliveryId,
          requestId: requestId,
          fields: fields,
          files: files,
        );
        throw const DeliveryActionQueuedException();
      }
      return response;
    } on DeliveryActionQueuedException {
      rethrow;
    } on SocketException {
      await _queueAction(
        action: action,
        endpointPath: endpointPath,
        deliveryId: deliveryId,
        requestId: requestId,
        fields: fields,
        files: files,
      );
      throw const DeliveryActionQueuedException();
    } on TimeoutException {
      await _queueAction(
        action: action,
        endpointPath: endpointPath,
        deliveryId: deliveryId,
        requestId: requestId,
        fields: fields,
        files: files,
      );
      throw const DeliveryActionQueuedException();
    } on http.ClientException {
      await _queueAction(
        action: action,
        endpointPath: endpointPath,
        deliveryId: deliveryId,
        requestId: requestId,
        fields: fields,
        files: files,
      );
      throw const DeliveryActionQueuedException();
    } on HandshakeException {
      await _queueAction(
        action: action,
        endpointPath: endpointPath,
        deliveryId: deliveryId,
        requestId: requestId,
        fields: fields,
        files: files,
      );
      throw const DeliveryActionQueuedException();
    }
  }

  Future<void> _queueAction({
    required String action,
    required String endpointPath,
    required int deliveryId,
    required String requestId,
    required Map<String, String> fields,
    required Map<String, XFile> files,
  }) async {
    await _actionSync.queue(
      action: action,
      endpointPath: endpointPath,
      deliveryId: deliveryId,
      requestId: requestId,
      fields: fields,
      files: files,
    );
    try {
      await BackgroundSyncManager.instance.scheduleOneOffUpload();
    } catch (_) {}
  }

  Map<String, dynamic> _decode(http.Response response) {
    try {
      final json = jsonDecode(response.body);
      if (json is Map<String, dynamic>) {
        if (response.statusCode >= 200 && response.statusCode < 300) {
          return json;
        }
        final message = json['message']?.toString() ??
            'Request failed with status ${response.statusCode}';
        throw DeliveryApiException(message, statusCode: response.statusCode);
      }
      throw DeliveryApiException('Invalid server response format.',
          statusCode: response.statusCode);
    } on FormatException {
      throw DeliveryApiException(
          'Failed to parse server response (${response.statusCode})',
          statusCode: response.statusCode);
    }
  }

  /// Get driver's current active delivery if any
  Future<DeliveryModel?> getActiveDelivery() async {
    final uri = await _buildUri('/active');
    final response = await KyHttp.getWithClient(
      _transport,
      uri,
      headers: await _headers(),
    );

    if (response.statusCode == 404) return null;
    final json = _decode(response);
    final data = json['data'];
    if (data == null || (data is Map && data.isEmpty)) return null;
    return DeliveryModel.fromJson(data as Map<String, dynamic>);
  }

  /// Internal, authenticated view of all employee routes still in progress.
  Future<List<Map<String, dynamic>>> getInternalActiveTracking() async {
    final uri = await _buildUri('/internal/active');
    final response = await KyHttp.getWithClient(
      _transport,
      uri,
      headers: await _headers(),
    );
    final json = _decode(response);
    final list = json['data'] as List<dynamic>? ?? [];
    return list.whereType<Map<String, dynamic>>().toList();
  }

  /// Real-time stream of active routes over SSE (`internal/stream`).
  ///
  /// Emits the full route list on every server-side change. The server holds
  /// each stream for ~55 s then closes it; callers should simply listen
  /// again to reconnect. On any error the caller falls back to polling
  /// [getInternalActiveTracking].
  Stream<List<Map<String, dynamic>>> watchInternalActiveTracking() async* {
    final uri = await _buildUri('/internal/stream');
    final request = http.Request('GET', uri);
    request.headers
      ..addAll(await _headers())
      ..['Accept'] = 'text/event-stream';
    final response = await KyHttp.sendRequest(request, client: _transport);
    if (response.statusCode != 200) {
      throw DeliveryApiException(
        'Live tracking stream unavailable (${response.statusCode})',
        statusCode: response.statusCode,
      );
    }

    var buffer = '';
    await for (final chunk in response.stream.transform(utf8.decoder)) {
      buffer += chunk;
      var separator = buffer.indexOf('\n\n');
      while (separator != -1) {
        final event = buffer.substring(0, separator);
        buffer = buffer.substring(separator + 2);
        final dataLine = event.split('\n').firstWhere(
              (line) => line.startsWith('data:'),
              orElse: () => '',
            );
        if (dataLine.isNotEmpty) {
          final raw = dataLine.replaceFirst(RegExp(r'^data:\s?'), '');
          try {
            final decoded = jsonDecode(raw);
            if (decoded is Map<String, dynamic>) {
              final list = decoded['routes'] as List<dynamic>? ?? [];
              yield list.whereType<Map<String, dynamic>>().toList();
            }
          } on FormatException {
            // Ignore malformed frames; the next event resyncs the list.
          }
        }
        separator = buffer.indexOf('\n\n');
      }
    }
  }

  Future<List<Map<String, dynamic>>> getInternalTrackingBranches() async {
    final uri = await _buildUri('/internal/branches');
    final response = await KyHttp.getWithClient(
      _transport,
      uri,
      headers: await _headers(),
    );
    final json = _decode(response);
    final list = json['data'] as List<dynamic>? ?? [];
    return list.whereType<Map<String, dynamic>>().toList();
  }

  Future<void> updateInternalTrackingRoute({
    required int deliveryId,
    required String action,
    required XFile selfie,
    String? requestId,
    int? destinationBranchId,
  }) async {
    final uri = await _buildUri('/$deliveryId/internal-route');
    final actionId = requestId ?? const Uuid().v4();
    final request = http.MultipartRequest('POST', uri)
      ..headers.addAll(await _headers(
        offlineRequestId: actionId,
      ))
      ..fields['action'] = action
      ..files.add(await http.MultipartFile.fromPath(
        'action_selfie',
        selfie.path,
      ));
    if (destinationBranchId != null) {
      request.fields['destination_branch_id'] = '$destinationBranchId';
    }
    final response = await _sendOrQueue(
      action: action,
      endpointPath: '/$deliveryId/internal-route',
      deliveryId: deliveryId,
      requestId: actionId,
      fields: request.fields,
      files: {'action_selfie': selfie},
      send: () => KyHttp.sendMultipart(request, client: _transport)
          .then(http.Response.fromStream)
          .timeout(_actionUploadTimeout),
    );
    _decode(response);
  }

  /// A driver may end only their own internal return/route tracking session.
  Future<void> stopInternalTracking({
    required int deliveryId,
    required XFile completionSelfie,
    String? requestId,
  }) async {
    final uri = await _buildUri('/$deliveryId/internal-stop');
    final actionId = requestId ?? const Uuid().v4();
    final request = http.MultipartRequest('POST', uri)
      ..headers.addAll(await _headers(
        offlineRequestId: actionId,
      ))
      ..files.add(await http.MultipartFile.fromPath(
        'completion_selfie',
        completionSelfie.path,
      ));
    final response = await _sendOrQueue(
      action: 'internal_stop',
      endpointPath: '/$deliveryId/internal-stop',
      deliveryId: deliveryId,
      requestId: actionId,
      fields: request.fields,
      files: {'completion_selfie': completionSelfie},
      send: () => KyHttp.sendMultipart(request, client: _transport)
          .then(http.Response.fromStream)
          .timeout(_actionUploadTimeout),
    );
    _decode(response);
  }

  /// List deliveries (active, completed, all)
  Future<List<DeliveryModel>> getDeliveries({
    String status = 'all',
    int page = 1,
  }) async {
    final uri = await _buildUri('/', {
      'status': status,
      'page': page.toString(),
    });
    final response = await KyHttp.getWithClient(
      _transport,
      uri,
      headers: await _headers(),
    );

    final json = _decode(response);
    final list = json['data'] as List<dynamic>? ?? [];
    return list
        .map((e) => DeliveryModel.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// Get list of company branches for inter-branch transfer
  Future<List<Map<String, dynamic>>> getBranches() async {
    final uri = await _buildUri('/branches');
    final response = await KyHttp.getWithClient(
      _transport,
      uri,
      headers: await _headers(),
    );
    final json = _decode(response);
    final list = json['data'] as List<dynamic>? ?? [];
    return list.map((e) => e as Map<String, dynamic>).toList();
  }

  /// Start a new delivery
  Future<DeliveryModel> startDelivery({
    required XFile driverSelfie,
    List<XFile> productPhotos = const [],
    String? requestId,
    String deliveryType = 'customer',
    int? destinationBranchId,
    String? customerName,
    String? customerPhone,
    String? invoiceNumber,
    String? destinationAddress,
    double? destinationLatitude,
    double? destinationLongitude,
    String? originAddress,
    double? originLatitude,
    double? originLongitude,
    String? notes,
  }) async {
    final uri = await _buildUri('/start');
    final body = <String, dynamic>{
      'delivery_type': deliveryType,
      if (destinationBranchId != null)
        'destination_branch_id': destinationBranchId,
      'customer_name': customerName != null && customerName.trim().isNotEmpty
          ? customerName.trim()
          : 'អតិថិជនទូទៅ (General Customer)',
      'customer_phone': customerPhone?.trim() ?? '',
      if (invoiceNumber != null && invoiceNumber.trim().isNotEmpty)
        'invoice_number': invoiceNumber.trim(),
      if (destinationAddress != null && destinationAddress.isNotEmpty)
        'destination_address': destinationAddress,
      if (destinationLatitude != null)
        'destination_latitude': destinationLatitude,
      if (destinationLongitude != null)
        'destination_longitude': destinationLongitude,
      if (originAddress != null && originAddress.isNotEmpty)
        'origin_address': originAddress,
      if (originLatitude != null) 'origin_latitude': originLatitude,
      if (originLongitude != null) 'origin_longitude': originLongitude,
      if (notes != null && notes.isNotEmpty) 'notes': notes,
    };

    final request = http.MultipartRequest('POST', uri)
      ..headers.addAll(await _headers(
        offlineRequestId: requestId ?? const Uuid().v4(),
      ));
    for (final entry in body.entries) {
      request.fields[entry.key] = '${entry.value}';
    }
    request.files.add(await http.MultipartFile.fromPath(
      'driver_selfie',
      driverSelfie.path,
    ));
    for (final photo in productPhotos) {
      request.files.add(await http.MultipartFile.fromPath(
        'product_photos[]',
        photo.path,
      ));
    }

    final response = await KyHttp.sendMultipart(request, client: _transport)
        .then(http.Response.fromStream)
        .timeout(const Duration(seconds: 90));

    final json = _decode(response);
    return DeliveryModel.fromJson(json['data'] as Map<String, dynamic>);
  }

  /// Ping the latest GPS fix while the delivery route is active.
  Future<bool> pingLocation({
    required int deliveryId,
    required double latitude,
    required double longitude,
    double? heading,
    double? speed,
  }) async {
    try {
      final uri = await _buildUri('/ping-location');
      final body = <String, dynamic>{
        'delivery_id': deliveryId,
        'latitude': latitude,
        'longitude': longitude,
        if (heading != null) 'heading': heading,
        if (speed != null) 'speed': speed,
      };

      final headers = await _headers();
      headers['Content-Type'] = 'application/json';

      final response = await KyHttp.postWithClient(
        _transport,
        uri,
        headers: headers,
        body: jsonEncode(body),
      ).timeout(const Duration(seconds: 12));

      if (response.statusCode == 200) return true;
      debugPrint(
          'Delivery location ping rejected: HTTP ${response.statusCode}');
      return false;
    } catch (error) {
      // Background ping shouldn't throw to disrupt driver UI
      debugPrint('Delivery location ping could not reach server: $error');
      return false;
    }
  }

  /// Mark delivery as arrived at destination branch
  Future<DeliveryModel> arriveAtBranch({
    required int deliveryId,
    required XFile arrivalSelfie,
    String? requestId,
    bool handoverGoods = false,
    bool completeDelivery = false,
    int? destinationBranchId,
    double? latitude,
    double? longitude,
    String? notes,
  }) async {
    final uri = await _buildUri('/$deliveryId/arrive');
    final actionId = requestId ?? const Uuid().v4();
    final request = http.MultipartRequest('POST', uri)
      ..headers.addAll(await _headers(
        offlineRequestId: actionId,
      ));
    final body = <String, dynamic>{
      'handover_goods': handoverGoods ? '1' : '0',
      'complete_delivery': completeDelivery ? '1' : '0',
      if (destinationBranchId != null)
        'destination_branch_id': destinationBranchId,
      if (latitude != null) 'latitude': latitude,
      if (longitude != null) 'longitude': longitude,
      if (notes != null && notes.isNotEmpty) 'notes': notes,
    };

    body.forEach((key, value) => request.fields[key] = value.toString());
    request.files.add(await http.MultipartFile.fromPath(
      'arrival_selfie',
      arrivalSelfie.path,
    ));
    final response = await _sendOrQueue(
      action: completeDelivery ? 'return_complete' : 'branch_arrive',
      endpointPath: '/$deliveryId/arrive',
      deliveryId: deliveryId,
      requestId: actionId,
      fields: request.fields,
      files: {'arrival_selfie': arrivalSelfie},
      send: () => KyHttp.sendMultipart(request, client: _transport)
          .then(http.Response.fromStream)
          .timeout(_actionUploadTimeout),
    );

    final json = _decode(response);
    return DeliveryModel.fromJson(json['data'] as Map<String, dynamic>);
  }

  /// Record handover of goods at destination branch
  Future<DeliveryModel> handoverGoods({
    required int deliveryId,
    String? requestId,
    XFile? proofPhoto,
    String? notes,
  }) async {
    final uri = await _buildUri('/$deliveryId/handover');
    final actionId = requestId ?? const Uuid().v4();
    final request = http.MultipartRequest('POST', uri)
      ..headers.addAll(await _headers(
        offlineRequestId: actionId,
      ));
    if (notes != null && notes.isNotEmpty) {
      request.fields['notes'] = notes;
    }
    if (proofPhoto != null) {
      request.files.add(await http.MultipartFile.fromPath(
        'proof_photo',
        proofPhoto.path,
      ));
    }

    final streamedResponse = await _sendOrQueue(
      action: 'customer_handover',
      endpointPath: '/$deliveryId/handover',
      deliveryId: deliveryId,
      requestId: actionId,
      fields: request.fields,
      files: {
        if (proofPhoto != null) 'proof_photo': proofPhoto,
      },
      send: () => KyHttp.sendMultipart(
        request,
        client: _transport,
      ).then(http.Response.fromStream).timeout(_actionUploadTimeout),
    );

    final json = _decode(streamedResponse);
    return DeliveryModel.fromJson(json['data'] as Map<String, dynamic>);
  }

  /// Depart from destination branch heading back to origin branch
  Future<DeliveryModel> departBranch({
    required int deliveryId,
    required XFile departureSelfie,
    String? requestId,
    int? nextBranchId,
    double? latitude,
    double? longitude,
    String? notes,
  }) async {
    final uri = await _buildUri('/$deliveryId/depart-branch');
    final actionId = requestId ?? const Uuid().v4();
    final request = http.MultipartRequest('POST', uri)
      ..headers.addAll(await _headers(
        offlineRequestId: actionId,
      ));
    final body = <String, dynamic>{
      if (nextBranchId != null) 'destination_branch_id': nextBranchId,
      if (latitude != null) 'latitude': latitude,
      if (longitude != null) 'longitude': longitude,
      if (notes != null && notes.isNotEmpty) 'notes': notes,
    };

    body.forEach((key, value) => request.fields[key] = value.toString());
    request.files.add(await http.MultipartFile.fromPath(
      'departure_selfie',
      departureSelfie.path,
    ));
    final response = await _sendOrQueue(
      action: 'branch_departure',
      endpointPath: '/$deliveryId/depart-branch',
      deliveryId: deliveryId,
      requestId: actionId,
      fields: request.fields,
      files: {'departure_selfie': departureSelfie},
      send: () => KyHttp.sendMultipart(request, client: _transport)
          .then(http.Response.fromStream)
          .timeout(_actionUploadTimeout),
    );

    final json = _decode(response);
    return DeliveryModel.fromJson(json['data'] as Map<String, dynamic>);
  }

  /// Mark delivery as arrived or complete delivery with optional proof photo
  Future<DeliveryModel> completeDelivery({
    required int deliveryId,
    required XFile completionSelfie,
    String? requestId,
    XFile? proofPhoto,
    String? notes,
  }) async {
    final uri = await _buildUri('/$deliveryId/complete');
    final actionId = requestId ?? const Uuid().v4();
    final request = http.MultipartRequest('POST', uri)
      ..headers.addAll(await _headers(
        offlineRequestId: actionId,
      ));
    if (notes != null && notes.isNotEmpty) {
      request.fields['notes'] = notes;
    }
    request.files.add(await http.MultipartFile.fromPath(
      'completion_selfie',
      completionSelfie.path,
    ));
    if (proofPhoto != null) {
      request.files.add(await http.MultipartFile.fromPath(
        'proof_photo',
        proofPhoto.path,
      ));
    }

    final streamedResponse = await _sendOrQueue(
      action: 'customer_complete',
      endpointPath: '/$deliveryId/complete',
      deliveryId: deliveryId,
      requestId: actionId,
      fields: request.fields,
      files: {
        'completion_selfie': completionSelfie,
        if (proofPhoto != null) 'proof_photo': proofPhoto,
      },
      send: () => KyHttp.sendMultipart(
        request,
        client: _transport,
      ).then(http.Response.fromStream).timeout(_actionUploadTimeout),
    );

    final json = _decode(streamedResponse);
    return DeliveryModel.fromJson(json['data'] as Map<String, dynamic>);
  }

  /// Cancel delivery
  Future<bool> cancelDelivery({
    required int deliveryId,
    String? requestId,
    String? reason,
  }) async {
    final uri = await _buildUri('/$deliveryId/cancel');
    final actionId = requestId ?? const Uuid().v4();
    final headers = await _headers(
      offlineRequestId: actionId,
    );
    headers['Content-Type'] = 'application/json';
    final body = <String, dynamic>{
      if (reason != null && reason.isNotEmpty) 'reason': reason,
    };

    final response = await _sendOrQueue(
      action: 'cancel',
      endpointPath: '/$deliveryId/cancel',
      deliveryId: deliveryId,
      requestId: actionId,
      fields: body.map((key, value) => MapEntry(key, '$value')),
      files: const {},
      send: () => KyHttp.postWithClient(
        _transport,
        uri,
        headers: headers,
        body: jsonEncode(body),
      ),
    );

    return response.statusCode == 200;
  }
}
