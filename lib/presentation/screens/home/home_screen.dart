import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:image/image.dart' as img;
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import 'package:pocketbase/pocketbase.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
import '../../../core/navigation/navigation_service.dart';
import '../../../core/services/background_message_service.dart';
import '../../../core/crypto/encryption_helper.dart';
import '../../../core/services/audio_autoplay_service.dart';
import '../../../core/l10n/app_localizations.dart';
import '../../../core/services/time_tracking_service.dart';
import '../../../data/datasources/local/database_helper.dart';
import '../../../core/webrtc/webrtc_call_manager.dart';
import '../call/call_screen.dart';
import '../../../core/network/http_factory/http_factory.dart';
import '../../widgets/adlos_logo.dart';
import '../../dialogs/my_qr_dialog.dart';
import '../../dialogs/export_account_dialog.dart';
import '../../dialogs/bot_setup_dialog.dart';
import '../../dialogs/create_group_dialog.dart';
import '../../dialogs/settings_dialog.dart';
import '../scanner/qr_scanner_screen.dart';
import '../chat/chat_room_screen.dart';
import '../auth/app_lock_screen.dart';
import '../auth/username_screen.dart';

// Helper aliases for backwards compatibility
bool _matchesLocalRecipient(dynamic payload, String myId, String myName) =>
    HomeAssistantService.matchesLocalRecipient(payload, myId, myName);
String _extractTextFromHaJson(dynamic item) => extractTextFromHaJson(item);
String _extractMediaFromHaJson(dynamic item) => extractMediaFromHaJson(item);
bool _isMediaOrCrypticString(String s) => isMediaOrCrypticString(s);
Future<String> _downloadAndSaveMediaFile(
  String rawMedia, {
  String? roomId,
  String? recordId,
  String? roomKey,
}) =>
    HomeAssistantService.downloadAndSaveMediaFile(
      rawMedia,
      roomId: roomId,
      recordId: recordId,
      roomKey: roomKey,
    );
Future<String?> _pickAvatarAsBase64({ImageSource source = ImageSource.gallery}) =>
    ContactRepository.pickAvatarAsBase64(source: source);
Future<void> _showBotSetupModal(
  BuildContext context,
  BotScanResult scanResult, {
  Function(String url)? onComplete,
}) => showBotSetupModal(context, scanResult, onComplete: onComplete);

// --- HOMESCREEN ---
class HomeScreen extends StatefulWidget {
  final void Function(String roomId, String roomName, String chatServerUrl, {bool isGroup, bool isSelf})? onSelectRoom;
  final String? selectedRoomId;

  const HomeScreen({
    super.key,
    this.onSelectRoom,
    this.selectedRoomId,
  });

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  List<RecordModel> rooms = [];
  Map<String, int> unreadCounts = {};

  List<Contact> _contacts = [];
  List<String> _activeChatContactIds = [];
  final Map<String, Future<void> Function()> _activeSubscriptions = {};
  final Set<String> _notifiedMessageIds = {};
  StreamSubscription? _roomStreamSubscription;
  Timer? _handshakePollTimer;

  Future<void> _loadContactsAndChats() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final savedMyId = prefs.getString('my_contact_id');
    if (savedMyId != null && savedMyId.trim().isNotEmpty) {
      myContactId = savedMyId.trim();
    }
    final savedMyName = prefs.getString('username');
    if (savedMyName != null && savedMyName.trim().isNotEmpty) {
      myUsername = savedMyName.trim();
    }

    final list = await getContacts();
    final activeIds = prefs.getStringList('active_chats') ?? [];
    if (myContactId.isNotEmpty && !activeIds.contains(myContactId)) {
      activeIds.insert(0, myContactId);
    }

    final savedHaId = prefs.getString('ha_contact_id');
    if (savedHaId != null && savedHaId.isNotEmpty && !list.any((c) => c.id == savedHaId)) {
      final isHaDeleted = prefs.getBool('ha_bot_deleted') ?? false;
      if (!isHaDeleted || activeIds.contains(savedHaId)) {
        final haContact = Contact(
          id: savedHaId,
          name: 'Home Assistant',
          serverUrl: serverUrl,
          isBot: true,
        );
        list.add(haContact);
        await addContact(haContact.id, haContact.name, haContact.serverUrl, isBot: true);
      }
    }
    
    // Purge non-existent contact IDs (e.g. phantom bot IDs from past sessions) and group-only connectors
    final initialLength = activeIds.length;
    final contactIds = list.map((c) => c.id).toSet();
    final groupOnlyIds = list.where((c) => c.isGroupOnly).map((c) => c.id).toSet();
    activeIds.removeWhere((id) =>
        groupOnlyIds.contains(id) ||
        (!contactIds.contains(id) && !list.any((c) => c.isGroup && c.id == id)));

    bool activeChanged = activeIds.length != initialLength;
    for (final c in list) {
      if (c.isGroupOnly) continue;
      if (!activeIds.contains(c.id)) {
        activeIds.add(c.id);
        activeChanged = true;
      }
    }
    if (activeChanged || (myContactId.isNotEmpty && !activeIds.contains(myContactId))) {
      await prefs.setStringList('active_chats', activeIds);
    }
    
    setState(() {
      _contacts = list..sort((a, b) {
        if (a.isSelf) return -1;
        if (b.isSelf) return 1;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
      _activeChatContactIds = activeIds;
    });
    _loadUnreadCounts();
  }

  void _startChatWithContact(Contact contact) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final savedMyId = prefs.getString('my_contact_id');
    if (savedMyId != null && savedMyId.trim().isNotEmpty) {
      myContactId = savedMyId.trim();
    }
    final activeIds = prefs.getStringList('active_chats') ?? [];
    if (!activeIds.contains(contact.id)) {
      activeIds.add(contact.id);
      await prefs.setStringList('active_chats', activeIds);
    }
    
    final isHa = isHomeAssistantContact(contact);
    final derivedRoomId = (isHa || contact.isGroup) 
        ? contact.id 
        : (contact.isSelf ? 'self_$myContactId' : EncryptionHelper.deriveRoomId(myContactId, contact.id));
    
    if (mounted) {
      _loadContactsAndChats();
      _openRoom(derivedRoomId, contact.name, contact.serverUrl, isGroup: contact.isGroup, isSelf: contact.isSelf);
    }
  }

  void _loadUnreadCounts() async {
    final Map<String, int> newCounts = {};
    for (final contact in _contacts) {
      if (contact.isBot || isHomeAssistantContact(contact)) {
        final derivedRoom = (myContactId.isNotEmpty && contact.id.isNotEmpty) 
            ? EncryptionHelper.deriveRoomId(myContactId, contact.id) 
            : '';
        final botRooms = {
          contact.id,
          if (derivedRoom.isNotEmpty) derivedRoom,
          if (isHomeAssistantContact(contact)) ...[
            'homeassistant_bot',
            'home_assistant_local',
            '322590c86f38827',
            '2bca4626a423e82',
            'aa4abf373424cbc',
          ],
        }.toList();
        final botSenders = {
          contact.name,
          'Home Assistant',
        }.toList();
        final count = await ChatDatabaseHelper.instance.getUnreadCountForRoomsAndSenders(
          botRooms,
          senders: botSenders,
        );
        newCounts[contact.id] = count;
        if (derivedRoom.isNotEmpty) newCounts[derivedRoom] = count;
        if (contact.isBot) newCounts[contact.id] = count;
        newCounts['homeassistant_bot'] = count;
      } else {
        final roomId = contact.isGroup 
            ? contact.id 
            : (contact.isSelf ? 'self_$myContactId' : EncryptionHelper.deriveRoomId(myContactId, contact.id));
        final count = await ChatDatabaseHelper.instance.getUnreadCount(roomId);
        newCounts[contact.id] = count;
        newCounts[roomId] = count;
      }
    }
    if (mounted) {
      setState(() {
        unreadCounts = newCounts;
      });
    }
  }

  Timer? _globalHaPollingTimer;
  Timer? _unreadPollTimer;
  Timer? _pendingMessagesPollTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initPocketBaseConnection();
    _loadUnreadCounts();
    _pendingMessagesPollTimer = Timer.periodic(const Duration(seconds: 8), (_) {
      _fetchAndBurnPendingMessages();
    });
    _unreadPollTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      _loadUnreadCounts();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pendingMessagesPollTimer?.cancel();
    _handshakePollTimer?.cancel();
    _unreadPollTimer?.cancel();
    _globalHaPollingTimer?.cancel();
    _roomStreamSubscription?.cancel();
    _closePocketBaseConnection();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      isAppInForeground = true;
      debugPrint("App wieder im Vordergrund. Aktualisiere Verbindung & Relay...");
      _initPocketBaseConnection();
      _fetchAndBurnPendingMessages();
      _startGlobalHomeAssistantListener();
    } else if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden || state == AppLifecycleState.inactive) {
      isAppInForeground = false;
      debugPrint("App im Hintergrund (State: $state). Benachrichtigungen aktiv.");
    }
  }

  void _startGlobalHomeAssistantListener() async {
    _globalHaPollingTimer?.cancel();
    final prefs = await SharedPreferences.getInstance();
    final haUrl = (prefs.getString('ha_url') ?? '').trim();
    final haToken = (prefs.getString('ha_token') ?? '').trim();
    final haWebhookId = (prefs.getString('ha_webhook_id') ?? haToken).trim();

    if (haUrl.isEmpty || haWebhookId.isEmpty) return;

    // Fetch backlog immediately on launch / resume
    await fetchHomeAssistantBacklog(
      haUrl: haUrl,
      haToken: haToken,
      haWebhookId: haWebhookId,
      markAsRead: false,
    );
    if (mounted) {
      _loadContactsAndChats();
      _loadUnreadCounts();
    }

    // Periodic poll every 15 seconds
    _globalHaPollingTimer = Timer.periodic(const Duration(seconds: 15), (_) async {
      final p = await SharedPreferences.getInstance();
      final u = (p.getString('ha_url') ?? '').trim();
      final t = (p.getString('ha_token') ?? '').trim();
      final w = (p.getString('ha_webhook_id') ?? t).trim();
      if (u.isEmpty || w.isEmpty) return;

      await fetchHomeAssistantBacklog(
        haUrl: u,
        haToken: t,
        haWebhookId: w,
        markAsRead: false,
      );
      if (mounted) {
        _loadContactsAndChats();
        _loadUnreadCounts();
      }
    });
  }

  void _initPocketBaseConnection() async {
    await _loadContactsAndChats();
    await _fetchAndBurnPendingMessages();
    await _closePocketBaseConnection();
    _startGlobalHomeAssistantListener();

    try {
      await _startGlobalMessageListener();
      
      await _roomStreamSubscription?.cancel();
      _roomStreamSubscription = globalRoomStream.stream.listen((_) {
        _loadContactsAndChats();
        _loadUnreadCounts();
      });
    } catch (e) {
      debugPrint("PocketBase Abo-Fehler: $e");
    }
  }

  bool _isCheckingPendingMessages = false;

  Future<void> _fetchAndBurnPendingMessages() async {
    if (myContactId.isEmpty || _isCheckingPendingMessages) return;
    _isCheckingPendingMessages = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final curContactId = (prefs.getString('my_contact_id') ?? myContactId).trim();
      if (curContactId.isEmpty) return;

      final contacts = _contacts.isNotEmpty ? _contacts : await getContacts();
      final Set<String> uniqueServers = { serverUrl };
      final Set<String> myRooms = { 'sync_$curContactId' };

      for (final contact in contacts) {
        if (contact.serverUrl.isNotEmpty) {
          uniqueServers.add(contact.serverUrl);
        }
        if (contact.isSelf) continue;
        myRooms.add(contact.id);
        myRooms.add(EncryptionHelper.deriveRoomId(curContactId, contact.id));
        myRooms.add(EncryptionHelper.deriveRoomIdAlt(curContactId, contact.id));
        if (myUsername.isNotEmpty) {
          myRooms.add(EncryptionHelper.deriveRoomId(myUsername, contact.id));
          myRooms.add(EncryptionHelper.deriveRoomIdAlt(myUsername, contact.id));
        }
      }
      final savedHaId = (gHaContactId ?? prefs.getString('ha_contact_id') ?? '').trim();
      if (savedHaId.isNotEmpty) {
        myRooms.add(savedHaId);
        myRooms.add(EncryptionHelper.deriveRoomId(curContactId, savedHaId));
        myRooms.add(EncryptionHelper.deriveRoomIdAlt(curContactId, savedHaId));
      }

      // Build compact PocketBase filter chunks (max 8 clauses per query) to avoid URL/filter limits
      final allClauses = <String>[
        ...myRooms
            .where((r) => r.isNotEmpty && !r.contains('"') && !r.contains("'"))
            .map((r) => 'room = "$r"'),
        'type = "handshake"',
        'type = "server_migration"',
        'type = "call_offer"',
      ];

      final List<String> filterChunks = [];
      const int chunkSize = 8;
      for (int i = 0; i < allClauses.length; i += chunkSize) {
        final end = (i + chunkSize < allClauses.length) ? i + chunkSize : allClauses.length;
        filterChunks.add(allClauses.sublist(i, end).join(' || '));
      }

      for (final sUrl in uniqueServers) {
        if (sUrl.trim().isEmpty) continue;
        final client = PocketBaseManager.getClient(sUrl);
        for (final filterQuery in filterChunks) {
          try {
            final result = await client.collection('messages').getList(
              page: 1,
              perPage: 50,
              sort: '-created',
              filter: filterQuery,
            );
            for (final record in result.items) {
              await processAndBurnIncomingRecord(client, record);
            }
          } catch (e) {
            debugPrint("Fehler beim Abrufen ausstehender Nachrichten von $sUrl: $e");
          }
        }
      }
      _loadUnreadCounts();
    } finally {
      _isCheckingPendingMessages = false;
    }
  }

  BuildContext? _activeIncomingCallDialogContext;

  Future<void> processAndBurnIncomingRecord(PocketBase client, RecordModel record) async {
    final recordId = record.id;
    final prefs = await SharedPreferences.getInstance();
    final curContactId = (prefs.getString('my_contact_id') ?? myContactId).trim();
    final incomingRoomId = record.getStringValue('room');
    final sender = record.getStringValue('sender');
    final msgType = record.getStringValue('type');

    final isMe = isMeSender(sender, prefs);

    // Silent control events (time tracking & web login) are consumed by adlos-drop directly.
    if (msgType == 'time_event' || msgType == 'web_login') {
      return;
    }

    // 1. Handshake
    if (msgType == 'handshake') {
      if (await isHandshakeProcessed(recordId)) {
        if (!isMe) {
          try { await client.collection('messages').delete(recordId); } catch (_) {}
        }
        return;
      }
      try {
        final payloadText = record.getStringValue('text');
        final payload = jsonDecode(payloadText);
        if (payload['type'] == 'handshake') {
          final senderId = payload['sender_id']?.toString() ?? '';
          final senderName = payload['sender_name']?.toString() ?? '';
          final proposedServer = payload['server_url']?.toString() ?? serverUrl;
          final roomKey = payload['room_key']?.toString() ?? '';
          if (senderId.isNotEmpty && senderName.isNotEmpty && roomKey.isNotEmpty) {
            if (senderId != curContactId) {
              final expectedRoomId = EncryptionHelper.deriveRoomId(curContactId, senderId);
              if (incomingRoomId == expectedRoomId) {
                await addContact(senderId, senderName, proposedServer);
                await EncryptionHelper.saveRoomKey(incomingRoomId, roomKey);
                
                final activeIds = prefs.getStringList('active_chats') ?? [];
                if (!activeIds.contains(senderId)) {
                  activeIds.add(senderId);
                  await prefs.setStringList('active_chats', activeIds);
                }

                await markHandshakeProcessed(recordId);
                try {
                  await client.collection('messages').delete(recordId);
                } catch (_) {}

                await broadcastSyncData(includeHistory: false);

                _loadContactsAndChats();
                globalRoomStream.add(record);
              }
            } else {
              await markHandshakeProcessed(recordId);
            }
          }
        }
      } catch (err) {
        debugPrint("Error parsing handshake message: $err");
      }
      return;
    }

    // 1b. Server Migration Event (Zero-Disruption Migration)
    if (msgType == 'server_migration') {
      try {
        final key = await EncryptionHelper.getRoomKey(incomingRoomId) ?? '';
        final encryptedText = record.getStringValue('text');
        final decrypted = (key.isNotEmpty)
            ? EncryptionHelper.decryptText(encryptedText, key, roomId: incomingRoomId)
            : encryptedText;
        final payload = jsonDecode(decrypted);
        if (payload is Map<String, dynamic>) {
          final migratingContactId = payload['contact_id']?.toString() ?? payload['sender_id']?.toString() ?? '';
          final newServerUrl = payload['new_server_url']?.toString() ?? '';
          if (migratingContactId.isNotEmpty && newServerUrl.isNotEmpty && migratingContactId != curContactId) {
            final updated = await updateContactServerUrl(migratingContactId, newServerUrl);
            if (updated) {
              debugPrint("Server migration applied for contact $migratingContactId: $newServerUrl");
              _subscribeSingleServer(newServerUrl);
              _loadContactsAndChats();
              globalRoomStream.add(record);
            }
          }
        }
      } catch (err) {
        debugPrint("Error processing server_migration: $err");
      }
      if (!isMe) {
        try {
          await client.collection('messages').delete(recordId);
        } catch (_) {}
      }
      return;
    }

    // 2. Avatar Updates
    if (msgType == 'avatar_update' || msgType == 'group_avatar_update') {
      final key = await EncryptionHelper.getRoomKey(incomingRoomId);
      String? avatarBase64;
      final fileField = record.getStringValue('file');
      if (fileField.isNotEmpty) {
        try {
          final fileUrl = client.files.getUrl(record, fileField).toString();
          final resp = await http.get(Uri.parse(fileUrl));
          if (resp.statusCode == 200) {
            final decryptedBytes = (key.isNotEmpty) ? EncryptionHelper.decryptBytes(resp.bodyBytes, key) : resp.bodyBytes;
            avatarBase64 = base64Encode(decryptedBytes);
          }
        } catch (err) {
          debugPrint("Error downloading avatar: $err");
        }
      }

      final encryptedText = record.getStringValue('text');
      try {
        final decrypted = (key.isNotEmpty) ? EncryptionHelper.decryptText(encryptedText, key, roomId: incomingRoomId) : encryptedText;
        final parsed = jsonDecode(decrypted);
        if (parsed is Map<String, dynamic>) {
          final contacts = await getContacts();
          if (msgType == 'avatar_update') {
            final contactId = parsed['contact_id']?.toString() ?? '';
            avatarBase64 ??= parsed['avatar_base64']?.toString();
            if (contactId.isNotEmpty && avatarBase64 != null && avatarBase64.isNotEmpty) {
              final cIdx = contacts.indexWhere((c) => c.id == contactId);
              if (cIdx >= 0) {
                contacts[cIdx] = Contact(
                  id: contacts[cIdx].id,
                  name: contacts[cIdx].name,
                  serverUrl: contacts[cIdx].serverUrl,
                  isGroup: contacts[cIdx].isGroup,
                  avatarBase64: avatarBase64,
                  creatorId: contacts[cIdx].creatorId,
                );
                await saveContacts(contacts);
                _loadContactsAndChats();
                globalRoomStream.add(record);
              }
            }
          } else {
            final groupId = parsed['group_id']?.toString() ?? incomingRoomId;
            avatarBase64 ??= parsed['group_photo']?.toString();
            if (groupId.isNotEmpty && avatarBase64 != null && avatarBase64.isNotEmpty) {
              final cIdx = contacts.indexWhere((c) => c.id == groupId);
              if (cIdx >= 0) {
                contacts[cIdx] = Contact(
                  id: contacts[cIdx].id,
                  name: contacts[cIdx].name,
                  serverUrl: contacts[cIdx].serverUrl,
                  isGroup: true,
                  avatarBase64: avatarBase64,
                  creatorId: contacts[cIdx].creatorId,
                );
                await saveContacts(contacts);
                _loadContactsAndChats();
                globalRoomStream.add(record);
              }
            }
          }
        }
      } catch (_) {}

      if (!isMe) {
        if (msgType == 'group_avatar_update' || incomingRoomId.startsWith('g_')) {
          try {
            final createdTime = DateTime.tryParse(record.created)?.toUtc();
            if (createdTime != null && DateTime.now().toUtc().difference(createdTime).inHours >= 24) {
              await client.collection('messages').delete(recordId);
            }
          } catch (_) {}
        } else {
          try {
            await client.collection('messages').delete(recordId);
          } catch (_) {}
        }
      }
      return;
    }

    // 3. Vault Sync
    if (msgType == 'vault_sync') {
      if (!isMe) {
        try { await client.collection('messages').delete(recordId); } catch (_) {}
      }
      return;
    }

    // 4. Contact Removed / Chat Cleared / Group Dissolved
    if (msgType == 'contact_removed') {
      final contacts = await getContacts();
      contacts.removeWhere((c) => (c.isGroup ? c.id == incomingRoomId : EncryptionHelper.deriveRoomId(curContactId, c.id) == incomingRoomId));
      await saveContacts(contacts);

      final activeIds = prefs.getStringList('active_chats') ?? [];
      activeIds.removeWhere((id) => (EncryptionHelper.deriveRoomId(curContactId, id) == incomingRoomId || id == incomingRoomId));
      await prefs.setStringList('active_chats', activeIds);
      await ChatDatabaseHelper.instance.clearAllMessagesForRoom(incomingRoomId);
      _loadContactsAndChats();
      globalRoomStream.add(record);
      if (!isMe) {
        try { await client.collection('messages').delete(recordId); } catch (_) {}
      }
      return;
    }

    if (msgType == 'chat_cleared') {
      final activeIds = prefs.getStringList('active_chats') ?? [];
      activeIds.remove(incomingRoomId);
      await prefs.setStringList('active_chats', activeIds);
      await ChatDatabaseHelper.instance.clearAllMessagesForRoom(incomingRoomId);
      _loadContactsAndChats();
      globalRoomStream.add(record);
      if (!isMe) {
        try { await client.collection('messages').delete(recordId); } catch (_) {}
      }
      return;
    }

    if (msgType == 'group_dissolved') {
      final contacts = await getContacts();
      contacts.removeWhere((c) => c.id == incomingRoomId);
      await saveContacts(contacts);
      final activeIds = prefs.getStringList('active_chats') ?? [];
      activeIds.remove(incomingRoomId);
      await prefs.setStringList('active_chats', activeIds);
      await ChatDatabaseHelper.instance.clearAllMessagesForRoom(incomingRoomId);
      _loadContactsAndChats();
      globalRoomStream.add(record);
      if (!isMe) {
        try {
          final createdTime = DateTime.tryParse(record.created)?.toUtc();
          if (createdTime != null && DateTime.now().toUtc().difference(createdTime).inHours >= 24) {
            await client.collection('messages').delete(recordId);
          }
        } catch (_) {}
      }
      return;
    }

    // WebRTC Signaling Handlers (call_offer, call_answer, call_candidate, call_hangup, call_reject)
    if (msgType == 'call_offer' ||
        msgType == 'call_answer' ||
        msgType == 'call_candidate' ||
        msgType == 'call_hangup' ||
        msgType == 'call_reject') {
      if (!isMe) {
        final key = await EncryptionHelper.getRoomKey(incomingRoomId);
        if (key.isEmpty) {
          // This device is not part of this room / does not own the room key.
          // Do not touch, process or delete this signaling message!
          return;
        }

        bool handledSuccessfully = false;
        try {
          final encryptedText = record.getStringValue('text');
          final decrypted = EncryptionHelper.decryptText(encryptedText, key, roomId: incomingRoomId);
          final payload = jsonDecode(decrypted) as Map<String, dynamic>;
          debugPrint("WebRTC [SIGNAL] Received $msgType in $incomingRoomId from $sender: $payload");

          if (msgType == 'call_offer') {
            final callId = payload['callId']?.toString() ?? '';
            final callerName = payload['callerName']?.toString() ?? sender;
            final isVideo = payload['isVideo'] == true;
            final rawSdp = payload['sdp']?.toString() ?? '';
            final isZipped = payload['sdp_z'] == true;
            final sdp = isZipped ? decompressSdp(rawSdp) : rawSdp;
            final sdpType = payload['type']?.toString() ?? 'offer';

            if (callId.isNotEmpty && sdp.isNotEmpty) {
              final bool accepted = await WebRTCCallManager().handleIncomingOffer(
                roomId: incomingRoomId,
                targetServerUrl: client.baseUrl,
                callId: callId,
                callerName: callerName,
                isVideo: isVideo,
                sdp: sdp,
                sdpType: sdpType,
              );

              if (!accepted) {
                debugPrint("WebRTC: Incoming offer was rejected (busy or collision), suppressing call UI.");
                return;
              }

              // Show Ringing & Vibration Notification with Action Buttons
              final callPayload = jsonEncode({
                'callId': callId,
                'callerName': callerName,
                'isVideo': isVideo,
                'sdp': sdp,
              });

              final androidDetails = AndroidNotificationDetails(
                'adlos_calls_channel_v2',
                tr('Adlos Anrufe', 'Adlos Calls'),
                channelDescription: tr('Eingehende Sprach- und Videoanrufe', 'Incoming voice and video calls'),
                importance: Importance.max,
                priority: Priority.max,
                fullScreenIntent: true,
                category: AndroidNotificationCategory.call,
                visibility: NotificationVisibility.public,
                ongoing: true,
                autoCancel: true,
                playSound: true,
                enableVibration: true,
                vibrationPattern: Int64List.fromList([0, 1000, 1000, 1000, 1000, 1000]),
                audioAttributesUsage: AudioAttributesUsage.notificationRingtone,
                actions: <AndroidNotificationAction>[
                  AndroidNotificationAction(
                    'action_call_reject',
                    tr('Ablehnen', 'Decline'),
                    showsUserInterface: true,
                    cancelNotification: true,
                  ),
                  AndroidNotificationAction(
                    'action_call_accept',
                    tr('Annehmen', 'Accept'),
                    showsUserInterface: true,
                    cancelNotification: true,
                  ),
                ],
              );

              try {
                await flutterLocalNotificationsPlugin.show(
                  CALL_NOTIFICATION_ID,
                  isVideo ? tr('📹 Eingehender Videoanruf', '📹 Incoming Video Call') : tr('📞 Eingehender Anruf', '📞 Incoming Call'),
                  tr('$callerName ruft an...', '$callerName is calling...'),
                  NotificationDetails(android: androidDetails),
                  payload: callPayload,
                );
              } catch (e) {
                debugPrint("Error showing call notification: $e");
              }

              void showIncomingDialog([int attempts = 0]) {
                final navCtx = navigatorKey.currentContext;
                if (navCtx == null) {
                  if (attempts < 10) {
                    debugPrint("WebRTC: navigatorKey.currentContext is null, retry $attempts in 200ms...");
                    Future.delayed(const Duration(milliseconds: 200), () => showIncomingDialog(attempts + 1));
                  }
                  return;
                }
                debugPrint("WebRTC: Showing IncomingCallDialog for $callerName");
                showDialog(
                  context: navCtx,
                  barrierDismissible: false,
                  builder: (dialogCtx) {
                    _activeIncomingCallDialogContext = dialogCtx;
                    return IncomingCallDialog(
                      callerName: callerName,
                      isVideo: isVideo,
                      onAccept: () {
                        flutterLocalNotificationsPlugin.cancel(CALL_NOTIFICATION_ID);
                        _activeIncomingCallDialogContext = null;
                        Navigator.of(dialogCtx).pop();
                        navigatorKey.currentState?.push(
                          MaterialPageRoute(
                            builder: (context) => CallScreen(
                              isCaller: false,
                              isVideo: isVideo,
                              peerName: callerName,
                              sdpOffer: sdp,
                            ),
                          ),
                        );
                      },
                      onReject: () {
                        flutterLocalNotificationsPlugin.cancel(CALL_NOTIFICATION_ID);
                        _activeIncomingCallDialogContext = null;
                        Navigator.of(dialogCtx).pop();
                        WebRTCCallManager().rejectCall();
                      },
                    );
                  },
                ).whenComplete(() {
                  _activeIncomingCallDialogContext = null;
                });
              }

              showIncomingDialog();
            }
          } else if (msgType == 'call_answer') {
            final callId = payload['callId']?.toString() ?? '';
            final rawSdp = payload['sdp']?.toString() ?? '';
            final isZipped = payload['sdp_z'] == true;
            final sdp = isZipped ? decompressSdp(rawSdp) : rawSdp;
            final sdpType = payload['type']?.toString() ?? 'answer';
            if (callId.isNotEmpty && sdp.isNotEmpty) {
              await WebRTCCallManager().handleAnswer(
                callId: callId,
                sdp: sdp,
                sdpType: sdpType,
              );
            }
          } else if (msgType == 'call_candidate') {
            final callId = payload['callId']?.toString() ?? '';
            List candidatesList = [];
            if (payload['candidates_z'] != null) {
              try {
                final decompressed = decompressSdp(payload['candidates_z']?.toString() ?? '');
                final decoded = jsonDecode(decompressed);
                if (decoded is List) candidatesList = decoded;
              } catch (e) {
                debugPrint("Error decompressing candidates_z: $e");
              }
            } else if (payload['candidates'] is List) {
              candidatesList = payload['candidates'] as List;
            }

            if (candidatesList.isNotEmpty) {
              for (final item in candidatesList) {
                if (item is Map) {
                  final candidate = item['candidate']?.toString() ?? '';
                  final sdpMid = item['sdpMid']?.toString() ?? '';
                  final sdpMLineIndex = item['sdpMLineIndex'] is int
                      ? item['sdpMLineIndex'] as int
                      : int.tryParse(item['sdpMLineIndex']?.toString() ?? '0') ?? 0;
                  if (callId.isNotEmpty && candidate.isNotEmpty) {
                    await WebRTCCallManager().handleIceCandidate(
                      callId: callId,
                      candidate: candidate,
                      sdpMid: sdpMid,
                      sdpMLineIndex: sdpMLineIndex,
                    );
                  }
                }
              }
            } else {
              final candidate = payload['candidate']?.toString() ?? '';
              final sdpMid = payload['sdpMid']?.toString() ?? '';
              final sdpMLineIndex = payload['sdpMLineIndex'] is int
                  ? payload['sdpMLineIndex'] as int
                  : int.tryParse(payload['sdpMLineIndex']?.toString() ?? '0') ?? 0;
              if (callId.isNotEmpty && candidate.isNotEmpty) {
                await WebRTCCallManager().handleIceCandidate(
                  callId: callId,
                  candidate: candidate,
                  sdpMid: sdpMid,
                  sdpMLineIndex: sdpMLineIndex,
                );
              }
            }
          } else if (msgType == 'call_hangup') {
            flutterLocalNotificationsPlugin.cancel(CALL_NOTIFICATION_ID);
            final callId = payload['callId']?.toString() ?? '';
            if (_activeIncomingCallDialogContext != null) {
              try {
                Navigator.of(_activeIncomingCallDialogContext!).pop();
              } catch (_) {}
              _activeIncomingCallDialogContext = null;
            }
            await WebRTCCallManager().handleRemoteHangup(callId: callId);
          } else if (msgType == 'call_reject') {
            flutterLocalNotificationsPlugin.cancel(CALL_NOTIFICATION_ID);
            final callId = payload['callId']?.toString() ?? '';
            if (_activeIncomingCallDialogContext != null) {
              try {
                Navigator.of(_activeIncomingCallDialogContext!).pop();
              } catch (_) {}
              _activeIncomingCallDialogContext = null;
            }
            await WebRTCCallManager().handleRemoteReject(callId: callId);
          }
          handledSuccessfully = true;
        } catch (err) {
          debugPrint("Error handling WebRTC signaling message: $err");
        }
        // Instantly delete / burn signaling records from PocketBase once successfully processed by intended recipient
        if (handledSuccessfully) {
          try {
            await client.collection('messages').delete(recordId);
            debugPrint("EPHEMERAL_RELAY: [BURN] WebRTC signal $msgType ($recordId) deleted by recipient.");
          } catch (_) {}
        }
      }
      return;
    }

    // Catch-up Sync Handler for paired multi-devices
    final syncRoom = 'sync_$curContactId';
    if (incomingRoomId == syncRoom) {
      final myDeviceId = await getOrCreateDeviceSyncId();

      if (msgType == 'sync_request') {
        String reqDeviceId = '';
        try {
          final parsed = jsonDecode(record.getStringValue('text'));
          if (parsed is Map) {
            reqDeviceId = parsed['device_id']?.toString() ?? '';
          }
        } catch (_) {}

        final isOwnEcho = reqDeviceId.isNotEmpty && reqDeviceId == myDeviceId;
        if (!isOwnEcho) {
          try {
            await broadcastSyncData(includeHistory: true);
            await client.collection('messages').delete(recordId);
          } catch (e) {
            debugPrint("Error responding to sync_request: $e");
          }
        } else {
          // If created by this device and older than 20 seconds, burn it
          try {
            final createdTime = DateTime.tryParse(record.created)?.toUtc();
            if (createdTime != null && DateTime.now().toUtc().difference(createdTime).inSeconds > 20) {
              await client.collection('messages').delete(recordId);
            }
          } catch (_) {}
        }
        return;
      } else if (msgType == 'avatar_update') {
        String senderDeviceId = '';
        try {
          final parsed = jsonDecode(record.getStringValue('text'));
          if (parsed is Map) senderDeviceId = parsed['device_id']?.toString() ?? '';
        } catch (_) {}

        final isOwnEcho = senderDeviceId.isNotEmpty && senderDeviceId == myDeviceId;
        if (!isOwnEcho) {
          try {
            String? newAvatarBase64;
            final fileField = record.getStringValue('file');
            if (fileField.isNotEmpty) {
              final fileUrl = client.files.getUrl(record, fileField).toString();
              final resp = await http.get(Uri.parse(fileUrl));
              if (resp.statusCode == 200) {
                newAvatarBase64 = base64Encode(resp.bodyBytes);
              }
            }
            if (newAvatarBase64 != null && newAvatarBase64.isNotEmpty) {
              await prefs.setString('my_avatar_base64', newAvatarBase64);
              _loadContactsAndChats();
            }
            await client.collection('messages').delete(recordId);
          } catch (e) {
            debugPrint("Error processing sync avatar_update: $e");
          }
        }
        return;
      } else if (msgType == 'sync_data') {
        try {
          var payloadText = record.getStringValue('text');
          final fileField = record.getStringValue('file');
          if (fileField.isNotEmpty && (payloadText == 'FILE_PAYLOAD' || payloadText.isEmpty)) {
            try {
              final fileUrl = client.files.getUrl(record, fileField).toString();
              final resp = await http.get(Uri.parse(fileUrl));
              if (resp.statusCode == 200) {
                payloadText = utf8.decode(resp.bodyBytes);
              }
            } catch (e) {
              debugPrint("Error reading sync file payload: $e");
            }
          }

          if (payloadText.isNotEmpty) {
            final syncKey = await EncryptionHelper.getRoomKey(syncRoom);
            String decryptedText = payloadText;
            if (payloadText.contains(':')) {
              try {
                final d = EncryptionHelper.decryptText(payloadText, syncKey, roomId: syncRoom);
                if (d.isNotEmpty && (d.startsWith('{') || d.startsWith('['))) {
                  decryptedText = d;
                }
              } catch (_) {}
            }

            final decoded = jsonDecode(decryptedText);
            if (decoded is Map<String, dynamic>) {
              final senderDeviceId = decoded['device_id']?.toString() ?? '';
              final createdTime = DateTime.tryParse(record.created)?.toUtc();
              final ageSeconds = createdTime != null
                  ? DateTime.now().toUtc().difference(createdTime).inSeconds
                  : 0;

              if (senderDeviceId.isNotEmpty && senderDeviceId == myDeviceId) {
                // Ignore our own broadcast echo; burn if stale (>60s) so sync room never piles up
                if (ageSeconds > 60) {
                  try { await client.collection('messages').delete(recordId); } catch (_) {}
                }
                return;
              }

              // Drop stale sync_data (>2 min) from other devices so old room keys never overwrite fresh keys
              if (ageSeconds > 120) {
                try { await client.collection('messages').delete(recordId); } catch (_) {}
                return;
              }

              // 0. Sync deleted contacts & HA deleted state
              final List<String> incomingDeleted = (decoded['deleted_contact_ids'] is List)
                  ? (decoded['deleted_contact_ids'] as List).map((e) => e.toString()).toList()
                  : [];
              final List<Contact> incomingContacts = (decoded['contacts_list'] is List)
                  ? (decoded['contacts_list'] as List).map((c) => Contact.fromJson(Map<String, dynamic>.from(c))).toList()
                  : [];
              final localDeleted = prefs.getStringList('deleted_contact_ids') ?? [];
              bool deletedListChanged = false;

              // Any contact present in incomingContacts is ACTIVE, so remove it from deleted lists!
              for (final inc in incomingContacts) {
                if (localDeleted.remove(inc.id)) {
                  deletedListChanged = true;
                }
                if (isHomeAssistantContact(inc, prefs)) {
                  if (localDeleted.remove('homeassistant_bot')) deletedListChanged = true;
                  final int beforeLen = localDeleted.length;
                  localDeleted.removeWhere((d) => d.startsWith('ha_'));
                  if (localDeleted.length != beforeLen) deletedListChanged = true;
                  await prefs.setBool('ha_bot_deleted', false);
                }
              }

              // Process incoming deleted that are NOT in incomingContacts
              for (final delId in incomingDeleted) {
                if (!incomingContacts.any((c) => c.id == delId) && !localDeleted.contains(delId)) {
                  localDeleted.add(delId);
                  deletedListChanged = true;
                }
              }

              final bool incomingHaDeleted = (decoded['ha_bot_deleted'] == true);
              if (incomingHaDeleted && !incomingContacts.any((c) => isHomeAssistantContact(c, prefs))) {
                if (!localDeleted.contains('homeassistant_bot')) {
                  localDeleted.add('homeassistant_bot');
                  deletedListChanged = true;
                }
                await prefs.setBool('ha_bot_deleted', true);
                await prefs.remove('ha_url');
                await prefs.remove('ha_token');
                await prefs.remove('ha_webhook_id');
                await prefs.remove('ha_chat_enabled');
                await prefs.remove('ha_contact_id');
              } else if (!incomingHaDeleted || incomingContacts.any((c) => isHomeAssistantContact(c, prefs))) {
                await prefs.setBool('ha_bot_deleted', false);
              }
              if (deletedListChanged) {
                await prefs.setStringList('deleted_contact_ids', localDeleted);
              }

              final isLocalHaDeleted = prefs.getBool('ha_bot_deleted') ?? false;

              // Purge messages for deleted rooms
              for (final delId in incomingDeleted) {
                if (!incomingContacts.any((c) => c.id == delId)) {
                  try {
                    await ChatDatabaseHelper.instance.deleteMessagesForRoom(delId);
                  } catch (_) {}
                }
              }

              // 0b. Sync server_url across paired devices (Web/Desktop/Mobile)
              final incomingServerUrl = decoded['server_url']?.toString().trim() ?? '';
              if (incomingServerUrl.isNotEmpty && incomingServerUrl != serverUrl) {
                await prefs.setString('server_url', incomingServerUrl);
                serverUrl = incomingServerUrl;
                _closePocketBaseConnection();
                pb = PocketBase(serverUrl, httpClientFactory: getHttpClientFactory());
                _initPocketBaseConnection();
              }

              // 1. Merge contacts
              if (decoded.containsKey('contacts_list') && decoded['contacts_list'] is List) {
                final currentContacts = await getContacts();
                final currentActive = prefs.getStringList('active_chats') ?? [];
                bool changed = false;
                bool activeChanged = false;

                // Remove any deleted contacts from current local lists
                final origCount = currentContacts.length;
                currentContacts.removeWhere((c) =>
                    localDeleted.contains(c.id) ||
                    (isLocalHaDeleted && isHomeAssistantContact(c, prefs)));
                if (currentContacts.length != origCount) {
                  changed = true;
                }

                final origActiveCount = currentActive.length;
                currentActive.removeWhere((id) =>
                    localDeleted.contains(id) ||
                    (isLocalHaDeleted && (id == 'homeassistant_bot' || id.startsWith('ha_'))));
                if (currentActive.length != origActiveCount) {
                  activeChanged = true;
                }

                for (final inc in incomingContacts) {
                  if (inc.isSelf) continue;
                  if (localDeleted.contains(inc.id)) continue;
                  if (isLocalHaDeleted && isHomeAssistantContact(inc, prefs)) continue;

                  if (inc.isGroupOnly) {
                    if (currentActive.remove(inc.id)) {
                      activeChanged = true;
                    }
                  } else if (!currentActive.contains(inc.id)) {
                    currentActive.add(inc.id);
                    activeChanged = true;
                  }
                  final idx = currentContacts.indexWhere((c) => c.id == inc.id);
                  if (idx < 0) {
                    currentContacts.add(inc);
                    changed = true;
                  } else {
                    final existing = currentContacts[idx];
                    if (existing.name != inc.name ||
                        existing.serverUrl != inc.serverUrl ||
                        existing.isGroup != inc.isGroup ||
                        existing.isBot != inc.isBot ||
                        existing.isGroupOnly != inc.isGroupOnly ||
                        (inc.botKey != null && inc.botKey!.isNotEmpty && existing.botKey != inc.botKey) ||
                        (inc.avatarBase64 != null && inc.avatarBase64!.isNotEmpty && existing.avatarBase64 != inc.avatarBase64)) {
                      currentContacts[idx] = existing.copyWith(
                        name: inc.name.isNotEmpty ? inc.name : existing.name,
                        serverUrl: inc.serverUrl.isNotEmpty ? inc.serverUrl : existing.serverUrl,
                        isGroup: inc.isGroup,
                        isBot: inc.isBot || existing.isBot,
                        isGroupOnly: inc.isGroupOnly,
                        botUrl: (inc.botUrl != null && inc.botUrl!.isNotEmpty) ? inc.botUrl : existing.botUrl,
                        botToken: (inc.botToken != null && inc.botToken!.isNotEmpty) ? inc.botToken : existing.botToken,
                        botKey: (inc.botKey != null && inc.botKey!.isNotEmpty) ? inc.botKey : existing.botKey,
                        avatarBase64: (inc.avatarBase64 != null && inc.avatarBase64!.isNotEmpty) ? inc.avatarBase64 : existing.avatarBase64,
                        creatorId: inc.creatorId.isNotEmpty ? inc.creatorId : existing.creatorId,
                      );
                      changed = true;
                    }
                  }
                }
                if (activeChanged) {
                  await prefs.setStringList('active_chats', currentActive);
                }
                if (changed) {
                  await saveContacts(currentContacts, broadcast: false);
                }
              }

              // 2. Merge active chats
              if (decoded.containsKey('active_chats') && decoded['active_chats'] is List) {
                final incomingActive = (decoded['active_chats'] as List).map((e) => e.toString()).toList();
                final currentActive = prefs.getStringList('active_chats') ?? [];
                final allNowContacts = await getContacts();
                final groupOnlyIds = allNowContacts.where((c) => c.isGroupOnly).map((c) => c.id).toSet();
                bool changed = false;
                final origActiveCount = currentActive.length;
                currentActive.removeWhere((id) =>
                    groupOnlyIds.contains(id) ||
                    localDeleted.contains(id) ||
                    (isLocalHaDeleted && (id == 'homeassistant_bot' || id.startsWith('ha_'))));
                if (currentActive.length != origActiveCount) {
                  changed = true;
                }
                for (final a in incomingActive) {
                  if (groupOnlyIds.contains(a)) continue;
                  if (localDeleted.contains(a)) continue;
                  if (isLocalHaDeleted && (a == 'homeassistant_bot' || a.startsWith('ha_'))) continue;
                  if (!currentActive.contains(a)) {
                    currentActive.add(a);
                    changed = true;
                  }
                }
                if (changed) {
                  await prefs.setStringList('active_chats', currentActive);
                }
              }

              // 3. Save room keys
              if (decoded.containsKey('room_keys') && decoded['room_keys'] is Map) {
                final rKeys = decoded['room_keys'] as Map<String, dynamic>;
                for (final entry in rKeys.entries) {
                  final rId = entry.key;
                  final kVal = entry.value.toString().trim();
                  if (kVal.isNotEmpty) {
                    await EncryptionHelper.saveRoomKey(rId, kVal);
                  }
                }
              }

              // 4. Save my avatar
              final myAv = decoded['my_avatar_base64']?.toString();
              if (myAv != null && myAv.isNotEmpty) {
                await prefs.setString('my_avatar_base64', myAv);
              }

              // 5. Merge chat history
              final dynamic rawHistory = decoded['chat_history'] ?? (!decoded.containsKey('contacts_list') ? decoded : null);
              if (rawHistory is Map) {
                final List<LocalChatMessage> syncedMessages = [];
                for (final entry in rawHistory.entries) {
                  if (entry.value is List) {
                    for (final item in entry.value) {
                      if (item is Map) {
                        var localMsg = LocalChatMessage.fromMap(Map<String, dynamic>.from(item));
                        if (!kIsWeb && localMsg.fileLocalPath.startsWith('data:')) {
                          try {
                            final parts = localMsg.fileLocalPath.split(',');
                            if (parts.length == 2) {
                              final bytes = base64Decode(parts[1]);
                              final mediaDir = await ChatDatabaseHelper.getLocalMediaDirectory();
                              final ext = localMsg.type == 'audio' ? 'wav' : (localMsg.type == 'video' ? 'mp4' : 'jpg');
                              final f = File('$mediaDir/${localMsg.id}_history.$ext');
                              await f.writeAsBytes(bytes);
                              localMsg = LocalChatMessage(
                                id: localMsg.id,
                                roomId: localMsg.roomId,
                                sender: localMsg.sender,
                                type: localMsg.type,
                                text: localMsg.text,
                                fileLocalPath: f.path,
                                created: localMsg.created,
                                updated: localMsg.updated,
                                isMe: localMsg.isMe,
                                isRead: localMsg.isRead,
                                extraJson: localMsg.extraJson,
                              );
                            }
                          } catch (_) {}
                        }
                        syncedMessages.add(localMsg);
                      }
                    }
                  }
                }
                if (syncedMessages.isNotEmpty) {
                  await ChatDatabaseHelper.instance.insertOrUpdateMessages(syncedMessages);
                }
              }

              _loadContactsAndChats();
              _loadUnreadCounts();
              globalRoomStream.add(record);
            }
          }

          try {
            await client.collection('messages').delete(recordId);
          } catch (_) {}
        } catch (e) {
          debugPrint("Error processing sync_data: $e");
        }
        return;
      } else if (msgType == 'sync_message_mirror') {
        try {
          final syncKey = await EncryptionHelper.getRoomKey(syncRoom);
          String rawJson = '';
          final textPayload = record.getStringValue('text');
          if (textPayload.isNotEmpty) {
            rawJson = EncryptionHelper.decryptText(textPayload, syncKey);
          }

          if (rawJson.isNotEmpty) {
            final dynamic decoded = jsonDecode(rawJson);
            if (decoded is Map<String, dynamic>) {
              final senderDeviceId = decoded['device_id']?.toString() ?? '';
              if (senderDeviceId.isNotEmpty && senderDeviceId == myDeviceId) {
                // Own echo: burn after 24h if untouched
                try {
                  final createdTime = DateTime.tryParse(record.created)?.toUtc();
                  if (createdTime != null && DateTime.now().toUtc().difference(createdTime).inSeconds > 86400) {
                    await client.collection('messages').delete(recordId);
                  }
                } catch (_) {}
                return;
              }

              final targetRoomId = decoded['target_room_id']?.toString() ?? '';
              final origMsgId = decoded['message_id']?.toString() ?? recordId;
              final origType = decoded['message_type']?.toString() ?? 'text';
              final origSender = decoded['sender']?.toString() ?? myUsername;
              final origText = decoded['text']?.toString() ?? '';
              final origFileName = decoded['file_name']?.toString() ?? '';
              final origCreated = decoded['created']?.toString() ?? record.created;

              final existing = await ChatDatabaseHelper.instance.getMessageById(origMsgId);
              if (existing != null) {
                final hasMediaOnRecord = record.getStringValue('file').isNotEmpty;
                if (existing.fileLocalPath.isNotEmpty || !hasMediaOnRecord) {
                  try { await client.collection('messages').delete(recordId); } catch (_) {}
                  return;
                }
              }

              String localSavedPath = '';
              final fileField = record.getStringValue('file');
              if (fileField.isNotEmpty) {
                try {
                  final fileUrl = client.files.getUrl(record, fileField).toString();
                  final resp = await http.get(Uri.parse(fileUrl));
                  if (resp.statusCode == 200) {
                    final decryptedBytes = EncryptionHelper.decryptBytes(resp.bodyBytes, syncKey);
                    if (kIsWeb) {
                      final isVideo = origType == 'video' || origFileName.toLowerCase().endsWith('.mp4');
                      final isAudio = origType == 'audio' || origFileName.toLowerCase().endsWith('.wav');
                      final isPng = origFileName.toLowerCase().endsWith('.png');
                      final mime = isVideo ? 'video/mp4' : (isAudio ? 'audio/wav' : (isPng ? 'image/png' : 'image/jpeg'));
                      localSavedPath = 'data:$mime;base64,${base64Encode(decryptedBytes)}';
                    } else {
                      final mediaDir = await ChatDatabaseHelper.getLocalMediaDirectory();
                      final safeName = origFileName.isNotEmpty ? origFileName : 'media_${DateTime.now().millisecondsSinceEpoch}.bin';
                      final targetFile = File('$mediaDir/${origMsgId}_$safeName');
                      await targetFile.writeAsBytes(decryptedBytes);
                      localSavedPath = targetFile.path;
                    }
                  }
                } catch (e) {
                  debugPrint("Error downloading media in sync_message_mirror: $e");
                }
              }

              final localMsg = LocalChatMessage(
                id: origMsgId,
                roomId: targetRoomId,
                sender: origSender.isNotEmpty ? origSender : (myUsername.isNotEmpty ? myUsername : 'Du'),
                type: origType,
                text: origText,
                fileLocalPath: localSavedPath,
                created: origCreated.isNotEmpty ? origCreated.replaceAll(' ', 'T') : DateTime.now().toUtc().toIso8601String(),
                updated: origCreated.isNotEmpty ? origCreated.replaceAll(' ', 'T') : DateTime.now().toUtc().toIso8601String(),
                isMe: 1,
                isRead: 1,
              );
              await ChatDatabaseHelper.instance.insertOrUpdateMessage(localMsg);

              final activeIds = prefs.getStringList('active_chats') ?? [];
              if (targetRoomId.isNotEmpty && !activeIds.contains(targetRoomId)) {
                activeIds.add(targetRoomId);
                await prefs.setStringList('active_chats', activeIds);
                _loadContactsAndChats();
              }

              globalMessageStream.add(localMsg.toRecordModel());
              _loadUnreadCounts();
              debugPrint("sync_message_mirror: Successfully mirrored $origType ($origMsgId) into $targetRoomId");
            }
          }

          try {
            await client.collection('messages').delete(recordId);
          } catch (_) {}
        } catch (e) {
          debugPrint("Error processing sync_message_mirror: $e");
        }
        return;
      }
    }

    // 5. Regular Message (Text, Link, Media, Video, Audio, Task, Group Invite)
    final existing = await ChatDatabaseHelper.instance.getMessageById(recordId);
    if (existing != null) {
      final isGroupMsg = incomingRoomId.startsWith('g_');
      if (isGroupMsg) {
        try {
          final createdTime = DateTime.tryParse(record.created)?.toUtc();
          if (createdTime != null && DateTime.now().toUtc().difference(createdTime).inHours >= 24) {
            await client.collection('messages').delete(recordId);
            debugPrint("EPHEMERAL_RELAY: [GROUP_BURN_TTL] Expired group record $recordId deleted (>24h).");
          }
        } catch (_) {}
      } else if (!isMe) {
        try { await client.collection('messages').delete(recordId); } catch (_) {}
      }
      return;
    }

    // Notes to self / self rooms should NEVER be processed from server
    final selfRoomId = EncryptionHelper.deriveRoomId(curContactId, curContactId);
    if (incomingRoomId == selfRoomId || incomingRoomId == curContactId || incomingRoomId.startsWith('self_') || incomingRoomId.contains('self') || msgType == 'self_note') {
      try { await client.collection('messages').delete(recordId); } catch (_) {}
      return;
    }

    final contactsList = await getContacts();
    final isHaDeleted = prefs.getBool('ha_bot_deleted') ?? false;
    final incomingSender = record.getStringValue('sender');

    Contact? matchedContact;
    for (final c in contactsList) {
      if (c.isSelf) continue;

      if (c.isBot || isHomeAssistantContact(c, prefs)) {
        final expectedRoomId = EncryptionHelper.deriveRoomId(curContactId, c.id);
        final expectedRoomIdAlt = EncryptionHelper.deriveRoomIdAlt(curContactId, c.id);
        final expectedUserRoomId = (myUsername.isNotEmpty) ? EncryptionHelper.deriveRoomId(myUsername, c.id) : '';
        final expectedUserRoomIdAlt = (myUsername.isNotEmpty) ? EncryptionHelper.deriveRoomIdAlt(myUsername, c.id) : '';
        if (c.id == incomingRoomId ||
            expectedRoomId == incomingRoomId ||
            expectedRoomIdAlt == incomingRoomId ||
            (expectedUserRoomId.isNotEmpty && expectedUserRoomId == incomingRoomId) ||
            (expectedUserRoomIdAlt.isNotEmpty && expectedUserRoomIdAlt == incomingRoomId) ||
            (isHomeAssistantContact(c, prefs) && isHomeAssistantRoomId(incomingRoomId))) {
          matchedContact = c;
          if (isHomeAssistantContact(c, prefs)) {
            await prefs.setBool('ha_bot_deleted', false);
            final del = prefs.getStringList('deleted_contact_ids') ?? [];
            if (del.remove(c.id) || del.remove('homeassistant_bot') || del.any((d) => d.startsWith('ha_'))) {
              del.removeWhere((d) => d.startsWith('ha_'));
              await prefs.setStringList('deleted_contact_ids', del);
            }
          }
          break;
        }
        continue;
      }

      final expectedRoomId = c.isGroup ? c.id : EncryptionHelper.deriveRoomId(curContactId, c.id);
      final expectedRoomIdAlt = c.isGroup ? c.id : EncryptionHelper.deriveRoomIdAlt(curContactId, c.id);
      if (expectedRoomId == incomingRoomId || expectedRoomIdAlt == incomingRoomId || c.id == incomingRoomId) {
        matchedContact = c;
        break;
      }
    }

    if (matchedContact == null && isHomeAssistantRoomId(incomingRoomId)) {
      final existingHa = contactsList.where((c) => isHomeAssistantContact(c, prefs)).toList();
      if (existingHa.isNotEmpty) {
        matchedContact = existingHa.first;
      } else {
        final haId = gHaContactId ?? prefs.getString('ha_contact_id') ?? 'ha_540aa0a54f1b';
        matchedContact = Contact(
          id: haId,
          name: 'Home Assistant',
          serverUrl: serverUrl,
          isBot: true,
        );
        await addContact(matchedContact.id, matchedContact.name, matchedContact.serverUrl, isBot: true);
      }
    }

    if (matchedContact == null || matchedContact.isSelf) {
      if (msgType == 'sync_request') {
        try {
          final createdTime = DateTime.tryParse(record.created)?.toUtc();
          if (createdTime != null && DateTime.now().toUtc().difference(createdTime).inSeconds > 60) {
            try { await client.collection('messages').delete(recordId); } catch (_) {}
          }
        } catch (_) {}
      }
      debugPrint("EPHEMERAL_RELAY: Ignoring message for unknown room $incomingRoomId");
      return;
    }

    final isHaBot = isHomeAssistantContact(matchedContact, prefs);
    final canonicalRoomId = (matchedContact.isBot)
        ? matchedContact.id
        : (isHaBot ? 'homeassistant_bot' : incomingRoomId);
    if (isHaBot || matchedContact.isBot || canonicalRoomId == 'homeassistant_bot' || incomingRoomId == 'homeassistant_bot') {
      if (!_matchesLocalRecipient(record.data, curContactId, myUsername)) {
        debugPrint("EPHEMERAL_RELAY: HA message ignored because recipient does not match local user '$myUsername' ($curContactId)");
        return;
      }
    }

    final activeIds = prefs.getStringList('active_chats') ?? [];
    if (!matchedContact.isGroupOnly && !activeIds.contains(canonicalRoomId)) {
      activeIds.add(canonicalRoomId);
      await prefs.setStringList('active_chats', activeIds);
    }

    final candidateKeyIds = <String>[
      incomingRoomId,
      matchedContact.id,
      if (canonicalRoomId != incomingRoomId) canonicalRoomId,
      EncryptionHelper.deriveRoomId(curContactId, matchedContact.id),
      EncryptionHelper.deriveRoomIdAlt(curContactId, matchedContact.id),
      if (myUsername.isNotEmpty) EncryptionHelper.deriveRoomId(myUsername, matchedContact.id),
      if (myUsername.isNotEmpty) EncryptionHelper.deriveRoomIdAlt(myUsername, matchedContact.id),
      if (isHomeAssistantContact(matchedContact, prefs)) ...[
        if ((prefs.getString('ha_contact_id') ?? '').trim().isNotEmpty)
          prefs.getString('ha_contact_id')!.trim(),
        'homeassistant_bot',
        'ha_b1dcf8d89e4c',
        '322590c86f38827',
        '2bca4626a423e82',
      ],
    ];
    final candidateKeys = <String>[];
    for (final id in candidateKeyIds) {
      if (id.trim().isEmpty) continue;
      final k = (await EncryptionHelper.getRoomKey(id)).trim();
      if (k.isNotEmpty && !candidateKeys.contains(k)) {
        candidateKeys.add(k);
      }
    }
    var key = candidateKeys.isNotEmpty ? candidateKeys.first : '';
    String decryptedText = '';
    String localFilePath = '';

    // Download media if present
    final fileField = record.getStringValue('file');
    final rawMedia = fileField.isNotEmpty ? fileField : _extractMediaFromHaJson(record.data);
    if (rawMedia.isNotEmpty) {
      try {
        if (fileField.isNotEmpty &&
            !fileField.startsWith('http') &&
            !fileField.startsWith('/') &&
            !fileField.startsWith('data:') &&
            !fileField.startsWith('camera.')) {
          // Standard PocketBase attachment
          final fileUrl = client.files.getUrl(record, fileField).toString();
          final resp = await http.get(Uri.parse(fileUrl));
          if (resp.statusCode == 200) {
            Uint8List bytes = resp.bodyBytes;
            final isPlainImage = (bytes.length >= 3 && bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) || // JPEG
                                 (bytes.length >= 4 && bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47) || // PNG
                                 (bytes.length >= 3 && bytes[0] == 0x47 && bytes[1] == 0x49 && bytes[2] == 0x46) || // GIF
                                 (bytes.length >= 4 && bytes[0] == 0x52 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x46); // WEBP
            if (!isPlainImage && !(msgType == 'audio' && isKnownPlainAudioBytes(bytes))) {
              final savedMyId = (prefs.getString('my_contact_id') ?? myContactId).trim();
              bytes = EncryptionHelper.decryptBytes(
                bytes,
                key,
                roomId: incomingRoomId,
                contactId: savedMyId,
              );
            }
            if (kIsWeb) {
              String mime;
              if (msgType == 'audio') {
                final audioExt = detectAudioExtension(bytes, fileNameOrUrl: fileField);
                mime = switch (audioExt) {
                  '.mp3' => 'audio/mpeg',
                  '.ogg' => 'audio/ogg',
                  '.m4a' => 'audio/mp4',
                  '.flac' => 'audio/flac',
                  _ => 'audio/wav',
                };
              } else {
                final isVideo = fileField.toLowerCase().endsWith('.mp4') || fileField.toLowerCase().endsWith('.mov');
                final isPng = fileField.toLowerCase().endsWith('.png');
                mime = isVideo ? 'video/mp4' : (isPng ? 'image/png' : 'image/jpeg');
              }
              localFilePath = 'data:$mime;base64,${base64Encode(bytes)}';
            } else {
              final mediaDir = await ChatDatabaseHelper.getLocalMediaDirectory();
              String targetFileName = '${recordId}_$fileField';
              if (msgType == 'audio') {
                final detectedExt = detectAudioExtension(bytes, fileNameOrUrl: fileField);
                if (targetFileName.toLowerCase().endsWith('.enc')) {
                  targetFileName = targetFileName.substring(0, targetFileName.length - 4);
                }
                if (!targetFileName.toLowerCase().endsWith(detectedExt)) {
                  targetFileName = '$targetFileName$detectedExt';
                }
              }
              final targetFile = File('$mediaDir/$targetFileName');
              await targetFile.writeAsBytes(bytes);
              localFilePath = targetFile.path;
            }
          }
        } else {
          // External URL, HA camera proxy, relative HA path, or Base64 data URI
          localFilePath = await _downloadAndSaveMediaFile(
            rawMedia,
            roomId: incomingRoomId,
            recordId: recordId,
            roomKey: key,
          );
        }
      } catch (e) {
        debugPrint("Error downloading media in processAndBurnIncomingRecord: $e");
      }
    }

    // Decrypt text (try all candidate keys for this room/contact so alias mismatches never fail)
    final encryptedText = record.getStringValue('text');
    if (encryptedText.isNotEmpty) {
      final savedMyId = (prefs.getString('my_contact_id') ?? myContactId).trim();
      if (candidateKeys.isEmpty) {
        decryptedText = EncryptionHelper.decryptText(
          encryptedText,
          null,
          roomId: incomingRoomId,
          contactId: savedMyId,
        );
      } else {
        decryptedText = encryptedText;
        for (final candKey in candidateKeys) {
          final attempt = EncryptionHelper.decryptText(
            encryptedText,
            candKey,
            roomId: incomingRoomId,
            contactId: savedMyId,
          );
          decryptedText = attempt;
          if (!EncryptionHelper.looksEncrypted(attempt)) {
            if (candKey != key) {
              key = candKey;
              await EncryptionHelper.saveRoomKey(incomingRoomId, candKey);
            }
            break;
          }
        }
      }
    }

    // Parse Adlos audio metadata JSON (e.g. from Home Assistant adloshacs v3.0.1+)
    AdlosAudioMeta audioMeta = const AdlosAudioMeta(
      hasMeta: false,
      autoplay: false,
      urgent: false,
      displayText: '',
    );
    if (msgType == 'audio') {
      audioMeta = AdlosAudioMeta.parse(decryptedText);
      if (audioMeta.hasMeta) {
        decryptedText = audioMeta.displayText;
      }
    }

    // If text was empty or caption-only, check if rawMedia wasn't already assigned
    if (!audioMeta.hasMeta && (isHaBot || canonicalRoomId == 'homeassistant_bot' || incomingRoomId == 'homeassistant_bot')) {
      try {
        dynamic parsed;
        final trimmedText = decryptedText.trim();
        if (trimmedText.startsWith('{') && trimmedText.endsWith('}')) {
          parsed = jsonDecode(trimmedText);
        } else if (trimmedText.startsWith('[') && trimmedText.endsWith(']')) {
          parsed = jsonDecode(trimmedText);
        }
        if (parsed != null) {
          final haText = _extractTextFromHaJson(parsed);
          final haMedia = _extractMediaFromHaJson(parsed);
          if (haMedia.isNotEmpty && localFilePath.isEmpty) {
            localFilePath = await _downloadAndSaveMediaFile(
              haMedia,
              roomId: 'homeassistant_bot',
              recordId: recordId,
            );
          }
          decryptedText = haText;
        }
      } catch (_) {}

      final cleanDecrypted = decryptedText.trim();
      if (cleanDecrypted == rawMedia.trim() || cleanDecrypted == localFilePath.trim() || _isMediaOrCrypticString(cleanDecrypted)) {
        decryptedText = '';
      }
    } else if (localFilePath.isEmpty && decryptedText.isNotEmpty && isHaBot) {
      final possibleMedia = _extractMediaFromHaJson(decryptedText);
      if (possibleMedia.isNotEmpty) {
        try {
          localFilePath = await _downloadAndSaveMediaFile(
            possibleMedia,
            roomId: incomingRoomId,
            recordId: recordId,
            roomKey: key,
          );
        } catch (_) {}
      }
    }

    if (msgType == 'task') {
      try {
        final taskMap = jsonDecode(decryptedText);
        await saveIncomingTaskForCalendar(taskMap, recordId, sender, fileUrl: localFilePath, roomKey: key, roomId: incomingRoomId);
      } catch (_) {}
    } else if (msgType == 'group_invite') {
      try {
        final parsed = jsonDecode(decryptedText);
        if (parsed is Map<String, dynamic>) {
          final groupId = parsed['id']?.toString() ?? '';
          final groupName = parsed['name']?.toString() ?? 'Gruppe';
          final groupKey = parsed['group_key']?.toString() ?? '';
          final homeServer = parsed['home_server']?.toString() ?? serverUrl;
          final groupPhoto = parsed['group_photo']?.toString();
          if (groupId.isNotEmpty && groupKey.isNotEmpty) {
            await addContact(groupId, groupName, homeServer, isGroup: true, avatarBase64: groupPhoto);
            await EncryptionHelper.saveRoomKey(groupId, groupKey);
            final activeList = prefs.getStringList('active_chats') ?? [];
            if (!activeList.contains(groupId)) {
              activeList.add(groupId);
              await prefs.setStringList('active_chats', activeList);
            }
            await broadcastSyncData(includeHistory: false);
            _loadContactsAndChats();
          }
        }
      } catch (_) {}
    }

    var effectiveType = msgType;
    if (effectiveType.isEmpty || effectiveType == 'text') {
      if (localFilePath.isNotEmpty || rawMedia.isNotEmpty) {
        final lower = (localFilePath.isNotEmpty ? localFilePath : rawMedia).toLowerCase();
        if (lower.endsWith('.mp4') || lower.endsWith('.mov')) {
          effectiveType = 'video';
        } else {
          effectiveType = 'image';
        }
      } else {
        effectiveType = 'text';
      }
    }

    // Save to SQLite
    final localMsg = LocalChatMessage(
      id: recordId,
      roomId: canonicalRoomId,
      sender: sender,
      type: effectiveType,
      text: decryptedText,
      fileLocalPath: localFilePath.isNotEmpty ? localFilePath : ((rawMedia.startsWith('http') || rawMedia.startsWith('data:')) ? rawMedia : ''),
      created: record.created.isNotEmpty ? record.created.replaceAll(' ', 'T') : DateTime.now().toUtc().toIso8601String(),
      updated: record.updated.isNotEmpty ? record.updated.replaceAll(' ', 'T') : DateTime.now().toUtc().toIso8601String(),
      isMe: isMe ? 1 : 0,
      isRead: isMe ? 1 : 0,
    );
    await ChatDatabaseHelper.instance.insertOrUpdateMessage(localMsg);

    // BURN IT FROM SERVER!
    if (!isMe) {
      final isGroupChat = canonicalRoomId.startsWith('g_') || matchedContact.isGroup;
      if (isGroupChat) {
        // Group messages are retained on server for 24h TTL so all group members can retrieve them.
        try {
          final createdTime = DateTime.tryParse(record.created)?.toUtc();
          if (createdTime != null && DateTime.now().toUtc().difference(createdTime).inHours >= 24) {
            await client.collection('messages').delete(recordId);
            debugPrint("EPHEMERAL_RELAY: [GROUP_BURN_TTL] Group record $recordId deleted (>24h).");
          }
        } catch (_) {}
      } else {
        if (effectiveType == 'image' || effectiveType == 'video' || effectiveType == 'audio' || fileField.isNotEmpty) {
          Timer(const Duration(seconds: 15), () async {
            try {
              await client.collection('messages').delete(recordId);
              debugPrint("EPHEMERAL_RELAY: [BURN_GRACE] Record $recordId deleted after grace period.");
            } catch (err) {
              debugPrint("EPHEMERAL_RELAY: Delete error for $recordId: $err");
            }
          });
        } else {
          try {
            await client.collection('messages').delete(recordId);
            debugPrint("EPHEMERAL_RELAY: [BURN] Record $recordId deleted from PocketBase & MinIO.");
          } catch (err) {
            debugPrint("EPHEMERAL_RELAY: Delete error for $recordId: $err");
          }
        }
      }
    }

    final prevServer = prefs.getString('previous_server_url') ?? '';
    if (prevServer.isNotEmpty && client.baseURL == prevServer && !isMe && !matchedContact.isGroup) {
      debugPrint("Nachricht kam über alten Server ($prevServer) von ${matchedContact.name}. Sende erneute Migration-Benachrichtigung an Kontakt.");
      unawaited(notifyContactsOfServerMigration(serverUrl, oldServerUrl: prevServer));
    }

    globalMessageStream.add(localMsg.toRecordModel());

    // Automatic audio playback (foreground) for autoplay / urgent / per-contact setting
    if (!isMe && effectiveType == 'audio') {
      final remoteAudioUrl = (fileField.isNotEmpty &&
              !fileField.startsWith('http') &&
              !fileField.startsWith('/') &&
              !fileField.startsWith('data:'))
          ? client.files.getUrl(record, fileField).toString()
          : (rawMedia.startsWith('http') ? rawMedia : null);
      unawaited(
        AudioAutoplayService.handleIncomingAudioAutoplay(
          messageId: recordId,
          roomId: canonicalRoomId,
          contactId: matchedContact.id,
          meta: audioMeta,
          localFilePath: localFilePath,
          remoteFileUrl: remoteAudioUrl,
          roomKey: key,
          myContactId: curContactId,
          waitForCompletion: false,
        ),
      );
    }

    // Notifications
    if (!isMe && !kIsWeb && Platform.isAndroid) {
      if (isAppInForeground && currentlyOpenChatRoomId == canonicalRoomId) {
        debugPrint("DEBUG_NOTIF: Chat $canonicalRoomId ist gerade im Vordergrund geöffnet. Keine Benachrichtigung nötig.");
        return;
      }
      if (!await shouldNotifyAndMarkMessage(recordId)) {
        debugPrint("DEBUG_NOTIF: Nachricht $recordId wurde bereits benachrichtigt. Überspringe in UI.");
        return;
      }

      final displayTitle = matchedContact != null
          ? (matchedContact.isGroup ? '${matchedContact.name} ($sender)' : matchedContact.name)
          : (sender.isNotEmpty ? sender : tr('Neue Nachricht', 'New message'));

      String notifContent = decryptedText.isNotEmpty ? decryptedText : tr('Neue Nachricht', 'New message');
      if (msgType == 'image') notifContent = tr('📷 Foto', '📷 Photo');
      if (msgType == 'video') notifContent = '🎥 Video';
      if (msgType == 'audio') {
        notifContent = decryptedText.isNotEmpty
            ? (audioMeta.urgent ? '🚨 $decryptedText' : '🎤 $decryptedText')
            : tr('🎤 Sprachnachricht', '🎤 Voice message');
      }
      if (msgType == 'task') {
        String taskTitle = tr('Aufgabe / Termin', 'Task / Event');
        try {
          final taskMap = jsonDecode(decryptedText);
          if (taskMap is Map && taskMap['title'] != null && taskMap['title'].toString().trim().isNotEmpty) {
            taskTitle = taskMap['title'].toString().trim();
          }
        } catch (_) {}
        notifContent = tr('📌 Termin: $taskTitle', '📌 Event: $taskTitle');
      }
      if (msgType == 'location') notifContent = tr('📍 Standort', '📍 Location');
      if (msgType == 'file' || msgType == 'document') {
        notifContent = decryptedText.trim().isNotEmpty
            ? '📄 ${decryptedText.trim()}'
            : tr('📄 Dokument', '📄 Document');
      }
      if (msgType == 'group_invite') notifContent = tr('👥 Gruppeneinladung', '👥 Group invitation');

      showAppNotification(canonicalRoomId, displayTitle, notifContent);
    }
  }

  Future<void> _closePocketBaseConnection() async {
    final unsubs = List<Future<void> Function()>.from(_activeSubscriptions.values);
    _activeSubscriptions.clear();
    for (final unsub in unsubs) {
      try {
        await unsub();
      } catch (e) {
        debugPrint("Error unsubscribing: $e");
      }
    }
  }

  void _loadRooms() async {
    _loadContactsAndChats();
  }

  void _subscribeSingleServer(String url) async {
    final clean = url.trim();
    if (clean.isEmpty || _activeSubscriptions.containsKey(clean)) return;
    try {
      debugPrint("Dynamisch abonniere neuen Server: $clean");
      final client = PocketBaseManager.getClient(clean);
      final unsub = await client.collection('messages').subscribe('*', (e) async {
        debugPrint("SSE Event empfangen von $clean: ${e.action} - Room: ${e.record?.getStringValue('room')} - Type: ${e.record?.getStringValue('type')}");
        if ((e.action == 'create' || e.action == 'update') && e.record != null) {
          await processAndBurnIncomingRecord(client, e.record!);
          _loadUnreadCounts();
        }
      });
      _activeSubscriptions[clean] = unsub;
      debugPrint("DEBUG_NOTIF: Dynamisch abonniert auf $clean. ClientId: ${client.realtime.clientId}");
    } catch (e) {
      debugPrint("Fehler beim dynamischen Abonnieren von $clean: $e");
    }
  }

  Future<void> _startGlobalMessageListener() async {
    // Unsubscribe from any active ones first
    await _closePocketBaseConnection();

    final prefs = await SharedPreferences.getInstance();

    // Collect all unique server URLs
    final Set<String> uniqueServers = { serverUrl }; // our home server
    final prevServer = (prefs.getString('previous_server_url') ?? '').trim();
    if (prevServer.isNotEmpty && prevServer != serverUrl) {
      uniqueServers.add(prevServer);
      debugPrint("Grace-Period: Lausche zusätzlich auf vorigem Server: $prevServer");
    }
    for (final contact in _contacts) {
      if (contact.serverUrl.isNotEmpty) {
        uniqueServers.add(contact.serverUrl);
      }
    }

    for (final url in uniqueServers) {
      try {
        debugPrint("Abonniere messages auf Server: $url");
        final client = PocketBaseManager.getClient(url);
        final unsub = await client.collection('messages').subscribe('*', (e) async {
          debugPrint("SSE Event empfangen von $url: ${e.action} - Room: ${e.record?.getStringValue('room')} - Type: ${e.record?.getStringValue('type')}");
          if ((e.action == 'create' || e.action == 'update') && e.record != null) {
            await processAndBurnIncomingRecord(client, e.record!);
            _loadUnreadCounts();
          }
        });
        _activeSubscriptions[url] = unsub;
        debugPrint("DEBUG_NOTIF: Abonniert auf $url. ClientId: ${client.realtime.clientId}");
      } catch (e) {
        debugPrint("Global listener setup error on server $url: $e");
      }
    }

    Future.delayed(const Duration(milliseconds: 600), () {
      _requestCatchUpSync();
    });
  }

  void _requestCatchUpSync() async {
    if (myContactId.isEmpty || serverUrl.isEmpty) return;
    try {
      final pbClient = PocketBaseManager.getClient(serverUrl);
      final syncRoom = 'sync_$myContactId';
      final myDeviceId = await getOrCreateDeviceSyncId();
      final reqText = jsonEncode({
        'type': 'sync_request',
        'device_id': myDeviceId,
        'timestamp': DateTime.now().toUtc().toIso8601String(),
      });
      await pbClient.collection('messages').create(body: {
        'room': syncRoom,
        'type': 'sync_request',
        'sender': myUsername.isNotEmpty ? myUsername : 'Du',
        'text': reqText,
      });
    } catch (_) {}
  }

  void _openRoom(String roomId, String roomName, String chatServerUrl, {bool isGroup = false, bool isSelf = false}) async {
    if (mounted) {
      setState(() {
        unreadCounts[roomId] = 0;
      });
    }

    if (widget.onSelectRoom != null) {
      widget.onSelectRoom!(roomId, roomName, chatServerUrl, isGroup: isGroup, isSelf: isSelf);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('last_read_$roomId', DateTime.now().toUtc().toIso8601String().replaceFirst('T', ' '));
      _loadUnreadCounts();
      _loadRooms();
      return;
    }

    if (mounted) {
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (context) => ChatRoomScreen(
            roomId: roomId,
            roomName: roomName,
            serverUrl: chatServerUrl,
            isGroup: isGroup,
            isSelf: isSelf,
          ),
        ),
      );
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('last_read_$roomId', DateTime.now().toUtc().toIso8601String().replaceFirst('T', ' '));
      _loadUnreadCounts();
      _loadRooms();
    }
  }

  void _showSettingsDialog() {
    showAppSettingsDialog(
      context: context,
      currentServerUrl: serverUrl,
      myUsername: myUsername,
      myContactId: myContactId,
      appLockStateNotifier: appLockStateNotifier,
      onServerUrlChanged: (newUrl) async {
        final prefs = await SharedPreferences.getInstance();
        if (newUrl.isNotEmpty && newUrl != serverUrl) {
          final oldUrl = serverUrl;
          await prefs.setString('previous_server_url', oldUrl);
          await prefs.setString('server_url', newUrl);
          serverUrl = newUrl;

          _closePocketBaseConnection();
          pb = PocketBase(
            serverUrl,
            httpClientFactory: getHttpClientFactory(),
          );
          _initPocketBaseConnection();

          // Nahtlose Benachrichtigung aller Kontakte über den Umzug
          unawaited(notifyContactsOfServerMigration(newUrl, oldServerUrl: oldUrl));
          // Multi-Device Sync für gekoppelte Web & Desktop Geräte
          unawaited(broadcastSyncData(includeHistory: false));
        }

        final isAndroid = !kIsWeb && Platform.isAndroid;
        if (isAndroid) {
          unawaited(syncFcmTopics());
        }
      },
      onRefreshContacts: _loadContactsAndChats,
      onShowMyQr: _showMyQRDialog,
      onScanAndPairWebDevice: _scanAndPairWebDevice,
      onExportAccount: () => _exportAccount(context),
      onLogout: () async {
        final p = await SharedPreferences.getInstance();
        final savedLang = p.getString('app_language');
        final savedServer = p.getString('server_url');
        await p.clear();
        if (savedLang != null && savedLang.isNotEmpty) {
          await p.setString('app_language', savedLang);
        }
        if (savedServer != null && savedServer.isNotEmpty) {
          await p.setString('server_url', savedServer);
        }
        myUsername = "";
        myContactId = "";
        if (mounted) {
          Navigator.pushReplacement(
            context,
            MaterialPageRoute(builder: (context) => const UsernameScreen()),
          );
        }
      },
    );
  }

  void _exportAccount(BuildContext targetContext) {
    showDialog(
      context: targetContext,
      builder: (ctx) => const ExportAccountDialog(),
    );
  }

  void _showSetOrChangePinDialog(BuildContext context, {required bool isInitialSetup, VoidCallback? onPinChanged}) =>
      showSetOrChangePinDialog(context, isInitialSetup: isInitialSetup, onPinChanged: onPinChanged);

  void _scanAndPairWebDevice() async {
    final prefs = await SharedPreferences.getInstance();
    final configuredPin = prefs.getString('web_pairing_pin');

    if (configuredPin == null || configuredPin.trim().isEmpty) {
      if (!mounted) return;
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Row(
            children: [
              const Icon(Icons.warning_amber_rounded, color: Colors.amber, size: 28),
              const SizedBox(width: 8),
              Text(tr('Kein PIN vergeben', 'No PIN set')),
            ],
          ),
          content: Text(
            tr(
              'Du hast in den Einstellungen noch keinen Kopplungs-PIN für die Web- und Desktop-App vergeben.\n\n'
              'Aus Sicherheitsgründen (Schutz vor unbemerktem Account-Cloning) muss zuerst ein Kopplungs-PIN in den Einstellungen festgelegt werden, bevor Geräte gekoppelt werden können.',
              'You have not yet set a pairing PIN for the Web and Desktop app in Settings.\n\n'
              'For security reasons (protection against unauthorized account cloning), a pairing PIN must first be set in Settings before devices can be paired.',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(tr('Schließen', 'Close')),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: const Color(0xFF00B4D8)),
              onPressed: () {
                Navigator.pop(ctx);
                _showSetOrChangePinDialog(
                  context,
                  isInitialSetup: true,
                );
              },
              child: Text(tr('Jetzt PIN vergeben', 'Set PIN now')),
            ),
          ],
        ),
      );
      return;
    }

    if (!mounted) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (scanContext) => QRScannerScreen(
          onScanSuccess: (scannedPayload) {
            if (scannedPayload.startsWith('ADLOS_PAIR:')) {
              Future.delayed(const Duration(milliseconds: 300), () {
                if (mounted) {
                  _performWebPairing(scannedPayload, configuredPin);
                }
              });
            } else {
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(tr('Kein gültiger Adlos Web-Pairing QR-Code!', 'Not a valid Adlos Web-Pairing QR code!'))),
                );
              }
            }
          },
        ),
      ),
    );
  }

  void _performWebPairing(String payload, [String? preConfiguredPin]) async {
    if (!mounted) return;
    final parts = payload.split(':');
    if (parts.length < 2) return;
    final sessionId = parts[1];
    final targetServer = parts.length >= 3 && parts[2].isNotEmpty ? parts.sublist(2).join(':') : serverUrl;

    final prefs = await SharedPreferences.getInstance();
    final configuredPin = preConfiguredPin ?? prefs.getString('web_pairing_pin');

    if (configuredPin == null || configuredPin.trim().isEmpty) {
      if (!mounted) return;
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Row(
            children: [
              const Icon(Icons.warning_amber_rounded, color: Colors.amber, size: 28),
              const SizedBox(width: 8),
              Text(tr('Kein PIN vergeben', 'No PIN set')),
            ],
          ),
          content: Text(
            tr(
              'Du hast in den Einstellungen noch keinen Kopplungs-PIN für die Web- und Desktop-App vergeben.\n\n'
              'Aus Sicherheitsgründen (Schutz vor unbemerktem Account-Cloning) muss zuerst ein Kopplungs-PIN in den Einstellungen festgelegt werden, bevor Geräte gekoppelt werden können.',
              'You have not yet set a pairing PIN for the Web and Desktop app in Settings.\n\n'
              'For security reasons (protection against unauthorized account cloning), a pairing PIN must first be set in Settings before devices can be paired.',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(tr('Schließen', 'Close')),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: const Color(0xFF00B4D8)),
              onPressed: () {
                Navigator.pop(ctx);
                _showSetOrChangePinDialog(
                  context,
                  isInitialSetup: true,
                );
              },
              child: Text(tr('Jetzt PIN vergeben', 'Set PIN now')),
            ),
          ],
        ),
      );
      return;
    }

    final TextEditingController pinController = TextEditingController();

    showDialog(
      context: context,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          String? pinError;
          return AlertDialog(
            title: Text(tr('Web-Gerät verknüpfen', 'Pair Web Device')),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tr('Möchtest du deine Kontodaten sicher mit der Web- oder Desktop-App verknüpfen?', 'Do you want to securely link your account data with the Web or Desktop app?')),
                const SizedBox(height: 14),
                Text(tr('Gib bitte deinen Kopplungs-PIN ein:', 'Please enter your pairing PIN:')),
                const SizedBox(height: 8),
                TextField(
                  controller: pinController,
                  obscureText: true,
                  keyboardType: TextInputType.number,
                  autofocus: true,
                  decoration: InputDecoration(
                    labelText: tr('Kopplungs-PIN', 'Pairing PIN'),
                    prefixIcon: const Icon(Icons.pin, color: Color(0xFF00E5FF)),
                    border: const OutlineInputBorder(),
                    errorText: pinError,
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogCtx),
                child: Text(tr('Abbrechen', 'Cancel')),
              ),
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: const Color(0xFF00B4D8)),
                onPressed: () async {
                  final enteredPin = pinController.text.trim();
                  if (enteredPin != configuredPin) {
                    setDialogState(() {
                      pinError = tr('Falscher Kopplungs-PIN!', 'Incorrect pairing PIN!');
                    });
                    return;
                  }
                  Navigator.pop(dialogCtx);

                  BuildContext? loadingDialogCtx;
                  showDialog(
                    context: context,
                    barrierDismissible: false,
                    builder: (lCtx) {
                      loadingDialogCtx = lCtx;
                      return PopScope(
                        canPop: false,
                        child: AlertDialog(
                          backgroundColor: const Color(0xFF12202C),
                          content: Row(
                            children: [
                              const CircularProgressIndicator(color: Color(0xFF00B4D8)),
                              const SizedBox(width: 20),
                              Expanded(
                                child: Text(tr('Konto wird verknüpft...', 'Linking account...'), style: const TextStyle(color: Colors.white)),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  );

                  try {
                    final prefs = await SharedPreferences.getInstance();
                    final username = prefs.getString('username') ?? '';
                    final contactIdVal = prefs.getString('my_contact_id') ?? '';
                    final serverUrlVal = prefs.getString('server_url') ?? '';

                    final List<Contact> contacts = await getContacts();
                    final List<Map<String, dynamic>> contactsJson = contacts.map((c) => c.toJson()).toList();
                    final myAvatarBase64 = prefs.getString('my_avatar_base64') ?? '';
                    final List<String> activeChats = prefs.getStringList('active_chats') ?? [];

                    final Map<String, String> roomKeys = await EncryptionHelper.getAllRoomKeys();
                    final Map<String, List<Map<String, dynamic>>> chatHistory = {};

                    final effectiveContactId = contactIdVal.isNotEmpty ? contactIdVal : myContactId;
                    if (effectiveContactId.isNotEmpty) {
                      final syncKey = await EncryptionHelper.getRoomKey('sync_$effectiveContactId');
                      if (syncKey.isNotEmpty) {
                        roomKeys['sync_$effectiveContactId'] = syncKey;
                      }
                    }
                    for (final c in contacts) {
                      final roomId = (c.id == 'homeassistant_bot' || c.isGroup || c.isBot)
                          ? c.id
                          : (c.isSelf ? 'self_$effectiveContactId' : EncryptionHelper.deriveRoomId(effectiveContactId, c.id));
                      final key = await EncryptionHelper.getRoomKey(roomId);
                      if (key.isNotEmpty) {
                        roomKeys[roomId] = key;
                      }
                      try {
                        final msgs = await ChatDatabaseHelper.instance.getMessagesForRoom(roomId, limit: 40);
                        if (msgs.isNotEmpty) {
                          final List<Map<String, dynamic>> exportedMsgs = [];
                          for (final m in msgs) {
                            final map = m.toMap();
                            map['file_local_path'] = '';
                            exportedMsgs.add(map);
                          }
                          chatHistory[roomId] = exportedMsgs;
                        }
                      } catch (_) {}
                    }

                    final haUrl = prefs.getString('ha_url') ?? '';
                    final haToken = prefs.getString('ha_token') ?? '';
                    final haAgentId = prefs.getString('ha_agent_id') ?? '';
                    final haSttEngineId = prefs.getString('ha_stt_engine_id') ?? '';
                    final haChatEnabled = prefs.getBool('ha_chat_enabled') ?? false;

                    final accountData = {
                      'username': username,
                      'my_contact_id': contactIdVal,
                      'server_url': serverUrlVal,
                      'contacts_list': contactsJson,
                      'my_avatar_base64': myAvatarBase64,
                      'active_chats': activeChats,
                      'room_keys': roomKeys,
                      'chat_history': chatHistory,
                      'ha_url': haUrl,
                      'ha_token': haToken,
                      'ha_agent_id': haAgentId,
                      'ha_stt_engine_id': haSttEngineId,
                      'ha_chat_enabled': haChatEnabled,
                    };

                    final jsonStr = jsonEncode(accountData);
                    final encryptedData = EncryptionHelper.encryptWithPassword(jsonStr, configuredPin);
                    final syncPayload = 'ADLOS_SYNC:$encryptedData';

                    final serverToUse = targetServer.isNotEmpty ? targetServer : serverUrl;
                    if (syncPayload.length > 4000) {
                      final multipartFile = http.MultipartFile.fromBytes(
                        'file',
                        utf8.encode(syncPayload),
                        filename: 'pairing_data.json',
                        contentType: MediaType('application', 'json'),
                      );
                      await uploadMessageRecord(
                        serverUrl: serverToUse,
                        fields: {
                          'room': sessionId,
                          'type': 'pairing_data',
                          'sender': username,
                          'text': 'FILE_PAYLOAD',
                        },
                        file: multipartFile,
                        onProgress: (p, s, t) {},
                      );
                    } else {
                      final pairingPb = PocketBase(serverToUse);
                      await pairingPb.collection('messages').create(body: {
                        'room': sessionId,
                        'type': 'pairing_data',
                        'sender': username,
                        'text': syncPayload,
                      });
                    }

                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text(tr('Konto erfolgreich übertragen! Gib denselben PIN jetzt in der Desktop-App ein.', 'Account transferred successfully! Now enter the same PIN in the Desktop app.'))),
                      );
                    }
                  } catch (e) {
                    debugPrint("Fehler beim Web-Pairing: $e");
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text(tr('Web-Pairing fehlgeschlagen: $e', 'Web pairing failed: $e'))),
                      );
                    }
                  } finally {
                    if (loadingDialogCtx != null && loadingDialogCtx!.mounted) {
                      Navigator.pop(loadingDialogCtx!);
                    }
                  }
                },
                child: Text(tr('Koppeln & Senden', 'Pair & Send')),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<Map<String, String>?> _redeemInvite(String inviteId, String homeServer) async {
    try {
      final client = PocketBaseManager.getClient(homeServer);
      final record = await client.collection('invites').getOne(inviteId);
      final creatorId = record.getStringValue('creator_id');
      final creatorName = record.getStringValue('creator_name');
      final sUrl = record.getStringValue('server_url');

      if (creatorId.isNotEmpty && creatorName.isNotEmpty && sUrl.isNotEmpty) {
        try {
          await client.collection('invites').delete(inviteId);
        } catch (e) {
          debugPrint('Fehler beim Löschen der Einladung: $e');
        }
        return {
          'id': creatorId,
          'name': creatorName,
          'home_server': sUrl,
        };
      }
    } catch (e) {
      debugPrint('Fehler beim Einlösen des Tickets: $e');
    }
    return null;
  }

  Future<bool> _tryHandleWebLoginQr(String scannedData) async {
    Map<String, dynamic>? parsed;
    try {
      final decoded = jsonDecode(scannedData);
      if (decoded is Map<String, dynamic> && decoded['action'] == 'adlos_web_login') {
        parsed = decoded;
      }
    } catch (_) {
      return false;
    }
    if (parsed == null) return false;

    final botId = (parsed['bot_id'] ?? parsed['id'])?.toString().trim() ?? '';
    final botName = (parsed['bot_name'] ?? parsed['name'])?.toString().trim() ?? 'Adlos Drop';
    final homeServer = (parsed['home_server'] ?? parsed['url'])?.toString().trim() ?? serverUrl;
    final challenge = parsed['challenge']?.toString().trim() ?? '';
    if (botId.isEmpty || challenge.isEmpty) return true;

    final directRoomId = EncryptionHelper.deriveRoomId(myContactId, botId);
    final directRoomIdAlt = EncryptionHelper.deriveRoomIdAlt(myContactId, botId);
    var targetRoomId = directRoomId;
    var roomKey = (await EncryptionHelper.getRoomKey(directRoomId)).trim();
    if (roomKey.isEmpty) {
      roomKey = (await EncryptionHelper.getRoomKey(directRoomIdAlt)).trim();
      if (roomKey.isNotEmpty) targetRoomId = directRoomIdAlt;
    }
    if (roomKey.isEmpty) {
      roomKey = (await EncryptionHelper.getRoomKey(botId)).trim();
    }
    final contacts = await getContacts();
    if (roomKey.isEmpty) {
      for (final c in contacts) {
        if (c.id == botId && c.botKey != null && c.botKey!.trim().isNotEmpty) {
          roomKey = c.botKey!.trim();
          break;
        }
      }
    }

    // Fallback for employees who were invited to an adlos-drop project group without separate 1:1 bot pairing:
    // use a shared Drop group room & its E2EE group key to authenticate with adlos-drop!
    if (roomKey.isEmpty) {
      final dropRoomIds = await TimeTrackingService.getDropBotRooms();
      for (final gId in dropRoomIds) {
        final gKey = (await EncryptionHelper.getRoomKey(gId)).trim();
        if (gKey.isNotEmpty) {
          targetRoomId = gId;
          roomKey = gKey;
          break;
        }
      }
    }
    if (roomKey.isEmpty) {
      for (final c in contacts) {
        if (c.isGroup && c.id.trim().isNotEmpty) {
          final gKey = (await EncryptionHelper.getRoomKey(c.id)).trim();
          if (gKey.isNotEmpty) {
            targetRoomId = c.id;
            roomKey = gKey;
            break;
          }
        }
      }
    }

    if (roomKey.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: Colors.orangeAccent,
            content: Text(
              tr(
                'Bitte kopple zuerst "$botName" oder tritt einer Projekt-Gruppe bei, bevor du dich per QR-Code anmeldest.',
                'Please pair "$botName" or join a project group first before signing in via QR code.',
              ),
            ),
          ),
        );
      }
      return true;
    }

    if (!mounted) return true;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: Row(
          children: [
            const Icon(Icons.qr_code_2_rounded, color: Color(0xFF10B981)),
            const SizedBox(width: 8),
            Expanded(child: Text(tr('Browser-Anmeldung', 'Browser Sign-In'))),
          ],
        ),
        content: Text(
          tr(
            'Möchtest du dich jetzt bei "$botName" im Browser anmelden?',
            'Do you want to sign in to "$botName" in the browser now?',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx, false),
            child: Text(tr('Abbrechen', 'Cancel')),
          ),
          FilledButton.icon(
            icon: const Icon(Icons.check_rounded, size: 18),
            label: Text(tr('Anmelden', 'Sign in')),
            onPressed: () => Navigator.pop(dialogCtx, true),
          ),
        ],
      ),
    );

    if (confirmed != true) return true;

    try {
      final encrypted = EncryptionHelper.encryptText('/weblogin $challenge', roomKey);
      final targetServer = homeServer.isNotEmpty ? homeServer : serverUrl;
      final targetPb = PocketBaseManager.getClient(targetServer);
      await targetPb.collection('messages').create(body: {
        'room': targetRoomId,
        'type': 'web_login',
        'text': encrypted,
        'sender': myUsername.isNotEmpty ? myUsername : myContactId,
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: const Color(0xFF10B981),
            content: Text(
              tr(
                '✅ Browser-Login für "$botName" freigegeben!',
                '✅ Browser sign-in approved for "$botName"!',
              ),
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: Colors.redAccent,
            content: Text(
              tr(
                'Browser-Login fehlgeschlagen: $e',
                'Browser sign-in failed: $e',
              ),
            ),
          ),
        );
      }
    }
    return true;
  }

  Future<void> _handleBotOrServiceScan(BotScanResult botResult) async {
    final effectiveServer = (botResult.homeServer != null && botResult.homeServer!.isNotEmpty)
        ? botResult.homeServer!
        : (botResult.url.isNotEmpty ? botResult.url : serverUrl);

    final isPocketBase = botResult.groupOnly ||
        (botResult.homeServer != null && botResult.homeServer!.isNotEmpty) ||
        botResult.url.contains('pocket') ||
        botResult.url.endsWith(':8090') ||
        botResult.url == serverUrl;

    if (isPocketBase) {
      final roomId = (botResult.id == 'homeassistant_bot')
          ? 'homeassistant_bot'
          : EncryptionHelper.deriveRoomId(myContactId, botResult.id);
      final roomIdAlt = EncryptionHelper.deriveRoomIdAlt(myContactId, botResult.id);
      if (botResult.encryptionKey != null && botResult.encryptionKey!.isNotEmpty) {
        await EncryptionHelper.saveRoomKey(roomId, botResult.encryptionKey!);
        await EncryptionHelper.saveRoomKey(roomIdAlt, botResult.encryptionKey!);
        await EncryptionHelper.saveRoomKey(botResult.id, botResult.encryptionKey!);
        if (myUsername.isNotEmpty) {
          await EncryptionHelper.saveRoomKey(EncryptionHelper.deriveRoomId(myUsername, botResult.id), botResult.encryptionKey!);
          await EncryptionHelper.saveRoomKey(EncryptionHelper.deriveRoomIdAlt(myUsername, botResult.id), botResult.encryptionKey!);
        }
      }
      await _handleContactScanSuccess(
        botResult.id,
        botResult.name,
        effectiveServer,
        isBot: true,
        isGroupOnly: botResult.groupOnly,
        botToken: botResult.token,
        botKey: botResult.encryptionKey,
      );
      if (mounted && !botResult.groupOnly) {
        _openRoom(botResult.id, botResult.name, effectiveServer);
      }
      return;
    }

    await _showBotSetupModal(
      context,
      botResult,
      onComplete: (botUrl) {
        _loadContactsAndChats();
        if (mounted && !botResult.groupOnly) {
          _openRoom(botResult.id, botResult.name, botUrl);
        }
      },
    );
  }

  Future<void> _handleContactScanSuccess(
    String targetId,
    String targetName,
    String targetHomeServer, {
    bool isBot = false,
    bool isGroupOnly = false,
    String? botUrl,
    String? botToken,
    String? botKey,
  }) async {
    final added = await addContact(
      targetId,
      targetName,
      targetHomeServer,
      isBot: isBot,
      isGroupOnly: isGroupOnly,
      botUrl: botUrl,
      botToken: botToken,
      botKey: botKey,
    );
    final handshakeSuccess = await sendContactHandshake(
      targetId,
      targetHomeServer,
      overrideKey: botKey,
    );
    
    final prefs = await SharedPreferences.getInstance();
    final activeIds = prefs.getStringList('active_chats') ?? [];
    if (isGroupOnly) {
      if (activeIds.remove(targetId)) {
        await prefs.setStringList('active_chats', activeIds);
      }
    } else if (!activeIds.contains(targetId)) {
      activeIds.add(targetId);
      await prefs.setStringList('active_chats', activeIds);
    }
    await broadcastSyncData(includeHistory: false);
    
    _initPocketBaseConnection();
    await _loadContactsAndChats();
    if (mounted) {
      if (handshakeSuccess) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isGroupOnly
                  ? tr(
                      '$targetName verbunden – wähle ihn beim Erstellen einer Gruppe aus!',
                      '$targetName connected – select it when creating a group!',
                    )
                  : (added
                      ? tr('$targetName zu den Chats hinzugefügt!', '$targetName added to chats!')
                      : tr('Verbindung mit $targetName aktualisiert!', 'Connection with $targetName updated!')),
            ),
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: Colors.redAccent,
            content: Text(tr('Fehler beim Senden des Handshakes an $targetName! Bitte Internetverbindung prüfen.', 'Error sending handshake to $targetName! Please check your internet connection.')),
          ),
        );
      }
    }
  }

  void _showMyQRDialog() {
    showDialog(
      context: context,
      builder: (context) => MyQRDialog(
        myContactId: myContactId,
        myUsername: myUsername,
        serverUrl: serverUrl,
      ),
    );
  }

  void _showAddContactDialog() {
    final TextEditingController idController = TextEditingController();
    final TextEditingController nameController = TextEditingController();
    final TextEditingController serverController = TextEditingController(text: serverUrl);

    showDialog(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(tr('Kontakt hinzufügen', 'Add Contact')),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FilledButton.icon(
                icon: const Icon(Icons.qr_code_scanner),
                label: Text(tr('QR-Code scannen', 'Scan QR code')),
                onPressed: () {
                  Navigator.pop(dialogContext);
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) => QRScannerScreen(
                        onScanSuccess: (scannedData) async {
                          if (scannedData.startsWith('ADLOS_PAIR:')) {
                            Future.delayed(const Duration(milliseconds: 300), () {
                              if (mounted) {
                                _performWebPairing(scannedData);
                              }
                            });
                            return;
                          }

                          if (await _tryHandleWebLoginQr(scannedData)) {
                            return;
                          }

                          final botResult = parseBotPayload(scannedData);
                          if (botResult != null) {
                            await _handleBotOrServiceScan(botResult);
                            return;
                          }

                          try {
                            final parsed = jsonDecode(scannedData);
                            if (parsed['action'] == 'adlos_invite' || parsed['action'] == 'chad_invite') {
                              final inviteId = parsed['invite_id']?.toString() ?? '';
                              final inviteHomeServer = parsed['home_server']?.toString() ?? serverUrl;
                              if (inviteId.isNotEmpty) {
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(content: Text(tr('Löse Einladungstoken ein...', 'Redeeming invite token...')), duration: const Duration(seconds: 1)),
                                  );
                                }
                                final resolved = await _redeemInvite(inviteId, inviteHomeServer);
                                if (resolved != null) {
                                  await _handleContactScanSuccess(resolved['id']!, resolved['name']!, resolved['home_server']!);
                                } else {
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        backgroundColor: Colors.redAccent,
                                        content: Text(tr('Einladungstoken ist ungültig oder abgelaufen!', 'Invite token is invalid or expired!')),
                                      ),
                                    );
                                  }
                                }
                              }
                            } else if (parsed['action'] == 'adlos_contact' || parsed['action'] == 'chad_contact') {
                              final targetId = parsed['id']?.toString() ?? '';
                              final targetName = parsed['name']?.toString() ?? '';
                              final targetHomeServer = parsed['home_server']?.toString() ?? serverUrl;
                              final rawGroupOnly = parsed['group_only'] ?? parsed['groupOnly'];
                              final isGroupOnly = rawGroupOnly == true ||
                                  rawGroupOnly?.toString().toLowerCase() == 'true' ||
                                  rawGroupOnly?.toString() == '1';
                              final isBotContact = parsed['is_bot'] == true || isGroupOnly;
                              final contactBotKey = parsed['encryption_key']?.toString() ??
                                  parsed['bot_key']?.toString() ??
                                  parsed['key']?.toString();
                              if (targetId.isNotEmpty && targetName.isNotEmpty) {
                                await _handleContactScanSuccess(
                                  targetId,
                                  targetName,
                                  targetHomeServer,
                                  isBot: isBotContact,
                                  isGroupOnly: isGroupOnly,
                                  botKey: (contactBotKey != null && contactBotKey.trim().isNotEmpty) ? contactBotKey.trim() : null,
                                );
                              }
                            }
                          } catch (e) {
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text(tr('Ungültiger Kontakt-QR-Code!', 'Invalid contact QR code!'))),
                              );
                            }
                          }
                        },
                      ),
                    ),
                  );
                },
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  const Expanded(child: Divider()),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Text(tr('ODER MANUELL', 'OR MANUALLY'), style: const TextStyle(color: Colors.white30, fontSize: 11, fontWeight: FontWeight.bold)),
                  ),
                  const Expanded(child: Divider()),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: idController,
                decoration: InputDecoration(labelText: tr('Kontakt-Code (15-stellig)', 'Contact Code (15 characters)'), border: const OutlineInputBorder()),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: nameController,
                decoration: InputDecoration(labelText: tr('Anzeigename', 'Display Name'), border: const OutlineInputBorder()),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: serverController,
                decoration: InputDecoration(labelText: tr('Heim-Server des Kontakts', 'Contact Home Server'), border: const OutlineInputBorder()),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(tr('Abbrechen', 'Cancel')),
          ),
          FilledButton(
            onPressed: () async {
              final targetId = idController.text.trim();
              final targetName = nameController.text.trim();
              final targetHomeServer = serverController.text.trim().isEmpty ? serverUrl : serverController.text.trim();
              if (targetId.isEmpty || targetName.isEmpty) return;
              
              if (targetId.length != 15) {
                ScaffoldMessenger.of(dialogContext).showSnackBar(
                  SnackBar(content: Text(tr('Der Kontakt-Code muss genau 15 Zeichen lang sein!', 'The contact code must be exactly 15 characters long!'))),
                );
                return;
              }

              final added = await addContact(targetId, targetName, targetHomeServer);
              final handshakeSuccess = await sendContactHandshake(targetId, targetHomeServer);
              
              // Add to active chats list so it shows up in Chats tab!
              final prefs = await SharedPreferences.getInstance();
              final activeIds = prefs.getStringList('active_chats') ?? [];
              if (!activeIds.contains(targetId)) {
                activeIds.add(targetId);
                await prefs.setStringList('active_chats', activeIds);
              }
              
              _initPocketBaseConnection();
              await _loadContactsAndChats();
              Navigator.pop(dialogContext);
              if (context.mounted) {
                if (handshakeSuccess) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(added 
                        ? tr('$targetName zu den Chats hinzugefügt!', '$targetName added to chats!') 
                        : tr('Verbindung mit $targetName aktualisiert!', 'Connection with $targetName updated!')),
                    ),
                  );
                } else {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      backgroundColor: Colors.redAccent,
                      content: Text(tr('Fehler beim Senden des Handshakes an $targetName! Bitte Internetverbindung prüfen.', 'Error sending handshake to $targetName! Please check your internet connection.')),
                    ),
                  );
                }
              }
            },
            child: Text(tr('Hinzufügen', 'Add')),
          ),
        ],
      ),
    );
  }

  void _openScanner() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => QRScannerScreen(
          onManualAdd: _showAddContactDialog,
          onScanSuccess: (scannedData) async {
            if (scannedData.startsWith('ADLOS_PAIR:')) {
              Future.delayed(const Duration(milliseconds: 300), () {
                if (mounted) {
                  _performWebPairing(scannedData);
                }
              });
              return;
            }

            if (await _tryHandleWebLoginQr(scannedData)) {
              return;
            }

            final botResult = parseBotPayload(scannedData);
            if (botResult != null) {
              await _handleBotOrServiceScan(botResult);
              return;
            }

            try {
              final parsed = jsonDecode(scannedData);
              if (parsed['action'] == 'adlos_invite' || parsed['action'] == 'chad_invite') {
                final inviteId = parsed['invite_id']?.toString() ?? '';
                final inviteHomeServer = parsed['home_server']?.toString() ?? serverUrl;
                if (inviteId.isNotEmpty) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(tr('Löse Einladungstoken ein...', 'Redeeming invite token...')), duration: const Duration(seconds: 1)),
                    );
                  }
                  final resolved = await _redeemInvite(inviteId, inviteHomeServer);
                  if (resolved != null) {
                    await _handleContactScanSuccess(resolved['id']!, resolved['name']!, resolved['home_server']!);
                  } else {
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          backgroundColor: Colors.redAccent,
                          content: Text(tr('Einladungstoken ist ungültig oder abgelaufen!', 'Invite token is invalid or expired!')),
                        ),
                      );
                    }
                  }
                }
              } else if (parsed['action'] == 'adlos_contact' || parsed['action'] == 'chad_contact') {
                final targetId = parsed['id']?.toString() ?? '';
                final targetName = parsed['name']?.toString() ?? '';
                final targetHomeServer = parsed['home_server']?.toString() ?? serverUrl;
                final rawGroupOnly = parsed['group_only'] ?? parsed['groupOnly'];
                final isGroupOnly = rawGroupOnly == true ||
                    rawGroupOnly?.toString().toLowerCase() == 'true' ||
                    rawGroupOnly?.toString() == '1';
                final isBotContact = parsed['is_bot'] == true || isGroupOnly;
                final contactBotKey = parsed['encryption_key']?.toString() ??
                    parsed['bot_key']?.toString() ??
                    parsed['key']?.toString();
                if (targetId.isNotEmpty && targetName.isNotEmpty) {
                  await _handleContactScanSuccess(
                    targetId,
                    targetName,
                    targetHomeServer,
                    isBot: isBotContact,
                    isGroupOnly: isGroupOnly,
                    botKey: (contactBotKey != null && contactBotKey.trim().isNotEmpty) ? contactBotKey.trim() : null,
                  );
                }
              } else if (parsed['action'] == 'adlos_group' || parsed['action'] == 'chad_group') {
                final groupId = parsed['id']?.toString() ?? '';
                final groupName = parsed['name']?.toString() ?? '';
                final groupKey = parsed['group_key']?.toString() ?? '';
                final homeServer = parsed['home_server']?.toString() ?? serverUrl;
                final groupPhoto = parsed['group_photo']?.toString();
                
                if (groupId.isNotEmpty && groupName.isNotEmpty && groupKey.isNotEmpty) {
                  await addContact(groupId, groupName, homeServer, isGroup: true, avatarBase64: groupPhoto);
                  await EncryptionHelper.saveRoomKey(groupId, groupKey);
                  
                  final prefs = await SharedPreferences.getInstance();
                  final activeIds = prefs.getStringList('active_chats') ?? [];
                  if (!activeIds.contains(groupId)) {
                    activeIds.add(groupId);
                    await prefs.setStringList('active_chats', activeIds);
                  }
                  
                  _initPocketBaseConnection();
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(tr('Gruppe "$groupName" erfolgreich beigetreten!', 'Joined group "$groupName" successfully!'))),
                    );
                    _openRoom(groupId, groupName, homeServer);
                  }
                }
              }
            } catch (e) {
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(tr('Ungültiger QR-Code!', 'Invalid QR code!'))),
                );
              }
            }
          },
        ),
      ),
    );
  }

  void _showCreateGroupDialog() {
    showCreateGroupDialog(
      context: context,
      contacts: _contacts,
      onGroupCreated: _loadContactsAndChats,
      onOpenRoom: (groupId, groupName, serverUrl) => _openRoom(groupId, groupName, serverUrl),
    );
  }

  Widget _buildChatsTab() {
    final activeContacts = _contacts.where((c) => !c.isGroupOnly && _activeChatContactIds.contains(c.id)).toList();
    final itemCount = activeContacts.length;

    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final ac = context.adlosColors;

    if (itemCount == 0) {
      return Center(
        child: Text(
          tr(
            'Keine aktiven Chats.\nTippe unten auf "Kontakt hinzufügen" oder "Gruppe hinzufügen", um zu starten!',
            'No active chats.\nTap "Add contact" or "Add group" below to get started!',
          ),
          textAlign: TextAlign.center,
          style: TextStyle(color: ac.textFaint, fontSize: 16),
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: itemCount,
      itemBuilder: (context, index) {
        final contact = activeContacts[index];
        final derivedRoomId = (contact.id == 'homeassistant_bot' || contact.isGroup)
            ? contact.id
            : (contact.isSelf ? 'self_$myContactId' : EncryptionHelper.deriveRoomId(myContactId, contact.id));

        final isSelected = widget.selectedRoomId == derivedRoomId;
        return Card(
          margin: const EdgeInsets.only(bottom: 12),
          color: isSelected ? ac.selectedTile : null,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(
              color: isSelected ? cs.primary : ac.borderSubtle,
              width: isSelected ? 1.5 : 1.0,
            ),
          ),
          child: ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
            leading: CircleAvatar(
              backgroundColor: isHomeAssistantContact(contact)
                  ? cs.primary.withValues(alpha: 0.2)
                  : (contact.isSelf
                      ? ac.accent.withValues(alpha: 0.2)
                      : (contact.isGroup
                          ? ac.success.withValues(alpha: 0.2)
                          : ac.accentSoft.withValues(alpha: 0.15))),
              backgroundImage: getAvatarProvider(contact),
              child: getAvatarProvider(contact) != null
                  ? null
                  : Icon(
                      isHomeAssistantContact(contact)
                          ? Icons.home_outlined
                          : (contact.isSelf
                              ? Icons.bookmark_rounded
                              : (contact.isGroup ? Icons.group : Icons.person)),
                      color: isHomeAssistantContact(contact)
                          ? ac.accent
                          : (contact.isSelf
                              ? ac.accent
                              : (contact.isGroup ? ac.success : ac.accentSoft)),
                    ),
            ),
            title: Text(contact.name, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
            subtitle: contact.isSelf
                ? Text(tr('Notizen & Nachrichten an dich selbst', 'Notes & messages to yourself'), style: TextStyle(color: ac.textMuted, fontSize: 12))
                : null,
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if ((unreadCounts[derivedRoomId] ?? 0) > 0)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    margin: const EdgeInsets.only(right: 8),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [ac.badgeGradientStart, ac.badgeGradientEnd],
                      ),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      '${unreadCounts[derivedRoomId]}',
                      style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold),
                    ),
                  ),
                Icon(Icons.arrow_forward_ios, size: 16, color: ac.textMuted),
              ],
            ),
            onTap: () => _openRoom(derivedRoomId, contact.name, contact.serverUrl, isGroup: contact.isGroup, isSelf: contact.isSelf),
            onLongPress: () => _showContactOptions(contact),
          ),
        );
      },
    );
  }

  void _showContactOptions(Contact contact) {
    if (contact.isSelf) return;
    final theme = Theme.of(context);
    final ac = context.adlosColors;
    showModalBottomSheet(
      context: context,
      backgroundColor: theme.cardColor,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(Icons.edit, color: ac.accentSoft),
              title: Text(tr('Kontakt umbenennen', 'Rename Contact')),
              subtitle: Text(contact.name, style: TextStyle(fontSize: 12, color: ac.textMuted)),
              onTap: () {
                Navigator.pop(ctx);
                _showRenameContactDialog(contact);
              },
            ),
            ListTile(
              leading: const Icon(Icons.delete, color: Colors.redAccent),
              title: Text(contact.isGroup ? tr('Gruppe verlassen', 'Leave group') : tr('Chat löschen', 'Delete chat'), style: const TextStyle(color: Colors.redAccent)),
              onTap: () {
                Navigator.pop(ctx);
                _confirmDeleteChat(contact);
              },
            ),
          ],
        ),
      ),
    );
  }

  void _showRenameContactDialog(Contact contact) {
    final controller = TextEditingController(text: contact.name);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Kontakt umbenennen', 'Rename Contact')),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: InputDecoration(
            labelText: tr('Neuer Name', 'New name'),
            border: const OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(tr('Abbrechen', 'Cancel')),
          ),
          FilledButton(
            onPressed: () async {
              final newName = controller.text.trim();
              if (newName.isNotEmpty) {
                Navigator.pop(ctx);
                await renameContact(contact.id, newName);
                _loadContactsAndChats();
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(tr('Kontakt umbenannt in "$newName"', 'Contact renamed to "$newName"'))),
                  );
                }
              }
            },
            child: Text(tr('Speichern', 'Save')),
          ),
        ],
      ),
    );
  }

  void _confirmDeleteChat(Contact contact) {
    if (contact.isSelf) return;
    final isHa = isHomeAssistantContact(contact);
    final derivedRoomId = (isHa || contact.isGroup)
        ? contact.id
        : EncryptionHelper.deriveRoomId(myContactId, contact.id);

    final isCreator = contact.isGroup && contact.creatorId == myContactId;

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(contact.isGroup
            ? (isCreator ? tr('Gruppe für alle auflösen?', 'Dissolve group for everyone?') : tr('Gruppe verlassen?', 'Leave group?'))
            : tr('Chat löschen?', 'Delete chat?')),
        content: Text(contact.isGroup
            ? (isCreator
                ? tr('Möchtest du die Gruppe "${contact.name}" für alle Teilnehmer auflösen und alle Nachrichten löschen?', 'Do you want to dissolve the group "${contact.name}" for all members and delete all messages?')
                : tr('Möchtest du die Gruppe "${contact.name}" verlassen?', 'Do you want to leave the group "${contact.name}"?'))
            : tr('Möchtest du den Chat mit "${contact.name}" und den Verlauf für beide Teilnehmer löschen?', 'Do you want to delete the chat with "${contact.name}" and the history for both participants?')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(tr('Abbrechen', 'Cancel')),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () async {
              Navigator.pop(ctx);
              final targetServers = { serverUrl, contact.serverUrl }.where((s) => s.isNotEmpty).toSet();

              if (contact.isGroup && isCreator) {
                for (final s in targetServers) {
                  try {
                    final client = PocketBaseManager.getClient(s);
                    final msgs = await client.collection('messages').getList(filter: 'room = "$derivedRoomId"');
                    for (final m in msgs.items) {
                      try { await client.collection('messages').delete(m.id); } catch (_) {}
                    }
                    await client.collection('messages').create(body: {
                      'room': derivedRoomId,
                      'type': 'group_dissolved',
                      'sender': myUsername,
                      'text': 'Gruppe wurde vom Ersteller aufgelöst.',
                    });
                  } catch (_) {}
                }
              } else if (!contact.isGroup && !isHa) {
                for (final s in targetServers) {
                  try {
                    final client = PocketBaseManager.getClient(s);
                    final msgs = await client.collection('messages').getList(filter: 'room = "$derivedRoomId"');
                    for (final m in msgs.items) {
                      try { await client.collection('messages').delete(m.id); } catch (_) {}
                    }
                    await client.collection('messages').create(body: {
                      'room': derivedRoomId,
                      'type': 'chat_cleared',
                      'sender': myUsername,
                      'text': 'Chat wurde gelöscht.',
                    });
                  } catch (_) {}
                }
              }

              final prefs = await SharedPreferences.getInstance();
              final activeIds = List<String>.from(prefs.getStringList('active_chats') ?? const <String>[]);
              final removedIds = <String>{contact.id, derivedRoomId};
              if (isHa) {
                removedIds.add('homeassistant_bot');
                for (final id in activeIds) {
                  if (id == 'homeassistant_bot' || id.startsWith('ha_') || isHomeAssistantRoomId(id)) {
                    removedIds.add(id);
                  }
                }
              }
              activeIds.removeWhere(removedIds.contains);
              await prefs.setStringList('active_chats', activeIds);

              final deleted = List<String>.from(prefs.getStringList('deleted_contact_ids') ?? const <String>[]);
              for (final id in removedIds) {
                if (id.isNotEmpty && !deleted.contains(id)) {
                  deleted.add(id);
                }
              }
              await prefs.setStringList('deleted_contact_ids', deleted);

              if (isHa) {
                await prefs.setBool('ha_bot_deleted', true);
                await prefs.remove('ha_url');
                await prefs.remove('ha_token');
                await prefs.remove('ha_webhook_id');
                await prefs.remove('ha_chat_enabled');
                await prefs.remove('ha_contact_id');
                await prefs.remove('ha_chat_messages_homeassistant_bot');
              }

              final contacts = await getContacts();
              contacts.removeWhere((c) => removedIds.contains(c.id) || (isHa && isHomeAssistantContact(c, prefs)));
              await saveContacts(contacts);

              syncCloudVault();

              for (final id in removedIds) {
                if (id.isNotEmpty) {
                  await ChatDatabaseHelper.instance.deleteMessagesForRoom(id);
                }
              }
              _loadContactsAndChats();
            },
            child: Text(contact.isGroup ? (isCreator ? tr('Auflösen', 'Dissolve') : tr('Verlassen', 'Leave')) : tr('Löschen', 'Delete')),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ac = context.adlosColors;
    return Scaffold(
      appBar: AppBar(
        title: const AdlosLogo(fontSize: 32),
        centerTitle: true,
        backgroundColor: Colors.transparent,
        elevation: 0,
        actions: [
          IconButton(
            icon: Icon(Icons.sync, color: ac.textSecondary),
            tooltip: tr('Synchronisieren', 'Synchronize'),
            onPressed: () {
              _requestCatchUpSync();
              _loadContactsAndChats();
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(tr('Synchronisierung angefordert...', 'Synchronization requested...')),
                  duration: const Duration(seconds: 1),
                ),
              );
            },
          ),
          IconButton(
            icon: Icon(Icons.settings, color: ac.textSecondary),
            onPressed: _showSettingsDialog,
          ),
        ],
      ),
      body: _buildChatsTab(),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 10.0),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _openScanner,
                  icon: const Icon(Icons.person_add),
                  label: Text(tr('Kontakt hinzufügen', 'Add contact'), style: const TextStyle(fontWeight: FontWeight.bold)),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton.icon(
                  onPressed: _showCreateGroupDialog,
                  icon: const Icon(Icons.group_add),
                  label: Text(tr('Gruppe hinzufügen', 'Add group'), style: const TextStyle(fontWeight: FontWeight.bold)),
                  style: FilledButton.styleFrom(
                    backgroundColor: cs.primary,
                    foregroundColor: cs.onPrimary,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
