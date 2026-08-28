import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pocketbase/pocketbase.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class LocalChatMessage {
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

  LocalChatMessage({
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
    return {
      'id': id,
      'room_id': roomId,
      'sender': sender,
      'type': type,
      'text': text,
      'file_local_path': fileLocalPath,
      'created': created,
      'updated': updated,
      'is_me': isMe,
      'is_read': isRead,
      'extra_json': extraJson,
    };
  }

  factory LocalChatMessage.fromMap(Map<String, dynamic> map) {
    return LocalChatMessage(
      id: map['id']?.toString() ?? '',
      roomId: map['room_id']?.toString() ?? '',
      sender: map['sender']?.toString() ?? '',
      type: map['type']?.toString() ?? 'text',
      text: map['text']?.toString() ?? '',
      fileLocalPath: map['file_local_path']?.toString() ?? '',
      created: map['created']?.toString() ?? '',
      updated: map['updated']?.toString() ?? '',
      isMe: (map['is_me'] as int?) ?? 0,
      isRead: (map['is_read'] as int?) ?? 1,
      extraJson: map['extra_json']?.toString() ?? '',
    );
  }

  RecordModel toRecordModel() {
    return RecordModel.fromJson({
      'id': id,
      'created': created,
      'updated': updated,
      'collectionId': 'messages',
      'collectionName': 'messages',
      'room': roomId,
      'sender': sender,
      'type': type,
      'text': text,
      'file': fileLocalPath,
      'extra_json': extraJson,
    });
  }
}

class ChatDatabaseHelper {
  static final ChatDatabaseHelper instance = ChatDatabaseHelper._init();
  static Database? _database;

  // Web storage in-memory cache
  static final Map<String, LocalChatMessage> _webMessages = {};
  static bool _webLoaded = false;

  ChatDatabaseHelper._init();

  Future<void> _ensureWebLoaded() async {
    if (_webLoaded) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final jsonStr = prefs.getString('chat_db_messages_web');
      if (jsonStr != null && jsonStr.isNotEmpty) {
        final List list = jsonDecode(jsonStr);
        for (final item in list) {
          if (item is Map<String, dynamic>) {
            final msg = LocalChatMessage.fromMap(item);
            _webMessages[msg.id] = msg;
          }
        }
      }
    } catch (e) {
      debugPrint("Error loading web chat storage: $e");
    }
    _webLoaded = true;
  }

  Future<void> _saveWebMessages() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final list = _webMessages.values.map((m) => m.toMap()).toList();
      await prefs.setString('chat_db_messages_web', jsonEncode(list));
    } catch (e) {
      debugPrint("Error saving web chat storage: $e");
    }
  }

  Future<Database> get database async {
    if (_database != null) return _database!;
    _database = await _initDB('adlos_chat.db');
    return _database!;
  }

  Future<Database> _initDB(String filePath) async {
    if (!kIsWeb && (Platform.isLinux || Platform.isWindows || Platform.isMacOS)) {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    }
    final dbPath = await getDatabasesPath();
    final path = p.join(dbPath, filePath);

    return await openDatabase(
      path,
      version: 1,
      onCreate: _createDB,
    );
  }

  Future<void> _createDB(Database db, int version) async {
    await db.execute('''
      CREATE TABLE local_messages (
        id TEXT PRIMARY KEY,
        room_id TEXT NOT NULL,
        sender TEXT NOT NULL,
        type TEXT NOT NULL,
        text TEXT,
        file_local_path TEXT,
        created TEXT NOT NULL,
        updated TEXT NOT NULL,
        is_me INTEGER NOT NULL DEFAULT 0,
        is_read INTEGER NOT NULL DEFAULT 1,
        extra_json TEXT
      )
    ''');

    await db.execute('''
      CREATE INDEX idx_room_created ON local_messages (room_id, created DESC);
    ''');
  }

  Future<void> insertOrUpdateMessage(LocalChatMessage message) async {
    if (kIsWeb) {
      await _ensureWebLoaded();
      _webMessages[message.id] = message;
      await _saveWebMessages();
      return;
    }
    final db = await instance.database;
    await db.insert(
      'local_messages',
      message.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<LocalChatMessage>> getMessagesForRoom(String roomId, {int limit = 100, int offset = 0}) async {
    if (kIsWeb) {
      await _ensureWebLoaded();
      final list = _webMessages.values
          .where((m) => m.roomId == roomId)
          .toList();
      list.sort((a, b) => b.created.compareTo(a.created));
      if (offset >= list.length) return [];
      final end = (offset + limit < list.length) ? offset + limit : list.length;
      return list.sublist(offset, end);
    }
    final db = await instance.database;
    final maps = await db.query(
      'local_messages',
      where: 'room_id = ?',
      whereArgs: [roomId],
      orderBy: 'created DESC',
      limit: limit,
      offset: offset,
    );

    return maps.map((e) => LocalChatMessage.fromMap(e)).toList();
  }

  Future<List<LocalChatMessage>> getMediaForRoom(String roomId) async {
    if (kIsWeb) {
      await _ensureWebLoaded();
      final list = _webMessages.values
          .where((m) => m.roomId == roomId && (m.type == 'image' || m.type == 'video'))
          .toList();
      list.sort((a, b) => b.created.compareTo(a.created));
      return list;
    }
    final db = await instance.database;
    final maps = await db.query(
      'local_messages',
      where: 'room_id = ? AND (type = ? OR type = ?)',
      whereArgs: [roomId, 'image', 'video'],
      orderBy: 'created DESC',
    );
    return maps.map((e) => LocalChatMessage.fromMap(e)).toList();
  }

  Future<LocalChatMessage?> getMessageById(String id) async {
    if (kIsWeb) {
      await _ensureWebLoaded();
      return _webMessages[id];
    }
    final db = await instance.database;
    final maps = await db.query(
      'local_messages',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );

    if (maps.isNotEmpty) {
      return LocalChatMessage.fromMap(maps.first);
    }
    return null;
  }

  Future<void> deleteMessage(String id) async {
    if (kIsWeb) {
      await _ensureWebLoaded();
      _webMessages.remove(id);
      await _saveWebMessages();
      return;
    }
    final db = await instance.database;
    final msg = await getMessageById(id);
    if (msg != null && msg.fileLocalPath.isNotEmpty) {
      try {
        final f = File(msg.fileLocalPath);
        if (await f.exists()) {
          await f.delete();
        }
      } catch (e) {
        debugPrint("Error deleting local media file: $e");
      }
    }
    await db.delete('local_messages', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> deleteMessagesForRoom(String roomId) async {
    if (kIsWeb) {
      await _ensureWebLoaded();
      _webMessages.removeWhere((key, msg) => msg.roomId == roomId);
      await _saveWebMessages();
      return;
    }
    final db = await instance.database;
    await db.delete('local_messages', where: 'room_id = ?', whereArgs: [roomId]);
  }

  Future<void> updateMessageText(String id, String newText) async {
    if (kIsWeb) {
      await _ensureWebLoaded();
      final msg = _webMessages[id];
      if (msg != null) {
        _webMessages[id] = LocalChatMessage(
          id: msg.id,
          roomId: msg.roomId,
          sender: msg.sender,
          type: msg.type,
          text: newText,
          fileLocalPath: msg.fileLocalPath,
          created: msg.created,
          updated: DateTime.now().toUtc().toIso8601String(),
          isMe: msg.isMe,
          isRead: msg.isRead,
          extraJson: msg.extraJson,
        );
        await _saveWebMessages();
      }
      return;
    }
    final db = await instance.database;
    await db.update(
      'local_messages',
      {
        'text': newText,
        'updated': DateTime.now().toUtc().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> clearAllMessagesForRoom(String roomId) async {
    if (kIsWeb) {
      await _ensureWebLoaded();
      _webMessages.removeWhere((key, val) => val.roomId == roomId);
      await _saveWebMessages();
      return;
    }
    final db = await instance.database;
    final msgs = await getMessagesForRoom(roomId, limit: 10000);
    for (final m in msgs) {
      if (m.fileLocalPath.isNotEmpty) {
        try {
          final f = File(m.fileLocalPath);
          if (await f.exists()) await f.delete();
        } catch (_) {}
      }
    }
    await db.delete('local_messages', where: 'room_id = ?', whereArgs: [roomId]);
  }

  Future<int> getUnreadCount(String roomId) async {
    if (kIsWeb) {
      await _ensureWebLoaded();
      return _webMessages.values
          .where((m) => m.roomId == roomId && m.isRead == 0)
          .length;
    }
    final db = await instance.database;
    final res = await db.rawQuery(
      'SELECT COUNT(*) as count FROM local_messages WHERE room_id = ? AND is_read = 0',
      [roomId],
    );
    if (res.isNotEmpty) {
      return (res.first['count'] as int?) ?? 0;
    }
    return 0;
  }

  Future<void> markRoomAsRead(String roomId) async {
    if (kIsWeb) {
      await _ensureWebLoaded();
      bool changed = false;
      for (final key in _webMessages.keys.toList()) {
        final m = _webMessages[key]!;
        if (m.roomId == roomId && m.isRead == 0) {
          _webMessages[key] = LocalChatMessage(
            id: m.id,
            roomId: m.roomId,
            sender: m.sender,
            type: m.type,
            text: m.text,
            fileLocalPath: m.fileLocalPath,
            created: m.created,
            updated: m.updated,
            isMe: m.isMe,
            isRead: 1,
            extraJson: m.extraJson,
          );
          changed = true;
        }
      }
      if (changed) await _saveWebMessages();
      return;
    }
    final db = await instance.database;
    await db.update(
      'local_messages',
      {'is_read': 1},
      where: 'room_id = ? AND is_read = 0',
      whereArgs: [roomId],
    );
  }

  static Future<String> getLocalMediaDirectory() async {
    if (kIsWeb) return '';
    final appDir = await getApplicationDocumentsDirectory();
    final mediaDir = Directory(p.join(appDir.path, 'media'));
    if (!await mediaDir.exists()) {
      await mediaDir.create(recursive: true);
    }
    return mediaDir.path;
  }
}
