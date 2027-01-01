import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/models/contact.dart';
import '../../data/datasources/local/database_helper.dart';
import '../../data/repositories/contact_repository.dart';
import '../../data/services/sync_service.dart';
import '../crypto/encryption_helper.dart';
import '../crypto/secure_key_store.dart';
import '../network/pocketbase_manager.dart';
import '../notifications/notification_service.dart';
import 'bot_command_registry.dart';
import 'time_tracking_service.dart';
import 'work_lockscreen_service.dart';

enum GroupDeleteMode {
  /// Leave the group locally only (other members & server messages remain).
  leaveOnly,

  /// Dissolve the group for everyone (delete all server messages, notify members, clean up locally).
  dissolveForAll,
}

/// Shared service for WhatsApp-style group multi-admin management and clean group deletion/leaving.
class GroupAdminService {
  static Future<void> broadcastGroupAdminsUpdate({
    required String roomId,
    required List<String> adminIds,
    required String serverUrl,
    required String senderName,
  }) async {
    final cleaned = adminIds.map((e) => e.trim()).where((e) => e.isNotEmpty).toSet().toList();
    if (roomId.trim().isEmpty || cleaned.isEmpty || serverUrl.trim().isEmpty) return;
    try {
      final key = await EncryptionHelper.getRoomKey(roomId);
      final payload = jsonEncode({
        'action': 'group_admins_update',
        'room_id': roomId,
        'admin_ids': cleaned,
        'updated_by': senderName,
      });
      final bodyText = key.isNotEmpty ? EncryptionHelper.encryptText(payload, key) : payload;
      final client = PocketBaseManager.getClient(serverUrl);
      await client.collection('messages').create(body: {
        'room': roomId,
        'type': 'group_admins_update',
        'sender': senderName,
        'text': bodyText,
      });
    } catch (e) {
      debugPrint('broadcastGroupAdminsUpdate failed for $roomId: $e');
    }
  }

  /// Applies an incoming encrypted or plaintext `group_admins_update` message to local contacts.
  static Future<void> applyIncomingAdminsUpdate({
    required String roomId,
    required String rawText,
  }) async {
    if (roomId.trim().isEmpty || rawText.trim().isEmpty) return;
    try {
      String decoded = rawText.trim();
      if (!decoded.startsWith('{')) {
        final key = await EncryptionHelper.getRoomKey(roomId);
        if (key.isEmpty) return;
        decoded = EncryptionHelper.decryptText(decoded, key, roomId: roomId);
      }
      final parsed = jsonDecode(decoded);
      if (parsed is! Map<String, dynamic>) return;
      if (parsed['action'] != 'group_admins_update') return;
      final rawAdmins = parsed['admin_ids'];
      if (rawAdmins is! List) return;
      final admins = rawAdmins.map((e) => e.toString().trim()).where((e) => e.isNotEmpty).toList();
      if (admins.isEmpty) return;
      await updateGroupAdmins(roomId, admins, broadcast: false);
    } catch (e) {
      debugPrint('applyIncomingAdminsUpdate failed for $roomId: $e');
    }
  }

  /// Cleans up all local traces of a deleted/left group (messages, time-tracking, room key,
  /// contacts_list, active_chats, deleted_contact_ids) and optionally dissolves the group on PocketBase.
  static Future<void> executeGroupLeaveOrDissolve({
    required Contact contact,
    required GroupDeleteMode mode,
    required String myContactId,
    required String myUsername,
    required String primaryServerUrl,
  }) async {
    final roomId = contact.id;
    final targetServers = {primaryServerUrl, contact.serverUrl}
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toSet();

    if (mode == GroupDeleteMode.dissolveForAll) {
      for (final s in targetServers) {
        try {
          final client = PocketBaseManager.getClient(s);
          final msgs = await client.collection('messages').getFullList(
                filter: 'room = "$roomId"',
              );
          for (final m in msgs) {
            try {
              await client.collection('messages').delete(m.id);
            } catch (_) {}
          }
          await client.collection('messages').create(body: {
            'room': roomId,
            'type': 'group_dissolved',
            'sender': myUsername,
            'text': 'Gruppe wurde vom Admin aufgelöst.',
          });
        } catch (e) {
          debugPrint('Error dissolving group $roomId on $s: $e');
        }
      }
    } else if (contact.isAdmin(myContactId) && !contact.isSoleAdmin(myContactId)) {
      // Leaving as one of multiple admins: remove self from adminIds and inform remaining members.
      final remainingAdmins = contact.effectiveAdminIds.where((id) => id != myContactId.trim()).toList();
      if (remainingAdmins.isNotEmpty) {
        final targetServer = contact.serverUrl.isNotEmpty ? contact.serverUrl : primaryServerUrl;
        await broadcastGroupAdminsUpdate(
          roomId: roomId,
          adminIds: remainingAdmins,
          serverUrl: targetServer,
          senderName: myUsername,
        );
      }
    }

    await cleanupLocalGroupState(roomId);
    broadcastSyncData(includeHistory: false);
  }

  /// Removes all local data for a group (messages, time tracking, room key, contact, active_chats)
  /// and records it in `deleted_contact_ids` so old invite cards cannot resurrect it.
  static Future<void> cleanupLocalGroupState(String roomId) async {
    if (roomId.trim().isEmpty) return;
    final prefs = await SharedPreferences.getInstance();

    final activeIds = List<String>.from(prefs.getStringList('active_chats') ?? const <String>[]);
    if (activeIds.remove(roomId)) {
      await prefs.setStringList('active_chats', activeIds);
    }

    final deleted = List<String>.from(prefs.getStringList('deleted_contact_ids') ?? const <String>[]);
    if (!deleted.contains(roomId)) {
      deleted.add(roomId);
      await prefs.setStringList('deleted_contact_ids', deleted);
    }

    final contacts = await getContacts();
    contacts.removeWhere((c) => c.id == roomId);
    await saveContacts(contacts, broadcast: false);

    await ChatDatabaseHelper.instance.deleteMessagesForRoom(roomId);
    await TimeTrackingService.stopShiftForRoom(roomId);
    await TimeTrackingService.unregisterDropBotRoom(roomId);
    await WorkLockscreenService.cancelRoomNotifications(roomId);
    await AppNotificationService.instance.clearNotificationsForRoom(roomId);
    await BotCommandRegistry.instance.clearForRoom(roomId);
    await SecureKeyStore.deleteRoomKey(roomId);
    syncCloudVault();
  }
}
