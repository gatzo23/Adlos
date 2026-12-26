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

  Future<bool> _isGroupDeletedLocally(String groupId) async {
    if (groupId.isEmpty) return false;
    final prefs = await SharedPreferences.getInstance();
    final deleted = prefs.getStringList('deleted_contact_ids') ?? const <String>[];
    if (!deleted.contains(groupId)) return false;
    final existing = await getContactById(groupId);
    return existing == null;
  }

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
    final creatorId = data['creator_id']?.toString() ?? '';
    final rawAdmins = data['admin_ids'];
    final adminIds = rawAdmins is List
        ? rawAdmins.map((e) => e.toString().trim()).where((e) => e.isNotEmpty).toList()
        : (creatorId.isNotEmpty ? <String>[creatorId] : <String>[]);
    final hasDropBot = data['has_drop_bot'] == true;
    final roomKind = data['room_kind']?.toString().toLowerCase().trim() ?? '';

    return FutureBuilder<bool>(
      future: _isGroupDeletedLocally(groupId),
      builder: (context, snap) {
        final isDeleted = snap.data == true;
        final accent = isDeleted ? Colors.grey : const Color(0xFF10B981);

        return Container(
          width: 250,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0xFF12202C),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: accent.withValues(alpha: 0.4)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  CircleAvatar(
                    radius: 18,
                    backgroundColor: accent,
                    child: Icon(isDeleted ? Icons.block : Icons.group, color: Colors.white, size: 20),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          isDeleted
                              ? tr('Gruppe gelöscht / verlassen', 'Group deleted / left')
                              : tr('Gruppeneinladung', 'Group invitation'),
                          style: const TextStyle(fontSize: 11, color: Colors.grey, fontWeight: FontWeight.bold),
                        ),
                        Text(
                          groupName,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                            color: isDeleted ? Colors.white54 : Colors.white,
                            decoration: isDeleted ? TextDecoration.lineThrough : null,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (invitedBy.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  tr('Eingeladen von: $invitedBy', 'Invited by: $invitedBy'),
                  style: const TextStyle(fontSize: 12, color: Colors.white70),
                ),
              ],
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: accent,
                    disabledBackgroundColor: Colors.grey.withValues(alpha: 0.25),
                    padding: const EdgeInsets.symmetric(vertical: 8),
                  ),
                  icon: Icon(isDeleted ? Icons.delete_outline : Icons.chat, size: 16),
                  label: Text(
                    isDeleted
                        ? tr('Gruppe wurde gelöscht', 'Group was deleted')
                        : tr('Gruppe öffnen', 'Open group'),
                    style: const TextStyle(fontSize: 13),
                  ),
                  onPressed: (!isDeleted && groupId.isNotEmpty)
                      ? () async {
                          if (groupKey.isNotEmpty) {
                            await addContact(
                              groupId,
                              groupName,
                              homeServer,
                              isGroup: true,
                              creatorId: creatorId,
                              adminIds: adminIds,
                            );
                            await EncryptionHelper.saveRoomKey(groupId, groupKey);
                            if (hasDropBot || roomKind == 'general') {
                              await TimeTrackingService.registerDropBotRoom(groupId);
                            }
                            if (roomKind == 'general') {
                              await TimeTrackingService.registerGeneralWorkRoom(groupId);
                            }
                            final prefs = await SharedPreferences.getInstance();
                            final activeIds = prefs.getStringList('active_chats') ?? [];
                            if (!activeIds.contains(groupId)) {
                              activeIds.add(groupId);
                              await prefs.setStringList('active_chats', activeIds);
                            }
                            syncCloudVault();
                            broadcastSyncData(includeHistory: false);
                          }
                          onOpenGroup(groupId, groupName, homeServer);
                        }
                      : null,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
