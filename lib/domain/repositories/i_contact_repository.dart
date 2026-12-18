import 'package:flutter/widgets.dart';
import 'package:pocketbase/pocketbase.dart';
import '../models/contact.dart';

/// Abstraktes Interface für das Kontakt-Repository im Domain-Layer.
abstract class IContactRepository {
  Future<void> syncCloudVault();

  Future<List<Contact>> getContacts();

  Future<void> saveContacts(List<Contact> contacts, {bool broadcast = true});

  Future<void> removeContact(String id);

  Future<Contact?> getContactById(String id);

  Future<void> renameContact(String contactIdOrRoomId, String newName);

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
  });

  Future<void> updateGroupAdmins(String groupId, List<String> adminIds, {bool broadcast = true});

  ImageProvider? getAvatarProvider(Contact contact);

  Future<void> updateMyAvatar(String base64Image);

  Future<void> updateGroupAvatar(String groupId, String base64Image, PocketBase pb, String serverUrl);

  Future<bool> isHandshakeProcessed(String messageId);

  Future<void> markHandshakeProcessed(String messageId);

  Future<bool> sendContactHandshake(String targetContactId, String targetHomeServer, {String? overrideKey});

  Future<bool> updateContactServerUrl(String contactId, String newServerUrl);

  Future<int> notifyContactsOfServerMigration(String newServerUrl, {String? oldServerUrl});
}
