import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import 'package:image/image.dart' as img;
import 'package:pocketbase/pocketbase.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../repositories/contact_repository.dart';
import '../../core/network/pocketbase_manager.dart';
import '../../core/session/user_session.dart';
import '../../core/crypto/encryption_helper.dart';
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

/// Komprimiert ein Foto im Background-Isolate auf eine kompakte Web-Vorschau (max. 800 px, JPEG q=68),
/// damit aktuelle Fotos sicher unter dem 1-MB-Nginx-Upload-Limit im Sync-Paket ankommen.
Uint8List? _compressImageForWebSync(Uint8List rawBytes) {
  if (!EncryptionHelper.hasImageMagicBytes(rawBytes)) return null;
  if (rawBytes.length <= 45 * 1024) return rawBytes;
  try {
    final decoded = img.decodeImage(rawBytes);
    if (decoded == null) return null;
    img.Image target = decoded;
    if (decoded.width > 800 || decoded.height > 800) {
      target = decoded.width >= decoded.height
          ? img.copyResize(decoded, width: 800)
          : img.copyResize(decoded, height: 800);
    }
    final jpg = img.encodeJpg(target, quality: 68);
    return Uint8List.fromList(jpg);
  } catch (_) {
    return null;
  }
}

class _MediaSyncCandidate {
  final Map<String, dynamic> msgMap;
  final String localPath;
  final String created;
  final String type;
  final String roomId;
  final bool isSelf;

  _MediaSyncCandidate({
    required this.msgMap,
    required this.localPath,
    required this.created,
    required this.type,
    required this.roomId,
    this.isSelf = false,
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

    final Map<String, String> roomKeys = await EncryptionHelper.getAllRoomKeys();
    final Map<String, List<Map<String, dynamic>>> recentHistory = {};
    final List<_MediaSyncCandidate> mediaCandidates = [];

    final syncKeyForExport = await EncryptionHelper.getRoomKey('sync_$cId');
    if (syncKeyForExport.isNotEmpty) {
      roomKeys['sync_$cId'] = syncKeyForExport;
    }

    for (final c in contacts) {
      final isHaContact = c.id == 'homeassistant_bot' ||
          c.id.startsWith('ha_') ||
          c.name.toLowerCase().contains('home assistant');
      final roomId = (isHaContact || c.isGroup || c.isBot)
          ? c.id
          : (c.isSelf ? 'self_$cId' : EncryptionHelper.deriveRoomId(cId, c.id));
      final key = await EncryptionHelper.getRoomKey(roomId);
      if (key.isNotEmpty) {
        roomKeys[roomId] = key;
      }
      if (includeHistory) {
        try {
          List<LocalChatMessage> msgs;
          if (c.isBot || isHaContact) {
            final botRooms = <String>{
              roomId,
              c.id,
              EncryptionHelper.deriveRoomId(cId, c.id),
              EncryptionHelper.deriveRoomIdAlt(cId, c.id),
              if (isHaContact) ...[
                'homeassistant_bot',
                'home_assistant_local',
                '322590c86f38827',
                '2bca4626a423e82',
                'aa4abf373424cbc',
                'fa50f8b099bddfa',
                'e5912437fc4707e',
                '240f26a4c7ea1de',
              ],
            }.where((r) => r.isNotEmpty).toList();
            final botSenders = <String>{
              if (c.name.isNotEmpty) c.name,
              if (isHaContact) 'Home Assistant',
            }.toList();
            msgs = await ChatDatabaseHelper.instance.getMessagesForRoomsAndSenders(
              botRooms,
              senders: botSenders,
              limit: 40,
            );
          } else {
            msgs = await ChatDatabaseHelper.instance.getMessagesForRoom(roomId, limit: 40);
          }

          if (msgs.isNotEmpty) {
            final List<Map<String, dynamic>> exportedMsgs = [];
            for (final m in msgs) {
              final map = m.toMap();
              map['file_local_path'] = '';
              if (m.fileLocalPath.startsWith('data:image/') && m.fileLocalPath.length <= 180 * 1024) {
                mediaCandidates.add(_MediaSyncCandidate(
                  msgMap: map,
                  localPath: m.fileLocalPath,
                  created: m.created,
                  type: m.type,
                  roomId: roomId,
                  isSelf: c.isSelf,
                ));
              } else if (!kIsWeb && m.fileLocalPath.isNotEmpty && (m.type == 'image' || m.fileLocalPath.toLowerCase().endsWith('.jpg') || m.fileLocalPath.toLowerCase().endsWith('.jpeg') || m.fileLocalPath.toLowerCase().endsWith('.png') || m.fileLocalPath.toLowerCase().endsWith('.webp'))) {
                mediaCandidates.add(_MediaSyncCandidate(
                  msgMap: map,
                  localPath: m.fileLocalPath,
                  created: m.created,
                  type: m.type,
                  roomId: roomId,
                  isSelf: c.isSelf,
                ));
              }
              exportedMsgs.add(map);
            }
            recentHistory[roomId] = exportedMsgs;
          }
        } catch (_) {}
      }
    }

    // Reserve guaranteed slots for "Notizen an mich" (self chat) and distribute remaining slots fairly
    // across all other chats (round-robin newest-first) so high-volume bots/groups never starve self-chat photos!
    if (includeHistory && mediaCandidates.isNotEmpty) {
      int cmpNewest(_MediaSyncCandidate a, _MediaSyncCandidate b) =>
          b.created.replaceAll(' ', 'T').compareTo(a.created.replaceAll(' ', 'T'));

      final selfCandidates = mediaCandidates.where((c) => c.isSelf).toList()..sort(cmpNewest);
      final otherByRoom = <String, List<_MediaSyncCandidate>>{};
      for (final c in mediaCandidates.where((c) => !c.isSelf)) {
        otherByRoom.putIfAbsent(c.roomId, () => []).add(c);
      }
      for (final list in otherByRoom.values) {
        list.sort(cmpNewest);
      }

      final orderedCandidates = <_MediaSyncCandidate>[];
      // 1. Guarantee up to 8 newest photos from "Notizen an mich" first.
      orderedCandidates.addAll(selfCandidates.take(8));

      // 2. Fair round-robin across all other rooms (newest per room first).
      final roomQueues = otherByRoom.values.toList()
        ..sort((a, b) => cmpNewest(a.first, b.first));
      bool addedAny = true;
      int round = 0;
      while (addedAny) {
        addedAny = false;
        for (final q in roomQueues) {
          if (round < q.length) {
            orderedCandidates.add(q[round]);
            addedAny = true;
          }
        }
        round++;
      }
      // 3. Any remaining older self-chat photos if budget allows.
      if (selfCandidates.length > 8) {
        orderedCandidates.addAll(selfCandidates.skip(8));
      }

      const int maxTotalMediaB64Chars = 580 * 1024; // ~580 KB base64 -> encrypted multipart stays safely < 900 KB
      const int maxEmbeddedPhotos = 20;
      int usedMediaChars = 0;
      int embeddedCount = 0;

      final List<Map<String, dynamic>> embeddedPhotoMaps = [];
      for (final cand in orderedCandidates) {
        if (embeddedCount >= maxEmbeddedPhotos || usedMediaChars >= maxTotalMediaB64Chars) {
          break;
        }
        try {
          if (cand.localPath.startsWith('data:')) {
            if (usedMediaChars + cand.localPath.length <= maxTotalMediaB64Chars) {
              cand.msgMap['file_local_path'] = cand.localPath;
              embeddedPhotoMaps.add(cand.msgMap);
              usedMediaChars += cand.localPath.length;
              embeddedCount++;
            }
            continue;
          }

          final f = File(cand.localPath);
          if (!await f.exists()) continue;
          final fileLen = await f.length();
          if (fileLen <= 0 || fileLen > 12 * 1024 * 1024) continue;

          final rawBytes = await f.readAsBytes();
          final compressed = await compute(_compressImageForWebSync, rawBytes);
          if (compressed == null || compressed.isEmpty) continue;

          final dataUri = 'data:image/jpeg;base64,${base64Encode(compressed)}';
          if (usedMediaChars + dataUri.length <= maxTotalMediaB64Chars) {
            cand.msgMap['file_local_path'] = dataUri;
            embeddedPhotoMaps.add(cand.msgMap);
            usedMediaChars += dataUri.length;
            embeddedCount++;
          }
        } catch (_) {}
      }
      debugPrint("broadcastSyncData: Embedded $embeddedCount recent photos ($usedMediaChars chars) for web sync.");

      // Keep oldest photos droppable if total JSON exceeds safe proxy budget (~680 KB raw -> ~910 KB encrypted)
      while (embeddedPhotoMaps.isNotEmpty) {
        final probeSize = jsonEncode(recentHistory).length;
        if (probeSize <= 660 * 1024) break;
        final oldest = embeddedPhotoMaps.removeLast();
        oldest['file_local_path'] = '';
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

    String rawJson = jsonEncode(payloadMap);
    String encryptedText = EncryptionHelper.encryptText(rawJson, syncKey);

    // Final safety guard against HTTP 413 on strict 1 MB reverse proxies: drop embedded media if still > 920 KB
    if (encryptedText.length > 920 * 1024 && includeHistory && recentHistory.isNotEmpty) {
      for (final list in recentHistory.values) {
        for (final msg in list) {
          msg['file_local_path'] = '';
        }
      }
      rawJson = jsonEncode(payloadMap);
      encryptedText = EncryptionHelper.encryptText(rawJson, syncKey);
      debugPrint("broadcastSyncData: Trimmed media to stay under 1MB proxy limit (${encryptedText.length} bytes).");
    }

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
    debugPrint("broadcastSyncData: Sent sync_data to $syncRoom (device: $deviceId, size: ${encryptedText.length} bytes)");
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
    };

    final rawJson = jsonEncode(payloadMap);
    final encryptedText = EncryptionHelper.encryptText(rawJson, syncKey);

    final pbClient = PocketBaseManager.getClient(sUrl);

    if (mediaBytes != null && mediaBytes.isNotEmpty) {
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
    } else {
      await pbClient.collection('messages').create(body: {
        'room': syncRoom,
        'type': 'sync_message_mirror',
        'sender': myU.isNotEmpty ? myU : 'Du',
        'text': encryptedText,
      });
    }
    debugPrint("mirrorOutgoingMessageToSyncRoom: Mirrored $type ($originalMessageId) to $syncRoom");
  } catch (e) {
    debugPrint("mirrorOutgoingMessageToSyncRoom error: $e");
  }
}

