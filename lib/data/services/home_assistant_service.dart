import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/models/contact.dart';
import '../../core/session/user_session.dart';
import '../../core/events/app_events.dart';
import '../../core/notifications/notification_service.dart';
import '../../core/crypto/encryption_helper.dart';
import '../../core/services/audio_autoplay_service.dart';
import '../datasources/local/database_helper.dart';

class HomeAssistantService {
  static String? gHaContactId;

  static bool isHomeAssistantContact(Contact? contact, [SharedPreferences? prefs]) {
    if (contact == null) return false;
    if (contact.id == 'homeassistant_bot' ||
        contact.id == 'home_assistant_local' ||
        contact.id == 'homeassistant') {
      return true;
    }
    if (contact.id.startsWith('ha_')) return true;
    if (gHaContactId != null && gHaContactId!.isNotEmpty && contact.id == gHaContactId) {
      return true;
    }
    if (prefs != null) {
      final savedHaId = prefs.getString('ha_contact_id');
      if (savedHaId != null && savedHaId.isNotEmpty && contact.id == savedHaId) {
        gHaContactId = savedHaId;
        return true;
      }
    }
    final nameLower = contact.name.trim().toLowerCase();
    if (nameLower == 'home assistant' || nameLower == 'homeassistant') {
      gHaContactId = contact.id;
      if (prefs != null) {
        prefs.setString('ha_contact_id', contact.id);
      }
      return true;
    }
    return false;
  }

  static bool isHomeAssistantRoomId(String roomId, [Contact? contact]) {
    if (roomId == 'homeassistant_bot' ||
        roomId == 'home_assistant_local' ||
        roomId == '322590c86f38827' ||
        roomId == '2bca4626a423e82' ||
        roomId == 'aa4abf373424cbc' ||
        roomId == '1545b045378aeaf' ||
        roomId == 'e6650f702a9bcef') {
      return true;
    }
    if (roomId.startsWith('ha_')) return true;
    if (gHaContactId != null && gHaContactId!.isNotEmpty) {
      if (roomId == gHaContactId) return true;
      if (myContactId.isNotEmpty && (
        EncryptionHelper.deriveRoomId(myContactId, gHaContactId!) == roomId ||
        EncryptionHelper.deriveRoomIdAlt(myContactId, gHaContactId!) == roomId
      )) {
        return true;
      }
      if (myUsername.isNotEmpty && (
        EncryptionHelper.deriveRoomId(myUsername, gHaContactId!) == roomId ||
        EncryptionHelper.deriveRoomIdAlt(myUsername, gHaContactId!) == roomId
      )) {
        return true;
      }
    }
    if (contact != null && isHomeAssistantContact(contact)) return true;
    return false;
  }

  static Future<void> registerUserWithHomeAssistant({
    required String haUrl,
    required String haToken,
    String? webhookId,
  }) async {
    final cleanUrl = haUrl.endsWith('/') ? haUrl.substring(0, haUrl.length - 1) : haUrl;
    if (cleanUrl.isEmpty || haToken.isEmpty) return;

    final prefs = await SharedPreferences.getInstance();
    final contactId = (prefs.getString('my_contact_id') ?? myContactId).trim();
    final name = getSavedUsername(prefs);
    if (contactId.isEmpty) return;

    final regMap = {
      'contact_id': contactId,
      'name': name.isNotEmpty ? name : 'Adlos User',
    };
    final payload = jsonEncode(regMap);

    // a) HTTP POST an /api/services/adlos/register_user mit Header Authorization: Bearer $finalToken
    try {
      final endpoint = Uri.parse('$cleanUrl/api/services/adlos/register_user');
      final resp = await http.post(
        endpoint,
        headers: {
          'Authorization': 'Bearer $haToken',
          'Content-Type': 'application/json',
        },
        body: payload,
      ).timeout(const Duration(seconds: 6));
      debugPrint("HA Registration (/api/services/adlos/register_user): Status ${resp.statusCode}");
    } catch (e) {
      debugPrint("HA Registration service call warning: $e");
    }

    // b) Falls im gescannten QR-Code eine webhookId vorhanden ist: POST an /api/webhook/$webhookId
    final effectiveWebhookId = (webhookId != null && webhookId.isNotEmpty)
        ? webhookId
        : (prefs.getString('ha_webhook_id') ?? '');

    if (effectiveWebhookId.isNotEmpty) {
      try {
        final webhookEndpoint = Uri.parse('$cleanUrl/api/webhook/$effectiveWebhookId');
        final resp = await http.post(
          webhookEndpoint,
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'type': 'register_user',
            'contact_id': contactId,
            'name': name.isNotEmpty ? name : 'Adlos User',
          }),
        ).timeout(const Duration(seconds: 6));
        debugPrint("HA Registration (/api/webhook/$effectiveWebhookId): Status ${resp.statusCode}");
      } catch (e) {
        debugPrint("HA Registration webhook call warning: $e");
      }
    }
  }

  static bool isGenericHaPingResponse(String str) {
    final s = str.trim();
    if (s.isEmpty) return true;
    if (s.contains("Befehl ''") || s.contains("Befehl \"\"")) return true;
    if (s.startsWith("Befehl ") && s.contains("ausgeführt")) return true;
    return false;
  }

  static bool isMediaOrCrypticString(String s) {
    final trimmed = s.trim();
    if (trimmed.isEmpty) return true;
    final lower = trimmed.toLowerCase();
    if (lower.startsWith('data:image/') ||
        lower.startsWith('data:video/') ||
        lower.startsWith('data:application/') ||
        lower.startsWith('data:audio/')) {
      return true;
    }
    if (lower.startsWith('/api/camera_proxy/') ||
        lower.contains('/api/camera_proxy/') ||
        lower.startsWith('camera.') ||
        lower.startsWith('/local/') ||
        lower.contains('/local/')) {
      return true;
    }
    if (lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.png') ||
        lower.endsWith('.gif') ||
        lower.endsWith('.webp') ||
        lower.endsWith('.mp4') ||
        lower.endsWith('.mov') ||
        lower.endsWith('.mkv') ||
        lower.endsWith('.webm')) {
      return true;
    }
    return false;
  }

  static bool matchesLocalRecipient(dynamic payload, String myId, String myName) {
    if (payload == null) return true;

    final targets = <String>[];

    void collectTargets(dynamic item) {
      if (item == null) return;
      if (item is String) {
        final s = item.trim();
        if (s.isNotEmpty) targets.add(s);
      } else if (item is List) {
        for (final sub in item) {
          collectTargets(sub);
        }
      } else if (item is Map) {
        for (final k in ['target', 'targets', 'user', 'users', 'recipient', 'recipients', 'to', 'for']) {
          if (item.containsKey(k) && item[k] != null) {
            collectTargets(item[k]);
          }
        }
        for (final containerKey in ['data', 'notification', 'payload']) {
          if (item.containsKey(containerKey) && item[containerKey] is Map) {
            collectTargets(item[containerKey]);
          }
        }
      }
    }

    collectTargets(payload);

    if (targets.isEmpty) {
      return true; // Broadcast / Für alle gedacht
    }

    final myIdClean = myId.trim().toLowerCase();
    final myNameClean = myName.trim().toLowerCase();

    for (final t in targets) {
      final tClean = t.trim().toLowerCase();
      if (tClean == 'all' || tClean == '*' || tClean == 'alle' || tClean == 'everyone') {
        return true;
      }
      if (myIdClean.isNotEmpty && tClean == myIdClean) {
        return true;
      }
      if (myNameClean.isNotEmpty && tClean == myNameClean) {
        return true;
      }
    }

    return false;
  }

  static String extractTextFromHaJson(dynamic item) {
    if (item == null) return '';
    if (item is String) {
      final str = item.trim();
      if (!isGenericHaPingResponse(str) && !isMediaOrCrypticString(str)) {
        return str;
      }
      return '';
    }
    if (item is Map<String, dynamic>) {
      if (item.containsKey('notification') && item['notification'] != null) {
        final res = extractTextFromHaJson(item['notification']);
        if (res.isNotEmpty) return res;
      }
      if (item.containsKey('data') && item['data'] != null) {
        final res = extractTextFromHaJson(item['data']);
        if (res.isNotEmpty) return res;
      }
      if (item.containsKey('payload') && item['payload'] != null) {
        final res = extractTextFromHaJson(item['payload']);
        if (res.isNotEmpty) return res;
      }
      if (item.containsKey('attachment') && item['attachment'] is Map) {
        final att = item['attachment'] as Map;
        final caption = att['caption'] ?? att['title'] ?? att['text'] ?? att['message'];
        if (caption != null && caption.toString().trim().isNotEmpty) {
          final str = caption.toString().trim();
          if (!isGenericHaPingResponse(str) && !isMediaOrCrypticString(str)) return str;
        }
      }

      final candidates = [
        item['text'],
        item['message'],
        item['content'],
        item['response'],
        item['payload'],
        item['title'],
        item['speech'],
      ];

      for (final cand in candidates) {
        if (cand != null && cand.toString().trim().isNotEmpty) {
          final str = cand.toString().trim();
          if (!isGenericHaPingResponse(str) && !isMediaOrCrypticString(str)) {
            return str;
          }
        }
      }
    }
    return '';
  }

  static String extractMediaFromHaJson(dynamic item) {
    if (item == null) return '';
    if (item is String) {
      final s = item.trim();
      final lower = s.toLowerCase();
      if (lower.startsWith('data:image/') ||
          lower.startsWith('data:video/') ||
          lower.endsWith('.jpg') ||
          lower.endsWith('.jpeg') ||
          lower.endsWith('.png') ||
          lower.endsWith('.webp') ||
          lower.endsWith('.gif') ||
          lower.endsWith('.mp4') ||
          lower.endsWith('.mov') ||
          lower.contains('/api/camera_proxy/') ||
          lower.startsWith('/api/') ||
          lower.startsWith('/local/') ||
          lower.startsWith('api/') ||
          lower.startsWith('local/') ||
          lower.startsWith('camera.')) {
        return s;
      }
      return '';
    }
    if (item is Map) {
      // 1. Check attachment map directly
      if (item.containsKey('attachment') && item['attachment'] != null) {
        final att = item['attachment'];
        if (att is Map) {
          final url = att['url'] ?? att['image'] ?? att['camera'] ?? att['file'] ?? att['path'];
          if (url != null && url.toString().trim().isNotEmpty) {
            return url.toString().trim();
          }
        } else if (att is String && att.trim().isNotEmpty) {
          return att.trim();
        }
      }

      // 2. Direct keys
      final directKeys = [
        'image',
        'photo',
        'picture',
        'media_url',
        'file_url',
        'file',
        'url',
        'video',
        'camera',
        'entity_id',
      ];
      for (final k in directKeys) {
        if (item.containsKey(k) && item[k] != null) {
          final val = item[k];
          if (val is String && val.trim().isNotEmpty) {
            final trimmed = val.trim();
            if (k == 'entity_id' || k == 'camera') {
              if (trimmed.toLowerCase().startsWith('camera.')) {
                return trimmed;
              }
            } else {
              return trimmed;
            }
          } else if (val is Map) {
            final extracted = extractMediaFromHaJson(val);
            if (extracted.isNotEmpty) return extracted;
          }
        }
      }

      // 3. String fields that could contain a camera entity or URL
      final stringCandidates = ['text', 'message', 'title', 'body', 'description'];
      for (final k in stringCandidates) {
        if (item.containsKey(k) && item[k] != null) {
          final val = item[k];
          if (val is String && val.trim().isNotEmpty) {
            final trimmed = val.trim();
            final lower = trimmed.toLowerCase();
            if (lower.startsWith('camera.') ||
                lower.contains('/api/camera_proxy/') ||
                lower.startsWith('/api/') ||
                lower.startsWith('/local/') ||
                lower.startsWith('api/') ||
                lower.startsWith('local/') ||
                lower.startsWith('data:image/') ||
                lower.endsWith('.jpg') ||
                lower.endsWith('.jpeg') ||
                lower.endsWith('.png') ||
                lower.endsWith('.webp') ||
                lower.endsWith('.gif') ||
                lower.endsWith('.mp4')) {
              return trimmed;
            }
          }
        }
      }

      // 4. Nested containers: data, notification, payload, params, event
      final containerKeys = ['data', 'notification', 'payload', 'params', 'event'];
      for (final c in containerKeys) {
        if (item.containsKey(c) && item[c] != null) {
          final extracted = extractMediaFromHaJson(item[c]);
          if (extracted.isNotEmpty) return extracted;
        }
      }
    }
    return '';
  }

  static Future<String> downloadAndSaveMediaFile(
    String rawMedia, {
    String? roomId,
    String? recordId,
    String? roomKey,
  }) async {
    final trimmed = rawMedia.trim();
    if (trimmed.isEmpty) return '';

    // 1. Local file path check (non-web only)
    if (!kIsWeb) {
      final cleanPath = trimmed.startsWith('file://') ? trimmed.replaceFirst('file://', '') : trimmed;
      if (cleanPath.startsWith('/') && File(cleanPath).existsSync()) {
        return cleanPath;
      }
    }

    // 2. Base64 data URI check
    if (trimmed.startsWith('data:image/') || trimmed.startsWith('data:video/') || trimmed.startsWith('data:')) {
      if (kIsWeb) return trimmed;
      try {
        final mediaDir = await ChatDatabaseHelper.getLocalMediaDirectory();
        final fileId = recordId ?? 'media_${DateTime.now().millisecondsSinceEpoch}';
        final commaIdx = trimmed.indexOf(',');
        final b64Str = commaIdx != -1 ? trimmed.substring(commaIdx + 1) : trimmed;
        final bytes = base64Decode(b64Str);
        final isVideo = trimmed.contains('video');
        final ext = isVideo ? 'mp4' : 'jpg';
        final targetFile = File('$mediaDir/${fileId}_snapshot.$ext');
        await targetFile.writeAsBytes(bytes);
        return targetFile.path;
      } catch (e) {
        debugPrint("Error decoding base64 data URI: $e");
      }
    }

    // 3. Resolve Home Assistant / relative URLs
    final prefs = await SharedPreferences.getInstance();
    final haUrl = (prefs.getString('ha_url') ?? '').trim();
    final haToken = (prefs.getString('ha_token') ?? '').trim();
    final cleanHaUrl = haUrl.endsWith('/') ? haUrl.substring(0, haUrl.length - 1) : haUrl;

    String targetUrl = trimmed;
    if (targetUrl.toLowerCase().startsWith('camera.')) {
      targetUrl = '$cleanHaUrl/api/camera_proxy/$targetUrl';
    } else if (targetUrl.startsWith('/')) {
      targetUrl = '$cleanHaUrl$targetUrl';
    } else if (!targetUrl.startsWith('http://') && !targetUrl.startsWith('https://')) {
      if (cleanHaUrl.isNotEmpty && (targetUrl.startsWith('api/') || targetUrl.startsWith('local/'))) {
        targetUrl = '$cleanHaUrl/$targetUrl';
      }
    }

    if (!targetUrl.startsWith('http://') && !targetUrl.startsWith('https://')) {
      return '';
    }

    try {
      final headers = <String, String>{};
      if (haToken.isNotEmpty && (targetUrl.contains('/api/') || targetUrl.contains('/local/') || (cleanHaUrl.isNotEmpty && targetUrl.startsWith(cleanHaUrl)))) {
        headers['Authorization'] = 'Bearer $haToken';
      }

      var resp = await http.get(Uri.parse(targetUrl), headers: headers);
      if (resp.statusCode == 401 && haToken.isNotEmpty && !headers.containsKey('Authorization')) {
        headers['Authorization'] = 'Bearer $haToken';
        resp = await http.get(Uri.parse(targetUrl), headers: headers);
      }

      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        Uint8List bytes = resp.bodyBytes;
        if (kIsWeb) {
          final isVideo = targetUrl.toLowerCase().endsWith('.mp4') || targetUrl.toLowerCase().endsWith('.mov');
          final isPng = targetUrl.toLowerCase().endsWith('.png');
          final mime = isVideo ? 'video/mp4' : (isPng ? 'image/png' : 'image/jpeg');
          return 'data:$mime;base64,${base64Encode(bytes)}';
        }

        final isHtml = (resp.headers['content-type']?.toLowerCase().contains('text/html') ?? false) ||
                       (bytes.length >= 6 && String.fromCharCodes(bytes.sublist(0, min(bytes.length, 20))).toLowerCase().contains('<html')) ||
                       (bytes.length >= 9 && String.fromCharCodes(bytes.sublist(0, min(bytes.length, 20))).toLowerCase().contains('<!doctype'));
        if (isHtml) {
          debugPrint("HTTP media download returned HTML instead of image for $targetUrl");
          return '';
        }

        final isPlainImage = (bytes.length >= 3 && bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) || // JPEG
                             (bytes.length >= 4 && bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47) || // PNG
                             (bytes.length >= 3 && bytes[0] == 0x47 && bytes[1] == 0x49 && bytes[2] == 0x46) || // GIF
                             (bytes.length >= 4 && bytes[0] == 0x52 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x46); // WEBP

        if (!isPlainImage) {
          final savedMyId = (prefs.getString('my_contact_id') ?? myContactId).trim();
          String effectiveKey = roomKey ?? '';
          if (effectiveKey.isEmpty && roomId != null && roomId.isNotEmpty) {
            effectiveKey = await EncryptionHelper.getRoomKey(roomId);
          }
          bytes = EncryptionHelper.decryptBytes(
            bytes,
            effectiveKey,
            roomId: roomId,
            contactId: savedMyId,
          );
        }

        final mediaDir = await ChatDatabaseHelper.getLocalMediaDirectory();
        final fileId = recordId ?? 'media_${DateTime.now().millisecondsSinceEpoch}';
        final isVideo = targetUrl.toLowerCase().endsWith('.mp4') || targetUrl.toLowerCase().endsWith('.mov');
        final ext = isVideo ? 'mp4' : (targetUrl.toLowerCase().endsWith('.png') ? 'png' : 'jpg');
        final targetFile = File('$mediaDir/${fileId}_snapshot.$ext');
        await targetFile.writeAsBytes(bytes);
        return targetFile.path;
      } else {
        debugPrint("HTTP media download failed with status ${resp.statusCode} for $targetUrl");
      }
    } catch (e) {
      debugPrint("Error downloading media from $targetUrl: $e");
    }

    if (kIsWeb) return targetUrl;
    return '';
  }

  static Future<LocalChatMessage?> processHomeAssistantIncomingMessage(
    Map<String, dynamic> msgMap, {
    bool markAsRead = false,
    String? targetRoomId,
    String? targetSender,
    Future<List<Contact>> Function()? getContactsFn,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final myId = (prefs.getString('my_contact_id') ?? myContactId).trim();
    final myName = getSavedUsername(prefs);

    if (!matchesLocalRecipient(msgMap, myId, myName)) {
      debugPrint("HA: Message ignored because recipient does not match local user '$myName' ($myId)");
      return null;
    }

    final text = extractTextFromHaJson(msgMap);
    final rawMedia = extractMediaFromHaJson(msgMap);

    // Ignore empty/generic ping responses
    if (text.isEmpty && rawMedia.isEmpty) return null;

    // Extract ID or generate a deterministic one
    final rawId = msgMap['id']?.toString() ?? msgMap['message_id']?.toString() ?? msgMap['notification_id']?.toString();
    final rawTs = msgMap['timestamp'];
    int? ts;
    if (rawTs is num) {
      ts = rawTs.toInt();
    } else if (rawTs is String) {
      ts = int.tryParse(rawTs);
    }

    final msgId = (rawId != null && rawId.isNotEmpty)
        ? rawId
        : 'ha_${ts ?? DateTime.now().millisecondsSinceEpoch}_${msgMap.hashCode}';

    // Deduplication check: Check if already stored in SQLite
    final existing = await ChatDatabaseHelper.instance.getMessageById(msgId);
    if (existing != null) {
      debugPrint("HA: Message '$msgId' already exists in local DB. Skipping duplicate.");
      return existing;
    }

    var type = msgMap['type']?.toString();
    if (type == null || type.isEmpty || type == 'text' || type == 'media') {
      if (rawMedia.isNotEmpty) {
        final lower = rawMedia.toLowerCase();
        if (lower.endsWith('.mp4') || lower.endsWith('.mov') || lower.endsWith('.mkv') || lower.endsWith('.webm')) {
          type = 'video';
        } else {
          type = 'image';
        }
      } else {
        type = 'text';
      }
    }

    String localFilePath = '';
    if (rawMedia.isNotEmpty) {
      try {
        localFilePath = await downloadAndSaveMediaFile(rawMedia, roomId: 'homeassistant_bot', recordId: msgId);
      } catch (e) {
        debugPrint("HA: Error downloading media '$rawMedia': $e");
      }
    }

    String cleanText = text.trim();
    if (cleanText.isNotEmpty) {
      final decrypted = EncryptionHelper.decryptText(
        cleanText,
        null,
        roomId: 'homeassistant_bot',
        contactId: myId,
      );
      if (decrypted != cleanText) {
        cleanText = decrypted;
      }
    }

    AdlosAudioMeta audioMeta = const AdlosAudioMeta(
      hasMeta: false,
      autoplay: false,
      urgent: false,
      displayText: '',
    );
    if (type == 'audio') {
      audioMeta = AdlosAudioMeta.parse(cleanText);
      if (audioMeta.hasMeta) {
        cleanText = audioMeta.displayText;
      }
    }

    String cleanFilePath = '';
    if (localFilePath.isNotEmpty && File(localFilePath).existsSync()) {
      cleanFilePath = localFilePath;
    } else if (rawMedia.startsWith('http://') || rawMedia.startsWith('https://') || rawMedia.startsWith('data:')) {
      cleanFilePath = rawMedia;
    }

    // Deduplication check: Only deduplicate recent messages (<30s) of the SAME type and same media/text
    final effectiveType = cleanFilePath.isNotEmpty ? type : (type == 'image' ? 'text' : type);
    final recent = await ChatDatabaseHelper.instance.getMessagesForRoom('homeassistant_bot', limit: 10);
    final thisTs = ts != null ? DateTime.fromMillisecondsSinceEpoch(ts, isUtc: true) : DateTime.now().toUtc();
    for (final m in recent) {
      if (m.type != effectiveType) continue;
      final mTs = DateTime.tryParse(m.created.replaceAll(' ', 'T'));
      final isWithinWindow = mTs != null && thisTs.difference(mTs).inSeconds.abs() <= 30;
      if (isWithinWindow) {
        final sameMedia = (cleanFilePath.isNotEmpty && m.fileLocalPath == cleanFilePath) ||
            (rawMedia.isNotEmpty &&
                m.fileLocalPath.isNotEmpty &&
                m.fileLocalPath.split('/').last == rawMedia.split('/').last);
        if (sameMedia) {
          debugPrint("HA: Deduplicating duplicate media message '${m.id}' within 30s");
          return m;
        }
        final sameText = cleanText.isNotEmpty && m.text.trim() == cleanText;
        if (sameText && cleanFilePath.isEmpty && m.fileLocalPath.isEmpty) {
          debugPrint("HA: Deduplicating duplicate text message '${m.id}' within 30s");
          return m;
        }
      }
    }

    final createdStr = ts != null
        ? DateTime.fromMillisecondsSinceEpoch(ts, isUtc: true).toIso8601String()
        : (msgMap['created']?.toString() ?? DateTime.now().toUtc().toIso8601String());

    final effectiveRoomId = (targetRoomId != null && targetRoomId.isNotEmpty)
        ? targetRoomId
        : (msgMap['room_id']?.toString() ?? msgMap['room']?.toString() ?? 'homeassistant_bot');

    final effectiveSender = (targetSender != null && targetSender.isNotEmpty)
        ? targetSender
        : (msgMap['sender']?.toString() ?? 'Bot');

    final localMsg = LocalChatMessage(
      id: msgId,
      roomId: effectiveRoomId,
      sender: effectiveSender,
      type: cleanFilePath.isNotEmpty ? type : (type == 'image' ? 'text' : type),
      text: cleanText,
      fileLocalPath: cleanFilePath,
      created: createdStr,
      updated: createdStr,
      isMe: 0,
      isRead: markAsRead ? 1 : 0,
    );

    // Persist to local database
    await ChatDatabaseHelper.instance.insertOrUpdateMessage(localMsg);

    // Ensure contact room exists and active in active_chats
    final activeIds = prefs.getStringList('active_chats') ?? [];
    if (!activeIds.contains(effectiveRoomId)) {
      activeIds.add(effectiveRoomId);
      await prefs.setStringList('active_chats', activeIds);
    }

    // Notify listeners so UI / Room list updates immediately
    globalMessageStream.add(localMsg.toRecordModel());
    globalRoomStream.add(localMsg.toRecordModel());

    if (localMsg.type == 'audio') {
      unawaited(
        AudioAutoplayService.handleIncomingAudioAutoplay(
          messageId: localMsg.id,
          roomId: effectiveRoomId,
          contactId: effectiveRoomId,
          meta: audioMeta,
          localFilePath: cleanFilePath,
          remoteFileUrl: rawMedia.startsWith('http') ? rawMedia : null,
          myContactId: myId,
          waitForCompletion: false,
        ),
      );
    }

    // Show notification if received while not viewing the room
    if (!markAsRead && !kIsWeb && Platform.isAndroid) {
      String displayTitle = effectiveSender;
      if (getContactsFn != null) {
        try {
          final contacts = await getContactsFn();
          final matched = contacts.firstWhere((c) => c.id == effectiveRoomId);
          displayTitle = matched.name;
        } catch (_) {}
      }
      String notifContent = cleanText.isNotEmpty ? cleanText : 'Neue Nachricht';
      if (type == 'image') notifContent = '📷 Foto';
      if (type == 'video') notifContent = '🎥 Video';
      if (type == 'audio') {
        notifContent = cleanText.isNotEmpty
            ? (audioMeta.urgent ? '🚨 $cleanText' : '🎤 $cleanText')
            : '🎤 Sprachnachricht';
      }
      showAppNotification(effectiveRoomId, displayTitle, notifContent);
    }

    return localMsg;
  }

  static Future<void> fetchHomeAssistantBacklog({
    required String haUrl,
    required String haToken,
    required String haWebhookId,
    Future<void> Function(LocalChatMessage msg)? onNewMessage,
    bool markAsRead = false,
  }) async {
    if (haUrl.isEmpty || haWebhookId.isEmpty) return;
    final cleanHaUrl = haUrl.endsWith('/') ? haUrl.substring(0, haUrl.length - 1) : haUrl;
    final pollUrl = Uri.parse('$cleanHaUrl/api/webhook/$haWebhookId?mode=poll&token=$haToken');
    debugPrint("HA_POLL: Fetching backlog from $pollUrl");

    try {
      final headers = <String, String>{};
      if (haToken.isNotEmpty) {
        headers['Authorization'] = 'Bearer $haToken';
      }
      final resp = await http.get(pollUrl, headers: headers).timeout(const Duration(seconds: 10));
      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        final body = utf8.decode(resp.bodyBytes).trim();
        if (body.isEmpty) return;
        final parsed = jsonDecode(body);
        List<dynamic> items = [];
        if (parsed is List) {
          items = parsed;
        } else if (parsed is Map<String, dynamic>) {
          if (parsed['messages'] is List) {
            items = parsed['messages'];
          } else {
            items = [parsed];
          }
        }
        for (final item in items) {
          if (item is Map<String, dynamic>) {
            final rawId = item['id']?.toString() ?? item['message_id']?.toString() ?? item['notification_id']?.toString();
            if (rawId != null && rawId.isNotEmpty) {
              final existing = await ChatDatabaseHelper.instance.getMessageById(rawId);
              if (existing != null) continue;
            }
            final msg = await processHomeAssistantIncomingMessage(item, markAsRead: markAsRead);
            if (msg != null && onNewMessage != null) {
              await onNewMessage(msg);
            }
          }
        }
      } else {
        debugPrint("HA_POLL: Backlog poll returned status ${resp.statusCode}");
      }
    } catch (e) {
      debugPrint("HA_POLL: Error fetching backlog: $e");
    }
  }
}

// Global accessor shortcuts for backwards compatibility
String? get gHaContactId => HomeAssistantService.gHaContactId;
set gHaContactId(String? val) => HomeAssistantService.gHaContactId = val;

bool isHomeAssistantContact(Contact? contact, [SharedPreferences? prefs]) =>
    HomeAssistantService.isHomeAssistantContact(contact, prefs);

bool isHomeAssistantRoomId(String roomId, [Contact? contact]) =>
    HomeAssistantService.isHomeAssistantRoomId(roomId, contact);

Future<void> registerUserWithHomeAssistant({
  required String haUrl,
  required String haToken,
  String? webhookId,
}) =>
    HomeAssistantService.registerUserWithHomeAssistant(
      haUrl: haUrl,
      haToken: haToken,
      webhookId: webhookId,
    );

bool isGenericHaPingResponse(String str) =>
    HomeAssistantService.isGenericHaPingResponse(str);

bool isMediaOrCrypticString(String s) =>
    HomeAssistantService.isMediaOrCrypticString(s);

bool matchesLocalRecipient(dynamic payload, String myId, String myName) =>
    HomeAssistantService.matchesLocalRecipient(payload, myId, myName);

String extractTextFromHaJson(dynamic item) =>
    HomeAssistantService.extractTextFromHaJson(item);

String extractMediaFromHaJson(dynamic item) =>
    HomeAssistantService.extractMediaFromHaJson(item);

Future<String> downloadAndSaveMediaFile(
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

Future<LocalChatMessage?> processHomeAssistantIncomingMessage(
  Map<String, dynamic> msgMap, {
  bool markAsRead = false,
  String? targetRoomId,
  String? targetSender,
  Future<List<Contact>> Function()? getContactsFn,
}) =>
    HomeAssistantService.processHomeAssistantIncomingMessage(
      msgMap,
      markAsRead: markAsRead,
      targetRoomId: targetRoomId,
      targetSender: targetSender,
      getContactsFn: getContactsFn,
    );

Future<void> fetchHomeAssistantBacklog({
  required String haUrl,
  required String haToken,
  required String haWebhookId,
  Future<void> Function(LocalChatMessage msg)? onNewMessage,
  bool markAsRead = false,
}) =>
    HomeAssistantService.fetchHomeAssistantBacklog(
      haUrl: haUrl,
      haToken: haToken,
      haWebhookId: haWebhookId,
      onNewMessage: onNewMessage,
      markAsRead: markAsRead,
    );
