import 'package:flutter_local_notifications/flutter_local_notifications.dart';

const int CALL_NOTIFICATION_ID = 99999;
const int WORK_TIMER_NOTIFICATION_ID = 98001;

/// Deterministic 31-bit FNV-1a notification ID for a chat room so both the
/// background FCM isolate and the foreground UI isolate compute the exact same
/// ID and can reliably dismiss notifications once the chat is read.
/// Always >= 100000 to avoid colliding with reserved call/work notification IDs.
int chatNotificationIdForRoom(String roomId) {
  int hash = 0x811c9dc5;
  for (final codeUnit in roomId.codeUnits) {
    hash ^= codeUnit;
    hash = (hash * 0x01000193) & 0x7FFFFFFF;
  }
  return 100000 + (hash % 2000000000);
}

final FlutterLocalNotificationsPlugin flutterLocalNotificationsPlugin =
    FlutterLocalNotificationsPlugin();
