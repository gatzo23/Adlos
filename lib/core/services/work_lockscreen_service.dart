import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;
import 'package:url_launcher/url_launcher.dart';

import '../../data/repositories/contact_repository.dart';
import '../../domain/models/contact.dart';
import '../config/relay_config.dart';
import '../crypto/encryption_helper.dart';
import '../network/pocketbase_manager.dart';
import '../notifications/notification_constants.dart';
import 'time_tracking_service.dart';

/// Top-level background entry point for Android lockscreen notification actions
/// (`showsUserInterface: false`). Runs without opening the app UI.
@pragma('vm:entry-point')
Future<void> workNotificationBackgroundHandler(
  NotificationResponse response,
) async {
  WidgetsFlutterBinding.ensureInitialized();
  await WorkLockscreenService.handleNotificationAction(response);
}

class ScheduledWorkOrder {
  final String roomId;
  final String roomName;
  final String customer;
  final String address;
  final String scheduledDate;
  final String scheduledTime;
  final int reminderMinutes; // -1=none, 0=at time, 15/30/45/60 min before
  final bool isReminder;
  final String priority;

  const ScheduledWorkOrder({
    required this.roomId,
    required this.roomName,
    this.customer = '',
    this.address = '',
    this.scheduledDate = '',
    this.scheduledTime = '',
    this.reminderMinutes = 30,
    this.isReminder = false,
    this.priority = 'normal',
  });

  Map<String, dynamic> toJson() => {
        'room_id': roomId,
        'room_name': roomName,
        'customer': customer,
        'address': address,
        'scheduled_date': scheduledDate,
        'scheduled_time': scheduledTime,
        'reminder_minutes': reminderMinutes,
        'is_reminder': isReminder,
        'priority': priority,
      };

  factory ScheduledWorkOrder.fromJson(Map<String, dynamic> json) {
    final rawRem = json['reminder_minutes'];
    int rem = 30;
    if (rawRem is int) {
      rem = rawRem;
    } else if (rawRem is num) {
      rem = rawRem.toInt();
    } else if (rawRem != null) {
      rem = int.tryParse(rawRem.toString()) ?? 30;
    }
    return ScheduledWorkOrder(
      roomId: json['room_id']?.toString() ?? '',
      roomName: (json['title']?.toString().trim().isNotEmpty ?? false)
          ? json['title'].toString().trim()
          : (json['room_name']?.toString() ?? ''),
      customer: (json['subtitle']?.toString().trim().isNotEmpty ?? false)
          ? json['subtitle'].toString().trim()
          : (json['customer']?.toString() ?? ''),
      address: (json['location']?.toString().trim().isNotEmpty ?? false)
          ? json['location'].toString().trim()
          : (json['address']?.toString() ?? ''),
      scheduledDate: json['scheduled_date']?.toString() ?? '',
      scheduledTime: json['scheduled_time']?.toString() ?? '',
      reminderMinutes: rem,
      isReminder: json['is_reminder'] == true,
      priority: json['priority']?.toString() ?? 'normal',
    );
  }
}

/// Manages Android lockscreen notifications for scheduled Adlos Work orders and
/// live 1-tap Start / Pause / Resume / Stop time tracking directly from the lockscreen.
class WorkLockscreenService {
  static const String actionStart = 'action_work_start';
  static const String actionPause = 'action_work_pause';
  static const String actionResume = 'action_work_resume';
  static const String actionStop = 'action_work_stop';
  static const String actionRoute = 'action_work_route';

  static const String _prefScheduledOrders = 'work_scheduled_orders_v1';

  static bool isWorkAction(String? actionId) {
    return actionId == actionStart ||
        actionId == actionPause ||
        actionId == actionResume ||
        actionId == actionStop ||
        actionId == actionRoute;
  }

  static bool _tzInitialized = false;

  static void _ensureTimeZonesInitialized() {
    if (_tzInitialized) return;
    try {
      tz_data.initializeTimeZones();
    } catch (_) {}
    _tzInitialized = true;
  }

  static bool get _supportsAndroidNotifications => !kIsWeb && Platform.isAndroid;
  static bool get _supportsMobileNotifications =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  static int _scheduleNotifId(String roomId) {
    return 98100 + (roomId.hashCode.abs() % 800);
  }

  static DateTime? _parseAppointmentLocal(String dateStr, String timeStr) {
    final dParts = dateStr.trim().split('-');
    final tParts = timeStr.trim().split(':');
    if (dParts.length != 3 || tParts.length < 2) return null;
    final y = int.tryParse(dParts[0]);
    final m = int.tryParse(dParts[1]);
    final d = int.tryParse(dParts[2]);
    final hh = int.tryParse(tParts[0]);
    final mm = int.tryParse(tParts[1]);
    if (y == null || m == null || d == null || hh == null || mm == null) {
      return null;
    }
    return DateTime(y, m, d, hh, mm);
  }

  /// Persists an incoming `work_schedule` event from Adlos Work and either:
  /// - displays an immediate lockscreen notification (for emergencies, due reminders, or immediate slots), OR
  /// - schedules an offline-capable local lockscreen alarm at `(appointment - reminderMinutes)`.
  static Future<void> handleIncomingScheduleEvent(
    Map<String, dynamic> data, {
    FlutterLocalNotificationsPlugin? plugin,
  }) async {
    final order = ScheduledWorkOrder.fromJson(data);
    if (order.roomId.isEmpty) return;

    await TimeTrackingService.registerDropBotRoom(order.roomId);
    await _saveScheduledOrder(order);

    if (!_supportsMobileNotifications) return;

    final notifier = plugin ?? flutterLocalNotificationsPlugin;
    final notifId = _scheduleNotifId(order.roomId);
    final isEmergency = order.priority == 'emergency';

    // Reminder explicitly disabled ("Keine Erinnerung") and not an emergency -> cancel any pending alarm.
    if (!isEmergency && order.reminderMinutes < 0) {
      await notifier.cancel(notifId);
      return;
    }

    final timePrefix = order.scheduledTime.isNotEmpty
        ? '${order.scheduledTime} Uhr · '
        : (order.scheduledDate.isNotEmpty ? '${_fmtDate(order.scheduledDate)} · ' : '');
    final title = isEmergency
        ? '🚨 NOTFALL · ${order.roomName}'
        : '📅 $timePrefix${order.roomName}';

    final bodyParts = <String>[];
    if (order.scheduledDate.isNotEmpty && order.scheduledTime.isNotEmpty) {
      final leadHint = order.reminderMinutes > 0
          ? ' (in ${order.reminderMinutes} Min)'
          : '';
      bodyParts.add('${_fmtDate(order.scheduledDate)} um ${order.scheduledTime}$leadHint');
    }
    if (order.address.isNotEmpty) {
      bodyParts.add(order.address.replaceAll('\n', ', '));
    } else if (order.customer.isNotEmpty) {
      bodyParts.add(order.customer);
    }
    if (bodyParts.isEmpty) {
      bodyParts.add('Auftrag bereit – direkt vom Sperrbildschirm starten');
    }

    final actions = <AndroidNotificationAction>[
      const AndroidNotificationAction(
        actionStart,
        '▶ Start',
        showsUserInterface: false,
        cancelNotification: false,
      ),
      if (order.address.isNotEmpty)
        const AndroidNotificationAction(
          actionRoute,
          '🗺️ Route',
          showsUserInterface: true,
          cancelNotification: false,
        ),
    ];

    final androidDetails = AndroidNotificationDetails(
      'adlos_work_schedule_v1',
      'Adlos Work Termine & Aufträge',
      channelDescription: 'Termin-Erinnerungen und Sperrbildschirm-Steuerung für Aufträge',
      icon: '@drawable/ic_stat_adlos',
      importance: Importance.max,
      priority: Priority.max,
      visibility: NotificationVisibility.public,
      category: AndroidNotificationCategory.event,
      playSound: true,
      enableVibration: true,
      actions: actions,
    );
    const darwinDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: true,
    );
    final details = NotificationDetails(
      android: androidDetails,
      iOS: darwinDetails,
    );
    final payload = jsonEncode({
      'type': 'work_schedule',
      'roomId': order.roomId,
      'roomName': order.roomName,
      'address': order.address,
    });

    final appt = _parseAppointmentLocal(order.scheduledDate, order.scheduledTime);
    final now = DateTime.now();
    final fireAt = appt?.subtract(Duration(minutes: order.reminderMinutes.clamp(0, 1440)));

    // Future appointment assigned in advance: schedule offline local lockscreen alarm at (appt - reminderMinutes)
    // instead of firing immediately in the evening before.
    if (!isEmergency && !order.isReminder && fireAt != null && fireAt.isAfter(now.add(const Duration(seconds: 30)))) {
      _ensureTimeZonesInitialized();
      await notifier.cancel(notifId);
      final scheduledTz = tz.TZDateTime.from(fireAt.toUtc(), tz.UTC);
      await notifier.zonedSchedule(
        notifId,
        title,
        bodyParts.join(' · '),
        scheduledTz,
        details,
        payload: payload,
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        uiLocalNotificationDateInterpretation:
            UILocalNotificationDateInterpretation.absoluteTime,
      );
      return;
    }

    // Immediate display (emergency, server-fired due reminder, or appointment already within lead window).
    await notifier.cancel(notifId);
    await notifier.show(
      notifId,
      title,
      bodyParts.join(' · '),
      details,
      payload: payload,
    );
  }

  /// Synchronizes the ongoing lockscreen chronometer notification with [TimeTrackingService].
  static Future<void> syncActiveShiftNotification({
    FlutterLocalNotificationsPlugin? plugin,
  }) async {
    if (!_supportsAndroidNotifications) return;
    final notifier = plugin ?? flutterLocalNotificationsPlugin;
    final shift = await TimeTrackingService.getActiveShift();
    if (shift == null) {
      await notifier.cancel(WORK_TIMER_NOTIFICATION_ID);
      return;
    }

    final isPaused = shift.isPaused;
    final title = isPaused
        ? '⏸ Pausiert · ${shift.roomName}'
        : '⏱️ Läuft · ${shift.roomName}';
    final body = isPaused
        ? 'Arbeitszeit pausiert – tippe auf Weiter oder Ende'
        : 'Zeiterfassung aktiv (Start: ${_fmtTime(shift.startTime)})';

    final actions = <AndroidNotificationAction>[
      if (isPaused)
        const AndroidNotificationAction(
          actionResume,
          '▶ Weiter',
          showsUserInterface: false,
          cancelNotification: false,
        )
      else
        const AndroidNotificationAction(
          actionPause,
          '⏸ Pause',
          showsUserInterface: false,
          cancelNotification: false,
        ),
      const AndroidNotificationAction(
        actionStop,
        '⏹ Ende',
        showsUserInterface: false,
        cancelNotification: true,
      ),
    ];

    final details = AndroidNotificationDetails(
      'adlos_work_timer_v1',
      'Adlos Work Stempeluhr',
      channelDescription: 'Laufende Arbeitszeiterfassung direkt auf dem Sperrbildschirm',
      icon: '@drawable/ic_stat_adlos',
      importance: Importance.low,
      priority: Priority.high,
      visibility: NotificationVisibility.public,
      category: AndroidNotificationCategory.stopwatch,
      ongoing: true,
      autoCancel: false,
      onlyAlertOnce: true,
      silent: true,
      usesChronometer: !isPaused,
      when: shift.startTime.millisecondsSinceEpoch,
      showWhen: true,
      actions: actions,
    );

    await notifier.show(
      WORK_TIMER_NOTIFICATION_ID,
      title,
      body,
      NotificationDetails(android: details),
      payload: jsonEncode({
        'type': 'work_timer',
        'roomId': shift.roomId,
        'roomName': shift.roomName,
      }),
    );
  }

  /// Handles 1-tap Start / Pause / Resume / Stop / Route actions from the lockscreen.
  static Future<void> handleNotificationAction(
    NotificationResponse response, {
    FlutterLocalNotificationsPlugin? plugin,
  }) async {
    final actionId = response.actionId;
    if (!isWorkAction(actionId)) return;

    Map<String, dynamic> payload = {};
    if (response.payload != null && response.payload!.isNotEmpty) {
      try {
        final decoded = jsonDecode(response.payload!);
        if (decoded is Map<String, dynamic>) {
          payload = decoded;
        }
      } catch (_) {}
    }

    final roomId = payload['roomId']?.toString() ?? '';
    final roomName = payload['roomName']?.toString() ?? 'Auftrag';
    final address = payload['address']?.toString() ?? '';

    if (actionId == actionRoute && address.isNotEmpty) {
      final uri = Uri.parse(
        'https://www.google.com/maps/search/?api=1&query=${Uri.encodeComponent(address)}',
      );
      try {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      } catch (_) {}
      return;
    }

    final notifier = plugin ?? flutterLocalNotificationsPlugin;

    switch (actionId) {
      case actionStart:
        if (roomId.isEmpty) return;
        await TimeTrackingService.startShift(roomId: roomId, roomName: roomName);
        await _sendSilentWorkEvent(roomId: roomId, roomName: roomName, cmd: '/time start');
        if (_supportsAndroidNotifications) {
          await notifier.cancel(_scheduleNotifId(roomId));
        }
        await syncActiveShiftNotification(plugin: notifier);
        break;

      case actionPause:
        final active = await TimeTrackingService.getActiveShift();
        if (active == null) return;
        await TimeTrackingService.pauseShift();
        await _sendSilentWorkEvent(roomId: active.roomId, roomName: active.roomName, cmd: '/time pause');
        await syncActiveShiftNotification(plugin: notifier);
        break;

      case actionResume:
        final active = await TimeTrackingService.getActiveShift();
        if (active == null) return;
        await TimeTrackingService.resumeShift();
        await _sendSilentWorkEvent(roomId: active.roomId, roomName: active.roomName, cmd: '/time resume');
        await syncActiveShiftNotification(plugin: notifier);
        break;

      case actionStop:
        final active = await TimeTrackingService.getActiveShift();
        if (active == null) return;
        final completed = await TimeTrackingService.stopShift(
          standardBreakMinutes: 0,
          note: 'Vom Sperrbildschirm gestoppt',
        );
        await _sendSilentWorkEvent(roomId: active.roomId, roomName: active.roomName, cmd: '/time stop');
        await syncActiveShiftNotification(plugin: notifier);
        if (completed != null && _supportsAndroidNotifications) {
          await _showShiftCompletedToast(notifier, completed);
        }
        break;
    }
  }

  static Future<void> _showShiftCompletedToast(
    FlutterLocalNotificationsPlugin notifier,
    CompletedWorkShift completed,
  ) async {
    final hrs = completed.netHours.toStringAsFixed(2).replaceAll('.', ',');
    const details = AndroidNotificationDetails(
      'adlos_work_schedule_v1',
      'Adlos Work Termine & Aufträge',
      channelDescription: 'Termin-Erinnerungen und Sperrbildschirm-Steuerung für Aufträge',
      icon: '@drawable/ic_stat_adlos',
      importance: Importance.defaultImportance,
      priority: Priority.defaultPriority,
      visibility: NotificationVisibility.public,
      autoCancel: true,
    );
    await notifier.show(
      WORK_TIMER_NOTIFICATION_ID + 1,
      '✅ Feierabend gebucht · ${completed.roomName}',
      'Netto-Arbeitszeit: $hrs Std. im Stundenzettel gespeichert.',
      const NotificationDetails(android: details),
    );
  }

  /// Sends an encrypted silent `time_event` to Adlos Work (works in both foreground & background isolate).
  static Future<void> _sendSilentWorkEvent({
    required String roomId,
    required String roomName,
    required String cmd,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      final myId = prefs.getString('my_contact_id') ?? '';
      final myName = prefs.getString('my_username') ?? myId;
      final defaultServer = prefs.getString('server_url') ?? DefaultRelayConfig.defaultRelayUrl;

      final contacts = await getContacts();
      Contact? dropBot;
      for (final c in contacts) {
        if (c.isGroupOnly ||
            (c.isBot &&
                (c.name.toLowerCase().contains('work') ||
                    c.name.toLowerCase().contains('drop')))) {
          dropBot = c;
          break;
        }
      }

      if (dropBot != null && myId.isNotEmpty) {
        final directRoomId = EncryptionHelper.deriveRoomId(myId, dropBot.id);
        final directRoomIdAlt = EncryptionHelper.deriveRoomIdAlt(myId, dropBot.id);
        var directKey = (await EncryptionHelper.getRoomKey(directRoomId)).trim();
        if (directKey.isEmpty) {
          directKey = (await EncryptionHelper.getRoomKey(directRoomIdAlt)).trim();
        }
        if (directKey.isEmpty) {
          directKey = (await EncryptionHelper.getRoomKey(dropBot.id)).trim();
        }
        if (directKey.isEmpty && dropBot.botKey != null && dropBot.botKey!.trim().isNotEmpty) {
          directKey = dropBot.botKey!.trim();
        }
        if (directKey.isNotEmpty) {
          final payload = jsonEncode({
            'cmd': cmd,
            'room_id': roomId,
            'room_name': roomName,
          });
          final encrypted = EncryptionHelper.encryptText(payload, directKey);
          final targetServer = dropBot.serverUrl.isNotEmpty ? dropBot.serverUrl : defaultServer;
          final pb = PocketBaseManager.getClient(targetServer);
          await pb.collection('messages').create(body: {
            'room': directRoomId,
            'type': 'time_event',
            'text': encrypted,
            'sender': myName.isNotEmpty ? myName : myId,
          });
          return;
        }
      }

      // Fallback: silent time_event directly into project group room
      final groupKey = (await EncryptionHelper.getRoomKey(roomId)).trim();
      if (groupKey.isEmpty) return;
      final encrypted = EncryptionHelper.encryptText(cmd, groupKey);
      final pb = PocketBaseManager.getClient(defaultServer);
      await pb.collection('messages').create(body: {
        'room': roomId,
        'type': 'time_event',
        'text': encrypted,
        'sender': myName.isNotEmpty ? myName : myId,
      });
    } catch (e) {
      debugPrint('WorkLockscreenService._sendSilentWorkEvent failed: $e');
    }
  }

  static Future<void> _saveScheduledOrder(ScheduledWorkOrder order) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefScheduledOrders);
      final map = <String, dynamic>{};
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          map.addAll(decoded);
        }
      }
      map[order.roomId] = order.toJson();
      await prefs.setString(_prefScheduledOrders, jsonEncode(map));
    } catch (_) {}
  }

  static String _fmtDate(String iso) {
    final parts = iso.split('-');
    if (parts.length == 3) return '${parts[2]}.${parts[1]}.${parts[0]}';
    return iso;
  }

  static String _fmtTime(DateTime dt) {
    final h = dt.hour.toString().padLeft(2, '0');
    final m = dt.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }
}
