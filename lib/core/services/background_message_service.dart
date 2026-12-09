import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_background_service/flutter_background_service.dart';
import 'package:flutter_background_service_android/flutter_background_service_android.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:pocketbase/pocketbase.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:http/http.dart' as http;

import '../../domain/models/contact.dart';
import '../config/relay_config.dart';
import '../network/pocketbase_manager.dart';
import '../notifications/notification_constants.dart';
import '../notifications/notification_service.dart';
import '../session/user_session.dart';
import '../../data/repositories/contact_repository.dart';
import '../../data/services/home_assistant_service.dart';
import '../../data/services/sync_service.dart';
import '../crypto/encryption_helper.dart';
import '../../data/datasources/local/database_helper.dart';

@pragma('vm:entry-point')
Future<void> handleIncomingPushRecord({
  required RecordModel record,
  required PocketBase client,
  required String sourceUrl,
  FlutterLocalNotificationsPlugin? notificationsPlugin,
}) async {
  final msgId = record.id;
  if (!await shouldNotifyAndMarkMessage(msgId)) {
    debugPrint("DEBUG_NOTIF: Nachricht $msgId wurde bereits benachrichtigt. Überspringe.");
    return;
  }

  final sender = record.getStringValue('sender');
  final roomId = record.getStringValue('room');
  final type = record.getStringValue('type');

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

            await prefs.setString('room_key_$roomId', roomKey);

            final activeIds = prefs.getStringList('active_chats') ?? [];
            if (!activeIds.contains(senderId)) {
              activeIds.add(senderId);
              await prefs.setStringList('active_chats', activeIds);
            }

            await markHandshakeProcessed(record.id);
            try {
              await client.collection('messages').delete(record.id);
            } catch (_) {}

            try {
              FlutterBackgroundService().invoke('room_updated', {'roomId': roomId});
              FlutterBackgroundService().invoke('reloadListeners');
            } catch (_) {}

            syncFcmTopics();
          }
        }
      } catch (_) {}
      return;
    }

    if (type == 'server_migration') {
      try {
        final key = prefs.getString('room_key_$roomId') ?? '';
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
              try {
                FlutterBackgroundService().invoke('reloadListeners');
              } catch (_) {}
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
      final isBot = c['is_bot'] == true;
      final isHa = isHomeAssistantContact(Contact.fromJson(Map<String, dynamic>.from(c)), prefs);
      if (isHaDeleted && isHa) continue;

      if (isBot || isHa) {
        final expectedRoomId = EncryptionHelper.deriveRoomId(bgMyContactId, cId);
        final expectedRoomIdAlt = EncryptionHelper.deriveRoomIdAlt(bgMyContactId, cId);
        if (cId == roomId || expectedRoomId == roomId || expectedRoomIdAlt == roomId || (isHa && isHomeAssistantRoomId(roomId))) {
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

    final isHaBot = isHomeAssistantContact(Contact.fromJson(Map<String, dynamic>.from(matched)), prefs);
    final roomName = matched['name']?.toString() ?? (isHaBot ? 'Home Assistant' : sender);
    final contactId = matched['id']?.toString();
    if (contactId != null && contactId.isNotEmpty) {
      final activeIds = prefs.getStringList('active_chats') ?? [];
      if (!activeIds.contains(contactId)) {
        activeIds.add(contactId);
        await prefs.setStringList('active_chats', activeIds);
      }
    }

    final typeVal = record.getStringValue('type');
    String content = 'Neue Nachricht';
    final rawText = record.getStringValue('text');
    final roomKey = await EncryptionHelper.getRoomKey(roomId);
    String decryptedText = rawText;
    if (rawText.isNotEmpty) {
      try {
        decryptedText = EncryptionHelper.decryptText(rawText, roomKey, roomId: roomId);
      } catch (_) {
        decryptedText = rawText;
      }
    }

    if (isHaBot) {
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

            if (groupId.isNotEmpty && groupKey.isNotEmpty) {
              await addContact(groupId, groupName, homeServer, isGroup: true, avatarBase64: groupPhoto);
              await EncryptionHelper.saveRoomKey(groupId, groupKey);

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
        icon: '@mipmap/launcher_icon',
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

      final bgNotifId = roomId.hashCode & 0x7FFFFFFF;
      await notifier.show(
        bgNotifId,
        roomName,
        content,
        bgPlatformChannelSpecifics,
        payload: jsonEncode({'roomId': roomId, 'roomName': roomName}),
      );
      debugPrint("DEBUG_NOTIF: Benachrichtigung erfolgreich angezeigt für $msgId.");
    } catch (e, stack) {
      debugPrint("DEBUG_NOTIF ERROR: Fehler beim Anzeigen der Benachrichtigung: $e");
      debugPrint("DEBUG_NOTIF STACK: $stack");
    }

  } catch (err) {
    debugPrint("Fehler bei Verarbeitung der eingehenden Nachricht $msgId: $err");
  }
}

@pragma('vm:entry-point')
Future<void> _firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  debugPrint("DEBUG_FCM: Background Silent Push empfangen: ${message.data}");

  final roomId = message.data['room']?.toString() ?? '';
  final msgId = message.data['msg_id']?.toString() ?? '';

  if (roomId.isEmpty && msgId.isEmpty) return;

  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final bgServerUrl = prefs.getString('server_url') ?? DefaultRelayConfig.defaultRelayUrl;
    final client = PocketBaseManager.getClient(bgServerUrl);

    RecordModel? record;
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
      final FlutterLocalNotificationsPlugin bgNotifications = FlutterLocalNotificationsPlugin();
      const AndroidInitializationSettings initializationSettingsAndroid =
          AndroidInitializationSettings('@mipmap/launcher_icon');
      const InitializationSettings initializationSettings =
          InitializationSettings(android: initializationSettingsAndroid);
      await bgNotifications.initialize(initializationSettings);

      await handleIncomingPushRecord(
        record: record,
        client: client,
        sourceUrl: bgServerUrl,
        notificationsPlugin: bgNotifications,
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
      if (isHomeAssistantContact(c, prefs)) {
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

// FIX 2: Rückgabetyp von void auf Future<void> geändert
Future<void> initializeBackgroundService() async {
  final service = FlutterBackgroundService();

  await service.configure(
    androidConfiguration: AndroidConfiguration(
      onStart: onStart,
      autoStart: false, // Fix für Android 14+ Watchdog Crash
      autoStartOnBoot: false, // Wichtig für Android 14+, sonst crasht der Watchdog
      isForegroundMode: true,
      notificationChannelId: 'adlos_foreground_service',
      initialNotificationTitle: 'Adlos aktiv',
      initialNotificationContent: 'Läuft im Hintergrund...',
      foregroundServiceTypes: [AndroidForegroundType.remoteMessaging],
    ),
    iosConfiguration: IosConfiguration(autoStart: false),
  );

  if (!await service.isRunning()) {
    await service.startService();
  } else {
    service.invoke('reloadListeners');
  }
}

@pragma('vm:entry-point')
void onStart(ServiceInstance service) async {
  DartPluginRegistrant.ensureInitialized();

  final FlutterLocalNotificationsPlugin bgNotifications = FlutterLocalNotificationsPlugin();
  const AndroidInitializationSettings initializationSettingsAndroid =
      AndroidInitializationSettings('@mipmap/launcher_icon');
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

    const AndroidNotificationChannel foregroundChannel = AndroidNotificationChannel(
      'adlos_foreground_service',
      'Adlos Hintergrunddienst',
      description: 'Hintergrund-Synchronisation für neue Nachrichten',
      importance: Importance.low,
      playSound: false,
      enableVibration: false,
    );

    try {
      await androidImplementation.deleteNotificationChannel('adlos_chat_notifications');
      await androidImplementation.deleteNotificationChannel('adlos_chat_notifications_v3');
    } catch (_) {}
    await androidImplementation.createNotificationChannel(chatChannel);
    await androidImplementation.createNotificationChannel(foregroundChannel);
  }

  final prefs = await SharedPreferences.getInstance();
  final bgServerUrl = prefs.getString('server_url') ?? DefaultRelayConfig.defaultRelayUrl;

  final Set<String> bgUniqueServers = { bgServerUrl };
  final bgPrevServer = (prefs.getString('previous_server_url') ?? '').trim();
  if (bgPrevServer.isNotEmpty && bgPrevServer != bgServerUrl) {
    bgUniqueServers.add(bgPrevServer);
  }
  try {
    final contactsJson = prefs.getString('contacts_list') ?? '[]';
    final List<dynamic> decoded = jsonDecode(contactsJson);
    for (final c in decoded) {
      final sUrl = c['server_url']?.toString() ?? '';
      if (sUrl.isNotEmpty) {
        bgUniqueServers.add(sUrl);
      }
    }
  } catch (_) {}

  final Map<String, Future<void> Function()> bgSubscriptions = {};
  final Set<String> bgNotifiedMessageIds = {};

  late void Function(String) setupBgListener;

  Future<void> handleBgRecord(RecordModel record, PocketBase client, String sourceUrl) async {
    await handleIncomingPushRecord(
      record: record,
      client: client,
      sourceUrl: sourceUrl,
      notificationsPlugin: bgNotifications,
    );
  }

  setupBgListener = (String url) async {
    if (url.isEmpty) return;
    try {
      if (bgSubscriptions.containsKey(url)) {
        try {
          await bgSubscriptions[url]!();
        } catch (_) {}
        bgSubscriptions.remove(url);
      }

      final client = PocketBaseManager.getClient(url);
      final unsub = await client.collection('messages').subscribe('*', (e) async {
        if ((e.action == 'create' || e.action == 'update') && e.record != null) {
          await handleBgRecord(e.record!, client, url);
        }
      });
      bgSubscriptions[url] = unsub;
      debugPrint("DEBUG_NOTIF_BG: Abonniert auf $url im Hintergrund. ClientId: ${client.realtime.clientId}");
    } catch (e) {
      debugPrint("Fehler beim Abonnieren von $url im Hintergrund: $e");
    }
  };

  DateTime lastCheckTime = DateTime.now().subtract(const Duration(minutes: 15));

  Future<void> syncMissedMessages() async {
    final now = DateTime.now();
    final querySince = lastCheckTime.subtract(const Duration(minutes: 1));
    lastCheckTime = now;

    for (final url in Set<String>.from(bgUniqueServers)) {
      if (url.isEmpty) continue;
      try {
        final client = PocketBaseManager.getClient(url);
        final result = await client.collection('messages').getList(
          page: 1,
          perPage: 30,
          sort: '-created',
        );

        for (final record in result.items.reversed) {
          if (bgNotifiedMessageIds.contains(record.id)) continue;

          final createdStr = record.getStringValue('created');
          if (createdStr.isNotEmpty) {
            final createdTime = DateTime.tryParse(createdStr);
            if (createdTime != null) {
              final createdLocal = createdTime.toLocal();
              if (createdLocal.isBefore(querySince)) {
                bgNotifiedMessageIds.add(record.id);
                continue;
              }
            }
          }
          await handleBgRecord(record, client, url);
        }
      } catch (e) {
        debugPrint("DEBUG_NOTIF_BG: Catch-up Sync Fehler für $url: $e");
      }
    }
  }

  Timer? watchdogTimer;

  void startWatchdog() {
    watchdogTimer?.cancel();
    watchdogTimer = Timer.periodic(const Duration(minutes: 3), (timer) async {
      debugPrint("DEBUG_NOTIF_BG: Watchdog Heartbeat Tick gestartet...");

      // 1. Health check & reconnect dead subscriptions
      for (final url in Set<String>.from(bgUniqueServers)) {
        if (url.isEmpty) continue;
        bool healthy = false;
        try {
          final client = PocketBaseManager.getClient(url);
          final health = await client.health.check().timeout(const Duration(seconds: 8));
          if (health.code == 200) {
            healthy = true;
          }
        } catch (_) {
          healthy = false;
        }

        if (!healthy || !bgSubscriptions.containsKey(url)) {
          debugPrint("DEBUG_NOTIF_BG: Watchdog fand inaktiven Server $url. Reconnecting...");
          setupBgListener(url);
        }
      }

      // 2. Catch up on any missed messages
      await syncMissedMessages();

      // 3. Keep foreground service fresh
      try {
        if (service is AndroidServiceInstance) {
          final now = DateTime.now();
          final timeStr = "${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}";
          service.setForegroundNotificationInfo(
            title: 'Adlos aktiv',
            content: 'Synchronisation aktiv ($timeStr)',
          );
        }
      } catch (_) {}
    });
  }

  for (final url in bgUniqueServers) {
    setupBgListener(url);
  }

  // Initial catch up and start watchdog
  syncMissedMessages();
  startWatchdog();

  // Listen for reload event to refresh connections and SharedPreferences
  service.on('reloadListeners').listen((event) async {
    await prefs.reload();
    final updatedServerUrl = prefs.getString('server_url') ?? DefaultRelayConfig.defaultRelayUrl;
    final Set<String> updatedServers = { updatedServerUrl };
    final updatedPrevServer = (prefs.getString('previous_server_url') ?? '').trim();
    if (updatedPrevServer.isNotEmpty && updatedPrevServer != updatedServerUrl) {
      updatedServers.add(updatedPrevServer);
    }
    try {
      final contactsJson = prefs.getString('contacts_list') ?? '[]';
      final List<dynamic> decoded = jsonDecode(contactsJson);
      for (final c in decoded) {
        final sUrl = c['server_url']?.toString() ?? '';
        if (sUrl.isNotEmpty) {
          updatedServers.add(sUrl);
        }
      }
    } catch (_) {}

    bgUniqueServers.clear();
    bgUniqueServers.addAll(updatedServers);

    // Unsubscribe from existing listeners
    for (final unsub in bgSubscriptions.values) {
      try { await unsub(); } catch (_) {}
    }
    bgSubscriptions.clear();

    // Setup new listeners
    for (final url in bgUniqueServers) {
      setupBgListener(url);
    }

    await syncMissedMessages();
    startWatchdog();
  });

  service.on('stopService').listen((event) async {
    watchdogTimer?.cancel();
    for (final unsub in bgSubscriptions.values) {
      try { await unsub(); } catch (_) {}
    }
    bgSubscriptions.clear();
    service.stopSelf();
  });
}

