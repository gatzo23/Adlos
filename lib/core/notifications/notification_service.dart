import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'notification_constants.dart';

export 'notification_constants.dart';

class AppNotificationService {
  static final AppNotificationService instance = AppNotificationService();

  final FlutterLocalNotificationsPlugin _notificationsPlugin;
  bool isAppInForeground = true;
  String? currentlyOpenChatRoomId;
  final Set<String> _globalNotifiedMessageIds = {};

  AppNotificationService({FlutterLocalNotificationsPlugin? notificationsPlugin})
      : _notificationsPlugin = notificationsPlugin ?? flutterLocalNotificationsPlugin;

  static const String _prefActiveChatNotifs = 'active_chat_notif_ids_v1';

  void setForegroundState(bool inForeground) {
    isAppInForeground = inForeground;
    if (inForeground && currentlyOpenChatRoomId != null && currentlyOpenChatRoomId!.isNotEmpty) {
      clearNotificationsForRoom(currentlyOpenChatRoomId!);
    }
  }

  void setActiveChatRoom(String? roomId) {
    currentlyOpenChatRoomId = roomId;
    if (roomId != null && roomId.isNotEmpty) {
      clearNotificationsForRoom(roomId);
    }
  }

  /// Records an active chat notification ID for [roomId] so foreground & background
  /// isolates can cancel it as soon as the user reads the room.
  static Future<void> trackActiveChatNotification(
    String roomId,
    int notifId, [
    SharedPreferences? prefs,
  ]) async {
    if (roomId.isEmpty) return;
    try {
      final p = prefs ?? await SharedPreferences.getInstance();
      await p.reload();
      final raw = p.getString(_prefActiveChatNotifs);
      final map = <String, dynamic>{};
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          map.addAll(decoded);
        }
      }
      map[roomId] = notifId;
      await p.setString(_prefActiveChatNotifs, jsonEncode(map));
    } catch (_) {}
  }

  /// Dismisses all chat notifications belonging to [roomId] (and any optional alias
  /// room IDs such as derived `_` vs `__` IDs) without touching call or work-timer
  /// notifications.
  Future<void> clearNotificationsForRoom(
    String roomId, {
    List<String> aliasRoomIds = const [],
  }) async {
    if (roomId.isEmpty) return;
    final idsToCheck = <String>{roomId, ...aliasRoomIds.where((e) => e.isNotEmpty)};
    if (roomId.contains('__')) {
      idsToCheck.add(roomId.replaceAll('__', '_'));
    } else if (roomId.contains('_')) {
      idsToCheck.add(roomId.replaceFirst('_', '__'));
    }

    final notifIds = <int>{};
    for (final id in idsToCheck) {
      notifIds.add(chatNotificationIdForRoom(id));
      final legacyId = id.hashCode & 0x7FFFFFFF;
      if (legacyId != CALL_NOTIFICATION_ID &&
          legacyId != WORK_TIMER_NOTIFICATION_ID &&
          (legacyId < 98100 || legacyId > 98899)) {
        notifIds.add(legacyId);
      }
    }

    try {
      final p = await SharedPreferences.getInstance();
      await p.reload();
      final raw = p.getString(_prefActiveChatNotifs);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          var changed = false;
          for (final id in idsToCheck) {
            final stored = decoded.remove(id);
            if (stored is int) {
              notifIds.add(stored);
              changed = true;
            }
          }
          if (changed) {
            await p.setString(_prefActiveChatNotifs, jsonEncode(decoded));
          }
        }
      }
    } catch (_) {}

    for (final nid in notifIds) {
      try {
        await _notificationsPlugin.cancel(nid);
      } catch (_) {}
    }
  }

  Future<bool> shouldNotifyAndMarkMessage(String msgId, [SharedPreferences? prefs]) async {
    if (msgId.isEmpty) return false;
    if (_globalNotifiedMessageIds.contains(msgId)) return false;
    _globalNotifiedMessageIds.add(msgId);
    if (_globalNotifiedMessageIds.length > 2000) {
      _globalNotifiedMessageIds.remove(_globalNotifiedMessageIds.first);
    }

    try {
      final p = prefs ?? await SharedPreferences.getInstance();
      await p.reload();
      final notifiedList = p.getStringList('notified_msg_ids') ?? [];
      if (notifiedList.contains(msgId)) {
        return false;
      }
      notifiedList.add(msgId);
      if (notifiedList.length > 500) {
        notifiedList.removeRange(0, notifiedList.length - 500);
      }
      await p.setStringList('notified_msg_ids', notifiedList);
    } catch (_) {}
    return true;
  }

  Future<void> showAppNotification(String roomId, String title, String body) async {
    if (isAppInForeground && currentlyOpenChatRoomId == roomId) {
      debugPrint("DEBUG_NOTIF: Chat $roomId ist gerade im Vordergrund geöffnet. Überspringe Benachrichtigung.");
      return;
    }
    debugPrint("DEBUG_NOTIF: showAppNotification aufgerufen für Raum $roomId, Titel: $title");
    try {
      try {
        HapticFeedback.vibrate();
      } catch (_) {}

      final displayBody = body.startsWith('[{') ? 'Neue Nachricht erhalten' : body;
      final AndroidNotificationDetails androidPlatformChannelSpecifics =
          AndroidNotificationDetails(
        'adlos_chat_notifications_v5',
        'Adlos Benachrichtigungen',
        channelDescription: 'Pop-up Benachrichtigungen für neue Chat-Nachrichten und Termine mit Ton und Vibration',
        importance: Importance.max,
        priority: Priority.max,
        icon: '@drawable/ic_stat_adlos',
        showWhen: true,
        playSound: true,
        enableVibration: true,
        vibrationPattern: Int64List.fromList([0, 500, 250, 500]),
        category: AndroidNotificationCategory.message,
        audioAttributesUsage: AudioAttributesUsage.notification,
        onlyAlertOnce: false,
        styleInformation: BigTextStyleInformation(displayBody, contentTitle: title),
      );
      final NotificationDetails platformChannelSpecifics =
          NotificationDetails(android: androidPlatformChannelSpecifics);

      final notifId = chatNotificationIdForRoom(roomId);

      debugPrint("DEBUG_NOTIF: Rufe flutterLocalNotificationsPlugin.show auf (notifId=$notifId)...");
      await _notificationsPlugin.show(
        notifId,
        title,
        displayBody,
        platformChannelSpecifics,
        payload: jsonEncode({'roomId': roomId, 'roomName': title}),
      );
      await trackActiveChatNotification(roomId, notifId);
      debugPrint("DEBUG_NOTIF: flutterLocalNotificationsPlugin.show erfolgreich ausgeführt.");
    } catch (e, stack) {
      debugPrint("DEBUG_NOTIF ERROR: Fehler beim Anzeigen der Benachrichtigung: $e");
      debugPrint("DEBUG_NOTIF STACK: $stack");
    }
  }
}

// Global accessor shortcuts for backwards compatibility
bool get isAppInForeground => AppNotificationService.instance.isAppInForeground;
set isAppInForeground(bool val) => AppNotificationService.instance.setForegroundState(val);

String? get currentlyOpenChatRoomId => AppNotificationService.instance.currentlyOpenChatRoomId;
set currentlyOpenChatRoomId(String? val) => AppNotificationService.instance.setActiveChatRoom(val);

Future<bool> shouldNotifyAndMarkMessage(String msgId) =>
    AppNotificationService.instance.shouldNotifyAndMarkMessage(msgId);

void showAppNotification(String roomId, String title, String body) =>
    AppNotificationService.instance.showAppNotification(roomId, title, body);
