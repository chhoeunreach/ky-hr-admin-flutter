import 'dart:async';
import 'dart:io';

import 'package:cnattendance/data/source/datastore/preferences.dart';
import 'package:cnattendance/features/delivery/delivery_api.dart';
import 'package:cnattendance/model/group_chat.dart';
import 'package:cnattendance/model/group_chat_detail.dart';
import 'package:cnattendance/model/group_chat_message.dart';
import 'package:cnattendance/provider/chatbadgecontroller.dart';
import 'package:cnattendance/repositories/group_chat_repository.dart';
import 'package:cnattendance/services/voice_recorder_service.dart';
import 'package:cnattendance/services/realtime_event_service.dart';
import 'package:cnattendance/utils/constant.dart';
import 'package:cnattendance/utils/chat_background_store.dart';
import 'package:flutter/cupertino.dart';
import 'package:get/get.dart';

class GroupChatController extends GetxController {
  final GroupChatRepository _repository = GroupChatRepository();
  final VoiceRecorderService _voiceRecorderService = VoiceRecorderService();
  Timer? _recordingTimer;
  Timer? _messagesRefreshTimer;
  StreamSubscription<Map<String, dynamic>>? _realtimeSubscription;
  VoiceRecordingResult? _pendingVoiceRecording;
  bool _refreshingMessages = false;
  final Set<int> _readWritesInFlight = {};
  final Set<int> _locallyMarkedRead = {};

  final chatController = TextEditingController();
  final scrollController = ScrollController();

  var isLoading = false.obs;
  var isSending = false.obs;
  var isRecording = false.obs;
  var recordingSeconds = 0.obs;
  var hasPendingVoiceRecording = false.obs;
  var isAtBottom = true.obs;
  var backgroundPath = "".obs;
  var groups = <GroupChat>[].obs;
  var chatMessages = <GroupChatMessage>[].obs;
  var currentGroup = Rx<GroupChatDetail?>(null);

  var currentGroupId = 0.obs;
  var currentGroupName = "".obs;
  var currentUserId = 0.obs;

  String sender = "";
  Preferences pref = Preferences();

  @override
  Future<void> onReady() async {
    sender = await pref.getUsername();
    currentUserId.value = await pref.getUserId();
    super.onReady();
  }

  Future<void> loadCurrentUser() async {
    sender = await pref.getUsername();
    currentUserId.value = await pref.getUserId();
  }

  Future<void> loadGroups() async {
    try {
      isLoading.value = true;
      final result = await _repository.getGroups();
      groups.value = result;
    } catch (e) {
      showToast(e.toString());
    } finally {
      isLoading.value = false;
    }
  }

  Future<void> loadGroupDetail(int groupId) async {
    try {
      isLoading.value = true;
      currentGroupId.value = groupId;
      final detail = await _repository.getGroupDetail(groupId);
      currentGroup.value = detail;
      currentGroupName.value = detail.name;
    } catch (e) {
      showToast(e.toString());
    } finally {
      isLoading.value = false;
    }
  }

  Future<void> loadMessages(int groupId) async {
    try {
      isLoading.value = true;
      currentGroupId.value = groupId;
      if (currentUserId.value <= 0) await loadCurrentUser();
      await loadBackground(groupId);
      final messages = await _repository.getMessages(groupId);
      chatMessages.value = messages;
      await _realtimeSubscription?.cancel();
      _realtimeSubscription =
          RealtimeEventService.instance.events.listen((event) {
        if (event['_event'] == 'ChatMessageChanged' &&
            event['kind'] == 'group' &&
            int.tryParse('${event['thread_id']}') == groupId) {
          _refreshMessages(groupId);
        }
      });
      try {
        await RealtimeEventService.instance
            .subscribe('private-chat.group.$groupId');
      } catch (error) {
        debugPrint(
            '[GROUP_CHAT] realtime unavailable; polling remains active: $error');
      }
      _messagesRefreshTimer?.cancel();
      _messagesRefreshTimer = Timer.periodic(
        const Duration(seconds: 30),
        (_) => _refreshMessages(groupId),
      );
      await ChatBadgeController.ensureRegistered()
          .setActiveConversation('group_$groupId');
      _scrollToBottom();
    } catch (e) {
      showToast(e.toString());
    } finally {
      isLoading.value = false;
    }
  }

  Future<void> _refreshMessages(int groupId) async {
    if (_refreshingMessages || currentGroupId.value != groupId) return;
    _refreshingMessages = true;
    try {
      final messages = await _repository.getMessages(groupId);
      if (currentGroupId.value != groupId) return;
      chatMessages.value = messages;
    } catch (_) {
      // The next scheduled refresh will retry without interrupting the chat.
    } finally {
      _refreshingMessages = false;
    }
  }

  Future<void> markMessageSeen(GroupChatMessage message) async {
    final messageId = message.id;
    if (messageId <= 0 ||
        message.senderId == currentUserId.value ||
        message.readBy.contains(currentUserId.value) ||
        _locallyMarkedRead.contains(messageId) ||
        !_readWritesInFlight.add(messageId)) {
      return;
    }

    try {
      await _repository.markMessagesRead(message.groupChatId, [messageId]);
      _locallyMarkedRead.add(messageId);
    } catch (error) {
      debugPrint('Unable to mark group chat message seen: $error');
    } finally {
      _readWritesInFlight.remove(messageId);
    }
  }

  Future<void> sendTextMessage(int groupId, String text) async {
    if (text.trim().isEmpty) return;
    try {
      isSending.value = true;
      final message = await _repository.sendMessage(groupId, text);
      chatMessages.add(message);
      chatController.clear();
      _scrollToBottom();
    } catch (e) {
      showToast(e.toString());
    } finally {
      isSending.value = false;
    }
  }

  Future<void> sendActiveTrackingLink(int groupId) async {
    if (isSending.value) return;
    final draft = chatController.value;
    try {
      isSending.value = true;
      final delivery = await DeliveryApi().getActiveDelivery();
      final trackingUrl = delivery?.trackingUrl?.trim() ?? '';
      if (trackingUrl.isEmpty) {
        showToast('No active delivery tracking link is available.');
        return;
      }
      final label = delivery!.trackingCode.trim().isEmpty
          ? 'Live delivery tracking'
          : 'Live delivery tracking (${delivery.trackingCode})';
      final message = await _repository.sendMessage(
        groupId,
        '$label:\n$trackingUrl',
      );
      chatMessages.add(message);
      _scrollToBottom();
    } catch (error) {
      showToast('Unable to get the active tracking link: $error');
    } finally {
      chatController.value = draft;
      isSending.value = false;
    }
  }

  Future<void> sendImageMessage(int groupId, String filePath) async {
    try {
      isSending.value = true;
      final upload = await _repository.uploadMedia(filePath, 'image');
      final message = await _repository.sendMediaMessage(
        groupId,
        type: 'image',
        mediaUrl: upload['url'] ?? '',
        mediaPath: upload['path'],
        mediaWidth: upload['width'] as int?,
        mediaHeight: upload['height'] as int?,
      );
      chatMessages.add(message);
      _scrollToBottom();
    } catch (e) {
      showToast(e.toString());
    } finally {
      isSending.value = false;
    }
  }

  Future<void> sendVoiceMessage(int groupId, String filePath,
      {int? durationSeconds}) async {
    try {
      isSending.value = true;
      final upload = await _repository.uploadMedia(filePath, 'voice');
      final message = await _repository.sendMediaMessage(
        groupId,
        type: 'voice',
        mediaUrl: upload['url'] ?? '',
        mediaPath: upload['path'],
        durationSeconds: durationSeconds,
      );
      chatMessages.add(message);
      _scrollToBottom();
    } catch (e) {
      showToast(e.toString());
    } finally {
      isSending.value = false;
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
      hasPendingVoiceRecording.value = false;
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

  Future<void> sendVoiceRecording(int groupId) async {
    isSending.value = true;

    if (isRecording.value) {
      await stopVoiceRecording();
    }

    final recording = _pendingVoiceRecording;
    if (recording == null) {
      await _resetRecordingState(deletePendingFile: false);
      isSending.value = false;
      return;
    }

    try {
      final upload = await _repository.uploadMedia(recording.path, 'voice');
      final message = await _repository.sendMediaMessage(
        groupId,
        type: 'voice',
        mediaUrl: upload['media_url'] ?? upload['url'] ?? '',
        mediaPath: upload['media_path'] ?? upload['path'],
        durationSeconds: _durationSeconds(recording.duration),
      );
      chatMessages.add(message);
      _clearPendingVoiceUi();
      unawaited(_deleteRecordingFile(recording.path));
      _scrollToBottom();
    } catch (e) {
      await _resetRecordingState(deletePendingFile: true);
      showToast(e.toString());
    } finally {
      isSending.value = false;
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

  Future<void> sendFileMessage(int groupId, String filePath,
      {String? fileName}) async {
    try {
      isSending.value = true;
      final upload = await _repository.uploadMedia(filePath, 'file');
      final message = await _repository.sendMediaMessage(
        groupId,
        type: 'file',
        mediaUrl: upload['url'] ?? '',
        mediaPath: upload['path'],
        fileName: fileName,
      );
      chatMessages.add(message);
      _scrollToBottom();
    } catch (e) {
      showToast(e.toString());
    } finally {
      isSending.value = false;
    }
  }

  Future<void> sendLocationMessage(
      int groupId, double latitude, double longitude) async {
    try {
      isSending.value = true;
      final message = await _repository.sendLocation(
        groupId,
        latitude: latitude,
        longitude: longitude,
      );
      chatMessages.add(message);
      _scrollToBottom();
    } catch (e) {
      showToast(e.toString());
    } finally {
      isSending.value = false;
    }
  }

  bool canModifyMessage(GroupChatMessage message) {
    if (message.senderId != currentUserId.value || message.isDeleted) {
      return false;
    }
    final createdAt = message.createdAt;
    if (createdAt == null) return false;
    try {
      return DateTime.now().difference(DateTime.parse(createdAt)).inMinutes <
          15;
    } catch (_) {
      return false;
    }
  }

  Future<void> loadBackground(int groupId) async {
    backgroundPath.value =
        await ChatBackgroundStore.getBackground('group_$groupId') ?? "";
  }

  Future<void> setBackground(int groupId, String filePath) async {
    await ChatBackgroundStore.setBackground('group_$groupId', filePath);
    backgroundPath.value = filePath;
  }

  Future<void> resetBackground(int groupId) async {
    await ChatBackgroundStore.resetBackground('group_$groupId');
    backgroundPath.value = "";
  }

  Future<void> editMessage(
      int groupId, GroupChatMessage message, String text) async {
    if (!canModifyMessage(message) || !message.isText) {
      showToast('Text messages can only be edited within 15 minutes.');
      return;
    }
    try {
      final updated = await _repository.editMessage(groupId, message.id, text);
      final index = chatMessages.indexWhere((item) => item.id == message.id);
      if (index != -1) {
        chatMessages[index] = updated;
      }
    } catch (e) {
      showToast(e.toString());
    }
  }

  Future<void> deleteMessage(int groupId, GroupChatMessage message) async {
    if (!canModifyMessage(message)) {
      showToast('Messages can only be deleted within 15 minutes.');
      return;
    }
    try {
      final updated = await _repository.deleteMessage(groupId, message.id);
      final index = chatMessages.indexWhere((item) => item.id == message.id);
      if (index != -1) {
        chatMessages[index] = updated;
      }
    } catch (e) {
      showToast(e.toString());
    }
  }

  Future<void> addMembers(int groupId, List<int> userIds) async {
    try {
      await _repository.addMembers(groupId, userIds);
      await loadGroupDetail(groupId);
      showToast('Members added successfully');
    } catch (e) {
      showToast(e.toString());
    }
  }

  Future<void> removeMember(int groupId, int userId) async {
    try {
      await _repository.removeMember(groupId, userId);
      await loadGroupDetail(groupId);
      showToast('Member removed');
    } catch (e) {
      showToast(e.toString());
    }
  }

  Future<void> promoteToAdmin(int groupId, int userId) async {
    try {
      await _repository.updateMemberRole(groupId, userId, 'admin');
      await loadGroupDetail(groupId);
      showToast('Member promoted to admin');
    } catch (e) {
      showToast(e.toString());
    }
  }

  Future<void> demoteToMember(int groupId, int userId) async {
    try {
      await _repository.updateMemberRole(groupId, userId, 'member');
      await loadGroupDetail(groupId);
      showToast('Member demoted to member');
    } catch (e) {
      showToast(e.toString());
    }
  }

  Future<void> leaveGroup(int groupId) async {
    try {
      await _repository.leaveGroup(groupId);
      groups.removeWhere((g) => g.id == groupId);
      Get.back();
      showToast('You left the group');
    } catch (e) {
      showToast(e.toString());
    }
  }

  Future<void> deleteGroup(int groupId) async {
    try {
      await _repository.deleteGroup(groupId);
      groups.removeWhere((g) => g.id == groupId);
      Get.back();
      showToast('Group deleted');
    } catch (e) {
      showToast(e.toString());
    }
  }

  Future<void> updateGroupInfo(int groupId,
      {String? name, String? description}) async {
    try {
      await _repository.updateGroup(groupId,
          name: name, description: description);
      await loadGroupDetail(groupId);
      showToast('Group updated');
    } catch (e) {
      showToast(e.toString());
    }
  }

  Future<void> updateGroupAvatar(int groupId, File avatarFile) async {
    try {
      await _repository.updateGroupAvatar(groupId, avatarFile);
      await loadGroupDetail(groupId);
      showToast('Avatar updated');
    } catch (e) {
      showToast(e.toString());
    }
  }

  void onScroll() {
    if (scrollController.hasClients) {
      final maxScroll = scrollController.position.maxScrollExtent;
      final currentScroll = scrollController.position.pixels;
      isAtBottom.value = (maxScroll - currentScroll) < 100;
    }
  }

  String? get chatMessagePreview {
    if (chatMessages.isEmpty) return null;
    final last = chatMessages.last;
    switch (last.messageType) {
      case 'image':
      case 'photo':
        return 'Sent a photo';
      case 'voice':
      case 'audio':
        return 'Sent a voice message';
      case 'file':
      case 'document':
        return 'Sent a file';
      case 'location':
        return 'Sent a location';
      default:
        return last.message;
    }
  }

  void _scrollToBottom() {
    Future.delayed(const Duration(milliseconds: 300)).then((_) {
      if (scrollController.hasClients) {
        scrollController.animateTo(
          scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void scrollToBottom() {
    _scrollToBottom();
  }

  @override
  void onClose() {
    _stopRecordingTimer();
    _messagesRefreshTimer?.cancel();
    _realtimeSubscription?.cancel();
    if (currentGroupId.value > 0) {
      RealtimeEventService.instance
          .unsubscribe('private-chat.group.${currentGroupId.value}');
    }
    _readWritesInFlight.clear();
    _locallyMarkedRead.clear();
    if (isRecording.value) {
      _voiceRecorderService.cancel();
    }
    _voiceRecorderService.dispose();
    ChatBadgeController.ensureRegistered()
        .clearActiveConversation('group_${currentGroupId.value}');
    chatController.dispose();
    scrollController.dispose();
    super.onClose();
  }
}
