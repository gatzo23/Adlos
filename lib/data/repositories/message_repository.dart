import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:pocketbase/pocketbase.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/crypto/encryption_helper.dart';
import '../../core/network/pocketbase_manager.dart';
import '../../core/session/user_session.dart';
import '../../domain/repositories/i_message_repository.dart';
import '../datasources/local/database_helper.dart';
import '../services/sync_service.dart';

class MessageRepository implements IMessageRepository {
  final ChatDatabaseHelper _dbHelper;
  final PocketBase _pb;

  MessageRepository({
    ChatDatabaseHelper? dbHelper,
    PocketBase? pbClient,
  })  : _dbHelper = dbHelper ?? ChatDatabaseHelper.instance,
        _pb = pbClient ?? pb;

  /// Singleton-Instanz für einfachen Zugriff
  static final MessageRepository instance = MessageRepository();

  /// Lädt die Nachrichten für einen bestimmten Chat-Raum
  @override
  Future<List<ChatMessage>> getMessagesForRoom(String roomId, {int limit = 100, int offset = 0}) {
    return _dbHelper.getMessagesForRoom(roomId, limit: limit, offset: offset);
  }

  /// Lädt Nachrichten über mehrere Räume und Absender (z. B. für Home Assistant oder Multi-Room)
  @override
  Future<List<ChatMessage>> getMessagesForRoomsAndSenders(
    List<String> roomIds, {
    List<String> senders = const [],
    int limit = 100,
    int offset = 0,
  }) {
    return _dbHelper.getMessagesForRoomsAndSenders(roomIds, senders: senders, limit: limit, offset: offset);
  }

  /// Lädt alle Mediennachrichten für einen Raum
  @override
  Future<List<ChatMessage>> getMediaForRoom(String roomId) {
    return _dbHelper.getMediaForRoom(roomId);
  }

  /// Lädt eine einzelne Nachricht anhand ihrer ID
  @override
  Future<ChatMessage?> getMessageById(String id) {
    return _dbHelper.getMessageById(id);
  }

  /// Speichert oder aktualisiert eine Nachricht in der lokalen Datenbank
  @override
  Future<void> saveMessage(ChatMessage message) {
    return _dbHelper.insertOrUpdateMessage(message);
  }

  /// Aktualisiert den Text einer Nachricht
  @override
  Future<void> updateMessageText(String id, String newText) {
    return _dbHelper.updateMessageText(id, newText);
  }

  /// Löscht eine Nachricht lokal
  @override
  Future<void> deleteMessage(String id) {
    return _dbHelper.deleteMessage(id);
  }

  /// Sendet eine Textnachricht, verschlüsselt sie mit dem Raum-Key, speichert lokal und synchronisiert
  @override
  Future<ChatMessage?> sendTextMessage({
    required String roomId,
    required String text,
    String? roomKey,
    String? sender,
    bool isSelfRoom = false,
  }) async {
    final cleanText = text.trim();
    if (cleanText.isEmpty) return null;

    final prefs = await SharedPreferences.getInstance();
    final effectiveSender = sender ?? (getSavedUsername(prefs).isNotEmpty ? getSavedUsername(prefs) : myUsername);
    final isLink = cleanText.startsWith('http://') || cleanText.startsWith('https://');
    final nowStr = DateTime.now().toUtc().toIso8601String();

    if (isSelfRoom) {
      final localMsg = ChatMessage(
        id: 'self_${DateTime.now().millisecondsSinceEpoch}',
        roomId: roomId,
        sender: effectiveSender,
        type: isLink ? 'link' : 'text',
        text: cleanText,
        created: nowStr,
        updated: nowStr,
        isMe: 1,
        isRead: 1,
      );
      await saveMessage(localMsg);
      mirrorOutgoingMessageToSyncRoom(
        targetRoomId: roomId,
        originalMessageId: localMsg.id,
        type: localMsg.type,
        text: localMsg.text,
        sender: localMsg.sender,
        created: localMsg.created,
      );
      return localMsg;
    }

    // Verschlüsseln für den Versand an den Server
    final effectiveKey = roomKey ?? (await EncryptionHelper.getRoomKey(roomId));
    String textToSend = cleanText;
    if (effectiveKey.isNotEmpty) {
      textToSend = EncryptionHelper.encryptText(cleanText, effectiveKey);
    }

    try {
      final record = await _pb.collection('messages').create(body: {
        'room': roomId,
        'type': isLink ? 'link' : 'text',
        'text': textToSend,
        'sender': effectiveSender,
      });

      final localMsg = ChatMessage(
        id: record.id,
        roomId: roomId,
        sender: effectiveSender,
        type: isLink ? 'link' : 'text',
        text: cleanText,
        created: record.created.isNotEmpty ? record.created : nowStr,
        updated: record.updated.isNotEmpty ? record.updated : nowStr,
        isMe: 1,
        isRead: 1,
      );

      await saveMessage(localMsg);

      mirrorOutgoingMessageToSyncRoom(
        targetRoomId: roomId,
        originalMessageId: record.id,
        type: localMsg.type,
        text: cleanText,
        sender: effectiveSender,
        created: localMsg.created,
      );

      return localMsg;
    } catch (e) {
      debugPrint("Fehler beim Senden der Textnachricht: $e");
      return null;
    }
  }
}
