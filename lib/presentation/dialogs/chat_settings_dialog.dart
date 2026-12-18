import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pocketbase/pocketbase.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:image_picker/image_picker.dart';
import 'package:http/http.dart' as http;

import '../../core/crypto/encryption_helper.dart';
import '../../core/l10n/app_localizations.dart';
import '../../core/services/audio_autoplay_service.dart';
import '../../core/services/time_tracking_service.dart';
import '../../core/session/user_session.dart';
import '../../core/theme/color_utils.dart';
import '../../data/repositories/contact_repository.dart';
import '../../data/services/home_assistant_service.dart';
import '../../data/services/sync_service.dart';
import '../../data/datasources/local/database_helper.dart';
import '../../domain/models/contact.dart';
import '../../domain/models/bot_scan_result.dart';
import 'bot_setup_dialog.dart';

/// Konfiguriert den PIN- und Lösch-PIN-Schutz für einen Chat-Raum
Future<void> showPinConfigDialog({
  required BuildContext context,
  required String roomId,
}) async {
  final prefs = await SharedPreferences.getInstance();
  final currentPin = prefs.getString('room_pin_$roomId') ?? '';
  final currentDeletePin = prefs.getString('room_delete_pin_$roomId') ?? '';

  final TextEditingController pinController = TextEditingController(text: currentPin);
  final TextEditingController deletePinController = TextEditingController(text: currentDeletePin);

  bool hasPin = currentPin.isNotEmpty;

  if (!context.mounted) return;

  showDialog(
    context: context,
    builder: (dialogCtx) => StatefulBuilder(
      builder: (ctx, setStateDialog) => AlertDialog(
        title: Text(tr('PIN-Schutz einrichten', 'Configure PIN Protection')),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                tr(
                  'Sichere diesen Raum mit einer vierstelligen PIN auf diesem Gerät.',
                  'Secure this room with a 4-digit PIN on this device.',
                ),
                style: const TextStyle(fontSize: 13, color: Colors.grey),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: pinController,
                obscureText: true,
                keyboardType: TextInputType.number,
                maxLength: 4,
                decoration: InputDecoration(
                  labelText: tr('Chat-PIN (4 Ziffern)', 'Chat PIN (4 digits)'),
                  border: const OutlineInputBorder(),
                ),
                onChanged: (val) {
                  setStateDialog(() {
                    hasPin = val.trim().length == 4;
                  });
                },
              ),
              const SizedBox(height: 12),
              TextField(
                controller: deletePinController,
                obscureText: true,
                keyboardType: TextInputType.number,
                maxLength: 4,
                enabled: hasPin,
                decoration: InputDecoration(
                  labelText: tr('Lösch-PIN (4 Ziffern, optional)', 'Delete PIN (4 digits, optional)'),
                  helperText: tr('Eingabe löscht den Raum heimlich vom Gerät.', 'Entering this PIN silently deletes the room from the device.'),
                  border: const OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              final p = await SharedPreferences.getInstance();
              await p.remove('room_pin_$roomId');
              await p.remove('room_delete_pin_$roomId');
              if (dialogCtx.mounted) {
                Navigator.pop(dialogCtx);
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(tr('PINs erfolgreich entfernt', 'PINs removed successfully'))),
                );
              }
            },
            child: Text(tr('PINs entfernen', 'Remove PINs'), style: const TextStyle(color: Colors.red)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx),
            child: Text(tr('Abbrechen', 'Cancel')),
          ),
          FilledButton(
            onPressed: () async {
              final pin = pinController.text.trim();
              final deletePin = deletePinController.text.trim();

              if (pin.length != 4 || !RegExp(r'^\d{4}$').hasMatch(pin)) {
                ScaffoldMessenger.of(dialogCtx).showSnackBar(
                  SnackBar(content: Text(tr('Der Chat-PIN muss genau 4 Ziffern enthalten!', 'Chat PIN must contain exactly 4 digits!'))),
                );
                return;
              }

              if (deletePin.isNotEmpty) {
                if (deletePin.length != 4 || !RegExp(r'^\d{4}$').hasMatch(deletePin)) {
                  ScaffoldMessenger.of(dialogCtx).showSnackBar(
                    SnackBar(content: Text(tr('Der Lösch-PIN muss genau 4 Ziffern enthalten!', 'Delete PIN must contain exactly 4 digits!'))),
                  );
                  return;
                }
                if (pin == deletePin) {
                  ScaffoldMessenger.of(dialogCtx).showSnackBar(
                    SnackBar(content: Text(tr('Chat-PIN und Lösch-PIN dürfen nicht identisch sein!', 'Chat PIN and Delete PIN must not be identical!'))),
                  );
                  return;
                }
              }

              final p = await SharedPreferences.getInstance();
              await p.setString('room_pin_$roomId', pin);
              if (deletePin.isNotEmpty) {
                await p.setString('room_delete_pin_$roomId', deletePin);
              } else {
                await p.remove('room_delete_pin_$roomId');
              }

              if (dialogCtx.mounted) {
                Navigator.pop(dialogCtx);
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(tr('PIN-Schutz erfolgreich gespeichert', 'PIN protection saved successfully'))),
                );
              }
            },
            child: Text(tr('Speichern', 'Save')),
          ),
        ],
      ),
    ),
  );
}

/// Dialog zum Umbenennen eines Kontakts oder Raumes
void showRenameContactDialog({
  required BuildContext context,
  required String roomId,
  required String currentName,
  required Future<void> Function(String newName) onRenamed,
}) {
  final controller = TextEditingController(text: currentName);
  showDialog(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(tr('Kontakt umbenennen', 'Rename Contact')),
      content: TextField(
        controller: controller,
        autofocus: true,
        decoration: InputDecoration(
          labelText: tr('Neuer Name', 'New name'),
          border: const OutlineInputBorder(),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: Text(tr('Abbrechen', 'Cancel')),
        ),
        FilledButton(
          onPressed: () async {
            final newName = controller.text.trim();
            if (newName.isNotEmpty) {
              Navigator.pop(ctx);
              await onRenamed(newName);
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(tr('Kontakt umbenannt in "$newName"', 'Contact renamed to "$newName"'))),
                );
              }
            }
          },
          child: Text(tr('Speichern', 'Save')),
        ),
      ],
    ),
  );
}

/// Fügt Kontakte zu einer bestehenden Gruppe hinzu
Future<void> showAddContactsToGroupDialog({
  required BuildContext context,
  required String roomId,
  required String roomName,
  required String groupKey,
  required String serverUrl,
  required PocketBase pb,
}) async {
  final allContacts = await getContacts();
  final candidateContacts = allContacts.where((c) => !c.isGroup && !c.isSelf && c.id != 'homeassistant_bot' && c.id != myContactId).toList();

  if (!context.mounted) return;

  if (candidateContacts.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(tr('Keine Kontakte zum Hinzufügen vorhanden.', 'No contacts available to add.'))),
    );
    return;
  }

  final Set<String> selectedContactIds = {};
  bool isAdding = false;

  showDialog(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (ctx, setDialogState) {
        final allSelected = selectedContactIds.length == candidateContacts.length;

        return AlertDialog(
          backgroundColor: const Color(0xFF1E1E2E),
          title: Row(
            children: [
              const Icon(Icons.group_add, color: Colors.blueAccent),
              const SizedBox(width: 8),
              Text(tr('Kontakte hinzufügen', 'Add Contacts'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            ],
          ),
          content: SizedBox(
            width: MediaQuery.of(context).size.width * 0.88,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('${tr('Kontakte', 'Contacts')} (${selectedContactIds.length}/${candidateContacts.length})', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.grey)),
                    TextButton(
                      onPressed: isAdding ? null : () {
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
                Flexible(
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
                            radius: 16,
                            backgroundColor: color.withValues(alpha: 0.2),
                            child: (contact.isBot || contact.isGroupOnly)
                                ? Icon(Icons.extension_rounded, size: 17, color: color)
                                : Text(
                                    contact.name.isNotEmpty ? contact.name[0].toUpperCase() : '?',
                                    style: TextStyle(color: color, fontWeight: FontWeight.bold),
                                  ),
                          ),
                          title: Text(contact.name, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                          subtitle: Text(
                            (contact.isBot || contact.isGroupOnly)
                                ? tr('Connector / Bot', 'Connector / Bot')
                                : 'ID: ${contact.id.length > 8 ? "${contact.id.substring(0, 8)}..." : contact.id}',
                            style: const TextStyle(fontSize: 11, color: Colors.grey),
                          ),
                          onChanged: isAdding ? null : (bool? value) {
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
            ),
          ),
          actions: [
            TextButton(
              onPressed: isAdding ? null : () => Navigator.pop(dialogContext),
              child: Text(tr('Abbrechen', 'Cancel')),
            ),
            FilledButton.icon(
              icon: isAdding
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.add, size: 18),
              label: Text('${tr('Hinzufügen', 'Add')} (${selectedContactIds.length})'),
              onPressed: (selectedContactIds.isEmpty || isAdding)
                  ? null
                  : () async {
                      setDialogState(() => isAdding = true);
                      try {
                        final selectedContacts = candidateContacts.where((c) => selectedContactIds.contains(c.id)).toList();
                        final effectiveGroupKey = groupKey.isNotEmpty
                            ? groupKey
                            : ((await EncryptionHelper.getRoomKey(roomId)) ?? '');

                        final prefs = await SharedPreferences.getInstance();
                        final mySenderName = getSavedUsername(prefs);
                        final effectiveSender = mySenderName.isNotEmpty ? mySenderName : (myUsername.isNotEmpty ? myUsername : tr('Gruppenmitglied', 'Group member'));

                        final invitedDropBot = selectedContacts.any((c) =>
                            c.isGroupOnly ||
                            (c.isBot && (c.name.toLowerCase().contains('work') || c.name.toLowerCase().contains('drop'))));
                        if (invitedDropBot) {
                          await TimeTrackingService.registerDropBotRoom(roomId);
                        }
                        final roomHasDropBot = invitedDropBot || await TimeTrackingService.isDropBotRoom(roomId);

                        for (final contact in selectedContacts) {
                          final directRoomId = EncryptionHelper.deriveRoomId(myContactId, contact.id);
                          final directKey = (contact.botKey != null && contact.botKey!.trim().isNotEmpty)
                              ? contact.botKey!.trim()
                              : (await EncryptionHelper.getRoomKey(directRoomId));

                          final invitePayload = {
                            'action': 'adlos_group',
                            'id': roomId,
                            'name': roomName,
                            'group_key': effectiveGroupKey,
                            'home_server': serverUrl,
                            'invited_by': effectiveSender,
                            if (roomHasDropBot) 'has_drop_bot': true,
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

                          // Post notice to the group
                          try {
                            final noticeText = tr('${contact.name} wurde zur Gruppe hinzugefügt.', '${contact.name} was added to the group.');
                            final encryptedNotice = effectiveGroupKey.isNotEmpty
                                ? EncryptionHelper.encryptText(noticeText, effectiveGroupKey)
                                : noticeText;

                            await pb.collection('messages').create(body: {
                              'room': roomId,
                              'type': 'text',
                              'text': encryptedNotice,
                              'sender': 'System',
                            });
                          } catch (e) {
                            debugPrint("Fehler beim Posten der Gruppennotiz: $e");
                          }
                        }

                        if (dialogContext.mounted) {
                          Navigator.pop(dialogContext);
                        }

                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text(tr('${selectedContacts.length} Kontakt(e) zur Gruppe hinzugefügt!', '${selectedContacts.length} contact(s) added to the group!'))),
                          );
                        }
                      } catch (e) {
                        debugPrint("Fehler beim Hinzufügen der Kontakte zur Gruppe: $e");
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('${tr('Fehler:', 'Error:')} $e')),
                          );
                        }
                      }
                    },
            ),
          ],
        );
      },
    ),
  );
}

/// Zeigt das Einstellungs-Modal für einen Chat an
void showChatSettingsModal({
  required BuildContext context,
  required String roomId,
  required String roomName,
  required String serverUrl,
  required bool isGroup,
  required bool isSelfRoom,
  required bool isHomeAssistantRoom,
  required RecordModel? roomRecord,
  required Contact? localContact,
  required PocketBase pb,
  required VoidCallback onReloadContact,
  required VoidCallback onReloadMessages,
  required VoidCallback onChatCleared,
  required VoidCallback onExitChat,
}) {
  final isContactChat = roomRecord == null && !isGroup;

  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: const Color(0xFF1E1E2E),
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
    builder: (modalContext) => Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(modalContext).size.height * 0.9,
      ),
      padding: const EdgeInsets.all(24.0),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isHomeAssistantRoom) ...[
              const Icon(Icons.home_outlined, color: Color(0xFF03A9F4), size: 48),
              const SizedBox(height: 8),
              Text(localContact?.name ?? 'Home Assistant', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
              const SizedBox(height: 4),
              Text('Server: $serverUrl', style: const TextStyle(fontSize: 12, color: Colors.white54)),
              const SizedBox(height: 20),
              ListTile(
                leading: const Icon(Icons.edit, color: Colors.amberAccent),
                title: Text(tr('Kontakt umbenennen', 'Rename Contact')),
                subtitle: Text(localContact?.name ?? roomName, style: const TextStyle(fontSize: 12, color: Colors.white54)),
                onTap: () {
                  Navigator.pop(modalContext);
                  showRenameContactDialog(
                    context: context,
                    roomId: roomId,
                    currentName: localContact?.name ?? roomName,
                    onRenamed: (newName) async {
                      final targetId = localContact?.id ?? roomId;
                      await renameContact(targetId, newName);
                      onReloadContact();
                    },
                  );
                },
              ),
              ListTile(
                leading: const Icon(Icons.settings_input_component, color: Color(0xFF03A9F4)),
                title: Text(tr('Verbindung & Token anpassen', 'Configure Connection & Token')),
                onTap: () async {
                  Navigator.pop(modalContext);
                  final prefs = await SharedPreferences.getInstance();
                  final curUrl = localContact?.botUrl ?? prefs.getString('ha_url') ?? serverUrl;
                  final curToken = localContact?.botToken ?? prefs.getString('ha_token') ?? '';
                  final storedRoomKey = await EncryptionHelper.getRoomKey(roomId);
                  final storedHaKey = storedRoomKey.isEmpty ? await EncryptionHelper.getRoomKey('homeassistant_bot') : '';
                  final curKey = (localContact?.botKey != null && localContact!.botKey!.isNotEmpty)
                      ? localContact.botKey!
                      : (storedRoomKey.isNotEmpty ? storedRoomKey : storedHaKey);
                  final curName = localContact?.name ?? roomName;
                  final curId = localContact?.id ?? roomId;
                  if (context.mounted) {
                    showBotSetupModal(
                      context,
                      BotScanResult(id: curId, name: curName, url: curUrl, token: curToken, encryptionKey: curKey),
                      onComplete: (newUrl) {
                        onReloadContact();
                        onReloadMessages();
                      },
                    );
                  }
                },
              ),
              _AutoplayAudioSwitchTile(
                roomId: roomId,
                contactId: localContact?.id,
              ),
              ListTile(
                leading: const Icon(Icons.cleaning_services, color: Colors.orangeAccent),
                title: Text(tr('Chatverlauf leeren', 'Clear chat history')),
                onTap: () async {
                  Navigator.pop(modalContext);
                  final prefs = await SharedPreferences.getInstance();
                  await prefs.remove('ha_chat_messages_homeassistant_bot');
                  onChatCleared();
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(tr('Chatverlauf geleert.', 'Chat history cleared.'))),
                    );
                  }
                },
              ),
              ListTile(
                leading: const Icon(Icons.delete_forever, color: Colors.redAccent),
                title: Text(tr('Chat entfernen', 'Remove chat'), style: const TextStyle(color: Colors.redAccent, fontWeight: FontWeight.bold)),
                onTap: () async {
                  Navigator.pop(modalContext);
                  final prefs = await SharedPreferences.getInstance();

                  // 1. Remove ALL Home Assistant entries from active_chats FIRST
                  // (so getContacts() does not see a second HA id and reset ha_bot_deleted!)
                  final activeIds = List<String>.from(prefs.getStringList('active_chats') ?? const <String>[]);
                  final removedHaIds = <String>{
                    'homeassistant_bot',
                    roomId,
                    if (localContact != null && localContact.id.isNotEmpty) localContact.id,
                  };
                  for (final id in activeIds) {
                    if (id == 'homeassistant_bot' || id.startsWith('ha_') || isHomeAssistantRoomId(id)) {
                      removedHaIds.add(id);
                    }
                  }
                  activeIds.removeWhere(removedHaIds.contains);
                  await prefs.setStringList('active_chats', activeIds);

                  // 2. Mark all removed HA IDs as deleted and clear HA preferences
                  final deleted = List<String>.from(prefs.getStringList('deleted_contact_ids') ?? const <String>[]);
                  for (final id in removedHaIds) {
                    if (id.isNotEmpty && !deleted.contains(id)) {
                      deleted.add(id);
                    }
                  }
                  await prefs.setStringList('deleted_contact_ids', deleted);
                  await prefs.setBool('ha_bot_deleted', true);
                  await prefs.remove('ha_url');
                  await prefs.remove('ha_token');
                  await prefs.remove('ha_webhook_id');
                  await prefs.remove('ha_chat_enabled');
                  await prefs.remove('ha_contact_id');
                  await prefs.remove('ha_chat_messages_homeassistant_bot');

                  // 3. Remove all HA contacts from contacts_list and local messages
                  final contacts = await getContacts();
                  contacts.removeWhere((c) =>
                      removedHaIds.contains(c.id) || isHomeAssistantContact(c, prefs));
                  await saveContacts(contacts);

                  for (final id in removedHaIds) {
                    if (id.isNotEmpty) {
                      await ChatDatabaseHelper.instance.deleteMessagesForRoom(id);
                    }
                  }
                  broadcastSyncData(includeHistory: false);
                  onExitChat();
                },
              ),
            ] else ...[
              if (!isGroup && !isSelfRoom) ...[
                ListTile(
                  leading: const Icon(Icons.edit, color: Colors.amberAccent),
                  title: Text(tr('Kontakt umbenennen', 'Rename Contact')),
                  subtitle: Text(localContact?.name ?? roomName, style: const TextStyle(fontSize: 12, color: Colors.white54)),
                  onTap: () {
                    Navigator.pop(modalContext);
                    showRenameContactDialog(
                      context: context,
                      roomId: roomId,
                      currentName: localContact?.name ?? roomName,
                      onRenamed: (newName) async {
                        final targetId = localContact?.id ?? roomId;
                        await renameContact(targetId, newName);
                        onReloadContact();
                      },
                    );
                  },
                ),
              ],
              if (isGroup) ...[
                FutureBuilder<Contact?>(
                  future: getContactById(roomId),
                  builder: (ctx, snapshot) {
                    final groupContact = snapshot.data;
                    final avatarProvider = groupContact != null ? getAvatarProvider(groupContact) : null;
                    return Column(
                      children: [
                        CircleAvatar(
                          radius: 36,
                          backgroundColor: Colors.blueAccent.withValues(alpha: 0.2),
                          backgroundImage: avatarProvider,
                          child: avatarProvider == null
                              ? const Icon(Icons.group, size: 36, color: Colors.blueAccent)
                              : null,
                        ),
                        const SizedBox(height: 6),
                        TextButton.icon(
                          icon: const Icon(Icons.photo_camera, size: 16),
                          label: Text(tr('Gruppenbild ändern', 'Change group picture'), style: const TextStyle(fontSize: 13)),
                          onPressed: () async {
                            final base64 = await ContactRepository.pickAvatarAsBase64();
                            if (base64 != null) {
                              await updateGroupAvatar(roomId, base64, pb, serverUrl);
                              onReloadContact();
                              if (modalContext.mounted) {
                                Navigator.pop(modalContext);
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text(tr('Gruppenbild geändert & synchronisiert!', 'Group picture changed & synchronized!'))),
                                );
                              }
                            }
                          },
                        ),
                        const SizedBox(height: 10),
                      ],
                    );
                  },
                ),
              ],
              Text(roomName, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
              const SizedBox(height: 10),
              if (!isContactChat)
                FutureBuilder<String?>(
                  future: EncryptionHelper.getRoomKey(roomId),
                  builder: (ctx, snapshot) {
                    final key = snapshot.data;
                    final shareText = isGroup
                        ? jsonEncode({
                            'action': 'adlos_group',
                            'id': roomId,
                            'name': roomName,
                            'group_key': key ?? '',
                            'home_server': serverUrl,
                          })
                        : (key != null ? 'adlos://join?room=$roomId&key=$key' : roomId);

                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            SelectableText(
                              'ID: $roomId',
                              style: const TextStyle(fontSize: 12, color: Colors.grey),
                            ),
                            const SizedBox(width: 8),
                            IconButton(
                              icon: const Icon(Icons.copy, size: 16, color: Colors.grey),
                              onPressed: () {
                                Clipboard.setData(ClipboardData(text: shareText));
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text(key != null ? tr('Einladungslink in Zwischenablage kopiert', 'Invite link copied to clipboard') : tr('Raum-ID in Zwischenablage kopiert', 'Room ID copied to clipboard'))),
                                );
                              },
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Text(tr('Einladungscode scannen:', 'Scan invitation code:')),
                        const SizedBox(height: 16),
                        Container(
                          color: Colors.white,
                          padding: const EdgeInsets.all(12),
                          child: QrImageView(data: shareText, version: QrVersions.auto, size: 180.0),
                        ),
                        if (isGroup) ...[
                          const SizedBox(height: 16),
                          SizedBox(
                            width: double.infinity,
                            child: FilledButton.icon(
                              style: FilledButton.styleFrom(
                                backgroundColor: Colors.blueAccent,
                                padding: const EdgeInsets.symmetric(vertical: 12),
                              ),
                              icon: const Icon(Icons.group_add, size: 20),
                              label: Text(tr('Kontakte zur Gruppe hinzufügen', 'Add contacts to group'), style: const TextStyle(fontWeight: FontWeight.bold)),
                              onPressed: () {
                                Navigator.pop(modalContext);
                                showAddContactsToGroupDialog(
                                  context: context,
                                  roomId: roomId,
                                  roomName: roomName,
                                  groupKey: key ?? '',
                                  serverUrl: serverUrl,
                                  pb: pb,
                                );
                              },
                            ),
                          ),
                        ],
                      ],
                    );
                  },
                )
              else
                Column(
                  children: [
                    SelectableText(
                      '${tr('Direktchat ID:', 'Direct chat ID:')} $roomId',
                      style: const TextStyle(fontSize: 12, color: Colors.grey),
                    ),
                    if (localContact != null && localContact.serverUrl.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(Icons.dns, size: 13, color: Colors.white54),
                          const SizedBox(width: 4),
                          SelectableText(
                            'Server: ${localContact.serverUrl}',
                            style: const TextStyle(fontSize: 11, color: Colors.white54),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              const SizedBox(height: 24),
              if (roomRecord != null)
                ListTile(
                  leading: const Icon(Icons.image),
                  title: Text(tr('Raum-Icon ändern', 'Change room icon')),
                  onTap: () async {
                    final picker = ImagePicker();
                    final file = await picker.pickImage(source: ImageSource.gallery, imageQuality: 80);
                    if (file != null) {
                      try {
                        final multipartFile = await http.MultipartFile.fromPath('icon', file.path);
                        await pb.collection('rooms').update(roomId, files: [multipartFile]);
                        if (modalContext.mounted) Navigator.pop(modalContext);
                      } catch (e) {
                        debugPrint('Fehler beim Hochladen des Icons: $e');
                      }
                    }
                  },
                ),

              if (!isSelfRoom)
                _AutoplayAudioSwitchTile(
                  roomId: roomId,
                  contactId: localContact?.id,
                ),
              ListTile(
                leading: const Icon(Icons.lock_outline, color: Colors.blue),
                title: Text(tr('PIN-Schutz einrichten', 'Configure PIN protection')),
                onTap: () {
                  Navigator.pop(modalContext);
                  showPinConfigDialog(context: context, roomId: roomId);
                },
              ),
              if (!isContactChat && !isGroup) ...[
                ListTile(
                  leading: const Icon(Icons.exit_to_app, color: Colors.orange),
                  title: Text(tr('Raum verlassen (Nur für mich entfernen)', 'Leave room (remove only for me)'), style: const TextStyle(color: Colors.orange, fontWeight: FontWeight.bold)),
                  onTap: () async {
                    final prefs = await SharedPreferences.getInstance();
                    List<String> mySavedRoomIds = prefs.getStringList('my_rooms') ?? [];
                    mySavedRoomIds.remove(roomId);
                    await prefs.setStringList('my_rooms', mySavedRoomIds);
                    if (modalContext.mounted) Navigator.pop(modalContext);
                    onExitChat();
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.delete_forever, color: Colors.red),
                  title: Text(tr('Raum für alle löschen (Aus Datenbank entfernen)', 'Delete room for everyone (remove from database)'), style: const TextStyle(color: Colors.red, fontWeight: FontWeight.bold)),
                  onTap: () async {
                    final confirm = await showDialog<bool>(
                      context: modalContext,
                      builder: (ctx) => AlertDialog(
                        title: Text(tr('Raum für alle löschen?', 'Delete room for everyone?')),
                        content: Text(tr('Dies löscht den Raum unwiderruflich für alle Teilnehmer aus der Datenbank.', 'This permanently deletes the room for all participants from the database.')),
                        actions: [
                          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Abbrechen', 'Cancel'))),
                          FilledButton(
                            onPressed: () => Navigator.pop(ctx, true), 
                            style: FilledButton.styleFrom(backgroundColor: Colors.red),
                            child: Text(tr('Löschen', 'Delete')),
                          ),
                        ],
                      ),
                    );

                    if (confirm == true) {
                      try {
                        await pb.collection('rooms').delete(roomId);
                        final prefs = await SharedPreferences.getInstance();
                        List<String> mySavedRoomIds = prefs.getStringList('my_rooms') ?? [];
                        mySavedRoomIds.remove(roomId);
                        await prefs.setStringList('my_rooms', mySavedRoomIds);
                        if (modalContext.mounted) Navigator.pop(modalContext);
                        onExitChat();
                      } catch (e) {
                        debugPrint("Fehler beim Löschen des Raums für alle: $e");
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('${tr('Fehler beim Löschen:', 'Error deleting:')} $e')),
                          );
                        }
                      }
                    }
                  },
                ),
              ] else ...[
                ListTile(
                  leading: const Icon(Icons.delete_forever, color: Colors.red),
                  title: Text(isGroup ? tr('Gruppe verlassen / löschen', 'Leave / delete group') : tr('Kontakt entfernen', 'Remove contact'), style: const TextStyle(color: Colors.red, fontWeight: FontWeight.bold)),
                  onTap: () async {
                    final confirm = await showDialog<bool>(
                      context: modalContext,
                      builder: (dialogContext) => AlertDialog(
                        title: Text(isGroup ? tr('Gruppe verlassen / löschen', 'Leave / delete group') : tr('Kontakt entfernen', 'Remove contact')),
                        content: Text(isGroup 
                            ? tr('Möchtest du die Gruppe "$roomName" wirklich verlassen und löschen?', 'Do you really want to leave and delete the group "$roomName"?') 
                            : tr('Möchtest du $roomName wirklich aus deinen Kontakten und aktiven Chats entfernen?', 'Do you really want to remove $roomName from your contacts and active chats?')),
                        actions: [
                          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: Text(tr('Abbrechen', 'Cancel'))),
                          FilledButton(
                            onPressed: () => Navigator.pop(dialogContext, true),
                            style: FilledButton.styleFrom(backgroundColor: Colors.red),
                            child: Text(isGroup ? tr('Verlassen', 'Leave') : tr('Entfernen', 'Remove')),
                          ),
                        ],
                      ),
                    );

                    if (confirm == true) {
                      final prefs = await SharedPreferences.getInstance();
                      final contacts = await getContacts();
                      final index = contacts.indexWhere((c) => (isGroup ? c.id == roomId : EncryptionHelper.deriveRoomId(myContactId, c.id) == roomId));
                      final matchedContact = index >= 0 ? contacts[index] : null;

                      if (isGroup && matchedContact != null && matchedContact.creatorId == myContactId) {
                        try {
                          final msgs = await pb.collection('messages').getList(filter: 'room = "$roomId"');
                          for (final m in msgs.items) {
                            try { await pb.collection('messages').delete(m.id); } catch (_) {}
                          }
                          await pb.collection('messages').create(body: {
                            'room': roomId,
                            'type': 'group_dissolved',
                            'sender': myUsername,
                            'text': 'Gruppe wurde vom Ersteller aufgelöst.',
                          });
                        } catch (e) {
                          debugPrint("Error dissolving group: $e");
                        }
                      } else if (!isGroup && roomId != 'homeassistant_bot') {
                        try {
                          final msgs = await pb.collection('messages').getList(filter: 'room = "$roomId"');
                          for (final m in msgs.items) {
                            try { await pb.collection('messages').delete(m.id); } catch (_) {}
                          }
                          await pb.collection('messages').create(body: {
                            'room': roomId,
                            'type': 'contact_removed',
                            'sender': myUsername,
                            'text': 'Kontakt wurde entfernt.',
                          });
                        } catch (e) {
                          debugPrint("Error clearing contact: $e");
                        }
                      }

                      contacts.removeWhere((c) =>
                          c.id == roomId ||
                          (localContact != null && c.id == localContact.id) ||
                          (!isGroup &&
                              (EncryptionHelper.deriveRoomId(myContactId, c.id) == roomId ||
                                  EncryptionHelper.deriveRoomIdAlt(myContactId, c.id) == roomId)));
                      await saveContacts(contacts);

                      final activeChats = prefs.getStringList('active_chats') ?? [];
                      activeChats.removeWhere((id) =>
                          id == roomId ||
                          (localContact != null && id == localContact.id) ||
                          (!isGroup &&
                              (EncryptionHelper.deriveRoomId(myContactId, id) == roomId ||
                                  EncryptionHelper.deriveRoomIdAlt(myContactId, id) == roomId)));
                      await prefs.setStringList('active_chats', activeChats);
                      syncCloudVault();

                      if (modalContext.mounted) Navigator.pop(modalContext);
                      onExitChat();
                    }
                  },
                ),
              ],
            ],
          ],
        ),
      ),
    ),
  );
}

class _AutoplayAudioSwitchTile extends StatefulWidget {
  final String roomId;
  final String? contactId;

  const _AutoplayAudioSwitchTile({
    required this.roomId,
    this.contactId,
  });

  @override
  State<_AutoplayAudioSwitchTile> createState() => _AutoplayAudioSwitchTileState();
}

class _AutoplayAudioSwitchTileState extends State<_AutoplayAudioSwitchTile> {
  bool _enabled = false;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final enabled = await AudioAutoplayService.isAutoplayEnabledForContact(
      roomId: widget.roomId,
      contactId: widget.contactId,
    );
    if (mounted) {
      setState(() {
        _enabled = enabled;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return SwitchListTile(
      secondary: const Icon(Icons.volume_up_rounded, color: Color(0xFF00E5FF)),
      title: Text(tr('Audios automatisch abspielen', 'Autoplay audio messages')),
      subtitle: Text(
        tr(
          'Eingehende Sprach- & Audio-Nachrichten dieses Kontakts sofort abspielen',
          'Immediately play incoming voice & audio messages from this contact',
        ),
        style: const TextStyle(fontSize: 12, color: Colors.white54),
      ),
      value: _enabled,
      onChanged: _loading
          ? null
          : (val) async {
              setState(() => _enabled = val);
              await AudioAutoplayService.setAutoplayEnabledForContact(
                roomId: widget.roomId,
                contactId: widget.contactId,
                enabled: val,
              );
            },
    );
  }
}

