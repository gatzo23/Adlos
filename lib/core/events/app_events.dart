import 'dart:async';
import 'package:pocketbase/pocketbase.dart';

/// Zentraler, typisierter Event-Bus für die Anwendung.
class AppEventBus {
  static final AppEventBus instance = AppEventBus();

  final StreamController<RecordModel> _messageStreamController =
      StreamController<RecordModel>.broadcast();

  final StreamController<RecordModel> _roomStreamController =
      StreamController<RecordModel>.broadcast();

  /// Stream für eingehende Nachrichten
  Stream<RecordModel> get onMessage => _messageStreamController.stream;

  /// Stream für Raum- und Chat-Updates
  Stream<RecordModel> get onRoom => _roomStreamController.stream;

  /// Sendet ein Nachrichten-Event
  void emitMessage(RecordModel record) {
    if (!_messageStreamController.isClosed) {
      _messageStreamController.add(record);
    }
  }

  /// Sendet ein Raum-Event
  void emitRoom(RecordModel record) {
    if (!_roomStreamController.isClosed) {
      _roomStreamController.add(record);
    }
  }

  StreamController<RecordModel> get messageStreamController => _messageStreamController;
  StreamController<RecordModel> get roomStreamController => _roomStreamController;

  void dispose() {
    _messageStreamController.close();
    _roomStreamController.close();
  }
}

// Global accessor shortcuts for backwards compatibility
StreamController<RecordModel> get globalMessageStream => AppEventBus.instance.messageStreamController;
StreamController<RecordModel> get globalRoomStream => AppEventBus.instance.roomStreamController;
