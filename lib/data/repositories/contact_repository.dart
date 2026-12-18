import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:pocketbase/pocketbase.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/models/contact.dart';
import '../../domain/repositories/i_contact_repository.dart';
import '../../core/session/user_session.dart';
import '../../core/network/pocketbase_manager.dart';
import '../../core/crypto/encryption_helper.dart';
import '../../core/l10n/app_localizations.dart';
import '../services/home_assistant_service.dart';
import 'task_repository.dart';

class ContactRepository implements IContactRepository {
  static final ContactRepository instance = ContactRepository();

  static Future<void> Function({bool includeHistory})? broadcastSyncFn;
  static Future<void> Function()? onContactsChangedFn;

  static const MethodChannel interlockingChannel = MethodChannel('com.kaitech.adlos/interlocking');

  @override
  Future<void> syncCloudVault() async {
    // Pure local storage - no cloud vault on server to ensure 100% ephemeral zero-storage
    return;
  }

  @override
  Future<List<Contact>> getContacts() async {
    final prefs = await SharedPreferences.getInstance();
    final String? jsonStr = prefs.getString('contacts_list');
    List<Contact> list = [];
    if (jsonStr != null && jsonStr.isNotEmpty) {
      try {
        final List decoded = jsonDecode(jsonStr);
        list = decoded.map((e) => Contact.fromJson(e)).toList();
      } catch (_) {}
    }

    final savedMyId = prefs.getString('my_contact_id') ?? myContactId;
    final savedMyName = prefs.getString('username') ?? myUsername;
    final currentServer = prefs.getString('server_url') ?? serverUrl;

    if (savedMyId.isNotEmpty) {
      final youLabel = tr('Du', 'You');
      final selfName = savedMyName.isNotEmpty ? '$savedMyName ($youLabel)' : tr('Notizen (Du)', 'Notes (You)');
      final selfIndex = list.indexWhere((c) => c.id == savedMyId || c.isSelf);
      final myAvatar = prefs.getString('my_avatar_base64');
      final selfContact = Contact(
        id: savedMyId,
        name: selfName,
        serverUrl: currentServer,
        isGroup: false,
        avatarBase64: myAvatar ?? (selfIndex >= 0 ? list[selfIndex].avatarBase64 : null),
        isSelf: true,
      );

      if (selfIndex >= 0) {
        list[selfIndex] = selfContact;
      } else {
        list.insert(0, selfContact);
      }
    }

    final isHaDeleted = prefs.getBool('ha_bot_deleted') ?? false;
    final savedHaContactId = prefs.getString('ha_contact_id');
    if (savedHaContactId != null && savedHaContactId.isNotEmpty) {
      gHaContactId = savedHaContactId;
    }
    for (final c in list) {
      if (isHomeAssistantContact(c, prefs)) {
        gHaContactId = c.id;
        if (savedHaContactId != c.id) {
          prefs.setString('ha_contact_id', c.id);
        }
        break;
      }
    }

    final activeChats = prefs.getStringList('active_chats') ?? [];
    final bool isHaActive = activeChats.any((id) => id == 'homeassistant_bot' || id.startsWith('ha_') || isHomeAssistantRoomId(id));
    if (isHaActive && isHaDeleted) {
      await prefs.setBool('ha_bot_deleted', false);
      final deletedList = prefs.getStringList('deleted_contact_ids') ?? [];
      final beforeLen = deletedList.length;
      deletedList.removeWhere((d) => d.startsWith('ha_') || d == 'homeassistant_bot');
      if (deletedList.length != beforeLen) {
        await prefs.setStringList('deleted_contact_ids', deletedList);
      }
    }

    final isHaDeletedEffective = isHaActive ? false : (prefs.getBool('ha_bot_deleted') ?? false);
    final initialCount = list.length;
    if (isHaDeletedEffective) {
      list.removeWhere((c) => isHomeAssistantContact(c, prefs));
    }

    final deletedContactIds = prefs.getStringList('deleted_contact_ids') ?? [];
    if (deletedContactIds.isNotEmpty) {
      list.removeWhere((c) => deletedContactIds.contains(c.id) && !activeChats.contains(c.id));
    }

    if (list.length != initialCount) {
      final cleanJson = jsonEncode(list.where((c) => !c.isSelf).map((e) => e.toJson()).toList());
      await prefs.setString('contacts_list', cleanJson);
    }

    return list;
  }

  @override
  Future<void> saveContacts(List<Contact> contacts, {bool broadcast = true}) async {
    final prefs = await SharedPreferences.getInstance();
    final jsonStr = jsonEncode(contacts.where((c) => !c.isSelf).map((e) => e.toJson()).toList());
    await prefs.setString('contacts_list', jsonStr);
    syncCloudVault();
    if (broadcast && broadcastSyncFn != null) {
      broadcastSyncFn!(includeHistory: false);
    }
  }

  @override
  Future<void> removeContact(String id) async {
    final prefs = await SharedPreferences.getInstance();
    final deleted = prefs.getStringList('deleted_contact_ids') ?? [];
    if (!deleted.contains(id)) {
      deleted.add(id);
      await prefs.setStringList('deleted_contact_ids', deleted);
    }
    final activeIds = prefs.getStringList('active_chats') ?? [];
    if (activeIds.contains(id)) {
      activeIds.remove(id);
      await prefs.setStringList('active_chats', activeIds);
    }
    final contacts = await getContacts();
    contacts.removeWhere((c) => c.id == id);
    await saveContacts(contacts);
  }

  @override
  Future<Contact?> getContactById(String id) async {
    final contacts = await getContacts();
    for (final c in contacts) {
      if (c.id == id) return c;
    }
    return null;
  }

  @override
  Future<void> renameContact(String contactIdOrRoomId, String newName) async {
    final cleanName = newName.trim();
    if (cleanName.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    final myId = (prefs.getString('my_contact_id') ?? myContactId).trim();
    final contacts = await getContacts();
    final idx = contacts.indexWhere((c) =>
      c.id == contactIdOrRoomId ||
      (myId.isNotEmpty && EncryptionHelper.deriveRoomId(myId, c.id) == contactIdOrRoomId)
    );
    if (idx >= 0) {
      final old = contacts[idx];
      if (isHomeAssistantContact(old, prefs)) {
        gHaContactId = old.id;
        await prefs.setString('ha_contact_id', old.id);
      }
      contacts[idx] = old.copyWith(name: cleanName);
      await saveContacts(contacts);
    }
  }

  @override
  Future<bool> addContact(
    String id,
    String name,
    String sUrl, {
    bool isGroup = false,
    String? avatarBase64,
    String creatorId = '',
    List<String>? adminIds,
    bool isBot = false,
    bool isGroupOnly = false,
    String? botUrl,
    String? botToken,
    String? botKey,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final deleted = prefs.getStringList('deleted_contact_ids') ?? [];
    bool deletedChanged = false;
    if (deleted.contains(id)) {
      deleted.remove(id);
      deletedChanged = true;
    }
    final isHa = id == 'homeassistant_bot' || isHomeAssistantContact(Contact(id: id, name: name, serverUrl: sUrl));
    if (isHa || (isBot && !isGroupOnly)) {
      await prefs.setBool('ha_bot_deleted', false);
      await prefs.setBool('ha_chat_enabled', true);
      if (deleted.remove('homeassistant_bot')) deletedChanged = true;
      final int beforeLen = deleted.length;
      deleted.removeWhere((d) => d.startsWith('ha_'));
      if (deleted.length != beforeLen) deletedChanged = true;
    }
    if (deletedChanged) {
      await prefs.setStringList('deleted_contact_ids', deleted);
    }
    final activeIds = prefs.getStringList('active_chats') ?? [];
    if (isGroupOnly) {
      if (activeIds.remove(id)) {
        await prefs.setStringList('active_chats', activeIds);
      }
    } else if (!activeIds.contains(id)) {
      activeIds.add(id);
      await prefs.setStringList('active_chats', activeIds);
    }
    final contacts = await getContacts();
    final index = contacts.indexWhere((c) => c.id == id);
    final normalizedAdmins = (adminIds ?? const <String>[])
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toSet()
        .toList();
    if (isGroup && normalizedAdmins.isEmpty && creatorId.trim().isNotEmpty) {
      normalizedAdmins.add(creatorId.trim());
    }
    if (index >= 0) {
      final existing = contacts[index];
      final effectiveAdmins = normalizedAdmins.isNotEmpty ? normalizedAdmins : existing.adminIds;
      final adminsChanged = effectiveAdmins.length != existing.adminIds.length ||
          !effectiveAdmins.every(existing.adminIds.contains);
      final changed = existing.name != name ||
          existing.serverUrl != sUrl ||
          existing.isGroup != isGroup ||
          existing.isBot != isBot ||
          existing.isGroupOnly != isGroupOnly ||
          (botUrl != null && existing.botUrl != botUrl) ||
          (botToken != null && existing.botToken != botToken) ||
          (botKey != null && existing.botKey != botKey) ||
          (avatarBase64 != null && existing.avatarBase64 != avatarBase64) ||
          existing.creatorId != creatorId ||
          adminsChanged;

      if (changed) {
        contacts[index] = Contact(
          id: id,
          name: name,
          serverUrl: sUrl,
          isGroup: isGroup,
          avatarBase64: avatarBase64 ?? existing.avatarBase64,
          creatorId: creatorId.isNotEmpty ? creatorId : existing.creatorId,
          adminIds: effectiveAdmins,
          isBot: isBot || existing.isBot,
          isGroupOnly: isGroupOnly,
          botUrl: botUrl ?? existing.botUrl,
          botToken: botToken ?? existing.botToken,
          botKey: botKey ?? existing.botKey,
        );
        await saveContacts(contacts);
        if (onContactsChangedFn != null) {
          await onContactsChangedFn!();
        }
      }
      return false;
    }
    contacts.add(Contact(
      id: id,
      name: name,
      serverUrl: sUrl,
      isGroup: isGroup,
      avatarBase64: avatarBase64,
      creatorId: creatorId,
      adminIds: normalizedAdmins,
      isBot: isBot,
      isGroupOnly: isGroupOnly,
      botUrl: botUrl,
      botToken: botToken,
      botKey: botKey,
    ));
    await saveContacts(contacts);
    if (onContactsChangedFn != null) {
      await onContactsChangedFn!();
    }
    return true;
  }

  @override
  Future<void> updateGroupAdmins(String groupId, List<String> adminIds, {bool broadcast = true}) async {
    final cleaned = adminIds.map((e) => e.trim()).where((e) => e.isNotEmpty).toSet().toList();
    if (cleaned.isEmpty) return;
    final contacts = await getContacts();
    final idx = contacts.indexWhere((c) => c.id == groupId && c.isGroup);
    if (idx < 0) return;
    contacts[idx] = contacts[idx].copyWith(adminIds: cleaned);
    await saveContacts(contacts, broadcast: broadcast);
    if (onContactsChangedFn != null) {
      await onContactsChangedFn!();
    }
  }

  @override
  ImageProvider? getAvatarProvider(Contact contact) {
    if (contact.avatarBase64 != null && contact.avatarBase64!.isNotEmpty) {
      try {
        return MemoryImage(base64Decode(contact.avatarBase64!));
      } catch (e) {
        debugPrint("Error decoding base64 avatar: $e");
      }
    }
    return null;
  }

  static Future<String?> pickAvatarAsBase64({ImageSource source = ImageSource.gallery}) async {
    try {
      if (!kIsWeb && Platform.isAndroid && source == ImageSource.camera) {
        final status = await Permission.camera.request();
        if (status.isDenied || status.isPermanentlyDenied) return null;
      }
      final picker = ImagePicker();
      final XFile? image = await picker.pickImage(
        source: source,
        maxWidth: 256,
        maxHeight: 256,
        imageQuality: 70,
      );
      if (image == null) return null;
      final bytes = await image.readAsBytes();
      return base64Encode(bytes);
    } catch (e) {
      debugPrint("Fehler beim Auswählen des Profilfotos: $e");
      return null;
    }
  }

  @override
  Future<void> updateMyAvatar(String base64Image) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('my_avatar_base64', base64Image);

    final contacts = await getContacts();
    final nonGroupContacts = contacts.where((c) => !c.isGroup && !c.isSelf && c.id != 'homeassistant_bot' && c.id != myContactId).toList();
    final groupContacts = contacts.where((c) => c.isGroup).toList();

    final mySenderName = getSavedUsername(prefs);
    final effectiveSender = mySenderName.isNotEmpty ? mySenderName : (myUsername.isNotEmpty ? myUsername : 'Du');
    final currentServer = prefs.getString('server_url') ?? serverUrl;

    Uint8List rawAvatarBytes;
    try {
      rawAvatarBytes = base64Decode(base64Image);
    } catch (_) {
      rawAvatarBytes = Uint8List(0);
    }

    for (final contact in nonGroupContacts) {
      final directRoomId = EncryptionHelper.deriveRoomId(myContactId, contact.id);
      final directKey = await EncryptionHelper.getRoomKey(directRoomId);

      final payload = {
        'action': 'avatar_update',
        'contact_id': myContactId,
        'name': effectiveSender,
      };
      final jsonPayload = jsonEncode(payload);
      final encrypted = directKey.isNotEmpty
          ? EncryptionHelper.encryptText(jsonPayload, directKey)
          : jsonPayload;

      final targetPb = (contact.serverUrl.isNotEmpty && contact.serverUrl != currentServer)
          ? PocketBase(contact.serverUrl)
          : PocketBase(currentServer);

      try {
        final List<http.MultipartFile> files = [];
        if (rawAvatarBytes.isNotEmpty) {
          final encryptedBytes = directKey.isNotEmpty
              ? EncryptionHelper.encryptBytes(rawAvatarBytes, directKey)
              : rawAvatarBytes;
          files.add(http.MultipartFile.fromBytes(
            'file',
            encryptedBytes,
            filename: 'avatar.jpg',
            contentType: MediaType('image', 'jpeg'),
          ));
        }

        await targetPb.collection('messages').create(
          body: {
            'room': directRoomId,
            'type': 'avatar_update',
            'text': encrypted,
            'sender': effectiveSender,
          },
          files: files,
        );
        debugPrint("avatar_update erfolgreich an ${contact.name} gesendet!");
      } catch (e) {
        debugPrint("Fehler beim Senden von avatar_update an ${contact.name}: $e");
      }
    }

    for (final group in groupContacts) {
      final groupKey = await EncryptionHelper.getRoomKey(group.id);
      final payload = {
        'action': 'avatar_update',
        'contact_id': myContactId,
        'name': effectiveSender,
      };
      final jsonPayload = jsonEncode(payload);
      final encrypted = groupKey.isNotEmpty
          ? EncryptionHelper.encryptText(jsonPayload, groupKey)
          : jsonPayload;

      final targetPb = (group.serverUrl.isNotEmpty && group.serverUrl != currentServer)
          ? PocketBase(group.serverUrl)
          : PocketBase(currentServer);

      try {
        final List<http.MultipartFile> files = [];
        if (rawAvatarBytes.isNotEmpty && groupKey.isNotEmpty) {
          final encryptedBytes = EncryptionHelper.encryptBytes(rawAvatarBytes, groupKey);
          files.add(http.MultipartFile.fromBytes(
            'file',
            encryptedBytes,
            filename: 'avatar.jpg',
            contentType: MediaType('image', 'jpeg'),
          ));
        }

        await targetPb.collection('messages').create(
          body: {
            'room': group.id,
            'type': 'avatar_update',
            'text': encrypted,
            'sender': effectiveSender,
          },
          files: files,
        );
        debugPrint("avatar_update erfolgreich an Gruppe ${group.name} gesendet!");
      } catch (e) {
        debugPrint("Fehler beim Senden von avatar_update an Gruppe ${group.name}: $e");
      }
    }

    try {
      final syncRoom = 'sync_$myContactId';
      final syncPb = PocketBase(currentServer);
      final List<http.MultipartFile> syncFiles = [];
      if (rawAvatarBytes.isNotEmpty) {
        syncFiles.add(http.MultipartFile.fromBytes(
          'file',
          rawAvatarBytes,
          filename: 'avatar.jpg',
          contentType: MediaType('image', 'jpeg'),
        ));
      }
      await syncPb.collection('messages').create(
        body: {
          'room': syncRoom,
          'type': 'avatar_update',
          'text': jsonEncode({
            'action': 'avatar_update',
            'contact_id': myContactId,
            'name': effectiveSender,
            'device_id': await getOrCreateDeviceSyncId(),
          }),
          'sender': effectiveSender,
        },
        files: syncFiles,
      );
      debugPrint("avatar_update an eigene Sync-Geräte gesendet!");
    } catch (e) {
      debugPrint("Fehler beim Senden von avatar_update an Sync-Geräte: $e");
    }

    syncCloudVault();
  }

  @override
  Future<void> updateGroupAvatar(String groupId, String base64Image, PocketBase pb, String serverUrl) async {
    final contacts = await getContacts();
    final index = contacts.indexWhere((c) => c.id == groupId);
    if (index >= 0) {
      contacts[index] = Contact(
        id: groupId,
        name: contacts[index].name,
        serverUrl: contacts[index].serverUrl,
        isGroup: true,
        avatarBase64: base64Image,
        creatorId: contacts[index].creatorId,
      );
      await saveContacts(contacts);
    }

    final groupKey = await EncryptionHelper.getRoomKey(groupId);
    final payload = {
      'action': 'group_avatar_update',
      'group_id': groupId,
    };
    final jsonPayload = jsonEncode(payload);
    final encrypted = groupKey.isNotEmpty
        ? EncryptionHelper.encryptText(jsonPayload, groupKey)
        : jsonPayload;

    Uint8List rawAvatarBytes;
    try {
      rawAvatarBytes = base64Decode(base64Image);
    } catch (_) {
      rawAvatarBytes = Uint8List(0);
    }

    try {
      final List<http.MultipartFile> files = [];
      if (rawAvatarBytes.isNotEmpty && groupKey.isNotEmpty) {
        final encryptedBytes = EncryptionHelper.encryptBytes(rawAvatarBytes, groupKey);
        files.add(http.MultipartFile.fromBytes(
          'file',
          encryptedBytes,
          filename: 'group_avatar.jpg',
          contentType: MediaType('image', 'jpeg'),
        ));
      }

      await pb.collection('messages').create(
        body: {
          'room': groupId,
          'type': 'group_avatar_update',
          'text': encrypted,
          'sender': myUsername.isNotEmpty ? myUsername : 'Gruppenmitglied',
        },
        files: files,
      );
      debugPrint("group_avatar_update erfolgreich gesendet!");
    } catch (e) {
      debugPrint("Fehler beim Senden von group_avatar_update: $e");
    }

    syncCloudVault();
  }

  @override
  Future<bool> isHandshakeProcessed(String messageId) async {
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList('processed_handshakes') ?? [];
    return list.contains(messageId);
  }

  @override
  Future<void> markHandshakeProcessed(String messageId) async {
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList('processed_handshakes') ?? [];
    if (!list.contains(messageId)) {
      list.add(messageId);
      await prefs.setStringList('processed_handshakes', list);
    }
  }

  static Future<bool> insertTaskToAdlosCalProvider(Map<String, dynamic> taskMap) =>
      TaskRepository.instance.insertTaskToAdlosCalProvider(taskMap);

  static Future<void> saveIncomingTaskForCalendar(
    Map<String, dynamic> taskMap,
    String recordId,
    String senderName, {
    String? fileUrl,
    String? roomKey,
    String? roomId,
    String? photoBase64,
  }) =>
      TaskRepository.instance.saveIncomingTaskForCalendar(
        taskMap,
        recordId,
        senderName,
        fileUrl: fileUrl,
        roomKey: roomKey,
        roomId: roomId,
        photoBase64: photoBase64,
      );

  @override
  Future<bool> sendContactHandshake(String targetContactId, String targetHomeServer, {String? overrideKey}) async {
    final roomId = EncryptionHelper.deriveRoomId(myContactId, targetContactId);
    final roomIdAlt = EncryptionHelper.deriveRoomIdAlt(myContactId, targetContactId);

    // Reuse provided key (e.g. from bot QR code) or generate random key for E2EE
    final generatedKey = (overrideKey != null && overrideKey.trim().isNotEmpty)
        ? overrideKey.trim()
        : EncryptionHelper.generateRandomKey();
    await EncryptionHelper.saveRoomKey(roomId, generatedKey);
    await EncryptionHelper.saveRoomKey(roomIdAlt, generatedKey);
    await EncryptionHelper.saveRoomKey(targetContactId, generatedKey);
    if (targetContactId == 'homeassistant_bot' || targetContactId.startsWith('ha_')) {
      await EncryptionHelper.saveRoomKey('homeassistant_bot', generatedKey);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('ha_contact_id', targetContactId);
    }
    if (myUsername.isNotEmpty) {
      final userRoomId = EncryptionHelper.deriveRoomId(myUsername, targetContactId);
      final userRoomIdAlt = EncryptionHelper.deriveRoomIdAlt(myUsername, targetContactId);
      await EncryptionHelper.saveRoomKey(userRoomId, generatedKey);
      await EncryptionHelper.saveRoomKey(userRoomIdAlt, generatedKey);
    }

    final handshakePayload = jsonEncode({
      'type': 'handshake',
      'sender_id': myContactId,
      'sender_name': myUsername,
      'room_key': generatedKey,
      'server_url': serverUrl,
    });

    try {
      final targetPb = PocketBaseManager.getClient(targetHomeServer);
      await targetPb.collection('messages').create(body: {
        'room': roomId,
        'text': handshakePayload,
        'type': 'handshake',
        'sender': myUsername,
      });
      if (roomIdAlt != roomId) {
        try {
          await targetPb.collection('messages').create(body: {
            'room': roomIdAlt,
            'text': handshakePayload,
            'type': 'handshake',
            'sender': myUsername,
          });
        } catch (_) {}
      }
      return true;
    } catch (e) {
      debugPrint("Handshake-Fehler auf Server $targetHomeServer: $e");
      return false;
    }
  }

  @override
  Future<bool> updateContactServerUrl(String contactId, String newServerUrl) async {
    final cleanUrl = newServerUrl.trim();
    if (contactId.isEmpty || cleanUrl.isEmpty) return false;

    final contacts = await getContacts();
    final idx = contacts.indexWhere((c) => c.id == contactId);
    if (idx >= 0) {
      if (contacts[idx].serverUrl == cleanUrl) return false;
      contacts[idx] = contacts[idx].copyWith(serverUrl: cleanUrl);
      await saveContacts(contacts);
      if (onContactsChangedFn != null) {
        await onContactsChangedFn!();
      }
      return true;
    }
    return false;
  }

  @override
  Future<int> notifyContactsOfServerMigration(String newServerUrl, {String? oldServerUrl}) async {
    final cleanNewUrl = newServerUrl.trim();
    if (cleanNewUrl.isEmpty) return 0;

    final prefs = await SharedPreferences.getInstance();
    final myId = (prefs.getString('my_contact_id') ?? myContactId).trim();
    final mySenderName = getSavedUsername(prefs);
    final effectiveSender = mySenderName.isNotEmpty ? mySenderName : (myUsername.isNotEmpty ? myUsername : 'Du');

    final contacts = await getContacts();
    final targetContacts = contacts.where((c) => !c.isSelf && c.id != 'homeassistant_bot' && c.id != myId && c.serverUrl.isNotEmpty).toList();

    int successCount = 0;

    for (final contact in targetContacts) {
      final directRoomId = contact.isGroup ? contact.id : EncryptionHelper.deriveRoomId(myId, contact.id);
      final directKey = await EncryptionHelper.getRoomKey(directRoomId);

      final payload = jsonEncode({
        'action': 'server_migration',
        'contact_id': myId,
        'sender_id': myId,
        'name': effectiveSender,
        'old_server_url': oldServerUrl ?? '',
        'new_server_url': cleanNewUrl,
        'timestamp': DateTime.now().toUtc().toIso8601String(),
      });

      final encrypted = directKey.isNotEmpty
          ? EncryptionHelper.encryptText(payload, directKey)
          : payload;

      final targetPb = PocketBaseManager.getClient(contact.serverUrl);

      try {
        await targetPb.collection('messages').create(body: {
          'room': directRoomId,
          'type': 'server_migration',
          'text': encrypted,
          'sender': effectiveSender,
        });
        successCount++;
        debugPrint("server_migration erfolgreich an ${contact.name} (${contact.serverUrl}) gesendet!");
      } catch (e) {
        debugPrint("Fehler beim Senden von server_migration an ${contact.name} (${contact.serverUrl}): $e");
      }
    }

    return successCount;
  }
}

// Global accessor shortcuts for backwards compatibility
Future<void> syncCloudVault() => ContactRepository.instance.syncCloudVault();
Future<List<Contact>> getContacts() => ContactRepository.instance.getContacts();
Future<void> saveContacts(List<Contact> contacts, {bool broadcast = true}) =>
    ContactRepository.instance.saveContacts(contacts, broadcast: broadcast);
Future<void> removeContact(String id) => ContactRepository.instance.removeContact(id);
Future<Contact?> getContactById(String id) => ContactRepository.instance.getContactById(id);
Future<void> renameContact(String contactIdOrRoomId, String newName) =>
    ContactRepository.instance.renameContact(contactIdOrRoomId, newName);
Future<bool> addContact(
  String id,
  String name,
  String sUrl, {
  bool isGroup = false,
  String? avatarBase64,
  String creatorId = '',
  List<String>? adminIds,
  bool isBot = false,
  bool isGroupOnly = false,
  String? botUrl,
  String? botToken,
  String? botKey,
}) =>
    ContactRepository.instance.addContact(
      id,
      name,
      sUrl,
      isGroup: isGroup,
      avatarBase64: avatarBase64,
      creatorId: creatorId,
      adminIds: adminIds,
      isBot: isBot,
      isGroupOnly: isGroupOnly,
      botUrl: botUrl,
      botToken: botToken,
      botKey: botKey,
    );
Future<void> updateGroupAdmins(String groupId, List<String> adminIds, {bool broadcast = true}) =>
    ContactRepository.instance.updateGroupAdmins(groupId, adminIds, broadcast: broadcast);
ImageProvider? getAvatarProvider(Contact contact) =>
    ContactRepository.instance.getAvatarProvider(contact);
Future<String?> pickAvatarAsBase64({ImageSource source = ImageSource.gallery}) =>
    ContactRepository.pickAvatarAsBase64(source: source);
Future<void> updateMyAvatar(String base64Image) =>
    ContactRepository.instance.updateMyAvatar(base64Image);
Future<void> updateGroupAvatar(String groupId, String base64Image, PocketBase pb, String serverUrl) =>
    ContactRepository.instance.updateGroupAvatar(groupId, base64Image, pb, serverUrl);
Future<bool> isHandshakeProcessed(String messageId) =>
    ContactRepository.instance.isHandshakeProcessed(messageId);
Future<void> markHandshakeProcessed(String messageId) =>
    ContactRepository.instance.markHandshakeProcessed(messageId);
Future<bool> insertTaskToAdlosCalProvider(Map<String, dynamic> taskMap) =>
    TaskRepository.instance.insertTaskToAdlosCalProvider(taskMap);
Future<void> saveIncomingTaskForCalendar(
  Map<String, dynamic> taskMap,
  String recordId,
  String senderName, {
  String? fileUrl,
  String? roomKey,
  String? roomId,
  String? photoBase64,
}) =>
    TaskRepository.instance.saveIncomingTaskForCalendar(
      taskMap,
      recordId,
      senderName,
      fileUrl: fileUrl,
      roomKey: roomKey,
      roomId: roomId,
      photoBase64: photoBase64,
    );
Future<bool> sendContactHandshake(String targetContactId, String targetHomeServer, {String? overrideKey}) =>
    ContactRepository.instance.sendContactHandshake(targetContactId, targetHomeServer, overrideKey: overrideKey);
Future<bool> updateContactServerUrl(String contactId, String newServerUrl) =>
    ContactRepository.instance.updateContactServerUrl(contactId, newServerUrl);
Future<int> notifyContactsOfServerMigration(String newServerUrl, {String? oldServerUrl}) =>
    ContactRepository.instance.notifyContactsOfServerMigration(newServerUrl, oldServerUrl: oldServerUrl);
