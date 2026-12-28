import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:pocketbase/pocketbase.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:http/http.dart' as http;

import '../../domain/models/contact.dart';
import '../network/pocketbase_manager.dart';
import '../notifications/notification_service.dart';
import 'time_tracking_service.dart';
import 'bot_command_registry.dart';
import 'work_lockscreen_service.dart';
import '../../presentation/widgets/cards/translated_message_widget.dart';
import '../session/user_session.dart';
import '../../data/repositories/contact_repository.dart';
import '../config/relay_config.dart';
import '../crypto/encryption_helper.dart';
import '../webrtc/webrtc_call_manager.dart';
import 'audio_autoplay_service.dart';

/// Resolves the room encryption key in a background isolate by checking the exact
/// roomId, both derived room IDs ('_' and '__'), the contactId itself, and warming
/// the in-memory room key cache from SecureKeyStore as a last resort.
Future<String> _resolveBackgroundRoomKey(
  String roomId,
  String? contactId,
  String myContactId,
) async {
  final candidates = <String>[roomId];
  final cId = (contactId ?? '').trim();
  final myId = myContactId.trim();
  if (cId.isNotEmpty) {
    if (myId.isNotEmpty) {
      candidates.add(EncryptionHelper.deriveRoomId(myId, cId));
      candidates.add(EncryptionHelper.deriveRoomIdAlt(myId, cId));
    }
    candidates.add(cId);
  }

  for (final cand in candidates.toSet()) {
    if (cand.isEmpty) continue;
    final key = await EncryptionHelper.getRoomKey(cand);
    if (key.isNotEmpty) {
      EncryptionHelper.cacheRoomKey(roomId, key);
      return key;
    }
  }

  // Warm the background isolate's room key cache so EncryptionHelper.decryptText
  // can try all stored keys if the room uses an alias/legacy ID.
  await EncryptionHelper.getAllRoomKeys();
  return '';
}

@pragma('vm:entry-point')
Future<void> handleIncomingPushRecord({
  required RecordModel record,
  required PocketBase client,
  required String sourceUrl,
  FlutterLocalNotificationsPlugin? notificationsPlugin,
  bool waitForAudioCompletion = false,
}) async {
  final msgId = record.id;
  if (!await shouldNotifyAndMarkMessage(msgId)) {
    debugPrint("DEBUG_NOTIF: Nachricht $msgId wurde bereits benachrichtigt. Überspringe.");
    return;
  }

  final sender = record.getStringValue('sender');
  final roomId = record.getStringValue('room');
  final type = record.getStringValue('type');

  // Silent control events (time tracking & web login) must never trigger push notifications.
  if (type == 'time_event' || type == 'web_login' || type == 'bot_commands') {
    return;
  }

  final prefs = await SharedPreferences.getInstance();
  await prefs.reload();
  final currentBgContactId = (prefs.getString('my_contact_id') ?? "").trim();

  // Don't notify if I am the sender of this message
  if (isMeSender(sender, prefs)) {
    return;
  }

  // Don't notify for notes to self
  final selfRoomId = EncryptionHelper.deriveRoomId(currentBgContactId, currentBgContactId);
  if (roomId == selfRoomId || roomId == currentBgContactId || roomId.startsWith('self_') || roomId.contains('self')) {
    return;
  }

  try {
    if (type == 'handshake') {
      if (await isHandshakeProcessed(record.id)) return;
      try {
        final payloadText = record.getStringValue('text');
        final payload = jsonDecode(payloadText);
        if (payload['type'] == 'handshake') {
          final senderId = payload['sender_id']?.toString() ?? '';
          final senderName = payload['sender_name']?.toString() ?? '';
          final proposedServer = payload['server_url']?.toString() ?? sourceUrl;
          final roomKey = payload['room_key']?.toString() ?? '';
          if (senderId.isNotEmpty && senderName.isNotEmpty && roomKey.isNotEmpty) {
            final contactsJson = prefs.getString('contacts_list') ?? '[]';
            final List<dynamic> decoded = jsonDecode(contactsJson);
            final existingIndex = decoded.indexWhere((c) => c['id'] == senderId);
            if (existingIndex >= 0) {
              decoded[existingIndex] = {
                'id': senderId,
                'name': senderName,
                'server_url': proposedServer,
              };
            } else {
              decoded.add({
                'id': senderId,
                'name': senderName,
                'server_url': proposedServer,
              });
            }
            await prefs.setString('contacts_list', jsonEncode(decoded));

            await EncryptionHelper.saveRoomKey(roomId, roomKey);

            final activeIds = prefs.getStringList('active_chats') ?? [];
            if (!activeIds.contains(senderId)) {
              activeIds.add(senderId);
              await prefs.setStringList('active_chats', activeIds);
            }

            await markHandshakeProcessed(record.id);
            try {
              await client.collection('messages').delete(record.id);
            } catch (_) {}

            syncFcmTopics();
          }
        }
      } catch (_) {}
      return;
    }

    if (type == 'server_migration') {
      try {
        final key = await EncryptionHelper.getRoomKey(roomId);
        final encryptedText = record.getStringValue('text');
        final decrypted = (key.isNotEmpty) ? EncryptionHelper.decryptText(encryptedText, key, roomId: roomId) : encryptedText;
        final payload = jsonDecode(decrypted);
        if (payload is Map<String, dynamic>) {
          final migratingContactId = payload['contact_id']?.toString() ?? payload['sender_id']?.toString() ?? '';
          final newServerUrl = payload['new_server_url']?.toString() ?? '';
          if (migratingContactId.isNotEmpty && newServerUrl.isNotEmpty && migratingContactId != currentBgContactId) {
            final contactsJson = prefs.getString('contacts_list') ?? '[]';
            final List<dynamic> decoded = jsonDecode(contactsJson);
            final cIdx = decoded.indexWhere((c) => c is Map && c['id'] == migratingContactId);
            if (cIdx >= 0) {
              decoded[cIdx]['server_url'] = newServerUrl;
              await prefs.setString('contacts_list', jsonEncode(decoded));
              debugPrint("BG: Server migration angewandt für Kontakt $migratingContactId -> $newServerUrl");
              syncFcmTopics();
            }
          }
        }
      } catch (e) {
        debugPrint("BG: Fehler bei server_migration: $e");
      }
      if (!isMeSender(sender, prefs)) {
        try {
          await client.collection('messages').delete(record.id);
        } catch (_) {}
      }
      return;
    }

    final contactsJson = prefs.getString('contacts_list') ?? '[]';
    List<dynamic> decoded = [];
    try {
      decoded = jsonDecode(contactsJson);
    } catch (_) {}
    final bgMyContactId = prefs.getString('my_contact_id') ?? '';
    final isHaDeleted = prefs.getBool('ha_bot_deleted') ?? false;

    Map<dynamic, dynamic>? matched;
    for (final c in decoded) {
      if (c is! Map) continue;
      final cId = c['id']?.toString() ?? '';
      final isGroup = c['is_group'] == true;
      final isBot = c['is_bot'] == true || cId == 'homeassistant_bot';
      if (isHaDeleted && cId == 'homeassistant_bot') continue;

      if (isBot) {
        final expectedRoomId = EncryptionHelper.deriveRoomId(bgMyContactId, cId);
        final expectedRoomIdAlt = EncryptionHelper.deriveRoomIdAlt(bgMyContactId, cId);
        if (cId == roomId || expectedRoomId == roomId || expectedRoomIdAlt == roomId) {
          matched = c;
          break;
        }
        continue;
      }

      if (isGroup) {
        if (cId == roomId) {
          matched = c;
          break;
        }
      } else {
        final expectedRoomId = EncryptionHelper.deriveRoomId(bgMyContactId, cId);
        final expectedRoomIdAlt = EncryptionHelper.deriveRoomIdAlt(bgMyContactId, cId);
        if (expectedRoomId == roomId || expectedRoomIdAlt == roomId || cId == roomId) {
          matched = c;
          break;
        }
      }
    }

    if (matched == null) {
      return;
    }

    final roomName = matched['name']?.toString() ?? sender;
    final contactId = matched['id']?.toString();
    if (contactId != null && contactId.isNotEmpty) {
      final activeIds = prefs.getStringList('active_chats') ?? [];
      if (!activeIds.contains(contactId)) {
        activeIds.add(contactId);
        await prefs.setStringList('active_chats', activeIds);
      }
    }

    final typeVal = record.getStringValue('type');

    if (typeVal == 'call_answer' || typeVal == 'call_candidate' || typeVal == 'time_event') {
      return;
    }
    if (typeVal == 'bot_commands') {
      final rawText = record.getStringValue('text');
      final roomKey = await _resolveBackgroundRoomKey(roomId, contactId, currentBgContactId);
      if (rawText.isNotEmpty) {
        try {
          final decrypted = (roomKey.isNotEmpty && !rawText.trim().startsWith('{'))
              ? EncryptionHelper.decryptText(
                  rawText,
                  roomKey,
                  roomId: roomId,
                  contactId: contactId ?? currentBgContactId,
                )
              : rawText;
          final parsed = jsonDecode(decrypted);
          if (parsed is Map<String, dynamic>) {
            await BotCommandRegistry.instance.handleIncomingPayload(roomId, parsed);
          }
        } catch (_) {}
      }
      return;
    }
    if (typeVal == 'work_schedule' || typeVal == 'scheduled_action') {
      final rawText = record.getStringValue('text');
      final roomKey = await _resolveBackgroundRoomKey(roomId, contactId, currentBgContactId);
      if (rawText.isNotEmpty) {
        try {
          final decrypted = EncryptionHelper.decryptText(
            rawText,
            roomKey,
            roomId: roomId,
            contactId: contactId ?? currentBgContactId,
          );
          final parsed = jsonDecode(decrypted);
          if (parsed is Map<String, dynamic>) {
            await WorkLockscreenService.handleIncomingScheduleEvent(
              parsed,
              plugin: notificationsPlugin ?? flutterLocalNotificationsPlugin,
            );
          }
        } catch (_) {}
      }
      return;
    }
    if (typeVal == 'call_hangup' || typeVal == 'call_reject') {
      try {
        await (notificationsPlugin ?? flutterLocalNotificationsPlugin).cancel(CALL_NOTIFICATION_ID);
      } catch (_) {}
      return;
    }
    if (typeVal == 'call_offer') {
      final rawText = record.getStringValue('text');
      final roomKey = await _resolveBackgroundRoomKey(roomId, contactId, currentBgContactId);
      String callerName = roomName;
      bool isVideo = false;
      String callId = '';
      String sdp = '';
      if (rawText.isNotEmpty) {
        try {
          final decrypted = EncryptionHelper.decryptText(rawText, roomKey, roomId: roomId, contactId: contactId ?? currentBgContactId);
          final payload = jsonDecode(decrypted);
          if (payload is Map<String, dynamic>) {
            callerName = payload['callerName']?.toString() ?? roomName;
            isVideo = payload['isVideo'] == true;
            callId = payload['callId']?.toString() ?? '';
            final rawSdp = payload['sdp']?.toString() ?? '';
            if (payload['sdp_z'] == true && rawSdp.isNotEmpty) {
              sdp = decompressSdp(rawSdp);
            } else {
              sdp = rawSdp;
            }
          }
        } catch (_) {}
      }

      final recordCreated = record.get<String>('created');
      if (isCallOfferStale(recordCreated)) {
        debugPrint(
          "DEBUG_NOTIF: Stale call_offer (${record.id}, callId=$callId, created=$recordCreated) ignoriert und verbrannt.",
        );
        try {
          await client.collection('messages').delete(record.id);
        } catch (_) {}
        try {
          await WebRTCCallManager().recordMissedIncomingCall(
            roomId: roomId,
            callerName: callerName,
            isVideo: isVideo,
            callId: callId,
            createdAt: recordCreated,
          );
        } catch (_) {}
        return;
      }

      try {
        final notifier = notificationsPlugin ?? flutterLocalNotificationsPlugin;
        final callDetails = AndroidNotificationDetails(
          'adlos_calls_channel_v2',
          'Adlos Anrufe',
          channelDescription: 'Eingehende Sprach- und Videoanrufe',
          icon: '@drawable/ic_stat_adlos',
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
          actions: const <AndroidNotificationAction>[
            AndroidNotificationAction(
              'action_call_reject',
              'Ablehnen',
              showsUserInterface: true,
              cancelNotification: true,
            ),
            AndroidNotificationAction(
              'action_call_accept',
              'Annehmen',
              showsUserInterface: true,
              cancelNotification: true,
            ),
          ],
        );
        await notifier.show(
          CALL_NOTIFICATION_ID,
          isVideo ? '📹 Eingehender Videoanruf' : '📞 Eingehender Anruf',
          '$callerName ruft an...',
          NotificationDetails(android: callDetails),
          payload: jsonEncode({
            'type': 'incoming_call',
            'callId': callId,
            'callerName': callerName,
            'isVideo': isVideo,
            'sdp': sdp,
            'roomId': roomId,
            'roomName': roomName,
            'serverUrl': sourceUrl,
            'created': recordCreated,
          }),
        );
      } catch (e) {
        debugPrint("DEBUG_NOTIF ERROR: Fehler bei Anruf-Benachrichtigung: $e");
      }
      return;
    }

    String content = 'Neue Nachricht';
    final rawText = record.getStringValue('text');
    final roomKey = await _resolveBackgroundRoomKey(roomId, contactId, currentBgContactId);
    String decryptedText = rawText;
    if (rawText.isNotEmpty) {
      try {
        decryptedText = EncryptionHelper.decryptText(
          rawText,
          roomKey,
          roomId: roomId,
          contactId: (contactId != null && contactId.isNotEmpty) ? contactId : currentBgContactId,
        );
      } catch (_) {
        decryptedText = rawText;
      }
      // Never display raw ciphertext (v2:... or base64:base64) in the notification popup
      if (EncryptionHelper.looksEncrypted(decryptedText)) {
        decryptedText = '';
      }
    }

    AdlosAudioMeta audioMeta = const AdlosAudioMeta(
      hasMeta: false,
      autoplay: false,
      urgent: false,
      displayText: '',
    );
    if (typeVal == 'audio') {
      audioMeta = AdlosAudioMeta.parse(decryptedText);
      if (audioMeta.hasMeta) {
        decryptedText = audioMeta.displayText;
      }
    }

    if (typeVal == 'audio') {
      content = decryptedText.isNotEmpty
          ? (audioMeta.urgent ? '🚨 $decryptedText' : '🎤 $decryptedText')
          : '🎤 Sprachnachricht';
    } else if (matched['is_bot'] == true || contactId == 'homeassistant_bot') {
      if (typeVal == 'image' || record.getStringValue('file').isNotEmpty) {
        content = decryptedText.isNotEmpty ? '📷 $decryptedText' : '📷 Foto';
      } else {
        content = decryptedText.isNotEmpty ? decryptedText : 'Neue Nachricht';
      }
    } else if (typeVal == 'text' || typeVal == 'link') {
      content = decryptedText.isNotEmpty ? decryptedText : 'Neue Nachricht';
    } else if (typeVal == 'task') {
      final rawText = record.getStringValue('text');
      final roomKey = await EncryptionHelper.getRoomKey(roomId);
      String taskTitle = 'Aufgabe / Termin';
      if (rawText.isNotEmpty) {
        try {
          final decrypted = EncryptionHelper.decryptText(rawText, roomKey, roomId: roomId);
          final taskMap = jsonDecode(decrypted);
          taskTitle = taskMap['title'] ?? 'Aufgabe / Termin';
          final fileField = record.getStringValue('file');
          String taskFileUrl = '';
          if (fileField.isNotEmpty) {
            taskFileUrl = client.files.getUrl(record, fileField).toString();
          }
          await saveIncomingTaskForCalendar(taskMap, record.id, sender, fileUrl: taskFileUrl, roomKey: roomKey, roomId: roomId);
        } catch (_) {}
      }
      content = '📌 Aufgabe: $taskTitle';
    } else if (typeVal == 'group_invite') {
      final rawText = record.getStringValue('text');
      final roomKey = await EncryptionHelper.getRoomKey(roomId);
      String groupName = 'Gruppe';
      if (rawText.isNotEmpty) {
        try {
          final decrypted = EncryptionHelper.decryptText(rawText, roomKey, roomId: roomId);
          final parsed = jsonDecode(decrypted);
          if (parsed is Map<String, dynamic>) {
            final groupId = parsed['id']?.toString() ?? '';
            groupName = parsed['name']?.toString() ?? 'Gruppe';
            final groupKey = parsed['group_key']?.toString() ?? '';
            final homeServer = parsed['home_server']?.toString() ?? (prefs.getString('server_url') ?? DefaultRelayConfig.defaultRelayUrl);
            final groupPhoto = parsed['group_photo']?.toString();
            final hasDropBot = parsed['has_drop_bot'] == true;
            final roomKind = parsed['room_kind']?.toString().toLowerCase().trim() ?? '';

            if (groupId.isNotEmpty && groupKey.isNotEmpty) {
              await addContact(groupId, groupName, homeServer, isGroup: true, avatarBase64: groupPhoto);
              await EncryptionHelper.saveRoomKey(groupId, groupKey);
              if (hasDropBot || roomKind == 'general') {
                await TimeTrackingService.registerDropBotRoom(groupId);
              }
              if (roomKind == 'general') {
                await TimeTrackingService.registerGeneralWorkRoom(groupId);
              }

              final activeIds = prefs.getStringList('active_chats') ?? [];
              if (!activeIds.contains(groupId)) {
                activeIds.add(groupId);
                await prefs.setStringList('active_chats', activeIds);
              }
            }
          }
        } catch (_) {}
      }
      content = '👥 Du wurdest zur Gruppe "$groupName" hinzugefügt!';
    } else if (typeVal == 'translated_text') {
      final rawText = record.getStringValue('text');
      final roomKey = await EncryptionHelper.getRoomKey(roomId);
      final lang = prefs.getString('app_language') ?? 'de';
      if (rawText.isNotEmpty) {
        final decrypted = EncryptionHelper.decryptText(rawText, roomKey, roomId: roomId);
        if (TranslatedMessagePayload.shouldHideForLanguage(decrypted, lang)) {
          return;
        }
        content = '🌐 ${TranslatedMessagePayload.previewForLanguage(decrypted, lang)}';
      } else {
        content = '🌐 Neue Nachricht';
      }
    } else if (typeVal == 'avatar_update') {
      final rawText = record.getStringValue('text');
      final roomKey = await EncryptionHelper.getRoomKey(roomId);
      String? newAvatar;
      final fileField = record.getStringValue('file');
      if (fileField.isNotEmpty) {
        try {
          final fileUrl = client.files.getUrl(record, fileField).toString();
          final resp = await http.get(Uri.parse(fileUrl));
          if (resp.statusCode == 200) {
            final decryptedBytes = EncryptionHelper.decryptBytes(resp.bodyBytes, roomKey);
            newAvatar = base64Encode(decryptedBytes);
          }
        } catch (_) {}
      }

      if (rawText.isNotEmpty) {
        try {
          final decrypted = EncryptionHelper.decryptText(rawText, roomKey, roomId: roomId);
          final parsed = jsonDecode(decrypted);
          if (parsed is Map<String, dynamic>) {
            final contactId = parsed['contact_id']?.toString() ?? '';
            newAvatar ??= parsed['avatar_base64']?.toString();

            if (contactId.isNotEmpty && newAvatar != null && newAvatar.isNotEmpty) {
              final contactsJson = prefs.getString('contacts_list') ?? '[]';
              final List<dynamic> decoded = jsonDecode(contactsJson);
              final existingIndex = decoded.indexWhere((c) => c is Map && c['id'] == contactId);
              if (existingIndex >= 0) {
                decoded[existingIndex]['avatar_base64'] = newAvatar;
                await prefs.setString('contacts_list', jsonEncode(decoded));
              }
            }
          }
        } catch (_) {}
      }
      content = '👤 Profilbild wurde aktualisiert.';
    } else if (typeVal == 'group_avatar_update') {
      final rawText = record.getStringValue('text');
      final roomKey = await EncryptionHelper.getRoomKey(roomId);
      String? newAvatar;
      final fileField = record.getStringValue('file');
      if (fileField.isNotEmpty) {
        try {
          final fileUrl = client.files.getUrl(record, fileField).toString();
          final resp = await http.get(Uri.parse(fileUrl));
          if (resp.statusCode == 200) {
            final decryptedBytes = EncryptionHelper.decryptBytes(resp.bodyBytes, roomKey);
            newAvatar = base64Encode(decryptedBytes);
          }
        } catch (_) {}
      }

      if (rawText.isNotEmpty) {
        try {
          final decrypted = EncryptionHelper.decryptText(rawText, roomKey, roomId: roomId);
          final parsed = jsonDecode(decrypted);
          if (parsed is Map<String, dynamic>) {
            final groupId = parsed['group_id']?.toString() ?? roomId;
            newAvatar ??= parsed['group_photo']?.toString();

            if (groupId.isNotEmpty && newAvatar != null && newAvatar.isNotEmpty) {
              final contactsJson = prefs.getString('contacts_list') ?? '[]';
              final List<dynamic> decoded = jsonDecode(contactsJson);
              final existingIndex = decoded.indexWhere((c) => c is Map && c['id'] == groupId);
              if (existingIndex >= 0) {
                decoded[existingIndex]['avatar_base64'] = newAvatar;
                await prefs.setString('contacts_list', jsonEncode(decoded));
              }
            }
          }
        } catch (_) {}
      }
      content = '👥 Gruppenbild wurde aktualisiert.';
    } else if (typeVal == 'video') {
      content = '🎥 Video';
    } else if (typeVal == 'audio') {
      content = '🎤 Sprachnachricht';
    }

    debugPrint("DEBUG_NOTIF: Versuche Benachrichtigung für Raum $roomId, Name: $roomName...");
    try {
      final notifier = notificationsPlugin ?? flutterLocalNotificationsPlugin;
      final AndroidNotificationDetails bgAndroidSpecifics =
          AndroidNotificationDetails(
        'adlos_chat_notifications_v5',
        'Adlos Benachrichtigungen',
        channelDescription: 'Pop-up Benachrichtigungen für neue Chat-Nachrichten und Termine mit Ton und Vibration',
        importance: Importance.max,
        priority: Priority.max,
        icon: '@drawable/ic_stat_adlos',
        showWhen: true,
        playSound: true,
        enableVibration: true,
        vibrationPattern: Int64List.fromList([0, 500, 250, 500]),
        category: AndroidNotificationCategory.message,
        audioAttributesUsage: AudioAttributesUsage.notification,
        onlyAlertOnce: false,
      );
      final NotificationDetails bgPlatformChannelSpecifics =
          NotificationDetails(android: bgAndroidSpecifics);

      final bgNotifId = chatNotificationIdForRoom(roomId);
      await notifier.show(
        bgNotifId,
        roomName,
        content,
        bgPlatformChannelSpecifics,
        payload: jsonEncode({'roomId': roomId, 'roomName': roomName}),
      );
      await AppNotificationService.trackActiveChatNotification(roomId, bgNotifId, prefs);
      debugPrint("DEBUG_NOTIF: Benachrichtigung erfolgreich angezeigt für $msgId.");
    } catch (e, stack) {
      debugPrint("DEBUG_NOTIF ERROR: Fehler beim Anzeigen der Benachrichtigung: $e");
      debugPrint("DEBUG_NOTIF STACK: $stack");
    }

    // Trigger background audio autoplay via FCM if autoplay/urgent flag or per-contact setting is active
    if (typeVal == 'audio') {
      final fileField = record.getStringValue('file');
      final remoteAudioUrl = fileField.isNotEmpty
          ? client.files.getUrl(record, fileField).toString()
          : null;
      if (remoteAudioUrl != null && remoteAudioUrl.isNotEmpty) {
        final playFuture = AudioAutoplayService.handleIncomingAudioAutoplay(
          messageId: msgId,
          roomId: roomId,
          contactId: contactId,
          meta: audioMeta,
          remoteFileUrl: remoteAudioUrl,
          roomKey: roomKey,
          myContactId: currentBgContactId,
          waitForCompletion: waitForAudioCompletion,
        );
        if (waitForAudioCompletion) {
          await playFuture;
        } else {
          unawaited(playFuture);
        }
      }
    }

  } catch (err) {
    debugPrint("Fehler bei Verarbeitung der eingehenden Nachricht $msgId: $err");
  }
}

@pragma('vm:entry-point')
Future<void> _firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  try {
    await Firebase.initializeApp();
  } catch (_) {}
  debugPrint("DEBUG_FCM: Background Silent Push empfangen: ${message.data}");

  final roomId = message.data['room']?.toString() ?? '';
  final msgId = message.data['msg_id']?.toString() ?? '';

  if (roomId.isEmpty && msgId.isEmpty) return;

  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final bgServerUrl = (prefs.getString('server_url') ?? DefaultRelayConfig.defaultRelayUrl).trim();
    final myId = (prefs.getString('my_contact_id') ?? '').trim();

    final List<String> candidateServers = [];
    void addCandidate(String url) {
      final clean = url.trim();
      if (clean.isNotEmpty && !candidateServers.contains(clean)) {
        candidateServers.add(clean);
      }
    }

    try {
      final contactsJson = prefs.getString('contacts_list') ?? '[]';
      final List<dynamic> decoded = jsonDecode(contactsJson);
      if (roomId.isNotEmpty) {
        for (final c in decoded) {
          if (c is! Map) continue;
          final cId = c['id']?.toString() ?? '';
          final sUrl = c['server_url']?.toString() ?? '';
          if (cId.isEmpty || sUrl.isEmpty) continue;
          final derived = EncryptionHelper.deriveRoomId(myId, cId);
          final derivedAlt = EncryptionHelper.deriveRoomIdAlt(myId, cId);
          if (cId == roomId || derived == roomId || derivedAlt == roomId) {
            addCandidate(sUrl);
          }
        }
      }
      addCandidate(bgServerUrl);
      addCandidate(prefs.getString('previous_server_url') ?? '');
      for (final c in decoded) {
        if (c is Map) {
          addCandidate(c['server_url']?.toString() ?? '');
        }
      }
    } catch (_) {
      addCandidate(bgServerUrl);
    }

    RecordModel? record;
    PocketBase? matchedClient;
    String matchedServerUrl = bgServerUrl;

    for (final sUrl in candidateServers) {
      final client = PocketBaseManager.getClient(sUrl);
      if (msgId.isNotEmpty) {
        try {
          record = await client.collection('messages').getOne(msgId);
        } catch (_) {}
      }
      if (record == null && roomId.isNotEmpty) {
        try {
          final list = await client.collection('messages').getList(
            page: 1,
            perPage: 1,
            filter: 'room = "$roomId"',
            sort: '-created',
          );
          if (list.items.isNotEmpty) {
            record = list.items.first;
          }
        } catch (_) {}
      }
      if (record != null) {
        matchedClient = client;
        matchedServerUrl = sUrl;
        break;
      }
    }

    if (record != null && matchedClient != null) {
      final FlutterLocalNotificationsPlugin bgNotifications = FlutterLocalNotificationsPlugin();
      const AndroidInitializationSettings initializationSettingsAndroid =
          AndroidInitializationSettings('@drawable/ic_stat_adlos');
      const InitializationSettings initializationSettings =
          InitializationSettings(android: initializationSettingsAndroid);
      await bgNotifications.initialize(initializationSettings);

      final AndroidFlutterLocalNotificationsPlugin? androidImplementation =
          bgNotifications.resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>();
      if (androidImplementation != null) {
        final AndroidNotificationChannel chatChannel = AndroidNotificationChannel(
          'adlos_chat_notifications_v5',
          'Adlos Benachrichtigungen',
          description: 'Benachrichtigungen mit Ton & Vibration für neue Chat-Nachrichten und Termine',
          importance: Importance.max,
          playSound: true,
          enableVibration: true,
          vibrationPattern: Int64List.fromList([0, 500, 250, 500]),
          audioAttributesUsage: AudioAttributesUsage.notification,
        );
        final AndroidNotificationChannel callChannel = AndroidNotificationChannel(
          'adlos_calls_channel_v2',
          'Adlos Anrufe',
          description: 'Eingehende Sprach- und Videoanrufe',
          importance: Importance.max,
          playSound: true,
          enableVibration: true,
          vibrationPattern: Int64List.fromList([0, 1000, 1000, 1000, 1000, 1000]),
          audioAttributesUsage: AudioAttributesUsage.notificationRingtone,
        );
        await androidImplementation.createNotificationChannel(chatChannel);
        await androidImplementation.createNotificationChannel(callChannel);
      }

      await handleIncomingPushRecord(
        record: record,
        client: matchedClient,
        sourceUrl: matchedServerUrl,
        notificationsPlugin: bgNotifications,
        waitForAudioCompletion: true,
      );
    }
  } catch (e) {
    debugPrint("DEBUG_FCM: Fehler in _firebaseMessagingBackgroundHandler: $e");
  }
}

@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) =>
    _firebaseMessagingBackgroundHandler(message);

Future<void> syncFcmTopics() async {
  if (kIsWeb || !Platform.isAndroid) return;
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final myId = (prefs.getString('my_contact_id') ?? myContactId).trim();
    if (myId.isNotEmpty) {
      final safeMyId = myId.replaceAll(RegExp(r'[^a-zA-Z0-9-_.~%]'), '_');
      await FirebaseMessaging.instance.subscribeToTopic('user_$safeMyId');
      await FirebaseMessaging.instance.subscribeToTopic('room_$safeMyId');
      debugPrint("DEBUG_FCM: Subscribed to topic user_$safeMyId and room_$safeMyId");
    }

    final contacts = await getContacts();
    for (final c in contacts) {
      if (c.id == 'homeassistant_bot') {
        await FirebaseMessaging.instance.subscribeToTopic('room_homeassistant_bot');
        debugPrint("DEBUG_FCM: Subscribed to topic room_homeassistant_bot");
        if (c.id != 'homeassistant_bot' && c.id.isNotEmpty) {
          final safeCId = c.id.replaceAll(RegExp(r'[^a-zA-Z0-9-_.~%]'), '_');
          await FirebaseMessaging.instance.subscribeToTopic('room_$safeCId');
        }
        if (myId.isNotEmpty) {
          for (final haId in {'homeassistant_bot', c.id}) {
            if (haId.isEmpty) continue;
            final derivedHaRoom = EncryptionHelper.deriveRoomId(myId, haId);
            final safeHaRoom = derivedHaRoom.replaceAll(RegExp(r'[^a-zA-Z0-9-_.~%]'), '_');
            await FirebaseMessaging.instance.subscribeToTopic('room_$safeHaRoom');

            final derivedHaRoomAlt = EncryptionHelper.deriveRoomIdAlt(myId, haId);
            final safeHaRoomAlt = derivedHaRoomAlt.replaceAll(RegExp(r'[^a-zA-Z0-9-_.~%]'), '_');
            await FirebaseMessaging.instance.subscribeToTopic('room_$safeHaRoomAlt');
            debugPrint("DEBUG_FCM: Subscribed to topic room_$safeHaRoom and room_$safeHaRoomAlt");
          }
        }
      } else {
        final roomId = c.isGroup
            ? c.id
            : EncryptionHelper.deriveRoomId(myId, c.id);
        if (roomId.isNotEmpty) {
          final safeRoomId = roomId.replaceAll(RegExp(r'[^a-zA-Z0-9-_.~%]'), '_');
          await FirebaseMessaging.instance.subscribeToTopic('room_$safeRoomId');
          debugPrint("DEBUG_FCM: Subscribed to topic room_$safeRoomId");
        }
        if (!c.isGroup) {
          final roomIdAlt = EncryptionHelper.deriveRoomIdAlt(myId, c.id);
          final safeRoomIdAlt = roomIdAlt.replaceAll(RegExp(r'[^a-zA-Z0-9-_.~%]'), '_');
          await FirebaseMessaging.instance.subscribeToTopic('room_$safeRoomIdAlt');
        }
      }
    }

    for (final r in ['322590c86f38827', '2bca4626a423e82', 'aa4abf373424cbc']) {
      await FirebaseMessaging.instance.subscribeToTopic('room_$r');
    }

    if (myId == 'i5mrlztjw7lfye5') {
      await FirebaseMessaging.instance.subscribeToTopic('room_1545b045378aeaf');
      debugPrint("DEBUG_FCM: Subscribed to legacy Samsung HA room room_1545b045378aeaf");
    }
    if (myId == 'xnybl9f6uqqfciq') {
      await FirebaseMessaging.instance.subscribeToTopic('room_e6650f702a9bcef');
      debugPrint("DEBUG_FCM: Subscribed to legacy Kai HA room room_e6650f702a9bcef");
    }
  } catch (e) {
    debugPrint("DEBUG_FCM: Fehler beim Synchronisieren der FCM-Topics: $e");
  }
}

