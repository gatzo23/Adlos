import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../core/crypto/encryption_helper.dart';
import '../../../core/l10n/app_localizations.dart';
import '../../../core/services/time_tracking_service.dart';
import '../../../data/repositories/contact_repository.dart';
import '../../../data/services/sync_service.dart';

class GroupInviteCardWidget extends StatelessWidget {
  final String textPayload;
  final String? roomKey;
  final String? roomId;
  final Function(String id, String name, String serverUrl) onOpenGroup;

  const GroupInviteCardWidget({
    super.key,
    required this.textPayload,
    required this.roomKey,
    this.roomId,
    required this.onOpenGroup,
  });

  @override
  Widget build(BuildContext context) {
    Map<String, dynamic> data = {};
    try {
      data = jsonDecode(textPayload);
    } catch (_) {
      data = {'name': tr('Gruppe', 'Group'), 'id': '', 'home_server': ''};
    }

    final groupName = data['name']?.toString() ?? tr('Gruppe', 'Group');
    final groupId = data['id']?.toString() ?? '';
    final groupKey = data['group_key']?.toString() ?? '';
    final homeServer = data['home_server']?.toString() ?? '';
    final invitedBy = data['invited_by']?.toString() ?? '';
    final hasDropBot = data['has_drop_bot'] == true;

    if (groupId.isNotEmpty && groupKey.isNotEmpty) {
      EncryptionHelper.saveRoomKey(groupId, groupKey);
      addContact(groupId, groupName, homeServer, isGroup: true);
      if (hasDropBot) {
        TimeTrackingService.registerDropBotRoom(groupId);
      }
    }

    return Container(
      width: 250,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF12202C),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFF10B981).withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const CircleAvatar(
                radius: 18,
                backgroundColor: Color(0xFF10B981),
                child: Icon(Icons.group, color: Colors.white, size: 20),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(tr('Gruppeneinladung', 'Group invitation'), style: const TextStyle(fontSize: 11, color: Colors.grey, fontWeight: FontWeight.bold)),
                    Text(groupName, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white), maxLines: 1, overflow: TextOverflow.ellipsis),
                  ],
                ),
              ),
            ],
          ),
          if (invitedBy.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(tr('Eingeladen von: $invitedBy', 'Invited by: $invitedBy'), style: const TextStyle(fontSize: 12, color: Colors.white70)),
          ],
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF10B981),
                padding: const EdgeInsets.symmetric(vertical: 8),
              ),
              icon: const Icon(Icons.chat, size: 16),
              label: Text(tr('Gruppe öffnen', 'Open group'), style: const TextStyle(fontSize: 13)),
              onPressed: groupId.isNotEmpty
                  ? () async {
                      if (groupKey.isNotEmpty) {
                        await addContact(groupId, groupName, homeServer, isGroup: true);
                        await EncryptionHelper.saveRoomKey(groupId, groupKey);
                        final prefs = await SharedPreferences.getInstance();
                        final activeIds = prefs.getStringList('active_chats') ?? [];
                        if (!activeIds.contains(groupId)) {
                          activeIds.add(groupId);
                          await prefs.setStringList('active_chats', activeIds);
                        }
                        syncCloudVault();
                      }
                      onOpenGroup(groupId, groupName, homeServer);
                    }
                  : null,
            ),
          ),
        ],
      ),
    );
  }
}

