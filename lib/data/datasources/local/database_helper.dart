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

import '../../../../core/utils/message_timestamp_utils.dart';
import '../../../../domain/models/chat_message.dart';
export '../../../../domain/models/chat_message.dart';

class ChatDatabaseHelper {
  static final ChatDatabaseHelper instance = ChatDatabaseHelper._init();
  static Database? _database;

  // Web storage in-memory cache
  static final Map<String, LocalChatMessage> _webMessages = {};
  static bool _webLoaded = false;
  static Timer? _webSaveDebounceTimer;

  ChatDatabaseHelper._init();

  Future<void> _ensureWebLoaded() async {
    if (_webLoaded) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final jsonStr = prefs.getString('chat_db_messages_web');
      if (jsonStr != null && jsonStr.isNotEmpty) {
        final List list = jsonDecode(jsonStr);
        for (final item in list) {
          if (item is Map) {
            final msg = LocalChatMessage.fromMap(Map<String, dynamic>.from(item));
            _webMessages[msg.id] = msg;
          }
        }
      }
    } catch (e) {
      debugPrint("Error loading web chat storage: $e");
    }
    _webLoaded = true;
  }

  void _scheduleWebSave() {
    _webSaveDebounceTimer?.cancel();
    _webSaveDebounceTimer = Timer(const Duration(milliseconds: 250), () {
      unawaited(_saveWebMessages());
    });
  }

  Future<void> _saveWebMessages() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final list = _webMessages.values.map((m) => m.toMap()).toList();
      await prefs.setString('chat_db_messages_web', jsonEncode(list));
    } catch (e) {
      try {
        final prefs = await SharedPreferences.getInstance();
        final compactList = _webMessages.values.map((m) {
          final map = m.toMap();
          final path = map['file_local_path']?.toString() ?? '';
          if (path.startsWith('data:') && path.length > 4096) {
            map['file_local_path'] = '';
          }
          return map;
        }).toList();
        await prefs.setString('chat_db_messages_web', jsonEncode(compactList));
      } catch (e2) {
        debugPrint("Error saving web chat storage: $e2");
      }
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
      version: 2,
      onCreate: _createDB,
      onUpgrade: _upgradeDB,
    );
  }

  Future<void> _upgradeDB(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      try {
        final rows = await db.query('local_messages', columns: ['id', 'created', 'updated']);
        final batch = db.batch();
        for (final row in rows) {
          final id = row['id']?.toString();
          if (id == null || id.isEmpty) continue;
          final normCreated = normalizeUtcTimestamp(row['created']?.toString());
          final normUpdated = normalizeUtcTimestamp(row['updated']?.toString());
          batch.update(
            'local_messages',
            {'created': normCreated, 'updated': normUpdated},
            where: 'id = ?',
            whereArgs: [id],
          );
        }
        await batch.commit(noResult: true);
      } catch (e) {
        debugPrint('Error normalizing legacy message timestamps in DB v2 upgrade: $e');
      }
    }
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
    var msgToSave = message.copyWith(
      created: normalizeUtcTimestamp(message.created),
      updated: normalizeUtcTimestamp(message.updated),
    );

    if (kIsWeb) {
      await _ensureWebLoaded();
      final existing = _webMessages[message.id];
      if (existing != null && msgToSave.fileLocalPath.isEmpty && existing.fileLocalPath.isNotEmpty) {
        msgToSave = msgToSave.copyWith(fileLocalPath: existing.fileLocalPath);
      }
      _webMessages[msgToSave.id] = msgToSave;
      _scheduleWebSave();
      return;
    }

    final db = await instance.database;
    final existing = await getMessageById(message.id);
    if (existing != null && msgToSave.fileLocalPath.isEmpty && existing.fileLocalPath.isNotEmpty) {
      msgToSave = msgToSave.copyWith(fileLocalPath: existing.fileLocalPath);
    }

    if (msgToSave.fileLocalPath.isEmpty) {
      final localPath = await findExistingLocalMediaPath(msgToSave.id);
      if (localPath != null && localPath.isNotEmpty) {
        msgToSave = msgToSave.copyWith(fileLocalPath: localPath);
      }
    } else if (!msgToSave.fileLocalPath.startsWith('data:') && !File(msgToSave.fileLocalPath).existsSync()) {
      if (existing != null && existing.fileLocalPath.isNotEmpty && (existing.fileLocalPath.startsWith('data:') || File(existing.fileLocalPath).existsSync())) {
        msgToSave = msgToSave.copyWith(fileLocalPath: existing.fileLocalPath);
      } else {
        final localPath = await findExistingLocalMediaPath(msgToSave.id);
        if (localPath != null && localPath.isNotEmpty) {
          msgToSave = msgToSave.copyWith(fileLocalPath: localPath);
        }
      }
    }

    if (msgToSave.fileLocalPath.isNotEmpty) {
      invalidateMediaIndexCache(msgToSave.id);
    }
    await db.insert(
      'local_messages',
      msgToSave.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> insertOrUpdateMessages(List<LocalChatMessage> messages) async {
    if (messages.isEmpty) return;
    if (kIsWeb) {
      await _ensureWebLoaded();
      for (final message in messages) {
        var msgToSave = message.copyWith(
          created: normalizeUtcTimestamp(message.created),
          updated: normalizeUtcTimestamp(message.updated),
        );
        final existing = _webMessages[message.id];
        if (existing != null && msgToSave.fileLocalPath.isEmpty && existing.fileLocalPath.isNotEmpty) {
          msgToSave = msgToSave.copyWith(fileLocalPath: existing.fileLocalPath);
        }
        _webMessages[msgToSave.id] = msgToSave;
      }
      await _saveWebMessages();
      return;
    }
    for (final message in messages) {
      await insertOrUpdateMessage(message);
    }
  }

  Future<List<LocalChatMessage>> getMessagesForRoom(String roomId, {int limit = 100, int offset = 0}) async {
    if (kIsWeb) {
      await _ensureWebLoaded();
      final list = _webMessages.values
          .where((m) => m.roomId == roomId)
          .toList();
      list.sort((a, b) => compareTimestampsDesc(a.created, a.id, b.created, b.id));
      if (offset >= list.length) return [];
      final end = (offset + limit < list.length) ? offset + limit : list.length;
      return list.sublist(offset, end);
    }
    final db = await instance.database;
    final maps = await db.query(
      'local_messages',
      where: 'room_id = ?',
      whereArgs: [roomId],
      orderBy: "replace(created, ' ', 'T') DESC, id DESC",
      limit: limit,
      offset: offset,
    );

    final list = maps.map((e) => LocalChatMessage.fromMap(e)).toList();
    list.sort((a, b) => compareTimestampsDesc(a.created, a.id, b.created, b.id));
    if (!kIsWeb) {
      for (int i = 0; i < list.length; i++) {
        final m = list[i];
        final isMedia = (m.type == 'image' || m.type == 'video' || m.type == 'audio');
        final pathBroken = m.fileLocalPath.isEmpty || (!m.fileLocalPath.startsWith('data:') && !File(m.fileLocalPath).existsSync());
        if (isMedia && pathBroken) {
          final found = await findExistingLocalMediaPath(m.id);
          if (found != null && found.isNotEmpty) {
            list[i] = m.copyWith(fileLocalPath: found);
            unawaited(db.update('local_messages', {'file_local_path': found}, where: 'id = ?', whereArgs: [m.id]));
          }
        }
      }
    }
    return list;
  }

  Future<List<LocalChatMessage>> getMessagesForRoomsAndSenders(
    List<String> roomIds, {
    List<String> senders = const [],
    int limit = 100,
    int offset = 0,
  }) async {
    final cleanRooms = roomIds.where((r) => r.isNotEmpty).toSet().toList();
    final cleanSenders = senders.where((s) => s.isNotEmpty).toSet().toList();

    if (kIsWeb) {
      await _ensureWebLoaded();
      final list = _webMessages.values
          .where((m) => cleanRooms.contains(m.roomId) || (cleanSenders.isNotEmpty && cleanSenders.contains(m.sender)))
          .toList();
      list.sort((a, b) => compareTimestampsDesc(a.created, a.id, b.created, b.id));
      if (offset >= list.length) return [];
      final end = (offset + limit < list.length) ? offset + limit : list.length;
      return list.sublist(offset, end);
    }
    final db = await instance.database;
    final whereClauses = <String>[];
    final whereArgs = <dynamic>[];

    if (cleanRooms.isNotEmpty) {
      final placeholders = List.filled(cleanRooms.length, '?').join(',');
      whereClauses.add('room_id IN ($placeholders)');
      whereArgs.addAll(cleanRooms);
    }
    if (cleanSenders.isNotEmpty) {
      final placeholders = List.filled(cleanSenders.length, '?').join(',');
      whereClauses.add('sender IN ($placeholders)');
      whereArgs.addAll(cleanSenders);
    }

    final whereStr = whereClauses.isNotEmpty ? whereClauses.join(' OR ') : '1=1';

    final maps = await db.query(
      'local_messages',
      where: whereStr,
      whereArgs: whereArgs,
      orderBy: "replace(created, ' ', 'T') DESC, id DESC",
      limit: limit,
      offset: offset,
    );

    final list = maps.map((e) => LocalChatMessage.fromMap(e)).toList();
    list.sort((a, b) => compareTimestampsDesc(a.created, a.id, b.created, b.id));
    if (!kIsWeb) {
      for (int i = 0; i < list.length; i++) {
        final m = list[i];
        final isMedia = (m.type == 'image' || m.type == 'video' || m.type == 'audio');
        final pathBroken = m.fileLocalPath.isEmpty || (!m.fileLocalPath.startsWith('data:') && !File(m.fileLocalPath).existsSync());
        if (isMedia && pathBroken) {
          final found = await findExistingLocalMediaPath(m.id);
          if (found != null && found.isNotEmpty) {
            list[i] = m.copyWith(fileLocalPath: found);
            unawaited(db.update('local_messages', {'file_local_path': found}, where: 'id = ?', whereArgs: [m.id]));
          }
        }
      }
    }
    return list;
  }

  Future<List<LocalChatMessage>> getMediaForRoom(String roomId) async {
    if (kIsWeb) {
      await _ensureWebLoaded();
      final list = _webMessages.values
          .where((m) => m.roomId == roomId && (m.type == 'image' || m.type == 'video'))
          .toList();
      list.sort((a, b) => compareTimestampsDesc(a.created, a.id, b.created, b.id));
      return list;
    }
    final db = await instance.database;
    final maps = await db.query(
      'local_messages',
      where: 'room_id = ? AND (type = ? OR type = ?)',
      whereArgs: [roomId, 'image', 'video'],
      orderBy: "replace(created, ' ', 'T') DESC, id DESC",
    );
    final list = maps.map((e) => LocalChatMessage.fromMap(e)).toList();
    list.sort((a, b) => compareTimestampsDesc(a.created, a.id, b.created, b.id));
    if (!kIsWeb) {
      for (int i = 0; i < list.length; i++) {
        final m = list[i];
        final pathBroken = m.fileLocalPath.isEmpty || (!m.fileLocalPath.startsWith('data:') && !File(m.fileLocalPath).existsSync());
        if (pathBroken) {
          final found = await findExistingLocalMediaPath(m.id);
          if (found != null && found.isNotEmpty) {
            list[i] = m.copyWith(fileLocalPath: found);
            unawaited(db.update('local_messages', {'file_local_path': found}, where: 'id = ?', whereArgs: [m.id]));
          }
        }
      }
    }
    return list;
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
      var msg = LocalChatMessage.fromMap(maps.first);
      if (!kIsWeb) {
        final isMedia = (msg.type == 'image' || msg.type == 'video' || msg.type == 'audio');
        final pathBroken = msg.fileLocalPath.isEmpty || (!msg.fileLocalPath.startsWith('data:') && !File(msg.fileLocalPath).existsSync());
        if (isMedia && pathBroken) {
          final found = await findExistingLocalMediaPath(msg.id);
          if (found != null && found.isNotEmpty) {
            msg = msg.copyWith(fileLocalPath: found);
            unawaited(db.update('local_messages', {'file_local_path': found}, where: 'id = ?', whereArgs: [msg.id]));
          }
        }
      }
      return msg;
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

  Future<void> clearMessagesForRoomsAndSenders(
    List<String> roomIds, {
    List<String> senders = const [],
  }) async {
    final cleanRooms = roomIds.where((r) => r.isNotEmpty).toSet().toList();
    final cleanSenders = senders.where((s) => s.isNotEmpty).toSet().toList();
    if (cleanRooms.isEmpty && cleanSenders.isEmpty) return;

    if (kIsWeb) {
      await _ensureWebLoaded();
      _webMessages.removeWhere((key, m) =>
          cleanRooms.contains(m.roomId) ||
          (cleanSenders.isNotEmpty && cleanSenders.contains(m.sender)));
      await _saveWebMessages();
      return;
    }

    final msgs = await getMessagesForRoomsAndSenders(
      cleanRooms,
      senders: cleanSenders,
      limit: 10000,
    );
    for (final m in msgs) {
      if (m.fileLocalPath.isNotEmpty && !m.fileLocalPath.startsWith('data:')) {
        try {
          final f = File(m.fileLocalPath);
          if (await f.exists()) await f.delete();
        } catch (_) {}
      }
    }

    final db = await instance.database;
    final whereClauses = <String>[];
    final whereArgs = <dynamic>[];

    if (cleanRooms.isNotEmpty) {
      final placeholders = List.filled(cleanRooms.length, '?').join(',');
      whereClauses.add('room_id IN ($placeholders)');
      whereArgs.addAll(cleanRooms);
    }
    if (cleanSenders.isNotEmpty) {
      final placeholders = List.filled(cleanSenders.length, '?').join(',');
      whereClauses.add('sender IN ($placeholders)');
      whereArgs.addAll(cleanSenders);
    }

    if (whereClauses.isNotEmpty) {
      await db.delete(
        'local_messages',
        where: whereClauses.join(' OR '),
        whereArgs: whereArgs,
      );
    }
  }

  Future<void> clearAllData() async {
    if (kIsWeb) {
      _webSaveDebounceTimer?.cancel();
      _webMessages.clear();
      _webLoaded = true;
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('chat_db_messages_web');
      return;
    }
    try {
      final db = await instance.database;
      final msgs = await db.query('local_messages');
      for (final m in msgs) {
        final path = m['file_local_path']?.toString() ?? '';
        if (path.isNotEmpty) {
          try {
            final f = File(path);
            if (await f.exists()) await f.delete();
          } catch (_) {}
        }
      }
      await db.delete('local_messages');
    } catch (e) {
      debugPrint("Fehler beim Leeren der lokalen Datenbank: $e");
    }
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

  Future<int> getUnreadCountForRoomsAndSenders(
    List<String> roomIds, {
    List<String> senders = const [],
  }) async {
    final cleanRooms = roomIds.where((r) => r.isNotEmpty).toSet().toList();
    final cleanSenders = senders.where((s) => s.isNotEmpty).toSet().toList();

    if (kIsWeb) {
      await _ensureWebLoaded();
      return _webMessages.values
          .where((m) => (cleanRooms.contains(m.roomId) || (cleanSenders.isNotEmpty && cleanSenders.contains(m.sender))) && m.isRead == 0)
          .length;
    }
    final db = await instance.database;
    final whereClauses = <String>[];
    final whereArgs = <dynamic>[];

    if (cleanRooms.isNotEmpty) {
      final placeholders = List.filled(cleanRooms.length, '?').join(',');
      whereClauses.add('room_id IN ($placeholders)');
      whereArgs.addAll(cleanRooms);
    }
    if (cleanSenders.isNotEmpty) {
      final placeholders = List.filled(cleanSenders.length, '?').join(',');
      whereClauses.add('sender IN ($placeholders)');
      whereArgs.addAll(cleanSenders);
    }

    final whereStr = whereClauses.isNotEmpty ? '(${whereClauses.join(' OR ')}) AND is_read = 0' : 'is_read = 0';

    final res = await db.rawQuery(
      'SELECT COUNT(*) as count FROM local_messages WHERE $whereStr',
      whereArgs,
    );
    if (res.isNotEmpty) {
      return (res.first['count'] as int?) ?? 0;
    }
    return 0;
  }

  Future<void> markRoomsAndSendersAsRead(
    List<String> roomIds, {
    List<String> senders = const [],
  }) async {
    final cleanRooms = roomIds.where((r) => r.isNotEmpty).toSet().toList();
    final cleanSenders = senders.where((s) => s.isNotEmpty).toSet().toList();

    if (kIsWeb) {
      await _ensureWebLoaded();
      bool changed = false;
      for (final key in _webMessages.keys.toList()) {
        final m = _webMessages[key]!;
        if ((cleanRooms.contains(m.roomId) || (cleanSenders.isNotEmpty && cleanSenders.contains(m.sender))) && m.isRead == 0) {
          _webMessages[key] = m.copyWith(isRead: 1);
          changed = true;
        }
      }
      if (changed) await _saveWebMessages();
      return;
    }
    final db = await instance.database;
    final whereClauses = <String>[];
    final whereArgs = <dynamic>[];

    if (cleanRooms.isNotEmpty) {
      final placeholders = List.filled(cleanRooms.length, '?').join(',');
      whereClauses.add('room_id IN ($placeholders)');
      whereArgs.addAll(cleanRooms);
    }
    if (cleanSenders.isNotEmpty) {
      final placeholders = List.filled(cleanSenders.length, '?').join(',');
      whereClauses.add('sender IN ($placeholders)');
      whereArgs.addAll(cleanSenders);
    }

    final whereStr = whereClauses.isNotEmpty ? '(${whereClauses.join(' OR ')}) AND is_read = 0' : 'is_read = 0';

    await db.rawUpdate(
      'UPDATE local_messages SET is_read = 1 WHERE $whereStr',
      whereArgs,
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

  // Cache of message IDs already checked on disk with no matching media file
  static final Set<String> _missingMediaIds = {};
  static Map<String, String>? _mediaDirIndexCache;
  static DateTime? _mediaDirIndexTimestamp;

  static void invalidateMediaIndexCache([String? messageId]) {
    if (messageId != null && messageId.isNotEmpty) {
      _missingMediaIds.remove(messageId);
    } else {
      _missingMediaIds.clear();
    }
    _mediaDirIndexCache = null;
    _mediaDirIndexTimestamp = null;
  }

  static Future<String?> findExistingLocalMediaPath(String messageId) async {
    if (kIsWeb || messageId.isEmpty) return null;
    if (_missingMediaIds.contains(messageId)) return null;
    try {
      final now = DateTime.now();
      if (_mediaDirIndexCache == null ||
          _mediaDirIndexTimestamp == null ||
          now.difference(_mediaDirIndexTimestamp!).inSeconds > 30) {
        final mediaDirStr = await getLocalMediaDirectory();
        final dir = Directory(mediaDirStr);
        final Map<String, String> index = {};
        if (await dir.exists()) {
          await for (final entity in dir.list(followLinks: false)) {
            if (entity is File) {
              final name = p.basename(entity.path);
              final sepIdx = name.indexOf('_');
              final dotIdx = name.indexOf('.');
              if (sepIdx > 0) {
                index.putIfAbsent(name.substring(0, sepIdx), () => entity.path);
              }
              if (dotIdx > 0) {
                index.putIfAbsent(name.substring(0, dotIdx), () => entity.path);
              }
            }
          }
        }
        _mediaDirIndexCache = index;
        _mediaDirIndexTimestamp = now;
      }

      final found = _mediaDirIndexCache![messageId];
      if (found != null) {
        return found;
      }
      _missingMediaIds.add(messageId);
    } catch (_) {}
    return null;
  }
}
