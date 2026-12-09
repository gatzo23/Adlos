import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import 'package:pocketbase/pocketbase.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../repositories/contact_repository.dart';
import '../../core/network/pocketbase_manager.dart';
import '../../core/session/user_session.dart';
import '../../core/crypto/encryption_helper.dart';
import '../../core/utils/media_thumbnail_helper.dart';
import '../datasources/local/database_helper.dart';

class MultipartRequestWithProgress extends http.MultipartRequest {
  final void Function(int bytes, int totalBytes) onProgress;

  MultipartRequestWithProgress(
    super.method,
    super.url, {
    required this.onProgress,
  });

  @override
  http.ByteStream finalize() {
    final byteStream = super.finalize();
    final total = contentLength;
    int bytes = 0;

    final transformer = StreamTransformer<List<int>, List<int>>.fromHandlers(
      handleData: (data, sink) {
        bytes += data.length;
        onProgress(bytes, total);
        sink.add(data);
      },
    );

    return http.ByteStream(byteStream.transform(transformer));
  }
}

Future<RecordModel> uploadMessageRecord({
  required String serverUrl,
  required Map<String, String> fields,
  required http.MultipartFile file,
  required void Function(double progress, int sentBytes, int totalBytes) onProgress,
}) async {
  final uri = Uri.parse('${serverUrl.trim()}/api/collections/messages/records');
  final request = MultipartRequestWithProgress('POST', uri, onProgress: (sent, total) {
    if (total > 0) {
      final p = sent / total;
      onProgress(p.clamp(0.0, 1.0), sent, total);
    }
  });

  request.fields.addAll(fields);
  request.files.add(file);

  final streamedResponse = await request.send();
  final response = await http.Response.fromStream(streamedResponse);

  if (response.statusCode >= 200 && response.statusCode < 300) {
    final Map<String, dynamic> data = jsonDecode(utf8.decode(response.bodyBytes));
    return RecordModel.fromJson(data);
  } else {
    throw Exception('Upload fehlgeschlagen (HTTP ${response.statusCode}): ${response.body}');
  }
}


Timer? _syncBroadcastDebounceTimer;

Future<void> broadcastSyncData({bool includeHistory = false}) async {
  if (includeHistory) {
    _syncBroadcastDebounceTimer?.cancel();
    return _doBroadcastSyncData(includeHistory: true);
  }

  _syncBroadcastDebounceTimer?.cancel();
  _syncBroadcastDebounceTimer = Timer(const Duration(milliseconds: 250), () {
    _doBroadcastSyncData(includeHistory: false);
  });
}

Future<void> _doBroadcastSyncData({bool includeHistory = false}) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final cId = (prefs.getString('my_contact_id') ?? myContactId).trim();
    final sUrl = (prefs.getString('server_url') ?? serverUrl).trim();
    final myU = (prefs.getString('username') ?? myUsername).trim();
    if (cId.isEmpty || sUrl.isEmpty) return;

    final deviceId = await getOrCreateDeviceSyncId();
    final contacts = await getContacts();
    final contactsJson = contacts.where((c) => !c.isSelf).map((e) => e.toJson()).toList();
    final activeChats = prefs.getStringList('active_chats') ?? [];
    final avatarBase64 = prefs.getString('my_avatar_base64') ?? '';

    final Map<String, String> roomKeys = {};
    final Map<String, List<Map<String, dynamic>>> recentHistory = {};

    final allPrefKeys = prefs.getKeys();
    for (final k in allPrefKeys) {
      if (k.startsWith('room_key_')) {
        final rId = k.replaceFirst('room_key_', '');
        final val = prefs.getString(k)?.trim() ?? '';
        if (val.isNotEmpty) {
          roomKeys[rId] = val;
        }
      }
    }

    for (final c in contacts) {
      final roomId = (c.id == 'homeassistant_bot' || c.isGroup || c.isBot)
          ? c.id
          : (c.isSelf ? 'self_$cId' : EncryptionHelper.deriveRoomId(cId, c.id));
      final key = prefs.getString('room_key_$roomId');
      if (key != null && key.isNotEmpty) {
        roomKeys[roomId] = key;
      }
      if (includeHistory) {
        try {
          final msgs = await ChatDatabaseHelper.instance.getMessagesForRoom(roomId, limit: 40);
          if (msgs.isNotEmpty) {
            final List<Map<String, dynamic>> exportedMsgs = [];
            for (final m in msgs) {
              final map = m.toMap();
              if (m.type == 'image' || m.type == 'video') {
                // Option A (Ephemeral Lazy Media): Nur kleines Thumbnail + Metadaten in extra_json mitsenden,
                // Originaldatei erst bei Klick on-demand via media_request übertragen.
                final extra = MediaThumbnailHelper.parseExtraJson(m.extraJson);
                if ((extra['thumbnail']?.toString() ?? '').isEmpty && m.fileLocalPath.isNotEmpty) {
                  final thumb = await MediaThumbnailHelper.createThumbnailDataUriForLocalMedia(
                    type: m.type,
                    localPath: m.fileLocalPath,
                  );
                  if (thumb != null && thumb.isNotEmpty) {
                    extra['thumbnail'] = thumb;
                  }
                }
                if (!kIsWeb && m.fileLocalPath.isNotEmpty && !m.fileLocalPath.startsWith('data:')) {
                  try {
                    final f = File(m.fileLocalPath);
                    if (f.existsSync()) {
                      extra['file_size'] = f.lengthSync();
                      extra['file_name'] ??= m.fileLocalPath.split(Platform.pathSeparator).last;
                    }
                  } catch (_) {}
                }
                if (extra.isNotEmpty) {
                  map['extra_json'] = jsonEncode(extra);
                }
                map['file_local_path'] = '';
              } else if (m.fileLocalPath.startsWith('data:')) {
                map['file_local_path'] = m.fileLocalPath;
              } else if (!kIsWeb && m.fileLocalPath.isNotEmpty) {
                try {
                  final f = File(m.fileLocalPath);
                  if (f.existsSync() && f.lengthSync() < 300 * 1024) {
                    final ext = m.fileLocalPath.split('.').last.toLowerCase();
                    final mime = (ext == 'wav') ? 'audio/wav' : 'application/octet-stream';
                    final b64 = base64Encode(f.readAsBytesSync());
                    map['file_local_path'] = 'data:$mime;base64,$b64';
                  } else {
                    map['file_local_path'] = '';
                  }
                } catch (_) {
                  map['file_local_path'] = '';
                }
              } else {
                map['file_local_path'] = '';
              }
              exportedMsgs.add(map);
            }
            recentHistory[roomId] = exportedMsgs;
          }
        } catch (_) {}
      }
    }

    final syncRoom = 'sync_$cId';
    final syncKey = await EncryptionHelper.getRoomKey(syncRoom);

    final deletedContactIds = prefs.getStringList('deleted_contact_ids') ?? [];
    final haBotDeleted = prefs.getBool('ha_bot_deleted') ?? false;

    final payloadMap = {
      'type': 'sync_data',
      'device_id': deviceId,
      'server_url': sUrl,
      'contacts_list': contactsJson,
      'active_chats': activeChats,
      'deleted_contact_ids': deletedContactIds,
      'ha_bot_deleted': haBotDeleted,
      'room_keys': roomKeys,
      'my_avatar_base64': avatarBase64,
      if (includeHistory && recentHistory.isNotEmpty) 'chat_history': recentHistory,
      'timestamp': DateTime.now().toUtc().toIso8601String(),
    };

    final rawJson = jsonEncode(payloadMap);
    final encryptedText = EncryptionHelper.encryptText(rawJson, syncKey);

    final pbClient = PocketBaseManager.getClient(sUrl);
    if (encryptedText.length > 4000) {
      final multipartFile = http.MultipartFile.fromBytes(
        'file',
        utf8.encode(encryptedText),
        filename: 'sync_data.enc',
        contentType: MediaType('application', 'octet-stream'),
      );
      await uploadMessageRecord(
        serverUrl: sUrl,
        fields: {
          'room': syncRoom,
          'type': 'sync_data',
          'sender': myU.isNotEmpty ? myU : 'Du',
          'text': 'FILE_PAYLOAD',
        },
        file: multipartFile,
        onProgress: (p, s, t) {},
      );
    } else {
      await pbClient.collection('messages').create(body: {
        'room': syncRoom,
        'type': 'sync_data',
        'sender': myU.isNotEmpty ? myU : 'Du',
        'text': encryptedText,
      });
    }
    debugPrint("broadcastSyncData: Sent sync_data to $syncRoom (device: $deviceId)");
  } catch (e) {
    debugPrint("broadcastSyncData error: $e");
  }
}

Future<void> mirrorOutgoingMessageToSyncRoom({
  required String targetRoomId,
  required String originalMessageId,
  required String type,
  required String text,
  String sender = '',
  String created = '',
  Uint8List? mediaBytes,
  String? fileName,
  String? localFilePath,
  String? thumbnailDataUri,
}) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final cId = (prefs.getString('my_contact_id') ?? myContactId).trim();
    final sUrl = (prefs.getString('server_url') ?? serverUrl).trim();
    final myU = (prefs.getString('username') ?? myUsername).trim();
    if (cId.isEmpty || sUrl.isEmpty) return;

    final deviceId = await getOrCreateDeviceSyncId();
    final syncRoom = 'sync_$cId';
    final syncKey = await EncryptionHelper.getRoomKey(syncRoom);

    final bool isLazyVisualMedia = (type == 'image' || type == 'video');
    String? effectiveThumbnail = thumbnailDataUri;
    int fileSize = mediaBytes?.length ?? 0;

    if (isLazyVisualMedia) {
      if ((effectiveThumbnail == null || effectiveThumbnail.isEmpty)) {
        effectiveThumbnail = await MediaThumbnailHelper.createThumbnailDataUriForLocalMedia(
          type: type,
          localPath: localFilePath ?? '',
          bytes: type == 'image' ? mediaBytes : null,
        );
      }
      if (fileSize == 0 && !kIsWeb && localFilePath != null && localFilePath.isNotEmpty) {
        try {
          final f = File(localFilePath);
          if (f.existsSync()) fileSize = f.lengthSync();
        } catch (_) {}
      }
    }

    final Map<String, dynamic> extraMeta = {};
    if (effectiveThumbnail != null && effectiveThumbnail.isNotEmpty) {
      extraMeta['thumbnail'] = effectiveThumbnail;
    }
    if (fileSize > 0) {
      extraMeta['file_size'] = fileSize;
    }
    if (fileName != null && fileName.isNotEmpty) {
      extraMeta['file_name'] = fileName;
    }

    final Map<String, dynamic> payloadMap = {
      'type': 'sync_message_mirror',
      'device_id': deviceId,
      'target_room_id': targetRoomId,
      'message_id': originalMessageId,
      'message_type': type,
      'sender': sender.isNotEmpty ? sender : (myU.isNotEmpty ? myU : 'Du'),
      'text': text,
      'file_name': fileName ?? '',
      'created': created.isNotEmpty ? created : DateTime.now().toUtc().toIso8601String(),
      if (extraMeta.isNotEmpty) 'extra_json': jsonEncode(extraMeta),
    };

    final rawJson = jsonEncode(payloadMap);
    final encryptedText = EncryptionHelper.encryptText(rawJson, syncKey);

    final pbClient = PocketBaseManager.getClient(sUrl);

    if (!isLazyVisualMedia && mediaBytes != null && mediaBytes.isNotEmpty) {
      final encryptedBytes = EncryptionHelper.encryptBytes(mediaBytes, syncKey);
      final multipartFile = http.MultipartFile.fromBytes(
        'file',
        encryptedBytes,
        filename: (fileName != null && fileName.isNotEmpty) ? '$fileName.enc' : 'mirror_media.enc',
        contentType: MediaType('application', 'octet-stream'),
      );
      await uploadMessageRecord(
        serverUrl: sUrl,
        fields: {
          'room': syncRoom,
          'type': 'sync_message_mirror',
          'sender': myU.isNotEmpty ? myU : 'Du',
          'text': encryptedText,
        },
        file: multipartFile,
        onProgress: (p, s, t) {},
      );
    } else if (encryptedText.length > 4000) {
      final multipartFile = http.MultipartFile.fromBytes(
        'file',
        utf8.encode(encryptedText),
        filename: 'mirror_payload.enc',
        contentType: MediaType('application', 'octet-stream'),
      );
      await uploadMessageRecord(
        serverUrl: sUrl,
        fields: {
          'room': syncRoom,
          'type': 'sync_message_mirror',
          'sender': myU.isNotEmpty ? myU : 'Du',
          'text': 'FILE_PAYLOAD',
        },
        file: multipartFile,
        onProgress: (p, s, t) {},
      );
    } else {
      await pbClient.collection('messages').create(body: {
        'room': syncRoom,
        'type': 'sync_message_mirror',
        'sender': myU.isNotEmpty ? myU : 'Du',
        'text': encryptedText,
      });
    }
    debugPrint("mirrorOutgoingMessageToSyncRoom: Mirrored $type ($originalMessageId) to $syncRoom (lazy=$isLazyVisualMedia)");
  } catch (e) {
    debugPrint("mirrorOutgoingMessageToSyncRoom error: $e");
  }
}

/// Fordert eine Original-Mediendatei (Bild/Video) on-demand verschlüsselt vom gekoppelten Peer-Gerät an.
Future<void> requestMediaFromPeer({
  required String messageId,
  required String roomId,
}) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final cId = (prefs.getString('my_contact_id') ?? myContactId).trim();
    final sUrl = (prefs.getString('server_url') ?? serverUrl).trim();
    final myU = (prefs.getString('username') ?? myUsername).trim();
    if (cId.isEmpty || sUrl.isEmpty || messageId.isEmpty) return;

    final deviceId = await getOrCreateDeviceSyncId();
    final syncRoom = 'sync_$cId';
    final syncKey = await EncryptionHelper.getRoomKey(syncRoom);

    final payload = jsonEncode({
      'type': 'media_request',
      'device_id': deviceId,
      'message_id': messageId,
      'room_id': roomId,
      'timestamp': DateTime.now().toUtc().toIso8601String(),
    });
    final encryptedText = EncryptionHelper.encryptText(payload, syncKey);

    final pbClient = PocketBaseManager.getClient(sUrl);
    await pbClient.collection('messages').create(body: {
      'room': syncRoom,
      'type': 'media_request',
      'sender': myU.isNotEmpty ? myU : 'Du',
      'text': encryptedText,
    });
    debugPrint("requestMediaFromPeer: Requested media for $messageId in $syncRoom");
  } catch (e) {
    debugPrint("requestMediaFromPeer error: $e");
  }
}

/// Beantwortet eine `media_request`-Anfrage, sofern die Originaldatei auf diesem Gerät lokal vorhanden ist.
/// Gibt `true` zurück, wenn die Datei gefunden und verschlüsselt gesendet wurde.
Future<bool> respondToMediaRequest({
  required String messageId,
  required String roomId,
  required String requesterDeviceId,
}) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final cId = (prefs.getString('my_contact_id') ?? myContactId).trim();
    final sUrl = (prefs.getString('server_url') ?? serverUrl).trim();
    final myU = (prefs.getString('username') ?? myUsername).trim();
    if (cId.isEmpty || sUrl.isEmpty || messageId.isEmpty) return false;

    final msg = await ChatDatabaseHelper.instance.getMessageById(messageId);
    if (msg == null) return false;

    Uint8List? rawBytes;
    String fileName = '';
    final extra = MediaThumbnailHelper.parseExtraJson(msg.extraJson);
    fileName = extra['file_name']?.toString() ?? '';

    if (msg.fileLocalPath.startsWith('data:')) {
      final commaIdx = msg.fileLocalPath.indexOf(',');
      if (commaIdx != -1) {
        rawBytes = base64Decode(msg.fileLocalPath.substring(commaIdx + 1).replaceAll(RegExp(r'\s+'), ''));
      }
    } else if (!kIsWeb) {
      String candidatePath = msg.fileLocalPath;
      if (candidatePath.isEmpty || !File(candidatePath).existsSync()) {
        candidatePath = await ChatDatabaseHelper.findExistingLocalMediaPath(messageId) ?? '';
      }
      if (candidatePath.isNotEmpty && File(candidatePath).existsSync()) {
        rawBytes = await File(candidatePath).readAsBytes();
        if (fileName.isEmpty) {
          fileName = candidatePath.split(Platform.pathSeparator).last;
        }
      }
    }

    if (rawBytes == null || rawBytes.isEmpty) {
      return false;
    }

    final deviceId = await getOrCreateDeviceSyncId();
    final syncRoom = 'sync_$cId';
    final syncKey = await EncryptionHelper.getRoomKey(syncRoom);

    final encryptedBytes = EncryptionHelper.encryptBytes(rawBytes, syncKey);
    final ext = msg.type == 'video' ? 'mp4' : (msg.type == 'audio' ? 'wav' : 'jpg');
    final safeFileName = fileName.isNotEmpty ? fileName : '${messageId}_media.$ext';

    final metaPayload = jsonEncode({
      'type': 'media_response',
      'device_id': deviceId,
      'target_device_id': requesterDeviceId,
      'message_id': messageId,
      'room_id': roomId.isNotEmpty ? roomId : msg.roomId,
      'message_type': msg.type,
      'file_name': safeFileName,
      'file_size': rawBytes.length,
      'timestamp': DateTime.now().toUtc().toIso8601String(),
    });
    final encryptedMeta = EncryptionHelper.encryptText(metaPayload, syncKey);

    final multipartFile = http.MultipartFile.fromBytes(
      'file',
      encryptedBytes,
      filename: '$safeFileName.enc',
      contentType: MediaType('application', 'octet-stream'),
    );

    await uploadMessageRecord(
      serverUrl: sUrl,
      fields: {
        'room': syncRoom,
        'type': 'media_response',
        'sender': myU.isNotEmpty ? myU : 'Du',
        'text': encryptedMeta,
      },
      file: multipartFile,
      onProgress: (p, s, t) {},
    );
    debugPrint("respondToMediaRequest: Uploaded encrypted media for $messageId (${rawBytes.length} bytes)");
    return true;
  } catch (e) {
    debugPrint("respondToMediaRequest error: $e");
    return false;
  }
}

