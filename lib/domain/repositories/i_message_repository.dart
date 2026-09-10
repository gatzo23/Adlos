import '../models/chat_message.dart';

/// Abstraktes Interface für das Nachrichten-Repository im Domain-Layer.
abstract class IMessageRepository {
  /// Lädt die Nachrichten für einen bestimmten Chat-Raum
  Future<List<ChatMessage>> getMessagesForRoom(String roomId, {int limit = 100, int offset = 0});

  /// Lädt Nachrichten über mehrere Räume und Absender
  Future<List<ChatMessage>> getMessagesForRoomsAndSenders(
    List<String> roomIds, {
    List<String> senders = const [],
    int limit = 100,
    int offset = 0,
  });

  /// Lädt alle Mediennachrichten für einen Raum
  Future<List<ChatMessage>> getMediaForRoom(String roomId);

  /// Lädt eine einzelne Nachricht anhand ihrer ID
  Future<ChatMessage?> getMessageById(String id);

  /// Speichert oder aktualisiert eine Nachricht in der lokalen Datenbank
  Future<void> saveMessage(ChatMessage message);

  /// Aktualisiert den Text einer Nachricht
  Future<void> updateMessageText(String id, String newText);

  /// Löscht eine Nachricht lokal
  Future<void> deleteMessage(String id);

  /// Sendet eine Textnachricht, verschlüsselt sie mit dem Raum-Key, speichert lokal und synchronisiert
  Future<ChatMessage?> sendTextMessage({
    required String roomId,
    required String text,
    String? roomKey,
    String? sender,
    bool isSelfRoom = false,
  });
}
