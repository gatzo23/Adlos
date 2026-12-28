import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/gestures.dart';
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:record/record.dart';
import 'package:video_compress/video_compress.dart';
import 'package:open_filex/open_filex.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:path_provider/path_provider.dart';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import 'package:pocketbase/pocketbase.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:geolocator/geolocator.dart';

import 'package:image/image.dart' as img;
import 'package:qr_flutter/qr_flutter.dart';
import '../../../domain/models/contact.dart';
import '../../../domain/models/bot_scan_result.dart';
import '../../../data/repositories/contact_repository.dart';
import '../../../data/services/home_assistant_service.dart';
import '../../../data/services/sync_service.dart';
import '../../../core/network/pocketbase_manager.dart';
import '../../../core/session/user_session.dart';
import '../../../core/theme/color_utils.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/events/app_events.dart';
import '../../../core/notifications/notification_service.dart';
import '../../../core/crypto/encryption_helper.dart';
import '../../../core/l10n/app_localizations.dart';
import '../../../core/services/media_save_service.dart';
import '../../../core/services/document_scanner_service.dart';
import '../../../core/services/time_tracking_service.dart';
import '../../../core/utils/message_timestamp_utils.dart';
import '../../../core/utils/video_thumbnail_helper.dart';
import '../../../data/datasources/local/database_helper.dart';
import '../../../core/webrtc/webrtc_call_manager.dart';
import '../call/call_screen.dart';
import '../../widgets/audio_bubble.dart';
import '../../widgets/encrypted_image.dart';
import '../../widgets/cards/task_card_widget.dart';
import '../../widgets/cards/group_invite_card_widget.dart';
import '../../widgets/cards/translated_message_widget.dart';
import '../../widgets/time_tracking_bar.dart';
import '../../dialogs/task_dialogs.dart';
import '../../dialogs/bot_setup_dialog.dart';
import '../../dialogs/chat_settings_dialog.dart';
import 'widgets/chat_input_bar.dart';
import 'widgets/chat_message_bubble.dart';
import 'widgets/slash_command_overlay.dart';
import '../../../data/repositories/message_repository.dart';
import '../media/media_gallery_screen.dart';
import '../scanner/qr_scanner_screen.dart';

// Helper aliases for backwards compatibility
String _extractTextFromHaJson(dynamic item) => extractTextFromHaJson(item);
String _extractMediaFromHaJson(dynamic item) => extractMediaFromHaJson(item);
bool _isMediaOrCrypticString(String s) => isMediaOrCrypticString(s);
Future<String?> _pickAvatarAsBase64({ImageSource source = ImageSource.gallery}) =>
    ContactRepository.pickAvatarAsBase64(source: source);
Future<void> _showBotSetupModal(
  BuildContext context,
  BotScanResult scanResult, {
  Function(String url)? onComplete,
}) => showBotSetupModal(context, scanResult, onComplete: onComplete);


class ChatRoomScreen extends StatefulWidget {
  final String roomId;
  final String roomName;
  final String serverUrl;
  final bool isGroup;
  final bool isSelf;
  final bool showBackButton;

  const ChatRoomScreen({
    super.key,
    required this.roomId,
    required this.roomName,
    required this.serverUrl,
    this.isGroup = false,
    this.isSelf = false,
    this.showBackButton = true,
  });

  @override
  State<ChatRoomScreen> createState() => _ChatRoomScreenState();
}

class _ChatRoomScreenState extends State<ChatRoomScreen> {
  PocketBase get _pb => PocketBaseManager.getClient(widget.serverUrl);

  List<RecordModel> messages = [];
  final _messageController = TextEditingController();
  RecordModel? _roomRecord;
  StreamSubscription<RecordModel>? _messageSubscription;
  StreamSubscription<RecordModel>? _roomSubscription;
  Timer? _pollingTimer;
  String? _roomKey;
  RecordModel? _editingMessage;
  bool _isUnlocked = true;
  final _pinInputController = TextEditingController();

  static const int _maxUploadBytes = 90 * 1024 * 1024; // 90 MB (Cloudflare-sicher < 100 MB)
  static const int _videoLowQualityThresholdBytes = 50 * 1024 * 1024; // 50 MB Fallback-Schwelle

  bool _isUploading = false;
  double _uploadProgress = 0.0;
  String _uploadStatusText = '';

  Future<RecordModel> _uploadMessageRecord({
    required String serverUrl,
    required Map<String, String> fields,
    required http.MultipartFile file,
    required void Function(double progress, int sentBytes, int totalBytes) onProgress,
  }) {
    return uploadMessageRecord(
      serverUrl: serverUrl,
      fields: fields,
      file: file,
      onProgress: onProgress,
    );
  }

  Contact? _localContact;
  bool _hasDropBot = false;
  bool _isGeneralWorkRoom = false;
  bool _timeTrackingEnabled = true;
  StreamSubscription? _haStreamSubscription;
  http.Client? _haHttpClient;
  Timer? _haReconnectTimer;

  void _addHomeAssistantIncomingMessage(Map<String, dynamic> msgMap) async {
    final localMsg = await processHomeAssistantIncomingMessage(msgMap, markAsRead: true);
    if (localMsg == null) return;

    if (mounted) {
      setState(() {
        final existingIdx = messages.indexWhere((m) => m.id == localMsg.id);
        if (existingIdx >= 0) {
          messages[existingIdx] = localMsg.toRecordModel();
        } else {
          messages.insert(0, localMsg.toRecordModel());
        }
        sortRecordModelsDesc(messages);
      });
      _saveHomeAssistantMessages();
      _playInAppFeedback(localMsg.text.isNotEmpty ? localMsg.text : (localMsg.type == 'image' ? '📷 Foto' : 'Neue Nachricht'));
    }
  }

  void _playInAppFeedback(String text) async {
    // Only in-app audio/haptic feedback if needed, no system notification while already in the chat room
  }

  void _scheduleHaReconnect() {
    _haReconnectTimer?.cancel();
    _haReconnectTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && _isHomeAssistantRoom) {
        _connectHomeAssistantSseStream();
      }
    });
  }

  void _connectHomeAssistantSseStream() async {
    if (!_isHomeAssistantRoom) return;

    final prefs = await SharedPreferences.getInstance();
    final haUrl = prefs.getString('ha_url') ?? widget.serverUrl;
    final haToken = prefs.getString('ha_token') ?? '';
    final haWebhookId = prefs.getString('ha_webhook_id') ?? haToken;

    if (haUrl.isEmpty || haWebhookId.isEmpty) {
      debugPrint("HA_SSE: Missing ha_url or ha_webhook_id! haUrl='$haUrl', haWebhookId='$haWebhookId'");
      return;
    }

    final cleanHaUrl = haUrl.endsWith('/') ? haUrl.substring(0, haUrl.length - 1) : haUrl;

    // 1. Fetch backlog immediately upon connect/reconnect
    await fetchHomeAssistantBacklog(
      haUrl: cleanHaUrl,
      haToken: haToken,
      haWebhookId: haWebhookId,
      markAsRead: true,
      onNewMessage: (msg) async {
        if (mounted) {
          _loadMessages();
        }
      },
    );
    if (mounted) {
      _loadMessages();
    }

    final streamUrl = Uri.parse('$cleanHaUrl/api/webhook/$haWebhookId?mode=stream&token=$haToken');
    debugPrint("HA_SSE: Connecting to $streamUrl");

    registerUserWithHomeAssistant(haUrl: cleanHaUrl, haToken: haToken, webhookId: haWebhookId);

    try {
      _haStreamSubscription?.cancel();
      _haStreamSubscription = null;
      _haHttpClient?.close();
      _haHttpClient = http.Client();

      var request = http.Request('GET', streamUrl);
      if (haToken.isNotEmpty) {
        request.headers['Authorization'] = 'Bearer $haToken';
      }
      var response = await _haHttpClient!.send(request);
      debugPrint("HA_SSE: Stream response status code: ${response.statusCode}");

      if (response.statusCode == 405) {
        debugPrint("HA_SSE: GET returned 405, retrying with POST");
        final postUrl = Uri.parse('$cleanHaUrl/api/webhook/$haWebhookId');
        final postReq = http.Request('POST', postUrl);
        postReq.headers['Content-Type'] = 'application/json';
        if (haToken.isNotEmpty) {
          postReq.headers['Authorization'] = 'Bearer $haToken';
        }
        postReq.body = jsonEncode({'type': 'stream', 'token': haToken});
        response = await _haHttpClient!.send(postReq);
        debugPrint("HA_SSE: POST Stream response status code: ${response.statusCode}");
      }

      if (response.statusCode == 200) {
        _haStreamSubscription = response.stream
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .listen((line) {
          final trimmed = line.trim();
          // Ignore empty lines and SSE comments / keepalive pings (like ": ping\n\n")
          if (trimmed.isEmpty || trimmed.startsWith(':')) {
            return;
          }
          debugPrint("HA_SSE: Incoming line: $trimmed");
          String? dataJsonStr;
          if (trimmed.startsWith('data:')) {
            dataJsonStr = trimmed.substring(5).trim();
          } else if (trimmed.startsWith('{') && trimmed.endsWith('}')) {
            dataJsonStr = trimmed;
          }

          if (dataJsonStr != null && dataJsonStr.isNotEmpty) {
            try {
              final parsed = jsonDecode(dataJsonStr);
              if (parsed is Map<String, dynamic>) {
                _addHomeAssistantIncomingMessage(parsed);
              } else if (parsed is List) {
                for (final item in parsed) {
                  if (item is Map<String, dynamic>) {
                    _addHomeAssistantIncomingMessage(item);
                  }
                }
              }
            } catch (e) {
              debugPrint("SSE line parse error: $e");
            }
          }
        }, onError: (err) {
          debugPrint("SSE Stream error: $err");
          _scheduleHaReconnect();
        }, onDone: () {
          debugPrint("SSE Stream closed");
          _scheduleHaReconnect();
        });
      } else {
        _scheduleHaReconnect();
      }
    } catch (e) {
      debugPrint("Failed to connect HA SSE stream: $e");
      _scheduleHaReconnect();
    }
  }

  void _loadLocalContact() async {
    final prefs = await SharedPreferences.getInstance();
    final contacts = await getContacts();
    Contact? matched;
    for (final c in contacts) {
      if (c.id == widget.roomId || (myContactId.isNotEmpty && EncryptionHelper.deriveRoomId(myContactId, c.id) == widget.roomId)) {
        matched = c;
        break;
      }
    }
    if (matched == null && contacts.isNotEmpty) {
      try {
        matched = contacts.firstWhere((c) => c.name.toLowerCase() == widget.roomName.toLowerCase());
      } catch (_) {}
    }
    if (matched == null && contacts.isNotEmpty && (widget.roomId == 'homeassistant_bot' || isHomeAssistantRoomId(widget.roomId))) {
      try {
        matched = contacts.firstWhere((c) => isHomeAssistantContact(c, prefs));
      } catch (_) {}
    }
    if (mounted) {
      setState(() {
        _localContact = matched;
      });
      if (_isHomeAssistantRoom && _haStreamSubscription == null) {
        _connectHomeAssistantSseStream();
      }
    }
  }

  Future<void> _closeCompletedOrderLocally() async {
    try {
      // Give the silent /complete event a brief moment to transmit cleanly before clearing local room keys.
      await Future<void>.delayed(const Duration(milliseconds: 350));
      final prefs = await SharedPreferences.getInstance();
      final contacts = await getContacts();
      contacts.removeWhere((c) => c.id == widget.roomId);
      await saveContacts(contacts);

      final activeChats = prefs.getStringList('active_chats') ?? [];
      activeChats.removeWhere((id) => id == widget.roomId);
      await prefs.setStringList('active_chats', activeChats);

      final mySavedRoomIds = prefs.getStringList('my_rooms') ?? [];
      mySavedRoomIds.remove(widget.roomId);
      await prefs.setStringList('my_rooms', mySavedRoomIds);

      await EncryptionHelper.clearRoomKeys([widget.roomId]);
      globalRoomStream.add(
        RecordModel({'room': widget.roomId, 'type': 'group_dissolved'}),
      );
      if (mounted) {
        Navigator.of(context).popUntil((route) => route.isFirst);
      }
    } catch (e) {
      debugPrint('Error closing completed order locally: $e');
    }
  }

  Future<void> _sendSilentTimeEvent(String cmd) async {
    try {
      final contacts = await getContacts();
      Contact? dropBot;
      for (final c in contacts) {
        if (c.isGroupOnly || (c.isBot && (c.name.toLowerCase().contains('work') || c.name.toLowerCase().contains('drop')))) {
          dropBot = c;
          break;
        }
      }

      // 1. Preferred (Option 1): Send E2EE directly to adlos-drop's 1:1 room -> 0 messages in group!
      if (dropBot != null) {
        final directRoomId = EncryptionHelper.deriveRoomId(myContactId, dropBot.id);
        final directRoomIdAlt = EncryptionHelper.deriveRoomIdAlt(myContactId, dropBot.id);
        var directKey = (await EncryptionHelper.getRoomKey(directRoomId)).trim();
        if (directKey.isEmpty) {
          directKey = (await EncryptionHelper.getRoomKey(directRoomIdAlt)).trim();
        }
        if (directKey.isEmpty) {
          directKey = (await EncryptionHelper.getRoomKey(dropBot.id)).trim();
        }
        if (directKey.isEmpty && dropBot.botKey != null && dropBot.botKey!.trim().isNotEmpty) {
          directKey = dropBot.botKey!.trim();
        }
        if (directKey.isNotEmpty) {
          final payload = jsonEncode({
            'cmd': cmd,
            'room_id': widget.roomId,
            'room_name': widget.roomName,
          });
          final encrypted = EncryptionHelper.encryptText(payload, directKey);
          final targetServer = dropBot.serverUrl.isNotEmpty ? dropBot.serverUrl : widget.serverUrl;
          final targetPb = PocketBaseManager.getClient(targetServer);
          await targetPb.collection('messages').create(body: {
            'room': directRoomId,
            'type': 'time_event',
            'text': encrypted,
            'sender': myUsername.isNotEmpty ? myUsername : myContactId,
          });
          return;
        }
      }

      // 2. Fallback (employee only in group without 1:1 Drop pairing): silent time_event in group (no push, no chat clutter).
      final groupKey = (_roomKey != null && _roomKey!.trim().isNotEmpty)
          ? _roomKey!.trim()
          : (await EncryptionHelper.getRoomKey(widget.roomId)).trim();
      if (groupKey.isEmpty) return;
      final encrypted = EncryptionHelper.encryptText(cmd, groupKey);
      await _pb.collection('messages').create(body: {
        'room': widget.roomId,
        'type': 'time_event',
        'text': encrypted,
        'sender': myUsername.isNotEmpty ? myUsername : myContactId,
      });
    } catch (e) {
      debugPrint('Silent time_event failed: $e');
    }
  }

  Future<void> _refreshTimeTrackingVisibility() async {
    if (!widget.isGroup) return;
    final enabled = await TimeTrackingService.isEnabled();
    var hasDrop = await TimeTrackingService.isDropBotRoom(widget.roomId);
    var isGeneral = await TimeTrackingService.isGeneralWorkRoom(widget.roomId);

    if (!hasDrop && messages.isNotEmpty) {
      final contacts = await getContacts();
      final dropBotNames = contacts
          .where((c) => c.isGroupOnly || (c.isBot && (c.name.toLowerCase().contains('work') || c.name.toLowerCase().contains('drop'))))
          .map((c) => c.name.toLowerCase())
          .toSet();
      for (final m in messages) {
        final sender = m.getStringValue('sender').toLowerCase();
        if (dropBotNames.contains(sender) || sender.contains('adlos-work') || sender.contains('adlos work') || sender.contains('adlos-drop') || sender.contains('drop')) {
          hasDrop = true;
          break;
        }
      }
      if (hasDrop) {
        await TimeTrackingService.registerDropBotRoom(widget.roomId);
      }
    }

    if (hasDrop && !isGeneral && widget.roomName.toLowerCase().contains('allgemein')) {
      isGeneral = true;
      await TimeTrackingService.registerGeneralWorkRoom(widget.roomId);
    }

    if (mounted && (_hasDropBot != hasDrop || _isGeneralWorkRoom != isGeneral || _timeTrackingEnabled != enabled)) {
      setState(() {
        _hasDropBot = hasDrop;
        _isGeneralWorkRoom = isGeneral;
        _timeTrackingEnabled = enabled;
      });
    }
  }

  bool get _supportsWorkSlashCommands =>
      _hasDropBot ||
      _isGeneralWorkRoom ||
      (_isBotRoom &&
          (widget.roomName.toLowerCase().contains('work') ||
              widget.roomName.toLowerCase().contains('drop') ||
              (_localContact?.isGroupOnly ?? false)));

  bool get _shouldShowSlashOverlay {
    if (!_supportsWorkSlashCommands) return false;
    final raw = _messageController.text;
    if (!raw.startsWith('/')) return false;
    return !raw.contains(' ') && !raw.contains('\n');
  }

  void _onSelectSlashCommand(WorkSlashCommand cmd) {
    final lang = appLanguageNotifier.value;
    final trigger = cmd.triggerFor(lang);
    final inserted = cmd.appendSpace ? '$trigger ' : trigger;
    _messageController.value = TextEditingValue(
      text: inserted,
      selection: TextSelection.collapsed(offset: inserted.length),
    );
  }

  void _toggleSlashMenu() {
    if (_messageController.text.startsWith('/')) {
      _messageController.clear();
    } else {
      _messageController.value = const TextEditingValue(
        text: '/',
        selection: TextSelection.collapsed(offset: 1),
      );
    }
  }

  void _checkPinProtection() async {
    final prefs = await SharedPreferences.getInstance();
    final savedPin = prefs.getString('room_pin_${widget.roomId}') ?? '';
    if (savedPin.isNotEmpty) {
      setState(() {
        _isUnlocked = false;
      });
    }
  }

  void _loadRoomKey() async {
    String key = await EncryptionHelper.getRoomKey(widget.roomId);
    if (key.isEmpty && _isHomeAssistantRoom) {
      key = await EncryptionHelper.getRoomKey('homeassistant_bot');
      if (key.isEmpty && _localContact != null) {
        key = await EncryptionHelper.getRoomKey(_localContact!.id);
      }
    }
    if (mounted) {
      setState(() {
        _roomKey = key;
      });
    }
  }

  void _loadRoomDetails() async {
    if (widget.isGroup || _isSelfRoom || _isBotRoom) return; // Client-side group, self room, and bot/service have no server room record
    try {
      final record = await _pb.collection('rooms').getOne(widget.roomId);
      if (mounted) setState(() { _roomRecord = record; });
    } catch (e) {
      debugPrint("Fehler beim Laden des Raums: $e");
    }
  }

  @override
  void initState() {
    super.initState();
    currentlyOpenChatRoomId = widget.roomId;
    _loadLocalContact();
    _refreshTimeTrackingVisibility();
    TimeTrackingService.revision.addListener(_refreshTimeTrackingVisibility);
    _checkPinProtection();
    _loadRoomKey();
    _loadMessages();
    _loadRoomDetails();
    if (_isHomeAssistantRoom) {
      _connectHomeAssistantSseStream();
    }
    
    _pollingTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      _loadMessages();
    });

    _messageController.addListener(() {
      if (mounted) setState(() {});
    });

    _messageSubscription = globalMessageStream.stream.listen((record) async {
      final r = record.getStringValue('room');
      final matchesRoom = (r == widget.roomId) || 
          (_isHomeAssistantRoom && (
            r == 'homeassistant_bot' || 
            r == 'home_assistant_local' || 
            isHomeAssistantRoomId(r) || 
            record.getStringValue('sender') == 'Home Assistant'
          ));
      if (matchesRoom) {
        final type = record.getStringValue('type');
        if (type == 'avatar_update' || type == 'group_avatar_update') {
          await _processAvatarMessage(record);
          _loadLocalContact();
          return;
        }
        _loadMessages();
      }
    });

    _roomSubscription = globalRoomStream.stream.listen((record) {
      if (record.getStringValue('type') == 'sync_data') {
        _loadMessages();
        return;
      }
      if (record.id == widget.roomId) {
        _loadRoomDetails();
      }
    });
  }

  @override
  void dispose() {
    if (currentlyOpenChatRoomId == widget.roomId) {
      currentlyOpenChatRoomId = null;
    }
    _messageController.dispose();
    _pinInputController.dispose();
    TimeTrackingService.revision.removeListener(_refreshTimeTrackingVisibility);
    _messageSubscription?.cancel();
    _roomSubscription?.cancel();
    _pollingTimer?.cancel();
    _haReconnectTimer?.cancel();
    _haStreamSubscription?.cancel();
    _haHttpClient?.close();
    super.dispose();
  }

  bool _canEditMessage(RecordModel message) {
    final type = message.getStringValue('type');
    if (type != 'text' && type != 'link') return false;
    if (!isMeSender(message.getStringValue('sender'))) return false;

    final index = messages.indexOf(message);
    if (index == -1) return false;

    // messages is sorted newest first.
    // If any message in index 0 to index - 1 is sent by a different sender, someone has replied.
    for (int i = 0; i < index; i++) {
      if (!isMeSender(messages[i].getStringValue('sender'))) {
        return false;
      }
    }
    return true;
  }

  void _showMessageOptions(RecordModel message, String decryptedText, {required String type, required String fileUrl}) {
    final canEdit = _canEditMessage(message) && (type == 'text' || type == 'link');
    final isMe = message.getStringValue('sender') == myUsername || message.getIntValue('is_me') == 1;
    final isMedia = type == 'image' || type == 'video';

    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1E293B),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isMedia)
              ListTile(
                leading: const Icon(Icons.save_alt_rounded, color: Color(0xFF00E5FF)),
                title: Text(
                    kIsWeb ? tr('Herunterladen', 'Download') : tr('In Galerie speichern', 'Save to gallery'),
                    style: const TextStyle(fontWeight: FontWeight.bold)),
                subtitle: Text(tr('Auf diesem Gerät in Fotos oder Downloads sichern', 'Save to Photos or Downloads on this device'), style: const TextStyle(color: Colors.white60, fontSize: 12)),
                onTap: () {
                  Navigator.pop(context);
                  _saveMediaToGallery(message, type, fileUrl);
                },
              ),
            if (isMedia && type == 'image')
              ListTile(
                leading: const Icon(Icons.share_rounded, color: Colors.white),
                title: Text(tr('Foto weiterleiten / teilen', 'Forward / share photo')),
                onTap: () {
                  Navigator.pop(context);
                  showSharePhotoModal(
                    context,
                    imageUrl: fileUrl,
                    imageFile: message.getStringValue('file_local_path').isNotEmpty
                        ? File(message.getStringValue('file_local_path'))
                        : null,
                    roomKey: _roomKey,
                  );
                },
              ),
            if (canEdit)
              ListTile(
                leading: const Icon(Icons.edit, color: Colors.blueAccent),
                title: Text(tr('Bearbeiten', 'Edit')),
                onTap: () {
                  Navigator.pop(context);
                  setState(() {
                    _editingMessage = message;
                    _messageController.text = decryptedText;
                  });
                },
              ),
            if (decryptedText.isNotEmpty && decryptedText != fileUrl)
              ListTile(
                leading: const Icon(Icons.copy),
                title: Text(tr('Text kopieren', 'Copy text')),
                onTap: () {
                  Navigator.pop(context);
                  Clipboard.setData(ClipboardData(text: decryptedText));
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(tr('In Zwischenablage kopiert', 'Copied to clipboard'))),
                  );
                },
              ),
            if (isMe)
              ListTile(
                leading: const Icon(Icons.delete_outline_rounded, color: Colors.redAccent),
                title: Text(tr('Nachricht löschen', 'Delete message'), style: const TextStyle(color: Colors.redAccent)),
                onTap: () async {
                  Navigator.pop(context);
                  final confirm = await showDialog<bool>(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      backgroundColor: const Color(0xFF1E293B),
                      title: Text(tr('Nachricht löschen?', 'Delete message?')),
                      content: Text(tr('Möchtest du diese Nachricht wirklich löschen?', 'Do you really want to delete this message?')),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(ctx, false),
                          child: Text(tr('Abbrechen', 'Cancel')),
                        ),
                        TextButton(
                          onPressed: () => Navigator.pop(ctx, true),
                          child: Text(tr('Löschen', 'Delete'), style: const TextStyle(color: Colors.redAccent)),
                        ),
                      ],
                    ),
                  );
                  if (confirm == true) {
                    try {
                      await ChatDatabaseHelper.instance.deleteMessage(message.id);
                      try {
                        await _pb.collection('messages').delete(message.id);
                      } catch (_) {}
                      _loadMessages();
                    } catch (e) {
                      debugPrint('Fehler beim Löschen der Nachricht: $e');
                    }
                  }
                },
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _saveMediaToGallery(RecordModel message, String type, String fileUrl) async {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(type == 'video' ? tr('Video wird geladen & gespeichert...', 'Loading & saving video...') : tr('Foto wird gespeichert...', 'Saving photo...')),
          duration: const Duration(seconds: 2),
        ),
      );
    }

    final localPath = message.getStringValue('file_local_path');
    final key = _roomKey ?? (await EncryptionHelper.getRoomKey(widget.roomId));

    MediaSaveResult result;
    if (type == 'video') {
      result = await MediaSaveService.saveVideo(
        localFilePath: localPath,
        remoteUrl: fileUrl,
        roomKey: key,
      );
    } else {
      result = await MediaSaveService.saveImage(
        filePath: localPath,
        remoteUrl: fileUrl,
        roomKey: key,
      );
    }

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(result.message),
          backgroundColor: result.success ? const Color(0xFF10B981) : Colors.redAccent,
        ),
      );
    }
  }

  bool get _isSelfRoom => 
      widget.isSelf ||
      (_localContact?.isSelf ?? false) ||
      widget.roomId.startsWith('self_') ||
      widget.roomId == EncryptionHelper.deriveRoomId(myContactId, myContactId) ||
      widget.roomName.contains('(Du)') ||
      widget.roomName.contains('(You)') ||
      widget.roomName.toLowerCase().contains('notizen') ||
      widget.roomName.toLowerCase().contains('notes');

  bool get _isHomeAssistantRoom {
    if (isHomeAssistantContact(_localContact)) return true;
    if (isHomeAssistantRoomId(widget.roomId, _localContact)) return true;
    final nameLower = widget.roomName.trim().toLowerCase();
    if (nameLower.contains('home assistant') || nameLower.contains('homeassistant')) return true;
    return false;
  }

  bool get _isBotRoom {
    if (_localContact?.isBot ?? false) return true;
    if (widget.roomId.startsWith('bot_')) return true;
    return _isHomeAssistantRoom;
  }

  void _saveHomeAssistantMessages() async {
    final prefs = await SharedPreferences.getInstance();
    final listJson = messages.map((m) {
      final map = Map<String, dynamic>.from(m.data);
      map['id'] = m.id;
      map['created'] = m.created;
      map['updated'] = m.updated;
      return map;
    }).toList();
    await prefs.setString('ha_chat_messages_homeassistant_bot', jsonEncode(listJson));
  }

  DateTime _parseCreatedDate(String dateStr) {
    return parseMessageTimestampUtc(dateStr);
  }

  List<RecordModel> _deduplicateMessages(List<RecordModel> input) {
    final List<RecordModel> result = [];
    final Set<String> seenIds = <String>{};
    for (final msg in input) {
      if (seenIds.contains(msg.id)) continue;

      if (_isHomeAssistantRoom) {
        final msgType = msg.getStringValue('type').trim();
        final isDup = result.any((existing) {
          final existingType = existing.getStringValue('type').trim();
          // Never drop a message of a different type (e.g. image + audio with the same caption/TTS text)
          if (existingType != msgType) return false;

          final t1 = _parseCreatedDate(existing.created);
          final t2 = _parseCreatedDate(msg.created);
          final timeDiffSec = t1.difference(t2).inSeconds.abs();
          if (timeDiffSec <= 30) {
            final text1 = existing.getStringValue('text').trim();
            final text2 = msg.getStringValue('text').trim();
            final file1 = existing.getStringValue('file_local_path').isNotEmpty
                ? existing.getStringValue('file_local_path').trim()
                : existing.getStringValue('file').trim();
            final file2 = msg.getStringValue('file_local_path').isNotEmpty
                ? msg.getStringValue('file_local_path').trim()
                : msg.getStringValue('file').trim();
            final sameMedia = file1.isNotEmpty &&
                file2.isNotEmpty &&
                (file1 == file2 || file1.split('/').last == file2.split('/').last);
            if (sameMedia) return true;

            final hasDistinctMedia = file1.isNotEmpty && file2.isNotEmpty && !sameMedia;
            if (hasDistinctMedia) return false;

            final sameText = text1.isNotEmpty && text2.isNotEmpty && text1 == text2;
            if (sameText && file1.isEmpty && file2.isEmpty) return true;
          }
          return false;
        });
        if (isDup) continue;
      }

      seenIds.add(msg.id);
      result.add(msg);
    }
    sortRecordModelsDesc(result);
    return result;
  }

  Future<void> _processAvatarMessage(RecordModel record) async {
    final type = record.getStringValue('type');
    final key = _roomKey ?? (await EncryptionHelper.getRoomKey(widget.roomId));
    String? avatarBase64;
    final fileField = record.getStringValue('file');
    if (fileField.isNotEmpty) {
      try {
        final fileUrl = _pb.files.getUrl(record, fileField).toString();
        final resp = await http.get(Uri.parse(fileUrl));
        if (resp.statusCode == 200) {
          final decryptedBytes = EncryptionHelper.decryptBytes(resp.bodyBytes, key);
          avatarBase64 = base64Encode(decryptedBytes);
        }
      } catch (err) {
        debugPrint("Error downloading/decrypting avatar in ChatRoomScreen: $err");
      }
    }

    if (type == 'avatar_update') {
      final encryptedText = record.getStringValue('text');
      try {
        final decrypted = EncryptionHelper.decryptText(encryptedText, key, roomId: widget.roomId);
        final parsed = jsonDecode(decrypted);
        if (parsed is Map<String, dynamic>) {
          final contactId = parsed['contact_id']?.toString() ?? '';
          avatarBase64 ??= parsed['avatar_base64']?.toString();

          if (contactId.isNotEmpty && avatarBase64 != null && avatarBase64.isNotEmpty) {
            final contacts = await getContacts();
            final cIdx = contacts.indexWhere((c) => c.id == contactId || EncryptionHelper.deriveRoomId(myContactId, c.id) == widget.roomId);
            if (cIdx >= 0 && contacts[cIdx].avatarBase64 != avatarBase64) {
              contacts[cIdx] = Contact(
                id: contacts[cIdx].id,
                name: contacts[cIdx].name,
                serverUrl: contacts[cIdx].serverUrl,
                isGroup: contacts[cIdx].isGroup,
                avatarBase64: avatarBase64,
                creatorId: contacts[cIdx].creatorId,
              );
              await saveContacts(contacts);
              _loadLocalContact();
            }
          }
        }
      } catch (_) {}
    } else if (type == 'group_avatar_update') {
      final encryptedText = record.getStringValue('text');
      try {
        final decrypted = EncryptionHelper.decryptText(encryptedText, key, roomId: widget.roomId);
        final parsed = jsonDecode(decrypted);
        if (parsed is Map<String, dynamic>) {
          final groupId = parsed['group_id']?.toString() ?? widget.roomId;
          avatarBase64 ??= parsed['group_photo']?.toString();

          if (groupId.isNotEmpty && avatarBase64 != null && avatarBase64.isNotEmpty) {
            final contacts = await getContacts();
            final cIdx = contacts.indexWhere((c) => c.id == groupId);
            if (cIdx >= 0 && contacts[cIdx].avatarBase64 != avatarBase64) {
              contacts[cIdx] = Contact(
                id: contacts[cIdx].id,
                name: contacts[cIdx].name,
                serverUrl: contacts[cIdx].serverUrl,
                isGroup: true,
                avatarBase64: avatarBase64,
                creatorId: contacts[cIdx].creatorId,
              );
              await saveContacts(contacts);
              _loadLocalContact();
            }
          }
        }
      } catch (_) {}
    }
  }

  void _loadMessages() async {
    String key = await EncryptionHelper.getRoomKey(widget.roomId);
    if (key.isEmpty && _localContact != null) {
      key = await EncryptionHelper.getRoomKey(_localContact!.id);
      if (key.isEmpty && myContactId.isNotEmpty) {
        key = await EncryptionHelper.getRoomKey(EncryptionHelper.deriveRoomId(myContactId, _localContact!.id));
        if (key.isEmpty) {
          key = await EncryptionHelper.getRoomKey(EncryptionHelper.deriveRoomIdAlt(myContactId, _localContact!.id));
        }
      }
    }
    if (key.isEmpty && _isHomeAssistantRoom) {
      key = await EncryptionHelper.getRoomKey('homeassistant_bot');
      if (key.isEmpty) key = await EncryptionHelper.getRoomKey('2bca4626a423e82');
      if (key.isEmpty) key = await EncryptionHelper.getRoomKey('322590c86f38827');
      if (key.isEmpty) key = await EncryptionHelper.getRoomKey('e5912437fc4707e');
      if (key.isEmpty) key = await EncryptionHelper.getRoomKey('240f26a4c7ea1de');
    }
    if (key.isNotEmpty) {
      _roomKey = key;
    }

    try {
      List<LocalChatMessage> localMsgs;
      if (_isBotRoom) {
        final botRooms = {
          widget.roomId,
          if (_localContact != null && _localContact!.id.isNotEmpty) _localContact!.id,
          if (_localContact != null && _localContact!.id.isNotEmpty && myContactId.isNotEmpty) ...[
            EncryptionHelper.deriveRoomId(myContactId, _localContact!.id),
            EncryptionHelper.deriveRoomIdAlt(myContactId, _localContact!.id),
          ],
          if (_isHomeAssistantRoom) ...[
            'homeassistant_bot',
            'home_assistant_local',
            '322590c86f38827',
            '2bca4626a423e82',
            'aa4abf373424cbc',
            'fa50f8b099bddfa',
            'e5912437fc4707e',
            '240f26a4c7ea1de',
            if (gHaContactId != null && gHaContactId!.isNotEmpty) gHaContactId!,
          ],
        }.where((r) => r.isNotEmpty).toList();

        final botSenders = {
          if (_localContact != null && _localContact!.name.isNotEmpty) _localContact!.name,
          widget.roomName,
          'Home Assistant',
        }.where((s) => s.isNotEmpty).toList();

        localMsgs = await ChatDatabaseHelper.instance.getMessagesForRoomsAndSenders(
          botRooms,
          senders: botSenders,
        );
      } else {
        localMsgs = await ChatDatabaseHelper.instance.getMessagesForRoom(widget.roomId);
      }

      if (mounted) {
        setState(() {
          messages = _deduplicateMessages(localMsgs.map((m) => m.toRecordModel()).toList());
        });
        if (widget.isGroup && !_hasDropBot && messages.isNotEmpty) {
          _refreshTimeTrackingVisibility();
        }
      }
      await ChatDatabaseHelper.instance.markRoomAsRead(widget.roomId);
      if (_isBotRoom) {
        final botRooms = {
          widget.roomId,
          if (_localContact != null && _localContact!.id.isNotEmpty) _localContact!.id,
          if (_isHomeAssistantRoom) ...[
            'homeassistant_bot',
            'home_assistant_local',
            '322590c86f38827',
            '2bca4626a423e82',
            'aa4abf373424cbc',
          ],
        }.where((r) => r.isNotEmpty).toList();

        final botSenders = {
          if (_localContact != null && _localContact!.name.isNotEmpty) _localContact!.name,
          widget.roomName,
          'Home Assistant',
        }.where((s) => s.isNotEmpty).toList();

        await ChatDatabaseHelper.instance.markRoomsAndSendersAsRead(
          botRooms,
          senders: botSenders,
        );
      }
    } catch (e) {
      debugPrint("Fehler beim Laden der Nachrichten aus SQLite: $e");
    }
  }

  Future<void> _resetKeysAndRescanQr() async {
    final prefs = await SharedPreferences.getInstance();
    final curContactId = (prefs.getString('my_contact_id') ?? myContactId).trim();
    final Set<String> keysToClear = { widget.roomId };

    if (_localContact != null && _localContact!.id.isNotEmpty) {
      keysToClear.add(_localContact!.id);
      if (curContactId.isNotEmpty) {
        keysToClear.add(EncryptionHelper.deriveRoomId(curContactId, _localContact!.id));
        keysToClear.add(EncryptionHelper.deriveRoomIdAlt(curContactId, _localContact!.id));
      }
      if (myUsername.isNotEmpty) {
        keysToClear.add(EncryptionHelper.deriveRoomId(myUsername, _localContact!.id));
        keysToClear.add(EncryptionHelper.deriveRoomIdAlt(myUsername, _localContact!.id));
      }
    }

    if (_isHomeAssistantRoom) {
      keysToClear.addAll([
        'homeassistant_bot',
        'home_assistant_local',
        '322590c86f38827',
        '2bca4626a423e82',
        'aa4abf373424cbc',
        'fa50f8b099bddfa',
        'e5912437fc4707e',
        '240f26a4c7ea1de',
      ]);
      final haId = (gHaContactId ?? prefs.getString('ha_contact_id') ?? '').trim();
      if (haId.isNotEmpty) {
        keysToClear.add(haId);
        if (curContactId.isNotEmpty) {
          keysToClear.add(EncryptionHelper.deriveRoomId(curContactId, haId));
          keysToClear.add(EncryptionHelper.deriveRoomIdAlt(curContactId, haId));
        }
      }
    }

    await EncryptionHelper.clearRoomKeys(keysToClear);
    if (mounted) {
      setState(() {
        _roomKey = null;
      });
    }

    if (!mounted) return;
    if (kIsWeb) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(tr(
            'Alte Schlüssel wurden zurückgesetzt. Bitte kopple den Kontakt auf deinem Smartphone neu.',
            'Old keys were reset. Please re-pair the contact on your smartphone.',
          )),
        ),
      );
      return;
    }

    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (scanCtx) => QRScannerScreen(
          onScanSuccess: (scannedData) async {
            try {
              final raw = scannedData.trim();
              String targetId = '';
              String targetName = widget.roomName;
              String targetServer = serverUrl;
              bool isBot = _isBotRoom;
              String? botKey;
              String? botToken;

              if (raw.startsWith('{') && raw.endsWith('}')) {
                final decoded = jsonDecode(raw);
                if (decoded is Map<String, dynamic>) {
                  final action = decoded['action']?.toString() ?? '';
                  if (action == 'adlos_bot' || decoded.containsKey('bot_id') || (decoded['id']?.toString().startsWith('ha_') ?? false)) {
                    isBot = true;
                  }
                  targetId = (decoded['id'] ?? decoded['bot_id'] ?? decoded['contact_id'] ?? '').toString().trim();
                  final n = (decoded['name'] ?? '').toString().trim();
                  if (n.isNotEmpty) targetName = n;
                  final s = (decoded['home_server'] ?? decoded['server_url'] ?? decoded['url'] ?? '').toString().trim();
                  if (s.isNotEmpty) targetServer = s;
                  botKey = (decoded['encryption_key'] ?? decoded['key'] ?? decoded['room_key'])?.toString().trim();
                  botToken = decoded['token']?.toString().trim();
                }
              }

              if (targetId.isEmpty) {
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(tr('Ungültiger QR-Code.', 'Invalid QR code.'))),
                  );
                }
                return;
              }

              await addContact(
                targetId,
                targetName,
                targetServer,
                isBot: isBot,
                botToken: botToken,
                botKey: botKey,
              );
              final ok = await sendContactHandshake(
                targetId,
                targetServer,
                overrideKey: (botKey != null && botKey.isNotEmpty) ? botKey : null,
              );
              await broadcastSyncData(includeHistory: false);
              _loadLocalContact();
              _loadRoomKey();
              _loadMessages();

              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    backgroundColor: ok ? const Color(0xFF10B981) : Colors.orangeAccent,
                    content: Text(ok
                        ? tr('Schlüssel zurückgesetzt & neu gekoppelt!', 'Key reset & re-paired successfully!')
                        : tr('Schlüssel zurückgesetzt, aber Handshake fehlgeschlagen.', 'Key reset, but handshake failed.')),
                  ),
                );
              }
            } catch (e) {
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('${tr('Fehler beim Neukoppeln:', 'Re-pairing error:')} $e')),
                );
              }
            }
          },
        ),
      ),
    );
  }

  Future<void> _playEncryptedVideo(String url) async {
    try {
      String cleanPath = url.startsWith('file://') ? url.replaceFirst('file://', '') : url;
      if (cleanPath.startsWith('/') && !kIsWeb && File(cleanPath).existsSync()) {
        final result = await OpenFilex.open(cleanPath);
        if (result.type != ResultType.done) {
          try {
            await launchUrl(
              Uri.file(cleanPath),
              mode: LaunchMode.externalApplication,
            );
          } catch (_) {}
        }
        return;
      }

      if (_roomKey == null) return;

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tr('Video wird geladen und entschlüsselt...', 'Loading and decrypting video...')), duration: const Duration(seconds: 2)),
        );
      }

      final urlBytes = utf8.encode(url);
      final urlHash = sha256.convert(urlBytes).toString();
      final tempDir = await getTemporaryDirectory();
      final localFile = File('${tempDir.path}/decrypted_video_$urlHash.mp4');

      if (!await localFile.exists()) {
        final response = await http.get(Uri.parse(url));
        if (response.statusCode == 200) {
          final key = _roomKey ?? (await EncryptionHelper.getRoomKey(widget.roomId));
          final decrypted = (key.isNotEmpty)
              ? EncryptionHelper.decryptBytes(response.bodyBytes, key)
              : response.bodyBytes;
          await localFile.writeAsBytes(decrypted);
          try {
            VideoThumbnailHelper.generateAndCacheThumbnail(localFile.path, customKey: url);
          } catch (_) {}
        } else {
          throw Exception('Download failed (Status: ${response.statusCode})');
        }
      }

      final result = await OpenFilex.open(localFile.path);
      if (result.type != ResultType.done) {
        debugPrint("OpenFilex result: ${result.message}");
        try {
          await launchUrl(
            Uri.file(localFile.path),
            mode: LaunchMode.externalApplication,
          );
        } catch (_) {}
      }
    } catch (e) {
      debugPrint("Fehler beim Abspielen des Videos: $e");
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tr('Video konnte nicht geladen werden: $e', 'Video could not be loaded: $e'))),
        );
      }
    }
  }

  Future<void> _openEncryptedFile(String url, String fileName) async {
    try {
      String cleanPath = url.startsWith('file://') ? url.replaceFirst('file://', '') : url;
      if (cleanPath.startsWith('/') && !kIsWeb && File(cleanPath).existsSync()) {
        final result = await OpenFilex.open(cleanPath);
        if (result.type != ResultType.done) {
          try {
            await launchUrl(Uri.file(cleanPath), mode: LaunchMode.externalApplication);
          } catch (_) {}
        }
        return;
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(tr('Dokument wird geladen...', 'Loading document...')),
            duration: const Duration(seconds: 2),
          ),
        );
      }

      final safeName = fileName.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
      final urlHash = sha256.convert(utf8.encode(url)).toString().substring(0, 12);
      final tempDir = await getTemporaryDirectory();
      final localFile = File('${tempDir.path}/${urlHash}_${safeName.isNotEmpty ? safeName : 'document.pdf'}');

      if (!await localFile.exists()) {
        final response = await http.get(Uri.parse(url));
        if (response.statusCode == 200) {
          final key = _roomKey ?? (await EncryptionHelper.getRoomKey(widget.roomId));
          final rawBytes = response.bodyBytes;
          // Keep plaintext PDFs intact if not encrypted, otherwise decrypt with room key
          final isPlainPdf = rawBytes.length >= 4 &&
              rawBytes[0] == 0x25 &&
              rawBytes[1] == 0x50 &&
              rawBytes[2] == 0x44 &&
              rawBytes[3] == 0x46;
          final outputBytes = (!isPlainPdf && key.isNotEmpty)
              ? EncryptionHelper.decryptBytes(rawBytes, key, roomId: widget.roomId)
              : rawBytes;
          await localFile.writeAsBytes(outputBytes);
        } else {
          throw Exception('Download failed (Status: ${response.statusCode})');
        }
      }

      final result = await OpenFilex.open(localFile.path);
      if (result.type != ResultType.done) {
        debugPrint("OpenFilex document result: ${result.message}");
        try {
          await launchUrl(Uri.file(localFile.path), mode: LaunchMode.externalApplication);
        } catch (_) {}
      }
    } catch (e) {
      debugPrint("Fehler beim Öffnen des Dokuments: $e");
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tr('Dokument konnte nicht geöffnet werden: $e', 'Document could not be opened: $e'))),
        );
      }
    }
  }

  void _sendTextMessage() {
    final text = _messageController.text.trim();
    if (text.isEmpty) return;
    _messageController.clear();
    _sendMessagePayload(text);
  }

  void _sendMessagePayload(String text, {String? customType}) async {
    final isLink = text.startsWith('http://') || text.startsWith('https://');
    final messageType = customType ?? (isLink ? 'link' : 'text');

    String textToSend = text;
    if (_roomKey != null) {
      textToSend = EncryptionHelper.encryptText(text, _roomKey!);
    }

    final prefs = await SharedPreferences.getInstance();
    final curUsername = getSavedUsername(prefs);
    final effectiveSender = curUsername.isNotEmpty ? curUsername : myUsername;

    if (_isSelfRoom) {
      final nowStr = DateTime.now().toUtc().toIso8601String();
      if (_editingMessage != null) {
        final msgToUpdate = _editingMessage!;
        setState(() {
          _editingMessage = null;
        });
        await ChatDatabaseHelper.instance.updateMessageText(msgToUpdate.id, text);
        _loadMessages();
      } else {
        final localMsg = LocalChatMessage(
          id: 'self_${DateTime.now().millisecondsSinceEpoch}',
          roomId: widget.roomId,
          sender: effectiveSender,
          type: messageType,
          text: text,
          created: nowStr,
          updated: nowStr,
          isMe: 1,
          isRead: 1,
        );
        await ChatDatabaseHelper.instance.insertOrUpdateMessage(localMsg);
        _loadMessages();
        mirrorOutgoingMessageToSyncRoom(
          targetRoomId: widget.roomId,
          originalMessageId: localMsg.id,
          type: messageType,
          text: text,
          sender: effectiveSender,
          created: localMsg.created,
        );
      }
      return;
    }

    final botUrl = (_localContact?.botUrl ?? '').trim();
    final isHttpWebhookBot = _isBotRoom &&
        botUrl.isNotEmpty &&
        (botUrl.contains('/api/webhook/') || (!botUrl.contains('pocket') && botUrl != widget.serverUrl && botUrl != serverUrl));

    if (isHttpWebhookBot) {
      final nowStr = DateTime.now().toUtc().toIso8601String();
      final localMsg = LocalChatMessage(
        id: 'bot_out_${DateTime.now().millisecondsSinceEpoch}',
        roomId: widget.roomId,
        sender: effectiveSender,
        type: messageType,
        text: text,
        created: nowStr,
        updated: nowStr,
        isMe: 1,
        isRead: 1,
      );
      await ChatDatabaseHelper.instance.insertOrUpdateMessage(localMsg);
      _loadMessages();

      // Post to Bot / Service Webhook if configured
      final botToken = _localContact?.botToken ?? prefs.getString('ha_token') ?? '';
      final haWebhookId = prefs.getString('ha_webhook_id') ?? '';
      final cleanUrl = botUrl.endsWith('/') ? botUrl.substring(0, botUrl.length - 1) : botUrl;
      Uri? postUrl;
      if (cleanUrl.contains('/api/webhook/')) {
        postUrl = Uri.parse(cleanUrl);
      } else if (haWebhookId.isNotEmpty && _isHomeAssistantRoom) {
        postUrl = Uri.parse('$cleanUrl/api/webhook/$haWebhookId');
      } else {
        postUrl = Uri.parse(cleanUrl);
      }

      try {
        final headers = <String, String>{'Content-Type': 'application/json'};
        if (botToken.isNotEmpty) {
          headers['Authorization'] = 'Bearer $botToken';
        }
        final res = await http.post(
          postUrl,
          headers: headers,
          body: jsonEncode({
            'action': 'message',
            'type': messageType,
            'text': text,
            'message': text,
            'sender': effectiveSender,
            'user': effectiveSender,
            'sender_id': myContactId,
            'contact_id': myContactId,
            'room_id': widget.roomId,
            'room': widget.roomId,
            'timestamp': nowStr,
          }),
        );
        if (res.statusCode >= 200 && res.statusCode < 300 && res.body.trim().isNotEmpty) {
          try {
            final parsed = jsonDecode(res.body);
            if (parsed is Map<String, dynamic>) {
              await processHomeAssistantIncomingMessage(
                parsed,
                targetRoomId: widget.roomId,
                targetSender: _localContact?.name ?? widget.roomName,
              );
              _loadMessages();
            }
          } catch (_) {}
        }
      } catch (e) {
        debugPrint("Error sending message to bot webhook: $e");
      }
      return;
    }

    if (_editingMessage != null) {
      final msgToUpdate = _editingMessage!;
      setState(() {
        _editingMessage = null;
      });
      await ChatDatabaseHelper.instance.updateMessageText(msgToUpdate.id, text);
      _loadMessages();
      try {
        final updatedRecord = await _pb.collection('messages').update(msgToUpdate.id, body: {
          'text': textToSend,
          'type': messageType,
        });
        globalMessageStream.add(updatedRecord);
      } catch (e) {
        debugPrint("Fehler beim Bearbeiten der Nachricht: $e");
      }
    } else {
      try {
        final newRecord = await _pb.collection('messages').create(body: {
          'room': widget.roomId,
          'text': textToSend,
          'type': messageType,
          'sender': effectiveSender,
        });

        final localMsg = LocalChatMessage(
          id: newRecord.id,
          roomId: widget.roomId,
          sender: effectiveSender,
          type: messageType,
          text: text,
          created: newRecord.created.isNotEmpty ? newRecord.created : DateTime.now().toUtc().toIso8601String(),
          updated: newRecord.updated.isNotEmpty ? newRecord.updated : DateTime.now().toUtc().toIso8601String(),
          isMe: 1,
          isRead: 1,
        );
        await ChatDatabaseHelper.instance.insertOrUpdateMessage(localMsg);
        _loadMessages();

        globalMessageStream.add(newRecord);
        mirrorOutgoingMessageToSyncRoom(
          targetRoomId: widget.roomId,
          originalMessageId: newRecord.id,
          type: messageType,
          text: text,
          sender: effectiveSender,
          created: localMsg.created,
        );
        try {
          await _pb.collection('messages').update(newRecord.id, body: {'updated': DateTime.now().toUtc().toIso8601String()});
        } catch (_) {}
      } catch (e) {
        debugPrint("Fehler beim Senden der Nachricht an PB: $e");
      }
    }
  }

  void _shareLocation() async {
    try {
      bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(tr('Standortdienste sind deaktiviert. Bitte aktiviere GPS.', 'Location services are disabled. Please enable GPS.'))),
          );
        }
        return;
      }

      LocationPermission permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        if (!mounted) return;
        final bool? disclosureAccepted = await showDialog<bool>(
          context: context,
          builder: (dialogCtx) => AlertDialog(
            title: Row(
              children: [
                const Icon(Icons.location_on, color: Color(0xFF00E5FF)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    tr('Standortzugriff (Hinweis)', 'Location Access (Disclosure)'),
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
            content: Text(
              tr(
                'Adlos greift ausschließlich im Vordergrund einmalig auf deinen aktuellen GPS-Standort zu, wenn du aktiv auf „Standort teilen“ tippst, um deine Position als OpenStreetMap-Link Ende-zu-Ende-verschlüsselt in diesem Chat zu senden.\n\nEs findet keine Standortverfolgung im Hintergrund und keine Speicherung auf Servern statt.',
                'Adlos accesses your current GPS location once in the foreground exclusively when you actively tap "Share Location" to send your position as an end-to-end encrypted OpenStreetMap link in this chat.\n\nNo background location tracking or server storage takes place.',
              ),
              style: const TextStyle(fontSize: 13.5, color: Colors.white70, height: 1.4),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogCtx, false),
                child: Text(tr('Abbrechen', 'Cancel')),
              ),
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: const Color(0xFF00B4D8)),
                onPressed: () => Navigator.pop(dialogCtx, true),
                child: Text(tr('Verstanden & Weiter', 'Continue')),
              ),
            ],
          ),
        );
        if (disclosureAccepted != true) return;

        permission = await Geolocator.requestPermission();
        if (permission == LocationPermission.denied) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(tr('Standortberechtigung wurde abgelehnt.', 'Location permission was denied.'))),
            );
          }
          return;
        }
      }

      if (permission == LocationPermission.deniedForever) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(tr('Standortberechtigung ist dauerhaft verweigert. Bitte in den Systemeinstellungen aktivieren.', 'Location permission is permanently denied. Please enable it in system settings.'))),
          );
        }
        return;
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Row(
              children: [
                const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)),
                const SizedBox(width: 12),
                Text(tr('Standort wird ermittelt...', 'Getting location...')),
              ],
            ),
            duration: const Duration(seconds: 2),
          ),
        );
      }

      final Position position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.high),
      );

      final osmUrl = 'https://www.openstreetmap.org/?mlat=${position.latitude}&mlon=${position.longitude}#map=17/${position.latitude}/${position.longitude}';
      _sendMessagePayload(osmUrl, customType: 'location');
    } catch (e) {
      debugPrint("Fehler beim Ermitteln des Standorts: $e");
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tr('Standort konnte nicht ermittelt werden: $e', 'Could not get location: $e'))),
        );
      }
    }
  }

  bool _isRecording = false;
  final _audioRecorder = AudioRecorder();

  void _toggleRecording() async {
    if (_isRecording) {
      final path = await _audioRecorder.stop();
      setState(() => _isRecording = false);

      if (path == null) return;

      if (_isSelfRoom) {
        String savedAudioPath = '';
        if (!kIsWeb) {
          final mediaDir = await ChatDatabaseHelper.getLocalMediaDirectory();
          final localSavedFile = File('$mediaDir/self_audio_${DateTime.now().millisecondsSinceEpoch}.wav');
          await File(path).copy(localSavedFile.path);
          savedAudioPath = localSavedFile.path;
        } else {
          savedAudioPath = path;
        }

        final localMsg = LocalChatMessage(
          id: 'self_${DateTime.now().millisecondsSinceEpoch}',
          roomId: widget.roomId,
          sender: myUsername.isNotEmpty ? myUsername : 'Du',
          type: 'audio',
          text: '',
          fileLocalPath: savedAudioPath,
          created: DateTime.now().toUtc().toIso8601String(),
          updated: DateTime.now().toUtc().toIso8601String(),
          isMe: 1,
          isRead: 1,
        );
        await ChatDatabaseHelper.instance.insertOrUpdateMessage(localMsg);
        _loadMessages();

        Uint8List? rawAudioBytes;
        if (!kIsWeb && savedAudioPath.isNotEmpty) {
          try { rawAudioBytes = await File(savedAudioPath).readAsBytes(); } catch (_) {}
        }
        mirrorOutgoingMessageToSyncRoom(
          targetRoomId: widget.roomId,
          originalMessageId: localMsg.id,
          type: 'audio',
          text: '',
          sender: myUsername.isNotEmpty ? myUsername : 'Du',
          created: localMsg.created,
          mediaBytes: rawAudioBytes,
          fileName: 'self_audio_${DateTime.now().millisecondsSinceEpoch}.wav',
        );

        if (mounted) {
          setState(() {
            _isUploading = false;
          });
        }
        return;
      }

      if (!kIsWeb && await File(path).length() > _maxUploadBytes) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(tr('Datei ist zu groß (max. 90 MB).', 'File is too large (max. 90 MB).')),
              backgroundColor: Colors.redAccent,
            ),
          );
        }
        return;
      }

      http.MultipartFile multipartFile;
      File? tempFile;
      
      if (mounted) {
        setState(() {
          _isUploading = true;
          _uploadProgress = 0.2;
          _uploadStatusText = tr('Sprachnachricht wird verschlüsselt...', 'Encrypting voice message...');
        });
      }

      if (_roomKey != null) {
        try {
          final bytes = await File(path).readAsBytes();
          final encryptedBytes = EncryptionHelper.encryptBytes(bytes, _roomKey!);
          final tempDir = await getTemporaryDirectory();
          tempFile = File('${tempDir.path}/encrypted_audio_${DateTime.now().millisecondsSinceEpoch}.wav');
          await tempFile.writeAsBytes(encryptedBytes);
          multipartFile = await http.MultipartFile.fromPath(
            'file',
            tempFile.path,
            contentType: MediaType('audio', 'wav'),
          );
        } catch (e) {
          debugPrint("Fehler bei Audio-Verschlüsselung: $e");
          multipartFile = await http.MultipartFile.fromPath(
            'file',
            path,
            contentType: MediaType('audio', 'wav'),
          );
        }
      } else {
        multipartFile = await http.MultipartFile.fromPath(
          'file', 
          path,
          contentType: MediaType('audio', 'wav'),
        );
      }
      
      try {
        final newRecord = await _uploadMessageRecord(
          serverUrl: widget.serverUrl,
          fields: {
            'room': widget.roomId,
            'type': 'audio',
            'sender': myUsername,
          },
          file: multipartFile,
          onProgress: (prog, sent, total) {
            if (mounted) {
              setState(() {
                _uploadProgress = 0.2 + (prog * 0.75);
                final percent = (prog * 100).toInt();
                _uploadStatusText = tr('Sprachnachricht wird übertragen... $percent%', 'Uploading voice message... $percent%');
              });
            }
          },
        );

        String savedAudioPath = '';
        if (!kIsWeb) {
          final mediaDir = await ChatDatabaseHelper.getLocalMediaDirectory();
          final localSavedFile = File('$mediaDir/${newRecord.id}_voice.wav');
          await File(path).copy(localSavedFile.path);
          savedAudioPath = localSavedFile.path;
        } else {
          savedAudioPath = path;
        }

        final localMsg = LocalChatMessage(
          id: newRecord.id,
          roomId: widget.roomId,
          sender: myUsername,
          type: 'audio',
          text: '',
          fileLocalPath: savedAudioPath,
          created: newRecord.created.isNotEmpty ? newRecord.created : DateTime.now().toUtc().toIso8601String(),
          updated: newRecord.updated.isNotEmpty ? newRecord.updated : DateTime.now().toUtc().toIso8601String(),
          isMe: 1,
          isRead: 1,
        );
        await ChatDatabaseHelper.instance.insertOrUpdateMessage(localMsg);
        _loadMessages();

        if (mounted) {
          setState(() {
            _uploadProgress = 1.0;
            _uploadStatusText = tr('Sprachnachricht gesendet!', 'Voice message sent!');
          });
        }

        globalMessageStream.add(newRecord);

        Uint8List? rawAudioBytes;
        if (!kIsWeb && savedAudioPath.isNotEmpty) {
          try { rawAudioBytes = await File(savedAudioPath).readAsBytes(); } catch (_) {}
        }
        mirrorOutgoingMessageToSyncRoom(
          targetRoomId: widget.roomId,
          originalMessageId: newRecord.id,
          type: 'audio',
          text: '',
          sender: myUsername.isNotEmpty ? myUsername : 'Du',
          created: localMsg.created,
          mediaBytes: rawAudioBytes,
          fileName: '${newRecord.id}_voice.wav',
        );

        try {
          await _pb.collection('messages').update(newRecord.id, body: {'updated': DateTime.now().toUtc().toIso8601String()});
        } catch (_) {}

        await Future.delayed(const Duration(milliseconds: 600));
        if (mounted) {
          setState(() { _isUploading = false; });
        }
      } catch (e) {
        debugPrint("Fehler beim Senden der Sprachnachricht: $e");
        if (mounted) {
          setState(() { _isUploading = false; });
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(tr('Fehler beim Senden der Sprachnachricht: $e', 'Error sending voice message: $e'))),
          );
        }
      } finally {
        if (tempFile != null) {
          try {
            await tempFile.delete();
          } catch (_) {}
        }
      }
    } else {
      if (await _audioRecorder.hasPermission()) {
        final Directory tempDir = Directory.systemTemp;
        final String tempPath = "${tempDir.path}/audio_${DateTime.now().millisecondsSinceEpoch}.wav";
        
        await _audioRecorder.start(const RecordConfig(encoder: AudioEncoder.wav, sampleRate: 16000, numChannels: 1), path: tempPath);
        if (mounted) setState(() => _isRecording = true);
      }
    }
  }

  void _pickAndSendMedia(ImageSource source, bool isVideo) async {
    try {
      debugPrint("DEBUG_MEDIA: _pickAndSendMedia gestartet (source=$source, isVideo=$isVideo)");
      if (!kIsWeb && Platform.isAndroid) {
        if (source == ImageSource.camera) {
          try {
            var camStatus = await Permission.camera.request();
            if (camStatus.isDenied || camStatus.isPermanentlyDenied) {
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(tr('Kamerarecht wurde abgelehnt. Bitte in den Einstellungen erlauben.', 'Camera permission was denied. Please allow it in settings.'))),
                );
              }
              return;
            }
            if (isVideo) {
              var micStatus = await Permission.microphone.request();
              if (micStatus.isDenied || micStatus.isPermanentlyDenied) {
                debugPrint("DEBUG_MEDIA: Microphone permission not granted");
              }
            }
          } catch (e) {
            debugPrint("DEBUG_MEDIA: Permission camera check warning: $e");
          }
        }
      }

      final ImagePicker picker = ImagePicker();
      final XFile? file = isVideo
          ? await picker.pickVideo(source: source, maxDuration: const Duration(minutes: 5))
          : await picker.pickImage(source: source, imageQuality: 70, maxWidth: 1920, maxHeight: 1920);

      if (file == null) {
        debugPrint("DEBUG_MEDIA: Keine Datei ausgewählt (abgebrochen)");
        return;
      }

      if (mounted) {
        setState(() {
          _isUploading = true;
          _uploadProgress = 0.05;
          _uploadStatusText = isVideo ? tr('Video wird vorbereitet...', 'Preparing video...') : tr('Bild wird vorbereitet...', 'Preparing image...');
        });
      }

      debugPrint("DEBUG_MEDIA: Datei ausgewählt: path=${file.path}, name=${file.name}");
      Uint8List bytes = await file.readAsBytes();
      debugPrint("DEBUG_MEDIA: Gelesen ${bytes.length} Bytes");
      
      if (isVideo) {
        if (mounted) {
          setState(() {
            _uploadProgress = 0.15;
            _uploadStatusText = tr('Video wird komprimiert...', 'Compressing video...');
          });
        }
        try {
          final MediaInfo? info = await VideoCompress.compressVideo(
            file.path,
            quality: VideoQuality.MediumQuality,
            deleteOrigin: false,
            includeAudio: true,
          );
          if (info != null && info.file != null) {
            bytes = await info.file!.readAsBytes();
            debugPrint("DEBUG_MEDIA: Video komprimiert auf ${bytes.length} Bytes");
          }
        } catch (e) {
          debugPrint("DEBUG_MEDIA: Video compression warning: $e");
        }

        if (bytes.length > _videoLowQualityThresholdBytes) {
          try {
            final MediaInfo? lowInfo = await VideoCompress.compressVideo(
              file.path,
              quality: VideoQuality.LowQuality,
              deleteOrigin: false,
              includeAudio: true,
            );
            if (lowInfo != null && lowInfo.file != null) {
              bytes = await lowInfo.file!.readAsBytes();
              debugPrint("DEBUG_MEDIA: Video (LowQuality) komprimiert auf ${bytes.length} Bytes");
            }
          } catch (_) {}
        }

        if (bytes.length > _maxUploadBytes) {
          if (mounted) {
            setState(() { _isUploading = false; });
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(tr('Video ist zu groß (> 90 MB). Bitte ein kürzeres Video wählen.', 'Video is too large (> 90 MB). Please choose a shorter video.')),
                backgroundColor: Colors.redAccent,
              ),
            );
          }
          return;
        }
      } else if (bytes.length > 4 * 1024 * 1024) {
        if (mounted) {
          setState(() {
            _uploadProgress = 0.15;
            _uploadStatusText = tr('Bild wird optimiert...', 'Optimizing image...');
          });
        }
        try {
          final decoded = img.decodeImage(bytes);
          if (decoded != null) {
            img.Image resized = decoded;
            if (decoded.width > 2048 || decoded.height > 2048) {
              resized = img.copyResize(decoded, width: decoded.width > decoded.height ? 2048 : null, height: decoded.height >= decoded.width ? 2048 : null);
            }
            bytes = Uint8List.fromList(img.encodeJpg(resized, quality: 80));
            debugPrint("DEBUG_MEDIA: Komprimiert auf ${bytes.length} Bytes");
          }
        } catch (e) {
          debugPrint("DEBUG_MEDIA: Fehler beim Komprimieren des Bildes: $e");
        }
        if (bytes.length > _maxUploadBytes) {
          if (mounted) {
            setState(() { _isUploading = false; });
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(tr('Datei ist zu groß (max. 90 MB).', 'File is too large (max. 90 MB).')),
                backgroundColor: Colors.redAccent,
              ),
            );
          }
          return;
        }
      }

      if (mounted) {
        setState(() {
          _uploadProgress = 0.3;
          _uploadStatusText = tr('Wird verschlüsselt...', 'Encrypting...');
        });
      }

      String originalName = file.name.trim();
      String ext = '';
      if (originalName.contains('.')) {
        ext = originalName.split('.').last.toLowerCase();
      }
      if (ext.isEmpty) {
        ext = isVideo ? 'mp4' : 'jpg';
      }
      final fileName = (originalName.isNotEmpty && originalName.contains('.'))
          ? originalName
          : (isVideo ? 'video_${DateTime.now().millisecondsSinceEpoch}.$ext' : 'media_${DateTime.now().millisecondsSinceEpoch}.$ext');

      final prefs = await SharedPreferences.getInstance();
      final senderName = getSavedUsername(prefs);
      final effectiveSender = senderName.isNotEmpty ? senderName : (myUsername.isNotEmpty ? myUsername : 'Du');

      if (_isSelfRoom) {
        String savedLocalPath = '';
        if (kIsWeb) {
          final mime = isVideo ? 'video/mp4' : 'image/jpeg';
          savedLocalPath = 'data:$mime;base64,${base64Encode(bytes)}';
        } else {
          final mediaDir = await ChatDatabaseHelper.getLocalMediaDirectory();
          final localSavedFile = File('$mediaDir/self_media_${DateTime.now().millisecondsSinceEpoch}_$fileName');
          await localSavedFile.writeAsBytes(bytes);
          savedLocalPath = localSavedFile.path;
          if (isVideo) {
            VideoThumbnailHelper.generateAndCacheThumbnail(localSavedFile.path, customKey: localSavedFile.path);
          }
        }

        final localMsg = LocalChatMessage(
          id: 'self_${DateTime.now().millisecondsSinceEpoch}',
          roomId: widget.roomId,
          sender: effectiveSender,
          type: isVideo ? 'video' : 'image',
          text: '',
          fileLocalPath: savedLocalPath,
          created: DateTime.now().toUtc().toIso8601String(),
          updated: DateTime.now().toUtc().toIso8601String(),
          isMe: 1,
          isRead: 1,
        );
        await ChatDatabaseHelper.instance.insertOrUpdateMessage(localMsg);
        _loadMessages();
        mirrorOutgoingMessageToSyncRoom(
          targetRoomId: widget.roomId,
          originalMessageId: localMsg.id,
          type: isVideo ? 'video' : 'image',
          text: '',
          sender: effectiveSender,
          created: localMsg.created,
          mediaBytes: bytes,
          fileName: fileName,
        );
        if (mounted) {
          setState(() {
            _isUploading = false;
          });
        }
        return;
      }

      final mediaType = isVideo
          ? MediaType('video', (ext == 'mov' || ext == 'quicktime') ? 'quicktime' : 'mp4')
          : MediaType('image', (ext == 'png' || ext == 'webp' || ext == 'gif') ? ext : 'jpeg');

      http.MultipartFile multipartFile;

      final keyToUse = _roomKey ?? (await EncryptionHelper.getRoomKey(widget.roomId));
      if (keyToUse.isNotEmpty) {
        try {
          final encryptedBytes = EncryptionHelper.encryptBytes(bytes, keyToUse);
          debugPrint("DEBUG_MEDIA: Bytes verschlüsselt (${encryptedBytes.length} Bytes)");
          multipartFile = http.MultipartFile.fromBytes(
            'file',
            encryptedBytes,
            filename: fileName,
            contentType: mediaType,
          );
        } catch (e) {
          debugPrint("DEBUG_MEDIA: Fehler bei Medien-Verschlüsselung: $e");
          multipartFile = http.MultipartFile.fromBytes(
            'file',
            bytes,
            filename: fileName,
            contentType: mediaType,
          );
        }
      } else {
        multipartFile = http.MultipartFile.fromBytes(
          'file',
          bytes,
          filename: fileName,
          contentType: mediaType,
        );
      }

      if (mounted) {
        setState(() {
          _uploadProgress = 0.35;
          _uploadStatusText = tr('Wird hochgeladen... 0%', 'Uploading... 0%');
        });
      }

      debugPrint("DEBUG_MEDIA: Sende an PocketBase: room=${widget.roomId}, sender=$effectiveSender, type=${isVideo ? 'video' : 'image'}");
      try {
        final newRecord = await _uploadMessageRecord(
          serverUrl: widget.serverUrl,
          fields: {
            'room': widget.roomId,
            'type': isVideo ? 'video' : 'image',
            'sender': effectiveSender,
          },
          file: multipartFile,
          onProgress: (prog, sent, total) {
            if (mounted) {
              setState(() {
                _uploadProgress = 0.35 + (prog * 0.60);
                final percent = (prog * 100).toInt();
                final sentStr = (sent / (1024 * 1024)).toStringAsFixed(1);
                final totalStr = (total / (1024 * 1024)).toStringAsFixed(1);
                _uploadStatusText = tr('Wird hochgeladen... $percent% ($sentStr / $totalStr MB)', 'Uploading... $percent% ($sentStr / $totalStr MB)');
              });
            }
          },
        );

        String savedLocalPath = '';
        if (kIsWeb) {
          final mime = isVideo ? 'video/mp4' : 'image/jpeg';
          savedLocalPath = 'data:$mime;base64,${base64Encode(bytes)}';
        } else {
          final mediaDir = await ChatDatabaseHelper.getLocalMediaDirectory();
          final localSavedFile = File('$mediaDir/${newRecord.id}_$fileName');
          await localSavedFile.writeAsBytes(bytes);
          savedLocalPath = localSavedFile.path;
          if (isVideo) {
            VideoThumbnailHelper.generateAndCacheThumbnail(localSavedFile.path, customKey: localSavedFile.path);
            final fField = newRecord.getStringValue('file');
            if (fField.isNotEmpty) {
              final rUrl = _pb.files.getUrl(newRecord, fField).toString();
              VideoThumbnailHelper.generateAndCacheThumbnail(localSavedFile.path, customKey: rUrl);
            }
          }
        }

        final localMsg = LocalChatMessage(
          id: newRecord.id,
          roomId: widget.roomId,
          sender: effectiveSender,
          type: isVideo ? 'video' : 'image',
          text: '',
          fileLocalPath: savedLocalPath,
          created: newRecord.created.isNotEmpty ? newRecord.created : DateTime.now().toUtc().toIso8601String(),
          updated: newRecord.updated.isNotEmpty ? newRecord.updated : DateTime.now().toUtc().toIso8601String(),
          isMe: 1,
          isRead: 1,
        );
        await ChatDatabaseHelper.instance.insertOrUpdateMessage(localMsg);
        _loadMessages();

        if (mounted) {
          setState(() {
            _uploadProgress = 1.0;
            _uploadStatusText = tr('Erfolgreich hochgeladen!', 'Uploaded successfully!');
          });
        }

        debugPrint("DEBUG_MEDIA: Medium erfolgreich erstellt: id=${newRecord.id}");
        globalMessageStream.add(newRecord);
        mirrorOutgoingMessageToSyncRoom(
          targetRoomId: widget.roomId,
          originalMessageId: newRecord.id,
          type: isVideo ? 'video' : 'image',
          text: '',
          sender: effectiveSender,
          created: localMsg.created,
          mediaBytes: bytes,
          fileName: fileName,
        );
        try {
          await _pb.collection('messages').update(newRecord.id, body: {'updated': DateTime.now().toUtc().toIso8601String()});
          debugPrint("DEBUG_MEDIA: Broadcast touch erfolgreich gesendet.");
        } catch (e) {
          debugPrint("DEBUG_MEDIA: Broadcast touch warning: $e");
        }

        await Future.delayed(const Duration(milliseconds: 700));
        if (mounted) {
          setState(() { _isUploading = false; });
        }
      } catch (e) {
        debugPrint("DEBUG_MEDIA: Fehler beim Senden von Medium an PocketBase: $e");
        if (mounted) {
          setState(() { _isUploading = false; });
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(tr('Fehler beim Senden: $e', 'Error sending: $e'))),
          );
        }
      }
    } catch (e, stack) {
      debugPrint("DEBUG_MEDIA: Allgemeiner Fehler beim Auswählen/Senden von Medium: $e\n$stack");
      if (mounted) {
        setState(() { _isUploading = false; });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tr('Fehler bei Medienauswahl: $e', 'Error selecting media: $e'))),
        );
      }
    }
  }

  void _showMediaOptions() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (context) {
        final cs = Theme.of(context).colorScheme;
        final ac = context.adlosColors;
        return Container(
        decoration: BoxDecoration(
          color: cs.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 16),
                decoration: BoxDecoration(
                  color: cs.onSurface.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Row(
                children: [
                  Icon(Icons.attach_file_rounded, color: ac.accent, size: 22),
                  const SizedBox(width: 10),
                  Text(
                    tr('Anhang hinzufügen', 'Add attachment'),
                    style: TextStyle(
                      color: cs.onSurface,
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  Expanded(
                    child: _buildAttachmentGridItem(
                      icon: Icons.photo_library_rounded,
                      gradient: const [Color(0xFF0EA5E9), Color(0xFF06B6D4)],
                      label: tr('Foto', 'Photo'),
                      onTap: () {
                        Navigator.pop(context);
                        _pickAndSendMedia(ImageSource.gallery, false);
                      },
                    ),
                  ),
                  Expanded(
                    child: _buildAttachmentGridItem(
                      icon: Icons.video_library_rounded,
                      gradient: const [Color(0xFF10B981), Color(0xFF059669)],
                      label: 'Video',
                      onTap: () {
                        Navigator.pop(context);
                        _pickAndSendMedia(ImageSource.gallery, true);
                      },
                    ),
                  ),
                  Expanded(
                    child: _buildAttachmentGridItem(
                      icon: Icons.camera_alt_rounded,
                      gradient: const [Color(0xFF38BDF8), Color(0xFF0284C7)],
                      label: tr('Kamera', 'Camera'),
                      onTap: () {
                        Navigator.pop(context);
                        _pickAndSendMedia(ImageSource.camera, false);
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  Expanded(
                    child: _buildAttachmentGridItem(
                      icon: Icons.videocam_rounded,
                      gradient: const [Color(0xFF34D399), Color(0xFF0D9488)],
                      label: tr('Cam-Video', 'Cam Video'),
                      onTap: () {
                        Navigator.pop(context);
                        _pickAndSendMedia(ImageSource.camera, true);
                      },
                    ),
                  ),
                  Expanded(
                    child: _buildAttachmentGridItem(
                      icon: Icons.event_available_rounded,
                      gradient: const [Color(0xFF00B4D8), Color(0xFF10B981)],
                      label: tr('Aufgabe', 'Task'),
                      onTap: () {
                        Navigator.pop(context);
                        showDialog(
                          context: context,
                          builder: (context) => TaskAssignmentDialog(
                            roomId: widget.roomId,
                            roomName: widget.roomName,
                            serverUrl: widget.serverUrl,
                            roomKey: _roomKey,
                            pb: _pb,
                            currentContact: _localContact,
                          ),
                        );
                      },
                    ),
                  ),
                  Expanded(
                    child: _buildAttachmentGridItem(
                      icon: Icons.location_on_rounded,
                      gradient: const [Color(0xFFFF7043), Color(0xFFE64A19)],
                      label: tr('Standort', 'Location'),
                      onTap: () {
                        Navigator.pop(context);
                        _shareLocation();
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (DocumentScannerService.isSupported) ...[
                const SizedBox(height: 6),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    Expanded(
                      child: _buildAttachmentGridItem(
                        icon: Icons.document_scanner_rounded,
                        gradient: const [Color(0xFF6366F1), Color(0xFF4F46E5)],
                        label: tr('Dokument (PDF)', 'Scan PDF'),
                        onTap: () {
                          Navigator.pop(context);
                          _scanAndSendDocument();
                        },
                      ),
                    ),
                    const Expanded(child: SizedBox.shrink()),
                    const Expanded(child: SizedBox.shrink()),
                  ],
                ),
                const SizedBox(height: 12),
              ],
            ],
          ),
        ),
      );
      },
    );
  }

  Future<void> _scanAndSendDocument() async {
    try {
      final scanned = await DocumentScannerService.scanToPdf(
        pageLimit: 20,
        allowGallery: true,
      );
      if (scanned == null || !mounted) return;

      final pdfFile = File(scanned.path);
      if (!await pdfFile.exists()) return;
      final pdfBytes = await pdfFile.readAsBytes();
      if (pdfBytes.isEmpty) return;
      if (pdfBytes.length > _maxUploadBytes) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(tr('Datei ist zu groß (max. 90 MB).', 'File is too large (max. 90 MB).')),
              backgroundColor: Colors.redAccent,
            ),
          );
        }
        return;
      }

      final now = DateTime.now();
      final ts =
          '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}_${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}${now.second.toString().padLeft(2, '0')}';
      final displayFilename = 'Scan_$ts.pdf';

      if (_isSelfRoom) {
        if (mounted) {
          setState(() {
            _isUploading = true;
            _uploadProgress = 0.5;
            _uploadStatusText = tr('PDF wird lokal gespeichert...', 'Saving PDF locally...');
          });
        }
        final mediaDir = await ChatDatabaseHelper.getLocalMediaDirectory();
        final savedPdf = File('$mediaDir/$displayFilename');
        await savedPdf.writeAsBytes(pdfBytes);

        final localMsg = LocalChatMessage(
          id: 'self_${DateTime.now().millisecondsSinceEpoch}',
          roomId: widget.roomId,
          sender: myUsername.isNotEmpty ? myUsername : 'Du',
          type: 'file',
          text: displayFilename,
          fileLocalPath: savedPdf.path,
          created: DateTime.now().toUtc().toIso8601String(),
          updated: DateTime.now().toUtc().toIso8601String(),
          isMe: 1,
          isRead: 1,
        );
        await ChatDatabaseHelper.instance.insertOrUpdateMessage(localMsg);
        _loadMessages();
        if (mounted) {
          setState(() {
            _isUploading = false;
          });
        }
        mirrorOutgoingMessageToSyncRoom(
          targetRoomId: widget.roomId,
          originalMessageId: localMsg.id,
          type: 'file',
          text: displayFilename,
          sender: myUsername.isNotEmpty ? myUsername : 'Du',
          created: localMsg.created,
          mediaBytes: pdfBytes,
          fileName: displayFilename,
        );
        try {
          await pdfFile.delete();
        } catch (_) {}
        return;
      }

      if (mounted) {
        setState(() {
          _isUploading = true;
          _uploadProgress = 0.2;
          _uploadStatusText = tr('PDF wird verschlüsselt...', 'Encrypting PDF...');
        });
      }

      File? tempEncFile;
      http.MultipartFile multipartFile;
      String textField = displayFilename;

      if (_roomKey != null && _roomKey!.isNotEmpty) {
        final encryptedBytes = EncryptionHelper.encryptBytes(pdfBytes, _roomKey!);
        final tempDir = await getTemporaryDirectory();
        tempEncFile = File('${tempDir.path}/enc_$displayFilename');
        await tempEncFile.writeAsBytes(encryptedBytes);
        multipartFile = await http.MultipartFile.fromPath(
          'file',
          tempEncFile.path,
          filename: displayFilename,
          contentType: MediaType('application', 'pdf'),
        );
        textField = EncryptionHelper.encryptText(displayFilename, _roomKey!);
      } else {
        multipartFile = await http.MultipartFile.fromPath(
          'file',
          pdfFile.path,
          filename: displayFilename,
          contentType: MediaType('application', 'pdf'),
        );
      }

      try {
        final newRecord = await _uploadMessageRecord(
          serverUrl: widget.serverUrl,
          fields: {
            'room': widget.roomId,
            'type': 'file',
            'sender': myUsername,
            'text': textField,
          },
          file: multipartFile,
          onProgress: (prog, sent, total) {
            if (mounted) {
              setState(() {
                _uploadProgress = 0.2 + (prog * 0.75);
                final percent = (prog * 100).toInt();
                _uploadStatusText = tr(
                  'PDF wird hochgeladen... $percent%',
                  'Uploading PDF... $percent%',
                );
              });
            }
          },
        );

        final mediaDir = await ChatDatabaseHelper.getLocalMediaDirectory();
        final localSavedFile = File('$mediaDir/${newRecord.id}_$displayFilename');
        await localSavedFile.writeAsBytes(pdfBytes);

        final createdVal = newRecord.getStringValue('created');
        final updatedVal = newRecord.getStringValue('updated');
        final localMsg = LocalChatMessage(
          id: newRecord.id,
          roomId: widget.roomId,
          sender: myUsername,
          type: 'file',
          text: displayFilename,
          fileLocalPath: localSavedFile.path,
          created: createdVal.isNotEmpty
              ? createdVal
              : DateTime.now().toUtc().toIso8601String(),
          updated: updatedVal.isNotEmpty
              ? updatedVal
              : DateTime.now().toUtc().toIso8601String(),
          isMe: 1,
          isRead: 1,
        );
        await ChatDatabaseHelper.instance.insertOrUpdateMessage(localMsg);
        _loadMessages();
        globalMessageStream.add(newRecord);

        mirrorOutgoingMessageToSyncRoom(
          targetRoomId: widget.roomId,
          originalMessageId: newRecord.id,
          type: 'file',
          text: displayFilename,
          sender: myUsername,
          created: localMsg.created,
          mediaBytes: pdfBytes,
          fileName: displayFilename,
        );
      } finally {
        if (tempEncFile != null) {
          try {
            await tempEncFile.delete();
          } catch (_) {}
        }
        try {
          await pdfFile.delete();
        } catch (_) {}
        if (mounted) {
          setState(() {
            _isUploading = false;
            _uploadProgress = 0.0;
            _uploadStatusText = '';
          });
        }
      }
    } catch (e) {
      debugPrint('Fehler beim Dokumentenscan: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              tr('Dokumentenscan fehlgeschlagen: $e', 'Document scan failed: $e'),
            ),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
    }
  }

  Widget _buildAttachmentGridItem({
    required IconData icon,
    required List<Color> gradient,
    required String label,
    required VoidCallback onTap,
  }) {
    final ac = context.adlosColors;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6.0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: gradient,
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(16),
                boxShadow: [
                  BoxShadow(
                    color: gradient.first.withValues(alpha: 0.35),
                    blurRadius: 8,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: Icon(icon, color: Colors.white, size: 26),
            ),
            const SizedBox(height: 8),
            Text(
              label,
              style: TextStyle(
                color: ac.textSecondary,
                fontSize: 12,
                fontWeight: FontWeight.w500,
              ),
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }



  void _showPinConfigDialog() => showPinConfigDialog(context: context, roomId: widget.roomId);

  void _showRenameContactDialog() {
    showRenameContactDialog(
      context: context,
      roomId: _localContact?.id ?? widget.roomId,
      currentName: _localContact?.name ?? widget.roomName,
      onRenamed: (newName) async {
        final targetId = _localContact?.id ?? widget.roomId;
        await renameContact(targetId, newName);
        _loadLocalContact();
        setState(() {});
      },
    );
  }

  void _showAddContactsToGroupDialog(String groupKey) => showAddContactsToGroupDialog(
    context: context,
    roomId: widget.roomId,
    roomName: widget.roomName,
    groupKey: groupKey,
    serverUrl: widget.serverUrl,
    pb: _pb,
  );

  void _showSettings() {
    showChatSettingsModal(
      context: context,
      roomId: widget.roomId,
      roomName: widget.roomName,
      serverUrl: widget.serverUrl,
      isGroup: widget.isGroup,
      isSelfRoom: _isSelfRoom,
      isHomeAssistantRoom: _isHomeAssistantRoom,
      roomRecord: _roomRecord,
      localContact: _localContact,
      pb: _pb,
      onReloadContact: () {
        _loadLocalContact();
        setState(() {});
      },
      onReloadMessages: () {
        _loadRoomKey();
        _loadMessages();
      },
      onChatCleared: () async {
        if (_isBotRoom) {
          final botRooms = {
            widget.roomId,
            if (_localContact != null && _localContact!.id.isNotEmpty) _localContact!.id,
            if (_localContact != null && _localContact!.id.isNotEmpty && myContactId.isNotEmpty) ...[
              EncryptionHelper.deriveRoomId(myContactId, _localContact!.id),
              EncryptionHelper.deriveRoomIdAlt(myContactId, _localContact!.id),
            ],
            if (_isHomeAssistantRoom) ...[
              'homeassistant_bot',
              'home_assistant_local',
              '322590c86f38827',
              '2bca4626a423e82',
              'aa4abf373424cbc',
              'fa50f8b099bddfa',
              'e5912437fc4707e',
              '240f26a4c7ea1de',
              if (gHaContactId != null && gHaContactId!.isNotEmpty) gHaContactId!,
            ],
          }.where((r) => r.isNotEmpty).toList();

          final botSenders = {
            if (_localContact != null && _localContact!.name.isNotEmpty) _localContact!.name,
            widget.roomName,
            'Home Assistant',
          }.where((s) => s.isNotEmpty).toList();

          await ChatDatabaseHelper.instance.clearMessagesForRoomsAndSenders(
            botRooms,
            senders: botSenders,
          );
        } else {
          await ChatDatabaseHelper.instance.clearAllMessagesForRoom(widget.roomId);
        }
        if (mounted) {
          setState(() {
            messages.clear();
          });
        }
      },
      onExitChat: () {
        if (mounted) {
          Navigator.pop(context);
        }
      },
    );
  }



  Widget _buildLockScreen() {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final ac = context.adlosColors;
    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        title: const Text('PIN'),
        centerTitle: true,
        backgroundColor: Colors.transparent,
        elevation: 0,
        automaticallyImplyLeading: widget.showBackButton,
        leading: widget.showBackButton
            ? IconButton(
                icon: const Icon(Icons.arrow_back),
                onPressed: () => Navigator.pop(context),
              )
            : null,
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(32.0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: cs.primary.withValues(alpha: 0.15),
                  shape: BoxShape.circle,
                ),
                child: Icon(Icons.lock_outline, size: 48, color: ac.accent),
              ),
              const SizedBox(height: 24),
              Text(
                tr('PIN eingeben', 'Enter PIN'),
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: cs.onSurface),
              ),
              const SizedBox(height: 24),
              SizedBox(
                width: 200,
                child: TextField(
                  controller: _pinInputController,
                  obscureText: true,
                  keyboardType: TextInputType.number,
                  maxLength: 4,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 24, letterSpacing: 16, color: cs.onSurface),
                  decoration: const InputDecoration(
                    border: OutlineInputBorder(),
                    counterText: '',
                  ),
                  onChanged: (val) async {
                    if (val.length == 4) {
                      final prefs = await SharedPreferences.getInstance();
                      final correctPin = prefs.getString('room_pin_${widget.roomId}') ?? '';
                      final deletePin = prefs.getString('room_delete_pin_${widget.roomId}') ?? '';

                      if (val == correctPin) {
                        setState(() {
                          _isUnlocked = true;
                        });
                      } else if (deletePin.isNotEmpty && val == deletePin) {
                        // 1. Remove from contacts
                        final contacts = await getContacts();
                        contacts.removeWhere((c) => (widget.isGroup ? c.id == widget.roomId : EncryptionHelper.deriveRoomId(myContactId, c.id) == widget.roomId || c.id == widget.roomId));
                        await saveContacts(contacts);

                        // 2. Remove from active chats
                        final activeChats = prefs.getStringList('active_chats') ?? [];
                        activeChats.removeWhere((id) => (widget.isGroup ? id == widget.roomId : EncryptionHelper.deriveRoomId(myContactId, id) == widget.roomId || id == widget.roomId));
                        await prefs.setStringList('active_chats', activeChats);

                        // 3. Remove from my_rooms
                        List<String> mySavedRoomIds = prefs.getStringList('my_rooms') ?? [];
                        mySavedRoomIds.remove(widget.roomId);
                        await prefs.setStringList('my_rooms', mySavedRoomIds);

                        // 4. Remove room keys & pins
                        await prefs.remove('room_pin_${widget.roomId}');
                        await prefs.remove('room_delete_pin_${widget.roomId}');
                        await EncryptionHelper.clearRoomKeys([widget.roomId]);

                        // 5. If home assistant room, remove HA messages
                        if (widget.roomId == 'homeassistant_bot') {
                          await prefs.remove('ha_chat_messages_homeassistant_bot');
                        }

                        // 6. Sync vault
                        syncCloudVault();

                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text(tr('Chat wurde vom Gerät gelöscht.', 'Chat was deleted from the device.'))),
                          );
                          Navigator.pop(context, true);
                        }
                      } else {
                        _pinInputController.clear();
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(tr('Falsche PIN', 'Wrong PIN')),
                              backgroundColor: Colors.redAccent,
                              duration: const Duration(seconds: 2),
                            ),
                          );
                        }
                      }
                    }
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _startCall({required bool isVideo}) async {
    final manager = WebRTCCallManager();
    final ok = await manager.startCall(
      roomId: widget.roomId,
      targetServerUrl: widget.serverUrl,
      peerName: widget.roomName,
      isVideo: isVideo,
    );
    if (!ok) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tr('Konnte Anruf nicht starten (Berechtigung verweigert oder Fehler)', 'Could not start call (permission denied or error)'))),
        );
      }
      return;
    }
    if (!mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (context) => CallScreen(
          isCaller: true,
          isVideo: isVideo,
          peerName: widget.roomName,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_isUnlocked) {
      return _buildLockScreen();
    }
    final cs = Theme.of(context).colorScheme;
    final ac = context.adlosColors;
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: widget.showBackButton,
        title: InkWell(
          onTap: () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (context) => MediaGalleryScreen(
                  roomId: widget.roomId,
                  roomName: widget.roomName,
                  serverUrl: widget.serverUrl,
                  roomKey: _roomKey,
                ),
              ),
            );
          },
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8.0, vertical: 4.0),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_roomRecord != null && _roomRecord!.getStringValue('icon').isNotEmpty)
                  CircleAvatar(
                    radius: 16,
                    backgroundImage: NetworkImage(_pb.files.getUrl(_roomRecord!, _roomRecord!.getStringValue('icon')).toString()),
                  )
                else if (_localContact != null && getAvatarProvider(_localContact!) != null)
                  CircleAvatar(
                    radius: 16,
                    backgroundImage: getAvatarProvider(_localContact!),
                  )
                else
                  CircleAvatar(
                    radius: 16,
                    backgroundColor: _isSelfRoom
                        ? ac.accent.withValues(alpha: 0.2)
                        : (widget.isGroup ? ac.success.withValues(alpha: 0.2) : ac.accentSoft.withValues(alpha: 0.15)),
                    child: Icon(
                      _isSelfRoom
                          ? Icons.bookmark_rounded
                          : (widget.isGroup ? Icons.group_outlined : Icons.person_outline),
                      size: 18,
                      color: _isSelfRoom
                          ? ac.accent
                          : (widget.isGroup ? ac.success : ac.accentSoft),
                    ),
                  ),
                const SizedBox(width: 12),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(widget.roomName, style: TextStyle(fontSize: 18, color: cs.onSurface)),
                    if (_isSelfRoom)
                      Text(tr('Notizen an mich', 'Notes to self'), style: TextStyle(fontSize: 11, color: ac.textFaint)),
                  ],
                ),
              ],
            ),
          ),
        ),
        actions: [
          if (!widget.isGroup && !_isSelfRoom && !_isHomeAssistantRoom) ...[
            IconButton(
              icon: Icon(Icons.phone_rounded, color: ac.accent),
              tooltip: tr('Sprachanruf', 'Voice call'),
              onPressed: () => _startCall(isVideo: false),
            ),
            IconButton(
              icon: Icon(Icons.videocam_rounded, color: ac.accent),
              tooltip: tr('Videoanruf', 'Video call'),
              onPressed: () => _startCall(isVideo: true),
            ),
          ],
          if (widget.isGroup)
            IconButton(
              icon: const Icon(Icons.person_add_alt_1),
              tooltip: tr('Kontakte zur Gruppe hinzufügen', 'Add contacts to group'),
              onPressed: () => _showAddContactsToGroupDialog(_roomKey ?? ''),
            ),
          IconButton(
            icon: const Icon(Icons.settings),
            onPressed: _showSettings,
          )
        ],
      ),
      body: Column(
        children: [
          if (widget.isGroup && _hasDropBot && !_isGeneralWorkRoom && _timeTrackingEnabled)
            TimeTrackingBar(
              roomId: widget.roomId,
              roomName: widget.roomName,
              employeeName: myUsername.isNotEmpty ? myUsername : 'Mitarbeiter',
              isGroupCreator: _localContact != null &&
                  _localContact!.creatorId.isNotEmpty &&
                  _localContact!.creatorId == myContactId,
              onSendTimeEvent: (cmd) => _sendSilentTimeEvent(cmd),
              onSendCommand: (cmd) => _sendMessagePayload(cmd),
              onCompleteOrder: widget.isGroup ? _closeCompletedOrderLocally : null,
            ),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.all(16),
              reverse: true,
              itemCount: messages.length,
              itemBuilder: (context, index) {
                final message = messages[index];
                final type = message.getStringValue('type');

                if (type == 'time_event' || type == 'web_login' || type == 'work_schedule') {
                  return const SizedBox.shrink();
                }

                if (type == 'handshake') {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12.0),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.lock, size: 14, color: ac.textFaint),
                          const SizedBox(width: 6),
                          Text(
                            tr('Sicherer Chat gestartet', 'Secure chat started'),
                            style: TextStyle(color: ac.textFaint, fontSize: 13, fontStyle: FontStyle.italic),
                          ),
                        ],
                      ),
                    ),
                  );
                }

                String text = message.getStringValue('text');
                final sender = message.getStringValue('sender');
                final isHa = _isHomeAssistantRoom || 
                             sender == 'Home Assistant' || 
                             sender.toLowerCase().contains('home assistant') ||
                             sender.toLowerCase().contains('assistant') ||
                             sender.toLowerCase().contains('bot');

                if (text.isNotEmpty && type != 'missed_call' && type != 'call_event') {
                  final keyToUse = _roomKey;
                  text = EncryptionHelper.decryptText(
                    text,
                    keyToUse,
                    roomId: isHa ? 'homeassistant_bot' : widget.roomId,
                    contactId: myContactId,
                  );
                }

                if (type == 'translated_text' &&
                    TranslatedMessagePayload.shouldHideForLanguage(text, appLanguageNotifier.value)) {
                  return const SizedBox.shrink();
                }

                if (isHa && type != 'task' && type != 'group_invite' && text.trim().startsWith('{') && text.trim().endsWith('}')) {
                  try {
                    final parsed = jsonDecode(text.trim());
                    final haText = _extractTextFromHaJson(parsed);
                    if (haText.isNotEmpty) {
                      text = haText;
                    }
                  } catch (_) {}
                }
                bool isMe;
                if (_isHomeAssistantRoom) {
                  final senderLower = sender.toLowerCase().trim();
                  final isHaSender = senderLower.isEmpty || 
                                     senderLower.contains('home') || 
                                     senderLower.contains('assistant') || 
                                     senderLower.contains('bot') || 
                                     senderLower == 'ha';
                  isMe = !isHaSender;
                } else {
                  isMe = isMeSender(sender) || sender == 'Du' || (myUsername.isEmpty && sender != 'Home Assistant');
                }

                final createdStr = message.created;
                final updatedStr = message.updated;
                final createdDate = DateTime.tryParse(createdStr)?.toLocal();
                final updatedDate = DateTime.tryParse(updatedStr)?.toLocal();
                String timeText = '';
                if (createdDate != null) {
                  timeText = ' • ${createdDate.day.toString().padLeft(2, '0')}.${createdDate.month.toString().padLeft(2, '0')}. ${createdDate.hour.toString().padLeft(2, '0')}:${createdDate.minute.toString().padLeft(2, '0')}';
                }
                final isEdited = createdDate != null && updatedDate != null && updatedDate.difference(createdDate).inSeconds > 1;
                if (isEdited) {
                  timeText += tr(' (bearbeitet)', ' (edited)');
                }

                String fileUrl = '';
                final fileLocalPath = message.getStringValue('file_local_path');
                final fileField = message.getStringValue('file');
                if (fileLocalPath.isNotEmpty) {
                  if (fileLocalPath.startsWith('data:') || fileLocalPath.startsWith('http://') || fileLocalPath.startsWith('https://') || (!kIsWeb && File(fileLocalPath).existsSync())) {
                    fileUrl = fileLocalPath;
                  }
                }
                if (fileUrl.isEmpty && fileField.isNotEmpty) {
                  if (fileField.startsWith('data:') || fileField.startsWith('http://') || fileField.startsWith('https://') || (!kIsWeb && File(fileField).existsSync())) {
                    fileUrl = fileField;
                  } else if (!fileField.startsWith('/')) {
                    fileUrl = _pb.files.getUrl(message, fileField).toString();
                  }
                }

                return ChatMessageBubble(
                  message: message,
                  text: text,
                  type: type,
                  sender: sender,
                  isMe: isMe,
                  timeText: timeText,
                  roomKey: _roomKey,
                  roomId: widget.roomId,
                  serverUrl: widget.serverUrl,
                  isHomeAssistantRoom: _isHomeAssistantRoom,
                  pb: _pb,
                  onLongPress: () => _showMessageOptions(message, text, type: type, fileUrl: fileUrl),
                  onStartCall: (isVideo) => _startCall(isVideo: isVideo),
                  onPlayVideo: (fileUrl) => _playEncryptedVideo(fileUrl),
                  onOpenFile: (fileUrl, fileName) => _openEncryptedFile(fileUrl, fileName),
                  onResetEncryptionKey: _resetKeysAndRescanQr,
                );
              },
            ),
          ),
          if (_shouldShowSlashOverlay)
            SlashCommandOverlay(
              query: _messageController.text,
              isGeneralRoom: _isGeneralWorkRoom,
              onSelect: _onSelectSlashCommand,
            ),
          ChatInputBar(
            controller: _messageController,
            isRecording: _isRecording,
            isBotRoom: _isBotRoom,
            enableSlashCommands: _supportsWorkSlashCommands,
            onToggleSlashMenu: _supportsWorkSlashCommands ? _toggleSlashMenu : null,
            isEditing: _editingMessage != null,
            onCancelEdit: () {
              setState(() {
                _editingMessage = null;
                _messageController.clear();
              });
            },
            isUploading: _isUploading,
            uploadProgress: _uploadProgress,
            uploadStatusText: _uploadStatusText,
            onAttach: _showMediaOptions,
            onToggleRecord: _toggleRecording,
            onSend: _sendTextMessage,
          ),
        ],
      ),
    );
  }
}

