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

  void setForegroundState(bool inForeground) {
    isAppInForeground = inForeground;
  }

  void setActiveChatRoom(String? roomId) {
    currentlyOpenChatRoomId = roomId;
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
      );
      final NotificationDetails platformChannelSpecifics =
          NotificationDetails(android: androidPlatformChannelSpecifics);

      final displayBody = body.startsWith('[{') ? 'Neue Nachricht erhalten' : body;
      final notifId = roomId.hashCode & 0x7FFFFFFF;

      debugPrint("DEBUG_NOTIF: Rufe flutterLocalNotificationsPlugin.show auf (notifId=$notifId)...");
      await _notificationsPlugin.show(
        notifId,
        title,
        displayBody,
        platformChannelSpecifics,
        payload: jsonEncode({'roomId': roomId, 'roomName': title}),
      );
      debugPrint("DEBUG_NOTIF: flutterLocalNotificationsPlugin.show erfolgreich ausgeführt.");
    } catch (e, stack) {
      debugPrint("DEBUG_NOTIF ERROR: Fehler beim Anzeigen der Benachrichtigung: $e");
      debugPrint("DEBUG_NOTIF STACK: $stack");
    }
  }
}

// Global accessor shortcuts for backwards compatibility
bool get isAppInForeground => AppNotificationService.instance.isAppInForeground;
set isAppInForeground(bool val) => AppNotificationService.instance.isAppInForeground = val;

String? get currentlyOpenChatRoomId => AppNotificationService.instance.currentlyOpenChatRoomId;
set currentlyOpenChatRoomId(String? val) => AppNotificationService.instance.currentlyOpenChatRoomId = val;

Future<bool> shouldNotifyAndMarkMessage(String msgId) =>
    AppNotificationService.instance.shouldNotifyAndMarkMessage(msgId);

void showAppNotification(String roomId, String title, String body) =>
    AppNotificationService.instance.showAppNotification(roomId, title, body);
