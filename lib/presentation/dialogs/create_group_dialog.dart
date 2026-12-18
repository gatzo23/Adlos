import 'dart:convert';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:pocketbase/pocketbase.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/crypto/encryption_helper.dart';
import '../../core/l10n/app_localizations.dart';
import '../../core/network/pocketbase_manager.dart';
import '../../core/services/time_tracking_service.dart';
import '../../core/session/user_session.dart';
import '../../core/theme/color_utils.dart';
import '../../data/repositories/contact_repository.dart';
import '../../data/services/sync_service.dart';
import '../../domain/models/contact.dart';

void showCreateGroupDialog({
  required BuildContext context,
  required List<Contact> contacts,
  required VoidCallback onGroupCreated,
  required void Function(String groupId, String groupName, String serverUrl) onOpenRoom,
}) {
  final TextEditingController nameController = TextEditingController();
  final candidateContacts = contacts.where((c) => !c.isGroup && !c.isSelf && c.id != 'homeassistant_bot' && c.id != myContactId).toList();
  final Set<String> selectedContactIds = {};

  showDialog(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, setDialogState) {
        final allSelected = candidateContacts.isNotEmpty && selectedContactIds.length == candidateContacts.length;

        return AlertDialog(
          backgroundColor: const Color(0xFF1E1E2E),
          title: Row(
            children: [
              const Icon(Icons.group_add, color: Colors.blueAccent),
              const SizedBox(width: 8),
              Text(tr('Gruppe erstellen', 'Create group'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            ],
          ),
          content: SizedBox(
            width: MediaQuery.of(context).size.width * 0.88,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: nameController,
                    decoration: InputDecoration(
                      labelText: tr('Gruppenname *', 'Group name *'),
                      border: const OutlineInputBorder(),
                    ),
                    autofocus: true,
                    maxLength: 30,
                  ),
                  if (candidateContacts.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          tr('Mitglieder hinzufügen (${selectedContactIds.length})', 'Add members (${selectedContactIds.length})'),
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.grey),
                        ),
                        TextButton(
                          onPressed: () {
                            setDialogState(() {
                              if (allSelected) {
                                selectedContactIds.clear();
                              } else {
                                selectedContactIds.addAll(candidateContacts.map((c) => c.id));
                              }
                            });
                          },
                          child: Text(allSelected ? tr('Keine', 'None') : tr('Alle auswählen', 'Select all'), style: const TextStyle(fontSize: 12)),
                        ),
                      ],
                    ),
                    const Divider(height: 1),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 200),
                      child: SingleChildScrollView(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: candidateContacts.map((contact) {
                            final isSelected = selectedContactIds.contains(contact.id);
                            final color = getDistinctPersonColor(contact.name);
                            return CheckboxListTile(
                              contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 0),
                              value: isSelected,
                              activeColor: Colors.blueAccent,
                              secondary: CircleAvatar(
                                radius: 14,
                                backgroundColor: color.withValues(alpha: 0.2),
                                child: (contact.isBot || contact.isGroupOnly)
                                    ? Icon(Icons.extension_rounded, size: 15, color: color)
                                    : Text(
                                        contact.name.isNotEmpty ? contact.name[0].toUpperCase() : '?',
                                        style: TextStyle(color: color, fontWeight: FontWeight.bold, fontSize: 12),
                                      ),
                              ),
                              title: Text(contact.name, style: const TextStyle(fontSize: 14)),
                              subtitle: (contact.isBot || contact.isGroupOnly)
                                  ? Text(tr('Connector / Bot', 'Connector / Bot'), style: const TextStyle(fontSize: 11, color: Colors.grey))
                                  : null,
                              onChanged: (bool? value) {
                                setDialogState(() {
                                  if (value == true) {
                                    selectedContactIds.add(contact.id);
                                  } else {
                                    selectedContactIds.remove(contact.id);
                                  }
                                });
                              },
                            );
                          }).toList(),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(tr('Abbrechen', 'Cancel')),
            ),
            FilledButton(
              onPressed: () async {
                final groupName = nameController.text.trim();
                if (groupName.isEmpty) return;

                final random = Random.secure();
                const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
                final groupId = 'g_${List.generate(13, (index) => chars[random.nextInt(chars.length)]).join()}';

                final groupKey = EncryptionHelper.generateRandomKey();
                await EncryptionHelper.saveRoomKey(groupId, groupKey);
                await addContact(
                  groupId,
                  groupName,
                  serverUrl,
                  isGroup: true,
                  creatorId: myContactId,
                  adminIds: [myContactId],
                );

                final prefs = await SharedPreferences.getInstance();
                final activeIds = prefs.getStringList('active_chats') ?? [];
                if (!activeIds.contains(groupId)) {
                  activeIds.add(groupId);
                  await prefs.setStringList('active_chats', activeIds);
                }
                syncCloudVault();
                await broadcastSyncData(includeHistory: false);

                // Invite selected contacts
                final selectedContacts = candidateContacts.where((c) => selectedContactIds.contains(c.id)).toList();
                final hasDropBot = selectedContacts.any((c) =>
                    c.isGroupOnly ||
                    (c.isBot && (c.name.toLowerCase().contains('work') || c.name.toLowerCase().contains('drop'))));
                if (hasDropBot) {
                  await TimeTrackingService.registerDropBotRoom(groupId);
                }
                final mySenderName = getSavedUsername(prefs);
                final effectiveSender = mySenderName.isNotEmpty ? mySenderName : (myUsername.isNotEmpty ? myUsername : tr('Gruppen-Ersteller', 'Group Creator'));

                for (final contact in selectedContacts) {
                  final directRoomId = EncryptionHelper.deriveRoomId(myContactId, contact.id);
                  final directKey = (contact.botKey != null && contact.botKey!.trim().isNotEmpty)
                      ? contact.botKey!.trim()
                      : (await EncryptionHelper.getRoomKey(directRoomId));

                  final invitePayload = {
                    'action': 'adlos_group',
                    'id': groupId,
                    'name': groupName,
                    'group_key': groupKey,
                    'home_server': serverUrl,
                    'invited_by': effectiveSender,
                    'creator_id': myContactId,
                    'admin_ids': [myContactId],
                    if (hasDropBot) 'has_drop_bot': true,
                  };

                  final jsonPayload = jsonEncode(invitePayload);
                  final encryptedInvite = directKey.isNotEmpty
                      ? EncryptionHelper.encryptText(jsonPayload, directKey)
                      : jsonPayload;

                  final targetPb = (contact.serverUrl.isNotEmpty && contact.serverUrl != serverUrl)
                      ? PocketBase(contact.serverUrl)
                      : pb;

                  try {
                    await targetPb.collection('messages').create(body: {
                      'room': directRoomId,
                      'type': 'group_invite',
                      'text': encryptedInvite,
                      'sender': effectiveSender,
                    });
                  } catch (e) {
                    debugPrint("Fehler beim Senden der Gruppeneinladung an ${contact.name}: $e");
                  }
                }

                Navigator.pop(dialogContext);

                onGroupCreated();
                onOpenRoom(groupId, groupName, serverUrl);
              },
              child: Text(tr('Erstellen', 'Create')),
            ),
          ],
        );
      },
    ),
  );
}
