import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../core/crypto/encryption_helper.dart';
import '../../core/events/app_events.dart';
import '../datasources/local/database_helper.dart';

/// Generic helper service for HTTP-webhook bots and incoming media attachments.
/// Completely connector-agnostic (no Home Assistant REST/SSE/camera_proxy coupling).
class BotWebhookService {
  /// Returns true when [payload] is either a broadcast or explicitly targets [myId]/[myName].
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
    if (targets.isEmpty) return true;

    final myIdClean = myId.trim().toLowerCase();
    final myNameClean = myName.trim().toLowerCase();

    for (final t in targets) {
      final tClean = t.trim().toLowerCase();
      if (tClean == 'all' || tClean == '*' || tClean == 'alle' || tClean == 'everyone') {
        return true;
      }
      if (myIdClean.isNotEmpty && tClean == myIdClean) return true;
      if (myNameClean.isNotEmpty && tClean == myNameClean) return true;
    }

    return false;
  }

  /// Returns true when [s] looks like a media URI/path rather than human-readable message text.
  static bool isMediaOrUriString(String s) {
    final lower = s.trim().toLowerCase();
    if (lower.isEmpty) return false;
    if (lower.startsWith('data:image/') ||
        lower.startsWith('data:video/') ||
        lower.startsWith('file://')) {
      return true;
    }
    return lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.png') ||
        lower.endsWith('.gif') ||
        lower.endsWith('.webp') ||
        lower.endsWith('.mp4') ||
        lower.endsWith('.mov') ||
        lower.endsWith('.mkv') ||
        lower.endsWith('.webm');
  }

  /// Extracts a human-readable text field from a generic JSON webhook response.
  static String extractTextFromJson(dynamic item) {
    if (item == null) return '';
    if (item is String) return item.trim();
    if (item is Map) {
      for (final container in ['notification', 'data', 'payload']) {
        if (item[container] is Map) {
          final nested = extractTextFromJson(item[container]);
          if (nested.isNotEmpty) return nested;
        }
      }
      for (final key in ['text', 'message', 'content', 'response', 'title', 'speech']) {
        final val = item[key];
        if (val is String && val.trim().isNotEmpty) {
          return val.trim();
        }
      }
    }
    return '';
  }

  /// Extracts a media URL or data URI from a generic JSON webhook response.
  static String extractMediaFromJson(dynamic item) {
    if (item == null) return '';
    if (item is String) {
      final s = item.trim();
      final lower = s.toLowerCase();
      if (lower.startsWith('data:image/') ||
          lower.startsWith('data:video/') ||
          lower.startsWith('http://') ||
          lower.startsWith('https://')) {
        return s;
      }
      return '';
    }
    if (item is Map) {
      if (item['attachment'] is Map) {
        final att = item['attachment'] as Map;
        for (final k in ['url', 'image', 'file', 'media_url']) {
          final v = att[k]?.toString().trim() ?? '';
          if (v.isNotEmpty) return v;
        }
      }
      for (final k in ['image', 'photo', 'picture', 'media_url', 'file_url', 'video']) {
        final v = item[k]?.toString().trim() ?? '';
        if (v.isNotEmpty) return v;
      }
      for (final container in ['data', 'notification', 'payload']) {
        if (item[container] is Map) {
          final nested = extractMediaFromJson(item[container]);
          if (nested.isNotEmpty) return nested;
        }
      }
    }
    return '';
  }

  /// Downloads or decodes a media URI (local path, base64 data URI, or HTTP/HTTPS URL)
  /// and saves it locally for offline playback/viewing.
  static Future<String> downloadAndSaveMediaFile(
    String rawMedia, {
    String? roomId,
    String? recordId,
    String? roomKey,
  }) async {
    final trimmed = rawMedia.trim();
    if (trimmed.isEmpty) return '';

    if (!kIsWeb) {
      final cleanPath = trimmed.startsWith('file://') ? trimmed.replaceFirst('file://', '') : trimmed;
      if (cleanPath.startsWith('/') && File(cleanPath).existsSync()) {
        return cleanPath;
      }
    }

    if (trimmed.startsWith('data:')) {
      if (kIsWeb) return trimmed;
      try {
        final mediaDir = await ChatDatabaseHelper.getLocalMediaDirectory();
        final fileId = recordId ?? 'media_${DateTime.now().millisecondsSinceEpoch}';
        final commaIdx = trimmed.indexOf(',');
        final b64Str = commaIdx != -1 ? trimmed.substring(commaIdx + 1) : trimmed;
        final bytes = base64Decode(b64Str);
        final isVideo = trimmed.contains('video');
        final ext = isVideo ? 'mp4' : 'jpg';
        final targetFile = File('$mediaDir/${fileId}_media.$ext');
        await targetFile.writeAsBytes(bytes);
        return targetFile.path;
      } catch (e) {
        debugPrint('Error decoding base64 data URI: $e');
        return '';
      }
    }

    if (!trimmed.startsWith('http://') && !trimmed.startsWith('https://')) {
      return '';
    }

    try {
      final resp = await http.get(Uri.parse(trimmed));
      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        Uint8List bytes = resp.bodyBytes;
        if (roomKey != null && roomKey.isNotEmpty) {
          try {
            bytes = EncryptionHelper.decryptBytes(bytes, roomKey);
          } catch (_) {}
        }
        final lower = trimmed.toLowerCase();
        final isVideo = lower.endsWith('.mp4') || lower.endsWith('.mov');
        final isPng = lower.endsWith('.png');
        if (kIsWeb) {
          final mime = isVideo ? 'video/mp4' : (isPng ? 'image/png' : 'image/jpeg');
          return 'data:$mime;base64,${base64Encode(bytes)}';
        }
        final mediaDir = await ChatDatabaseHelper.getLocalMediaDirectory();
        final fileId = recordId ?? 'media_${DateTime.now().millisecondsSinceEpoch}';
        final ext = isVideo ? 'mp4' : (isPng ? 'png' : 'jpg');
        final targetFile = File('$mediaDir/${fileId}_media.$ext');
        await targetFile.writeAsBytes(bytes);
        return targetFile.path;
      }
    } catch (e) {
      debugPrint('Error downloading media file: $e');
    }
    return '';
  }

  /// Stores a synchronous JSON response from a generic HTTP webhook bot as a local chat message.
  static Future<LocalChatMessage?> processIncomingWebhookPayload(
    Map<String, dynamic> msgMap, {
    required String targetRoomId,
    required String targetSender,
    bool markAsRead = true,
  }) async {
    final text = extractTextFromJson(msgMap);
    final rawMedia = extractMediaFromJson(msgMap);
    if (text.isEmpty && rawMedia.isEmpty) return null;

    final nowIso = DateTime.now().toUtc().toIso8601String();
    final msgId = (msgMap['id']?.toString().trim().isNotEmpty ?? false)
        ? msgMap['id'].toString().trim()
        : 'bot_in_${DateTime.now().millisecondsSinceEpoch}';

    String savedMediaPath = '';
    if (rawMedia.isNotEmpty) {
      savedMediaPath = await downloadAndSaveMediaFile(
        rawMedia,
        roomId: targetRoomId,
        recordId: msgId,
      );
    }

    final isVideo = rawMedia.toLowerCase().contains('video') ||
        rawMedia.toLowerCase().endsWith('.mp4') ||
        rawMedia.toLowerCase().endsWith('.mov');
    final type = savedMediaPath.isNotEmpty ? (isVideo ? 'video' : 'image') : 'text';

    final localMsg = LocalChatMessage(
      id: msgId,
      roomId: targetRoomId,
      sender: targetSender,
      type: type,
      text: text,
      fileLocalPath: savedMediaPath,
      created: nowIso,
      updated: nowIso,
      isMe: 0,
      isRead: markAsRead ? 1 : 0,
    );

    await ChatDatabaseHelper.instance.insertOrUpdateMessage(localMsg);
    globalMessageStream.add(localMsg.toRecordModel());
    return localMsg;
  }
}
