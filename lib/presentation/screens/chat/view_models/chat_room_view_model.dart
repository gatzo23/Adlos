import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:pocketbase/pocketbase.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../domain/models/contact.dart';
import '../../../../domain/repositories/i_message_repository.dart';
import '../../../../domain/repositories/i_contact_repository.dart';
import '../../../../data/repositories/message_repository.dart';
import '../../../../data/repositories/contact_repository.dart';
import '../../../../core/session/user_session.dart';
import '../../../../core/network/pocketbase_manager.dart';
import '../../../../core/events/app_events.dart';
import '../../../../core/crypto/encryption_helper.dart';
import '../../../../core/utils/message_timestamp_utils.dart';

/// ViewModel für den ChatRoomScreen zur Trennung von UI und Business-Logik (MVVM).
class ChatRoomViewModel extends ChangeNotifier {
  final String roomId;
  final String roomName;
  final String serverUrl;
  final bool isGroup;
  final bool isSelf;

  final IMessageRepository _messageRepository;
  final IContactRepository _contactRepository;
  final UserSession _userSession;
  final PocketBaseManager _pbManager;
  final AppEventBus _eventBus;

  List<RecordModel> _messages = [];
  bool _isLoading = false;
  bool _isUnlocked = true;
  String? _roomKey;
  RecordModel? _editingMessage;
  Contact? _contact;

  bool _isUploading = false;
  double _uploadProgress = 0.0;
  String _uploadStatusText = '';

  StreamSubscription<RecordModel>? _messageSubscription;
  StreamSubscription<RecordModel>? _roomSubscription;

  ChatRoomViewModel({
    required this.roomId,
    required this.roomName,
    required this.serverUrl,
    this.isGroup = false,
    this.isSelf = false,
    IMessageRepository? messageRepository,
    IContactRepository? contactRepository,
    UserSession? userSession,
    PocketBaseManager? pbManager,
    AppEventBus? eventBus,
  })  : _messageRepository = messageRepository ?? MessageRepository.instance,
        _contactRepository = contactRepository ?? ContactRepository.instance,
        _userSession = userSession ?? UserSession.instance,
        _pbManager = pbManager ?? PocketBaseManager.instance,
        _eventBus = eventBus ?? AppEventBus.instance;

  // Getters
  List<RecordModel> get messages => List.unmodifiable(_messages);
  bool get isLoading => _isLoading;
  bool get isUnlocked => _isUnlocked;
  String? get roomKey => _roomKey;
  RecordModel? get editingMessage => _editingMessage;
  Contact? get contact => _contact;
  bool get isUploading => _isUploading;
  double get uploadProgress => _uploadProgress;
  String get uploadStatusText => _uploadStatusText;
  PocketBase get pbClient => _pbManager.getClientForUrl(serverUrl);

  /// Initialisiert das ViewModel: PIN-Prüfung, Krypto-Key und Nachrichten laden
  Future<void> init() async {
    _isLoading = true;
    notifyListeners();

    try {
      await _checkLockStatus();
      await _loadRoomKey();
      await _loadContact();
      await loadMessages();
      _subscribeToEvents();
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> _checkLockStatus() async {
    final prefs = await SharedPreferences.getInstance();
    final lockedRooms = prefs.getStringList('locked_room_ids') ?? [];
    if (lockedRooms.contains(roomId)) {
      _isUnlocked = false;
    } else {
      _isUnlocked = true;
    }
  }

  Future<bool> unlockWithPin(String pin) async {
    final prefs = await SharedPreferences.getInstance();
    final savedPin = prefs.getString('room_pin_$roomId');
    final appPin = prefs.getString('app_pin') ?? '0000';
    final effectivePin = (savedPin != null && savedPin.isNotEmpty) ? savedPin : appPin;

    if (pin.trim() == effectivePin.trim()) {
      _isUnlocked = true;
      notifyListeners();
      return true;
    }
    return false;
  }

  Future<void> _loadRoomKey() async {
    if (isSelf) return;
    _roomKey = await EncryptionHelper.getRoomKey(roomId);
    if (_roomKey == null || _roomKey!.isEmpty) {
      _roomKey = EncryptionHelper.deriveDeterministicRoomKey(roomId);
    }
  }

  Future<void> _loadContact() async {
    final contacts = await _contactRepository.getContacts();
    try {
      _contact = contacts.firstWhere((c) => c.id == roomId);
    } catch (_) {
      _contact = null;
    }
  }

  /// Sortiert Nachrichten deterministisch nach geparstem UTC-Zeitstempel absteigend (Fallback: ID)
  void _sortMessages() {
    sortRecordModelsDesc(_messages);
  }

  /// Lädt Nachrichten aus dem Repository
  Future<void> loadMessages() async {
    final localMessages = await _messageRepository.getMessagesForRoom(roomId, limit: 100);
    _messages = localMessages.map((m) => m.toRecordModel()).toList();
    _sortMessages();
    notifyListeners();
  }

  /// Sendet eine Textnachricht
  Future<bool> sendTextMessage(String text) async {
    final clean = text.trim();
    if (clean.isEmpty) return false;

    final sent = await _messageRepository.sendTextMessage(
      roomId: roomId,
      text: clean,
      roomKey: _roomKey,
      sender: _userSession.username,
      isSelfRoom: isSelf,
    );

    if (sent != null) {
      final existingIdx = _messages.indexWhere((m) => m.id == sent.id);
      if (existingIdx >= 0) {
        _messages[existingIdx] = sent.toRecordModel();
      } else {
        _messages.insert(0, sent.toRecordModel());
      }
      _sortMessages();
      notifyListeners();
      return true;
    }
    return false;
  }

  /// Aktualisiert den Text einer Nachricht
  Future<void> updateMessage(String id, String newText) async {
    await _messageRepository.updateMessageText(id, newText);
    final idx = _messages.indexWhere((m) => m.id == id);
    if (idx >= 0) {
      final old = _messages[idx];
      _messages[idx] = RecordModel({
        ...old.data,
        'id': old.id,
        'collectionId': old.collectionId,
        'collectionName': old.collectionName,
        'text': newText,
        'updated': DateTime.now().toUtc().toIso8601String(),
      });
      notifyListeners();
    }
  }

  /// Löscht eine Nachricht lokal
  Future<void> deleteMessage(String id) async {
    await _messageRepository.deleteMessage(id);
    _messages.removeWhere((m) => m.id == id);
    notifyListeners();
  }

  void setEditingMessage(RecordModel? message) {
    _editingMessage = message;
    notifyListeners();
  }

  void setUploadProgress({required bool isUploading, double progress = 0.0, String statusText = ''}) {
    _isUploading = isUploading;
    _uploadProgress = progress;
    _uploadStatusText = statusText;
    notifyListeners();
  }

  void _subscribeToEvents() {
    _messageSubscription?.cancel();
    _messageSubscription = _eventBus.onMessage.listen((record) {
      if (record.getStringValue('room') == roomId) {
        final existingIdx = _messages.indexWhere((m) => m.id == record.id);
        if (existingIdx >= 0) {
          _messages[existingIdx] = record;
        } else {
          _messages.insert(0, record);
        }
        _sortMessages();
        notifyListeners();
      }
    });
  }

  @override
  void dispose() {
    _messageSubscription?.cancel();
    _roomSubscription?.cancel();
    super.dispose();
  }
}
