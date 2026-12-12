import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../domain/models/contact.dart';
import '../../../../domain/repositories/i_contact_repository.dart';
import '../../../../domain/repositories/i_message_repository.dart';
import '../../../../data/repositories/contact_repository.dart';
import '../../../../data/repositories/message_repository.dart';
import '../../../../data/datasources/local/database_helper.dart';
import '../../../../core/session/user_session.dart';
import '../../../../core/network/pocketbase_manager.dart';
import '../../../../core/events/app_events.dart';
import '../../../../core/crypto/encryption_helper.dart';
import '../../../../data/services/home_assistant_service.dart';

/// ViewModel für den HomeScreen zur Verwaltung von Kontakten, Chats und Badges (MVVM).
class HomeViewModel extends ChangeNotifier {
  final IContactRepository _contactRepository;
  final IMessageRepository _messageRepository;
  final UserSession _userSession;
  final AppEventBus _eventBus;
  final ChatDatabaseHelper _dbHelper;

  List<Contact> _contacts = [];
  List<String> _activeChatContactIds = [];
  Map<String, int> _unreadCounts = {};
  bool _isLoading = false;

  StreamSubscription? _roomStreamSubscription;
  StreamSubscription? _messageStreamSubscription;

  HomeViewModel({
    IContactRepository? contactRepository,
    IMessageRepository? messageRepository,
    UserSession? userSession,
    AppEventBus? eventBus,
    ChatDatabaseHelper? dbHelper,
  })  : _contactRepository = contactRepository ?? ContactRepository.instance,
        _messageRepository = messageRepository ?? MessageRepository.instance,
        _userSession = userSession ?? UserSession.instance,
        _eventBus = eventBus ?? AppEventBus.instance,
        _dbHelper = dbHelper ?? ChatDatabaseHelper.instance;

  // Getters
  List<Contact> get contacts => List.unmodifiable(_contacts);
  List<String> get activeChatContactIds => List.unmodifiable(_activeChatContactIds);
  Map<String, int> get unreadCounts => Map.unmodifiable(_unreadCounts);
  bool get isLoading => _isLoading;

  /// Lädt alle Kontakte, synchronisiert aktive Chats und berechnet ungelesene Nachrichten
  Future<void> loadContactsAndChats() async {
    _isLoading = true;
    notifyListeners();

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();

      final savedMyId = prefs.getString('my_contact_id');
      if (savedMyId != null && savedMyId.trim().isNotEmpty) {
        _userSession.setContactId(savedMyId.trim(), notify: false);
      }
      final savedMyName = prefs.getString('username');
      if (savedMyName != null && savedMyName.trim().isNotEmpty) {
        _userSession.setUsername(savedMyName.trim(), notify: false);
      }

      final list = await _contactRepository.getContacts();
      final activeIds = prefs.getStringList('active_chats') ?? [];
      final myId = _userSession.contactId;
      if (myId.isNotEmpty && !activeIds.contains(myId)) {
        activeIds.insert(0, myId);
      }

      final savedHaId = prefs.getString('ha_contact_id');
      if (savedHaId != null && savedHaId.isNotEmpty && !list.any((c) => c.id == savedHaId)) {
        final isHaDeleted = prefs.getBool('ha_bot_deleted') ?? false;
        if (!isHaDeleted || activeIds.contains(savedHaId)) {
          final haContact = Contact(
            id: savedHaId,
            name: 'Home Assistant',
            serverUrl: _userSession.serverUrl.isNotEmpty ? _userSession.serverUrl : serverUrl,
            isBot: true,
          );
          list.add(haContact);
          await _contactRepository.addContact(haContact.id, haContact.name, haContact.serverUrl, isBot: true);
        }
      }

      // Veraltete Kontakt-IDs und group-only Connectoren bereinigen
      final initialLength = activeIds.length;
      final contactIds = list.map((c) => c.id).toSet();
      final groupOnlyIds = list.where((c) => c.isGroupOnly).map((c) => c.id).toSet();
      activeIds.removeWhere((id) =>
          groupOnlyIds.contains(id) ||
          (!contactIds.contains(id) && !list.any((c) => c.isGroup && c.id == id)));

      bool activeChanged = activeIds.length != initialLength;
      for (final c in list) {
        if (c.isGroupOnly) continue;
        if (!activeIds.contains(c.id)) {
          activeIds.add(c.id);
          activeChanged = true;
        }
      }
      if (activeChanged || (myId.isNotEmpty && !activeIds.contains(myId))) {
        await prefs.setStringList('active_chats', activeIds);
      }

      _contacts = list..sort((a, b) {
        if (a.isSelf) return -1;
        if (b.isSelf) return 1;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
      _activeChatContactIds = activeIds;

      await loadUnreadCounts();
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Berechnet ungelesene Nachrichten für jeden Kontakt inkl. Bots und HA
  Future<void> loadUnreadCounts() async {
    final Map<String, int> newCounts = {};
    for (final contact in _contacts) {
      if (contact.isBot || isHomeAssistantContact(contact)) {
        final derivedRoom = contact.serverUrl.isNotEmpty
            ? EncryptionHelper.deriveRoomId(_userSession.contactId, contact.id)
            : '';
        final botRooms = {
          contact.id,
          if (derivedRoom.isNotEmpty) derivedRoom,
          if (isHomeAssistantContact(contact)) ...[
            'homeassistant_bot',
            'home_assistant_local',
            '322590c86f38827',
            '2bca4626a423e82',
            'aa4abf373424cbc',
          ],
        }.toList();
        final botSenders = {
          contact.name,
          'Home Assistant',
        }.toList();
        final count = await _dbHelper.getUnreadCountForRoomsAndSenders(
          botRooms,
          senders: botSenders,
        );
        newCounts[contact.id] = count;
        if (derivedRoom.isNotEmpty) newCounts[derivedRoom] = count;
        if (contact.isBot) newCounts[contact.id] = count;
        newCounts['homeassistant_bot'] = count;
      } else {
        final roomId = getRoomIdForContact(contact);
        final count = await _dbHelper.getUnreadCount(roomId);
        newCounts[contact.id] = count;
        newCounts[roomId] = count;
      }
    }
    _unreadCounts = newCounts;
    notifyListeners();
  }

  /// Bestimmt die konsistente Raum-ID für einen Kontakt
  String getRoomIdForContact(Contact contact) {
    final isHa = isHomeAssistantContact(contact);
    final myId = _userSession.contactId;
    if (isHa || contact.isGroup) {
      return contact.id;
    }
    if (contact.isSelf) {
      return 'self_$myId';
    }
    return EncryptionHelper.deriveRoomId(myId, contact.id);
  }

  /// Markiert einen Raum als gelesen
  Future<void> markRoomAsRead(String contactId) async {
    final contact = _contacts.firstWhere((c) => c.id == contactId, orElse: () => Contact(id: contactId, name: '', serverUrl: ''));
    final roomId = getRoomIdForContact(contact);
    await _dbHelper.markRoomAsRead(roomId);
    _unreadCounts[contactId] = 0;
    notifyListeners();
  }

  /// Entfernt einen Chat aus den aktiven Chats
  Future<void> removeChat(String contactId) async {
    final prefs = await SharedPreferences.getInstance();
    final activeIds = prefs.getStringList('active_chats') ?? [];
    if (activeIds.contains(contactId)) {
      activeIds.remove(contactId);
      await prefs.setStringList('active_chats', activeIds);
      _activeChatContactIds = activeIds;
      notifyListeners();
    }
  }

  /// Löscht einen Kontakt vollständig
  Future<void> deleteContact(String contactId) async {
    await _contactRepository.removeContact(contactId);
    await loadContactsAndChats();
  }

  void initSubscriptions() {
    _roomStreamSubscription?.cancel();
    _roomStreamSubscription = _eventBus.onRoom.listen((_) {
      loadContactsAndChats();
    });

    _messageStreamSubscription?.cancel();
    _messageStreamSubscription = _eventBus.onMessage.listen((_) {
      loadUnreadCounts();
    });
  }

  @override
  void dispose() {
    _roomStreamSubscription?.cancel();
    _messageStreamSubscription?.cancel();
    super.dispose();
  }
}
