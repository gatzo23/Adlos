import 'package:pocketbase/pocketbase.dart';
import '../../core/utils/message_timestamp_utils.dart';

class ChatMessage {
  final String id;
  final String roomId;
  final String sender;
  final String type;
  final String text;
  final String fileLocalPath;
  final String created;
  final String updated;
  final int isMe;
  final int isRead;
  final String extraJson;

  ChatMessage({
    required this.id,
    required this.roomId,
    required this.sender,
    required this.type,
    required this.text,
    this.fileLocalPath = '',
    required this.created,
    required this.updated,
    this.isMe = 0,
    this.isRead = 1,
    this.extraJson = '',
  });

  Map<String, dynamic> toMap() {
    final normCreated = normalizeUtcTimestamp(created);
    final normUpdated = normalizeUtcTimestamp(updated);
    return {
      'id': id,
      'room_id': roomId,
      'sender': sender,
      'type': type,
      'text': text,
      'file_local_path': fileLocalPath,
      'created': normCreated,
      'updated': normUpdated,
      'is_me': isMe,
      'is_read': isRead,
      'extra_json': extraJson,
    };
  }

  factory ChatMessage.fromMap(Map<String, dynamic> map) {
    final rawCreated = normalizeUtcTimestamp(map['created']?.toString());
    final rawUpdated = normalizeUtcTimestamp(map['updated']?.toString());
    return ChatMessage(
      id: map['id']?.toString() ?? '',
      roomId: map['room_id']?.toString() ?? '',
      sender: map['sender']?.toString() ?? '',
      type: map['type']?.toString() ?? 'text',
      text: map['text']?.toString() ?? '',
      fileLocalPath: map['file_local_path']?.toString() ?? '',
      created: rawCreated,
      updated: rawUpdated,
      isMe: (map['is_me'] as int?) ?? 0,
      isRead: (map['is_read'] as int?) ?? 1,
      extraJson: map['extra_json']?.toString() ?? '',
    );
  }

  ChatMessage copyWith({
    String? id,
    String? roomId,
    String? sender,
    String? type,
    String? text,
    String? fileLocalPath,
    String? created,
    String? updated,
    int? isMe,
    int? isRead,
    String? extraJson,
  }) {
    return ChatMessage(
      id: id ?? this.id,
      roomId: roomId ?? this.roomId,
      sender: sender ?? this.sender,
      type: type ?? this.type,
      text: text ?? this.text,
      fileLocalPath: fileLocalPath ?? this.fileLocalPath,
      created: created ?? this.created,
      updated: updated ?? this.updated,
      isMe: isMe ?? this.isMe,
      isRead: isRead ?? this.isRead,
      extraJson: extraJson ?? this.extraJson,
    );
  }

  RecordModel toRecordModel() {
    final normCreated = normalizeUtcTimestamp(created);
    final normUpdated = normalizeUtcTimestamp(updated);
    return RecordModel.fromJson({
      'id': id,
      'created': normCreated,
      'updated': normUpdated,
      'collectionId': 'messages',
      'collectionName': 'messages',
      'room': roomId,
      'sender': sender,
      'type': type,
      'text': text,
      'file': fileLocalPath,
      'file_local_path': fileLocalPath,
      'extra_json': extraJson,
    });
  }
}

typedef LocalChatMessage = ChatMessage;
