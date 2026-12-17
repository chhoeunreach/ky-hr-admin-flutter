import 'package:cnattendance/features/community/community_api.dart'
    show communityError;
import 'package:cnattendance/services/user_block_service.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cnattendance/data/source/datastore/preferences.dart';
import 'package:cnattendance/features/delivery/delivery_api.dart';
import 'package:cnattendance/model/chat.dart';
import 'package:cnattendance/provider/chatbadgecontroller.dart';
import 'package:cnattendance/services/chat_media_upload_service.dart';
import 'package:cnattendance/services/voice_recorder_service.dart';
import 'package:cnattendance/utils/constant.dart';
import 'package:cnattendance/utils/chat_background_store.dart';
import 'package:cnattendance/utils/chat/chat_sender_name.dart';
import 'package:cnattendance/utils/chat/direct_conversation_id.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:get/get.dart';
import 'package:http_interceptor_plus/http_interceptor_plus.dart';
import 'package:image_picker/image_picker.dart';
import 'package:uuid/uuid.dart';
import 'package:http/http.dart' as http;
import 'package:cnattendance/core/ky_security/ky_http.dart';

/// Hides what [hostUsername] sent after [blockedAt]; earlier history stays.
List<Chat> visibleChatMessages(
    List<Chat> messages, String hostUsername, DateTime? blockedAt) {
  if (blockedAt == null) return messages;
  final host = hostUsername.trim().toLowerCase();
  return [
    for (final message in messages)
      if (message.sender.trim().toLowerCase() != host ||
          !message.dateTime.isAfter(blockedAt))
        message,
  ];
}

class ChatController extends GetxController {
  var host = "".obs;
  var hostUsername = "";
  var hostImage = "";
  var hostEmployeeId = "";
  var currentUsername = "";
  var convoId = "";
  final chatController = TextEditingController();
  final scrollController = ScrollController();
  final ImagePicker _imagePicker = ImagePicker();
  final ChatMediaUploadService _mediaUploadService = ChatMediaUploadService();
  final VoiceRecorderService _voiceRecorderService = VoiceRecorderService();
  Timer? _recordingTimer;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _chatSubscription;
  VoiceRecordingResult? _pendingVoiceRecording;
  final Set<String> _seenWritesInFlight = {};
  final Set<String> _locallyMarkedSeen = {};

  var chatList = <Chat>[].obs;
  var isUploading = false.obs;
  var isRecording = false.obs;
  var recordingSeconds = 0.obs;
  var hasPendingVoiceRecording = false.obs;
  var backgroundPath = "".obs;

  /// Whether the signed-in user blocked [hostUsername]. While blocked, new
  /// messages from the host are hidden and nothing can be sent.
  final isHostBlocked = false.obs;
  final isBlockBusy = false.obs;
  List<Chat> _allMessages = const [];

  Preferences pref = Preferences();

  Future<bool> _allowsChatFunction(String ability) async {
    if (ability == 'send_employee_chat' && isHostBlocked.value) return false;
    final features = await pref.getFeatures();
    if (features['chat'] == '1' && features[ability] == '1') return true;
    showToast('You do not have permission to use this chat function.');
    return false;
  }

  @override
  Future<void> onReady() async {
    host.value = Get.arguments["name"];
    hostImage = Get.arguments["avatar"];
    hostUsername = Get.arguments["username"];
    hostEmployeeId = Get.arguments["employeeId"]?.toString() ?? "";
    currentUsername = await pref.getUsername();
    // The screen may have closed while waiting; never attach after onClose.
    if (isClosed) return;
    UserBlockService.instance.blocked.addListener(_onBlockListChanged);
    await UserBlockService.instance.ensureLoaded(currentUsername);
    if (isClosed) return;
    _onBlockListChanged();

    await setConversationDetail(hostUsername, currentUsername);
    await ChatBadgeController.ensureRegistered().setActiveConversation(convoId);
    await loadBackground();
    super.onReady();
  }

  Future<void> setConversationDetail(String user1, String user2) async {
    if (!await _allowsChatFunction('view_employee_chat')) return;
    convoId = directConversationId(user1, user2);

    await FirebaseFirestore.instance
        .collection('conversations')
        .doc(convoId)
        .set({
      'id': convoId,
      'user1': user1,
      'user2': user2,
    });

    await listenChat();
  }

  Future<void> sendMessage(String message) async {
    if (!await _allowsChatFunction('send_employee_chat')) return;
    try {
      final senderUsername = await pref.getUsername();
      final senderName = await _senderDisplayName(senderUsername);

      chatController.clear();
      await FirebaseFirestore.instance
          .collection('messages')
          .doc(Uuid().v4())
          .set({
        "id": convoId,
        "date": DateTime.now(),
        "message": base64.encode(utf8.encode(message)),
        "type": "text",
        "media_url": "",
        "seen_by": <String>[],
        "sender": senderUsername,
        if (senderName != null) "sender_name": senderName,
        "reciever": hostUsername,
        "edited": false,
        "deleted": false,
      });

      unawaited(_sendPushNotificationSafely(
        senderName ?? chatAlertFallbackTitle,
        message,
        convoId,
        "chat",
        "",
        hostUsername,
        messageType: "text",
      ));
    } catch (e) {
      showToast(e.toString());
    }
  }

  Future<void> sendActiveTrackingLink() async {
    if (isUploading.value) return;
    final draft = chatController.value;
    try {
      isUploading.value = true;
      final delivery = await DeliveryApi().getActiveDelivery();
      final trackingUrl = delivery?.trackingUrl?.trim() ?? '';
      if (trackingUrl.isEmpty) {
        showToast('No active delivery tracking link is available.');
        return;
      }
      final label = delivery!.trackingCode.trim().isEmpty
          ? 'Live delivery tracking'
          : 'Live delivery tracking (${delivery.trackingCode})';
      await sendMessage('$label:\n$trackingUrl');
    } catch (error) {
      showToast('Unable to get the active tracking link: $error');
    } finally {
      chatController.value = draft;
      isUploading.value = false;
    }
  }

  Future<void> pickAndSendPhoto() async {
    try {
      final image = await _imagePicker.pickImage(
        source: ImageSource.gallery,
        imageQuality: 85,
      );
      if (image == null) {
        return;
      }

      isUploading.value = true;
      final upload = await _mediaUploadService.upload(
        file: File(image.path),
        type: "image",
      );
      await _sendMediaMessage(
        type: "image",
        upload: upload,
        pushMessage: "Sent a photo",
      );
    } catch (e) {
      final message = e is TimeoutException
          ? "Photo upload took too long. Please try again."
          : e.toString();
      showToast(message);
    } finally {
      isUploading.value = false;
    }
  }

  Future<void> pickAndSendFile() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        allowMultiple: false,
        withData: false,
      );
      final pickedFile = result?.files.single;
      final path = pickedFile?.path;
      if (path == null || path.trim().isEmpty) {
        return;
      }

      isUploading.value = true;
      final upload = await _mediaUploadService.upload(
        file: File(path),
        type: "file",
      );
      await _sendMediaMessage(
        type: "file",
        upload: upload,
        pushMessage: "Sent a file",
      );
    } catch (e) {
      showToast(e.toString());
    } finally {
      isUploading.value = false;
    }
  }

  Future<void> toggleVoiceRecording() async {
    if (isRecording.value) {
      await stopVoiceRecording();
      return;
    }
    await startVoiceRecording();
  }

  Future<void> startVoiceRecording() async {
    try {
      final hasPermission = await _voiceRecorderService.hasPermission();
      if (!hasPermission) {
        showToast("Microphone permission is required to send voice messages");
        return;
      }

      _pendingVoiceRecording = null;
      recordingSeconds.value = 0;
      isRecording.value = true;
      _startRecordingTimer();
      await _voiceRecorderService.start();
    } catch (e) {
      await _resetRecordingState(deletePendingFile: true);
      showToast(e.toString());
    }
  }

  Future<void> stopVoiceRecording() async {
    try {
      final result = await _voiceRecorderService.stop();
      _stopRecordingTimer();
      isRecording.value = false;

      if (result == null) {
        await _resetRecordingState(deletePendingFile: false);
        return;
      }

      _pendingVoiceRecording = result;
      hasPendingVoiceRecording.value = true;
      recordingSeconds.value = _durationSeconds(result.duration);
    } catch (e) {
      await _resetRecordingState(deletePendingFile: true);
      showToast(e.toString());
    }
  }

  Future<void> cancelVoiceRecording() async {
    try {
      if (isRecording.value) {
        await _voiceRecorderService.cancel();
      }
      await _resetRecordingState(deletePendingFile: true);
    } catch (e) {
      await _resetRecordingState(deletePendingFile: true);
      showToast(e.toString());
    }
  }

  Future<void> sendVoiceRecording() async {
    isUploading.value = true;

    if (isRecording.value) {
      await stopVoiceRecording();
    }

    final recording = _pendingVoiceRecording;
    if (recording == null) {
      await _resetRecordingState(deletePendingFile: false);
      isUploading.value = false;
      return;
    }

    try {
      final upload = await _mediaUploadService.upload(
        file: File(recording.path),
        type: "voice",
      );
      await _sendMediaMessage(
        type: "voice",
        upload: upload,
        pushMessage: "Sent a voice message",
        durationSeconds: _durationSeconds(recording.duration),
      );
      _clearPendingVoiceUi();
      unawaited(_deleteRecordingFile(recording.path));
    } catch (e) {
      await _resetRecordingState(deletePendingFile: true);
      showToast(e.toString());
    } finally {
      isUploading.value = false;
    }
  }

  Future<void> sendCurrentLocation() async {
    if (!await _allowsChatFunction('send_employee_chat')) return;
    try {
      isUploading.value = true;
      final position = await _determineCurrentPosition();
      final senderUsername = await pref.getUsername();
      final senderName = await _senderDisplayName(senderUsername);
      final latitude = position.latitude;
      final longitude = position.longitude;
      final mapsUrl = _mapsUrl(latitude, longitude);

      debugPrint('[CHAT_LOCATION] latitude=$latitude longitude=$longitude');
      debugPrint('[CHAT_LOCATION] maps_url=$mapsUrl');

      await FirebaseFirestore.instance
          .collection('messages')
          .doc(Uuid().v4())
          .set({
        "id": convoId,
        "date": DateTime.now(),
        "message": "",
        "type": "location",
        "media_url": mapsUrl,
        "seen_by": <String>[],
        "latitude": latitude,
        "longitude": longitude,
        "sender": senderUsername,
        if (senderName != null) "sender_name": senderName,
        "reciever": hostUsername
      });

      unawaited(_sendPushNotificationSafely(
        senderName ?? chatAlertFallbackTitle,
        "Shared a location",
        convoId,
        "chat",
        "",
        hostUsername,
        messageType: "location",
        mediaUrl: mapsUrl,
      ));
    } catch (e) {
      showToast(e.toString());
    } finally {
      isUploading.value = false;
    }
  }

  Future<void> _sendMediaMessage({
    required String type,
    required ChatMediaUpload upload,
    required String pushMessage,
    int? durationSeconds,
  }) async {
    if (!await _allowsChatFunction('send_employee_chat')) return;
    final senderUsername = await pref.getUsername();
    final senderName = await _senderDisplayName(senderUsername);

    await FirebaseFirestore.instance
        .collection('messages')
        .doc(Uuid().v4())
        .set({
      "id": convoId,
      "date": DateTime.now(),
      "message": "",
      "type": type,
      "media_url": upload.url,
      "seen_by": <String>[],
      "media_path": upload.path,
      "media_width": upload.width,
      "media_height": upload.height,
      "duration_seconds": durationSeconds,
      "sender": senderUsername,
      if (senderName != null) "sender_name": senderName,
      "reciever": hostUsername
    });

    unawaited(_sendPushNotificationSafely(
      senderName ?? chatAlertFallbackTitle,
      pushMessage,
      convoId,
      "chat",
      "",
      hostUsername,
      messageType: type,
      mediaUrl: upload.url,
    ));
  }

  Future<String?> _senderDisplayName(String senderUsername) async =>
      chatSenderDisplayName([await pref.getFullName()],
          username: senderUsername);

  Future<void> _sendPushNotificationSafely(
    String title,
    String message,
    String conversationId,
    String type,
    String projectId,
    String username, {
    String messageType = "text",
    String mediaUrl = "",
  }) async {
    try {
      await sendPushNotifiation(
        title,
        message,
        conversationId,
        type,
        projectId,
        username,
        messageType: messageType,
        mediaUrl: mediaUrl,
      ).timeout(const Duration(seconds: 12));
    } catch (error) {
      debugPrint('[CHAT_PUSH] skipped after message sent: $error');
    }
  }

  Future<void> listenChat() async {
    if (!await _allowsChatFunction('view_employee_chat')) return;
    await _chatSubscription?.cancel();

    final docRef = FirebaseFirestore.instance
        .collection("messages")
        .where("id", isEqualTo: convoId)
        .snapshots();

    _chatSubscription = docRef.listen(
      (event) {
        final justSentByCurrentUser = event.docChanges.any((change) {
          if (change.type != DocumentChangeType.added) {
            return false;
          }
          final data = change.doc.data();
          if (data == null) {
            return false;
          }
          return (data["sender"]?.toString().trim() ?? "") ==
              currentUsername.trim();
        });

        if (justSentByCurrentUser) {
          isUploading.value = false;
          if (!isRecording.value && hasPendingVoiceRecording.value) {
            _clearPendingVoiceUi();
          }
        }

        final chatDb = <Chat>[];
        for (var item in event.docs) {
          final Timestamp firebaseTimestamp = item["date"];
          final encodedMessage = _readString(item.data(), "message");
          chatDb.add(
            Chat.fromFirestore(
              item.data(),
              dateTime: firebaseTimestamp.toDate(),
              decodedMessage: _decodeMessage(encodedMessage),
              documentId: item.id,
            ),
          );
        }

        chatDb.sort((a, b) => a.dateTime.compareTo(b.dateTime));
        _allMessages = chatDb;
        _publishMessages();

        Future.delayed(Duration(milliseconds: 500)).then((_) {
          if (!scrollController.hasClients) {
            return;
          }
          scrollController.animateTo(
            scrollController.position.maxScrollExtent,
            duration: Duration(milliseconds: 1000),
            curve: Curves.fastOutSlowIn,
          );
        });
      },
      onError: (error) {
        if (kDebugMode) debugPrint("Listen failed: $error");
      },
    );
  }

  Future<void> markMessageSeen(Chat message) async {
    final username = currentUsername.trim();
    final normalizedUsername = username.toLowerCase();
    if (username.isEmpty ||
        message.documentId.isEmpty ||
        message.sender.trim().toLowerCase() == normalizedUsername ||
        message.seenBy.contains(normalizedUsername) ||
        _locallyMarkedSeen.contains(message.documentId) ||
        !_seenWritesInFlight.add(message.documentId)) {
      return;
    }

    try {
      await FirebaseFirestore.instance
          .collection('messages')
          .doc(message.documentId)
          .update({
        'seen_by': FieldValue.arrayUnion([username])
      });
      _locallyMarkedSeen.add(message.documentId);
    } catch (error) {
      if (kDebugMode) debugPrint('Unable to mark chat message seen: $error');
    } finally {
      _seenWritesInFlight.remove(message.documentId);
    }
  }

  bool canModifyMessage(Chat message) {
    if (message.sender != currentUsername || message.isDeleted) {
      return false;
    }
    return DateTime.now().difference(message.dateTime).inMinutes < 15;
  }

  Future<void> editMessage(Chat message, String text) async {
    if (!await _allowsChatFunction('mobile.function.DirectChat.edit')) return;
    if (!canModifyMessage(message) || message.documentId.isEmpty) {
      showToast('Messages can only be edited within 15 minutes.');
      return;
    }
    final trimmed = text.trim();
    if (trimmed.isEmpty || message.type != 'text') return;

    await FirebaseFirestore.instance
        .collection('messages')
        .doc(message.documentId)
        .update({
      'message': base64.encode(utf8.encode(trimmed)),
      'edited': true,
      'edited_at': DateTime.now(),
    });
  }

  Future<void> deleteMessage(Chat message) async {
    if (!await _allowsChatFunction('mobile.function.DirectChat.delete')) return;
    if (!canModifyMessage(message) || message.documentId.isEmpty) {
      showToast('Messages can only be deleted within 15 minutes.');
      return;
    }

    await FirebaseFirestore.instance
        .collection('messages')
        .doc(message.documentId)
        .update({
      'message': '',
      'type': 'text',
      'media_url': '',
      'media_path': '',
      'deleted': true,
      'deleted_at': DateTime.now(),
    });
  }

  Future<void> loadBackground() async {
    if (convoId.trim().isEmpty) return;
    backgroundPath.value =
        await ChatBackgroundStore.getBackground(convoId) ?? "";
  }

  Future<void> pickBackgroundPhoto() async {
    final image = await _imagePicker.pickImage(
      source: ImageSource.gallery,
      imageQuality: 88,
    );
    if (image == null || convoId.trim().isEmpty) return;
    await ChatBackgroundStore.setBackground(convoId, image.path);
    backgroundPath.value = image.path;
  }

  Future<void> resetBackgroundPhoto() async {
    if (convoId.trim().isEmpty) return;
    await ChatBackgroundStore.resetBackground(convoId);
    backgroundPath.value = "";
  }

  Future<void> sendPushNotifiation(String title, String message,
      String converstion_id, String type, String project_id, String username,
      {String messageType = "text", String mediaUrl = ""}) async {
    final Preferences preferences = Preferences();

    final uri = Uri.parse(
        "${await preferences.getAppUrl()}${Constant.SEND_PUSH_NOTIFICATION}");

    final String token = await preferences.getToken();

    final Map<String, String> headers = {
      'Accept': 'application/json; charset=UTF-8',
      'Authorization': 'Bearer $token'
    };
    final users = <String>[];
    users.add(username);

    final http.Client client = LoggingMiddleware(http.Client());

    final body = {
      "title": title,
      "message": message,
      "conversation_id": converstion_id,
      "type": type,
      "project_id": project_id,
      "usernames": jsonEncode(users),
      "message_type": messageType,
      "media_url": mediaUrl,
    };

    var response =
        await KyHttp.postWithClient(client, uri, headers: headers, body: body);

    var responseData = _decodeResponseBody(response.body);
    var responseMessage = responseData['message']?.toString() ?? "";

    if (response.statusCode != 200 &&
        _isReservedMessageTypeError(responseMessage)) {
      if (kDebugMode)
        debugPrint(
            "Push retry without reserved message_type: $responseMessage");
      final retryBody = Map<String, String>.from(body)
        ..remove("message_type")
        ..["chat_message_type"] = messageType;
      response = await KyHttp.postWithClient(client, uri,
          headers: headers, body: retryBody);
      responseData = _decodeResponseBody(response.body);
      responseMessage = responseData['message']?.toString() ?? "";
    }

    if (response.statusCode == 200) {
    } else if (_isMissingRegistrationTokenError(responseMessage)) {
      if (kDebugMode) debugPrint("Push skipped: $responseMessage");
    } else {
      final errorMessage = responseData['message'];
      if (kDebugMode) debugPrint(errorMessage);
      throw errorMessage;
    }
  }

  bool _isMissingRegistrationTokenError(String message) {
    final normalized = message.toLowerCase();
    return normalized.contains("no registration tokens provided");
  }

  bool _isReservedMessageTypeError(String message) {
    final normalized = message.toLowerCase();
    return normalized.contains("message_type") &&
        normalized.contains("reserved");
  }

  Map<String, dynamic> _decodeResponseBody(String body) {
    if (body.trim().isEmpty) {
      return {"message": "Empty server response"};
    }

    try {
      final decoded = json.decode(body);
      if (decoded is Map<String, dynamic>) {
        return decoded;
      }
      if (decoded is Map) {
        return Map<String, dynamic>.from(decoded);
      }
      return {"message": decoded.toString()};
    } catch (_) {
      return {"message": body};
    }
  }

  String _readString(
    Map<String, dynamic> data,
    String key, {
    String fallback = "",
  }) {
    return data[key]?.toString() ?? fallback;
  }

  String _decodeMessage(String value) {
    if (value.trim().isEmpty) {
      return "";
    }

    try {
      return utf8.decode(base64.decode(value));
    } catch (_) {
      return value;
    }
  }

  void _startRecordingTimer() {
    _recordingTimer?.cancel();
    _recordingTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      recordingSeconds.value += 1;
    });
  }

  void _stopRecordingTimer() {
    _recordingTimer?.cancel();
    _recordingTimer = null;
  }

  Future<void> _resetRecordingState({required bool deletePendingFile}) async {
    _stopRecordingTimer();
    isRecording.value = false;

    final pendingRecording = _pendingVoiceRecording;
    _clearPendingVoiceUi();

    if (deletePendingFile && pendingRecording != null) {
      await _deleteRecordingFile(pendingRecording.path);
    }
  }

  void _clearPendingVoiceUi() {
    _pendingVoiceRecording = null;
    hasPendingVoiceRecording.value = false;
    recordingSeconds.value = 0;
    isRecording.value = false;
  }

  Future<void> _deleteRecordingFile(String path) async {
    try {
      await _voiceRecorderService.delete(path);
    } catch (error) {
      debugPrint('[VOICE_RECORD] delete failed: $error');
    }
  }

  int _durationSeconds(Duration duration) {
    final seconds = duration.inSeconds;
    return seconds <= 0 ? 1 : seconds;
  }

  Future<Position> _determineCurrentPosition() async {
    final serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      throw "Please enable your location, it seems to be turned off.";
    }

    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
      if (permission == LocationPermission.denied) {
        throw "Location permissions are denied";
      }
    }

    if (permission == LocationPermission.deniedForever) {
      throw "Location permissions are permanently denied. Please enable permission and try again.";
    }

    return Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high,
        timeLimit: Duration(seconds: 10),
        distanceFilter: 0,
      ),
    );
  }

  String _mapsUrl(double latitude, double longitude) {
    return "https://www.google.com/maps/search/?api=1&query=$latitude,$longitude";
  }

  void _onBlockListChanged() {
    isHostBlocked.value =
        UserBlockService.instance.isBlockedUsername(hostUsername);
    _publishMessages();
  }

  void _publishMessages() {
    chatList.value = visibleChatMessages(_allMessages, hostUsername,
        UserBlockService.instance.byUsername(hostUsername)?.blockedAt);
  }

  /// Blocks or unblocks the host. Returns an error message on failure.
  Future<String?> toggleBlockHost() async {
    if (isBlockBusy.value) return null;
    isBlockBusy.value = true;
    try {
      final blocked = UserBlockService.instance.byUsername(hostUsername);
      if (blocked != null) {
        await UserBlockService.instance.unblock(blocked.id);
      } else {
        // Chat identifies people by username; the employeeId argument can be
        // an employee code rather than a user id.
        await UserBlockService.instance.block(username: hostUsername);
      }
      return null;
    } catch (error) {
      return communityError(error);
    } finally {
      isBlockBusy.value = false;
    }
  }

  @override
  void onClose() {
    UserBlockService.instance.blocked.removeListener(_onBlockListChanged);
    _seenWritesInFlight.clear();
    _locallyMarkedSeen.clear();
    ChatBadgeController.ensureRegistered().clearActiveConversation(convoId);
    _chatSubscription?.cancel();
    _recordingTimer?.cancel();
    _voiceRecorderService.dispose();
    chatController.dispose();
    scrollController.dispose();
    super.onClose();
  }
}
