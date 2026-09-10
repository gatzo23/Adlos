import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/crypto/encryption_helper.dart';
import '../../domain/models/task_model.dart';
import '../../domain/repositories/i_task_repository.dart';

class TaskRepository implements ITaskRepository {
  static const String _scheduledTasksKey = 'scheduled_tasks';
  final MethodChannel _interlockingChannel;

  TaskRepository({MethodChannel? interlockingChannel})
      : _interlockingChannel = interlockingChannel ?? const MethodChannel('com.kai_tech.adlos/interlocking');

  /// Singleton-Instanz für die einfache Verwendung und Abwärtskompatibilität
  static final TaskRepository instance = TaskRepository();

  /// Lädt alle gespeicherten Aufgaben/Termine aus den lokalen SharedPreferences
  @override
  Future<List<TaskModel>> getScheduledTasks() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final String existingTasksJson = prefs.getString(_scheduledTasksKey) ?? '[]';
      final List<dynamic> list = jsonDecode(existingTasksJson);
      return list.map((item) => TaskModel.fromMap(Map<String, dynamic>.from(item))).toList();
    } catch (e) {
      debugPrint("Fehler beim Laden von getScheduledTasks: $e");
      return [];
    }
  }

  /// Speichert oder aktualisiert eine Aufgabe in den lokalen SharedPreferences
  @override
  Future<void> saveTask(TaskModel task) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final String existingTasksJson = prefs.getString(_scheduledTasksKey) ?? '[]';
      List<dynamic> list = [];
      try {
        list = jsonDecode(existingTasksJson);
      } catch (_) {}

      final idx = list.indexWhere((e) => e['id']?.toString() == task.id);
      if (idx >= 0) {
        list[idx] = task.toMap();
      } else {
        list.add(task.toMap());
      }

      await prefs.setString(_scheduledTasksKey, jsonEncode(list));
      await insertTaskToAdlosCalProvider(task.toMap());
    } catch (e) {
      debugPrint("Fehler beim Speichern von saveTask: $e");
    }
  }

  /// Löscht eine Aufgabe anhand ihrer ID
  @override
  Future<void> deleteTask(String taskId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final String existingTasksJson = prefs.getString(_scheduledTasksKey) ?? '[]';
      List<dynamic> list = [];
      try {
        list = jsonDecode(existingTasksJson);
      } catch (_) {}

      list.removeWhere((e) => e['id']?.toString() == taskId);
      await prefs.setString(_scheduledTasksKey, jsonEncode(list));
    } catch (e) {
      debugPrint("Fehler beim Löschen von deleteTask: $e");
    }
  }

  /// Direkte Übertragung an den Android ContentProvider von AdlosCal
  @override
  Future<bool> insertTaskToAdlosCalProvider(Map<String, dynamic> taskMap) async {
    if (kIsWeb || !Platform.isAndroid) return false;
    try {
      final result = await _interlockingChannel.invokeMethod<bool>('insertTaskToCalendar', taskMap);
      debugPrint("DEBUG_INTERLOCKING: Task ${taskMap['id']} to AdlosCal Provider result: $result");
      return result ?? false;
    } catch (e) {
      debugPrint("DEBUG_INTERLOCKING: Error inserting task into AdlosCal Provider: $e");
      return false;
    }
  }

  /// Kapselt das Speichern eingehender Task-Payloads für den Kalender
  @override
  Future<void> saveIncomingTaskForCalendar(
    Map<String, dynamic> taskMap,
    String recordId,
    String senderName, {
    String? fileUrl,
    String? roomKey,
    String? roomId,
    String? photoBase64,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final String existingTasksJson = prefs.getString(_scheduledTasksKey) ?? '[]';
      List<dynamic> scheduledTasks = [];
      try {
        scheduledTasks = jsonDecode(existingTasksJson);
      } catch (_) {}

      final title = taskMap['title']?.toString() ?? taskMap['name']?.toString() ?? 'Aufgabe / Termin';
      String dateStr = taskMap['date']?.toString() ?? '';
      String timeStr = taskMap['time']?.toString() ?? '';
      final dueStr = taskMap['due']?.toString() ?? '';

      if (dueStr.isNotEmpty) {
        final parts = dueStr.split(' ');
        if (dateStr.isEmpty && parts.isNotEmpty) {
          dateStr = parts[0];
        }
        if (timeStr.isEmpty && parts.length > 1) {
          final tp = parts[1].split(':');
          if (tp.length >= 2) {
            timeStr = '${tp[0]}:${tp[1]}';
          }
        }
      } else if (dateStr.isNotEmpty && dateStr.contains(' ')) {
        final parts = dateStr.split(' ');
        dateStr = parts[0];
        if (timeStr.isEmpty && parts.length > 1) {
          final tp = parts[1].split(':');
          if (tp.length >= 2) {
            timeStr = '${tp[0]}:${tp[1]}';
          }
        }
      }

      final due = (dateStr.isNotEmpty) ? (timeStr.isNotEmpty ? '$dateStr $timeStr:00' : dateStr) : DateTime.now().toIso8601String();

      String? effectivePhotoBase64 = photoBase64 ?? taskMap['photoBase64'];
      final effectiveFileUrl = fileUrl ?? taskMap['fileUrl'];
      final effectiveRoomKey = roomKey ?? taskMap['roomKey'];
      final effectiveRoomId = roomId ?? taskMap['roomId'];

      if (effectivePhotoBase64 == null && effectiveFileUrl != null && effectiveFileUrl.isNotEmpty) {
        try {
          final cleanPath = effectiveFileUrl.startsWith('file://') ? effectiveFileUrl.replaceFirst('file://', '') : effectiveFileUrl;
          if (cleanPath.startsWith('/') && File(cleanPath).existsSync()) {
            final raw = await File(cleanPath).readAsBytes();
            final key = (effectiveRoomKey != null && effectiveRoomKey.isNotEmpty)
                ? effectiveRoomKey
                : (effectiveRoomId != null ? EncryptionHelper.deriveDeterministicRoomKey(effectiveRoomId) : '');
            final decrypted = (key.isNotEmpty) ? EncryptionHelper.decryptBytes(raw, key) : raw;
            effectivePhotoBase64 = base64Encode(decrypted);
          }
        } catch (err) {
          debugPrint("Error extracting photoBase64 from fileUrl in saveIncomingTaskForCalendar: $err");
        }
      }

      final durationMode = taskMap['durationMode']?.toString() ?? (taskMap['isAllDay'] == true ? 'allDay' : '1h');
      final durationMinutes = taskMap['durationMinutes'] is int
          ? taskMap['durationMinutes']
          : (int.tryParse(taskMap['durationMinutes']?.toString() ?? '') ?? (durationMode == '30min' ? 30 : (durationMode == 'allDay' ? 1440 : 60)));
      final endTimeStr = taskMap['endTime']?.toString() ?? '';
      final isAllDay = taskMap['isAllDay'] == true || durationMode == 'allDay';
      final recurrence = taskMap['recurrence']?.toString() ?? 'none';
      final recurrenceEndDate = taskMap['recurrenceEndDate']?.toString();

      final persistentId = (taskMap['id']?.toString().isNotEmpty == true) ? taskMap['id'].toString() : 'task_$recordId';
      final newTaskMap = {
        'id': persistentId,
        'title': title,
        'date': dateStr,
        'time': timeStr,
        'description': taskMap['description']?.toString() ?? 'Aus Adlos Chat von $senderName',
        'due': due,
        'creator': senderName,
        'sender': senderName,
        'senderName': senderName,
        'assignedTo': taskMap['assignedTo'] ?? [senderName],
        'durationMode': durationMode,
        'durationMinutes': durationMinutes,
        if (endTimeStr.isNotEmpty) 'endTime': endTimeStr,
        'isAllDay': isAllDay,
        'recurrence': recurrence,
        if (recurrenceEndDate != null && recurrenceEndDate.isNotEmpty) 'recurrenceEndDate': recurrenceEndDate,
        if (effectivePhotoBase64 != null && effectivePhotoBase64.isNotEmpty) 'photoBase64': effectivePhotoBase64,
        if (effectiveFileUrl != null && effectiveFileUrl.isNotEmpty) 'fileUrl': effectiveFileUrl,
        if (effectiveRoomKey != null && effectiveRoomKey.isNotEmpty) 'roomKey': effectiveRoomKey,
        if (effectiveRoomId != null && effectiveRoomId.isNotEmpty) 'roomId': effectiveRoomId,
      };

      bool exists = scheduledTasks.any((t) => t is Map && (t['id'] == newTaskMap['id'] || (t['title'] == title && t['due'] == due)));
      if (!exists) {
        scheduledTasks.add(newTaskMap);
        await prefs.setString(_scheduledTasksKey, jsonEncode(scheduledTasks));
      }

      // Direct insertion into AdlosCal ContentProvider
      await insertTaskToAdlosCalProvider(newTaskMap);
    } catch (e) {
      debugPrint("Fehler beim Speichern der Aufgabe in scheduled_tasks: $e");
    }
  }

  // --- Abwärtskompatible statische Delegations-Fassade ---
  static Future<List<TaskModel>> getScheduledTasksStatic() => instance.getScheduledTasks();
  static Future<void> saveTaskStatic(TaskModel task) => instance.saveTask(task);
  static Future<void> deleteTaskStatic(String taskId) => instance.deleteTask(taskId);
  static Future<bool> insertTaskToAdlosCalProviderStatic(Map<String, dynamic> taskMap) => instance.insertTaskToAdlosCalProvider(taskMap);
  static Future<void> saveIncomingTaskForCalendarStatic(
    Map<String, dynamic> taskMap,
    String recordId,
    String senderName, {
    String? fileUrl,
    String? roomKey,
    String? roomId,
    String? photoBase64,
  }) =>
      instance.saveIncomingTaskForCalendar(
        taskMap,
        recordId,
        senderName,
        fileUrl: fileUrl,
        roomKey: roomKey,
        roomId: roomId,
        photoBase64: photoBase64,
      );

  // Alias-Methoden für bestehenden Code
  static Future<List<TaskModel>> Function() getScheduledTasksRef = instance.getScheduledTasks;
  static Future<List<TaskModel>> Function() get getScheduledTasksFn => instance.getScheduledTasks;
}

// Top-Level Weiterleitungen für nahtlose Abwärtskompatibilität
Future<List<TaskModel>> getScheduledTasks() => TaskRepository.instance.getScheduledTasks();
Future<void> saveTask(TaskModel task) => TaskRepository.instance.saveTask(task);
Future<void> deleteTask(String taskId) => TaskRepository.instance.deleteTask(taskId);
Future<bool> insertTaskToAdlosCalProvider(Map<String, dynamic> taskMap) =>
    TaskRepository.instance.insertTaskToAdlosCalProvider(taskMap);
Future<void> saveIncomingTaskForCalendar(
  Map<String, dynamic> taskMap,
  String recordId,
  String senderName, {
  String? fileUrl,
  String? roomKey,
  String? roomId,
  String? photoBase64,
}) =>
    TaskRepository.instance.saveIncomingTaskForCalendar(
      taskMap,
      recordId,
      senderName,
      fileUrl: fileUrl,
      roomKey: roomKey,
      roomId: roomId,
      photoBase64: photoBase64,
    );
