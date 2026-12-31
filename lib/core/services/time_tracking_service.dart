import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class ActiveWorkShift {
  final String roomId;
  final String roomName;
  final DateTime startTime;
  final DateTime? pauseStarted;
  final int breakMinutes;

  const ActiveWorkShift({
    required this.roomId,
    required this.roomName,
    required this.startTime,
    this.pauseStarted,
    this.breakMinutes = 0,
  });

  bool get isPaused => pauseStarted != null;

  int currentBreakMinutes(DateTime now) {
    int total = breakMinutes;
    if (pauseStarted != null) {
      final diff = now.difference(pauseStarted!).inMinutes;
      if (diff > 0) total += diff;
    }
    return total;
  }

  int currentNetMinutes(DateTime now) {
    final gross = now.difference(startTime).inMinutes;
    final net = gross - currentBreakMinutes(now);
    return net < 0 ? 0 : net;
  }

  Map<String, dynamic> toJson() => {
        'room_id': roomId,
        'room_name': roomName,
        'start_time': startTime.toIso8601String(),
        if (pauseStarted != null) 'pause_started': pauseStarted!.toIso8601String(),
        'break_minutes': breakMinutes,
      };

  factory ActiveWorkShift.fromJson(Map<String, dynamic> json) {
    return ActiveWorkShift(
      roomId: json['room_id']?.toString() ?? '',
      roomName: json['room_name']?.toString() ?? '',
      startTime: DateTime.tryParse(json['start_time']?.toString() ?? '') ?? DateTime.now(),
      pauseStarted: json['pause_started'] != null
          ? DateTime.tryParse(json['pause_started'].toString())
          : null,
      breakMinutes: (json['break_minutes'] as num?)?.toInt() ?? 0,
    );
  }
}

class CompletedWorkShift {
  final String id;
  final String date; // YYYY-MM-DD
  final String roomId;
  final String roomName;
  final DateTime startTime;
  final DateTime endTime;
  final int grossMinutes;
  final int breakMinutes;
  final int netMinutes;
  final double netHours;
  final bool standardBreak;
  final String note;

  const CompletedWorkShift({
    required this.id,
    required this.date,
    required this.roomId,
    required this.roomName,
    required this.startTime,
    required this.endTime,
    required this.grossMinutes,
    required this.breakMinutes,
    required this.netMinutes,
    required this.netHours,
    this.standardBreak = false,
    this.note = '',
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'date': date,
        'room_id': roomId,
        'room_name': roomName,
        'start_time': startTime.toIso8601String(),
        'end_time': endTime.toIso8601String(),
        'gross_minutes': grossMinutes,
        'break_minutes': breakMinutes,
        'net_minutes': netMinutes,
        'net_hours': netHours,
        'standard_break': standardBreak,
        'note': note,
      };

  factory CompletedWorkShift.fromJson(Map<String, dynamic> json) {
    return CompletedWorkShift(
      id: json['id']?.toString() ?? '',
      date: json['date']?.toString() ?? '',
      roomId: json['room_id']?.toString() ?? '',
      roomName: json['room_name']?.toString() ?? '',
      startTime: DateTime.tryParse(json['start_time']?.toString() ?? '') ?? DateTime.now(),
      endTime: DateTime.tryParse(json['end_time']?.toString() ?? '') ?? DateTime.now(),
      grossMinutes: (json['gross_minutes'] as num?)?.toInt() ?? 0,
      breakMinutes: (json['break_minutes'] as num?)?.toInt() ?? 0,
      netMinutes: (json['net_minutes'] as num?)?.toInt() ?? 0,
      netHours: (json['net_hours'] as num?)?.toDouble() ?? 0.0,
      standardBreak: json['standard_break'] == true,
      note: json['note']?.toString() ?? '',
    );
  }
}

class TimeTrackingService {
  static const String _prefEnabled = 'time_tracking_enabled';
  static const String _prefDropRooms = 'drop_bot_rooms';
  static const String _prefGeneralWorkRooms = 'work_general_rooms';
  static const String _prefActiveShift = 'active_work_shift';
  static const String _prefHistory = 'work_shift_history';

  /// Emits whenever time-tracking state or settings change so open screens refresh.
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  static void _notify() {
    revision.value++;
  }

  /// Default is enabled (true) per user preference.
  static Future<bool> isEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_prefEnabled) ?? true;
  }

  static Future<void> setEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefEnabled, enabled);
    _notify();
  }

  static Future<void> registerDropBotRoom(String roomId) async {
    if (roomId.trim().isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList(_prefDropRooms) ?? [];
    if (!list.contains(roomId)) {
      list.add(roomId);
      await prefs.setStringList(_prefDropRooms, list);
      _notify();
    }
  }

  static Future<void> registerGeneralWorkRoom(String roomId) async {
    if (roomId.trim().isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList(_prefGeneralWorkRooms) ?? [];
    if (!list.contains(roomId)) {
      list.add(roomId);
      await prefs.setStringList(_prefGeneralWorkRooms, list);
      _notify();
    }
  }

  static Future<bool> isGeneralWorkRoom(String roomId) async {
    if (roomId.trim().isEmpty) return false;
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList(_prefGeneralWorkRooms) ?? [];
    return list.contains(roomId);
  }

  static Future<void> unregisterDropBotRoom(String roomId) async {
    if (roomId.trim().isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    bool changed = false;
    final list = prefs.getStringList(_prefDropRooms) ?? [];
    if (list.remove(roomId)) {
      await prefs.setStringList(_prefDropRooms, list);
      changed = true;
    }
    final genList = prefs.getStringList(_prefGeneralWorkRooms) ?? [];
    if (genList.remove(roomId)) {
      await prefs.setStringList(_prefGeneralWorkRooms, genList);
      changed = true;
    }
    final active = await getActiveShift();
    if (active != null && active.roomId == roomId) {
      await _saveActiveShift(null);
      changed = true;
    }
    if (changed) {
      _notify();
    }
  }

  static Future<bool> isDropBotRoom(String roomId) async {
    if (roomId.trim().isEmpty) return false;
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList(_prefDropRooms) ?? [];
    return list.contains(roomId);
  }

  static Future<List<String>> getDropBotRooms() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getStringList(_prefDropRooms) ?? [];
  }

  static Future<ActiveWorkShift?> getActiveShift() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefActiveShift);
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      return ActiveWorkShift.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  static Future<void> _saveActiveShift(ActiveWorkShift? shift) async {
    final prefs = await SharedPreferences.getInstance();
    if (shift == null) {
      await prefs.remove(_prefActiveShift);
    } else {
      await prefs.setString(_prefActiveShift, jsonEncode(shift.toJson()));
    }
  }

  static Future<List<CompletedWorkShift>> getAllHistory() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefHistory);
    if (raw == null || raw.trim().isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .whereType<Map<String, dynamic>>()
          .map(CompletedWorkShift.fromJson)
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> _appendHistory(CompletedWorkShift shift) async {
    final prefs = await SharedPreferences.getInstance();
    final history = await getAllHistory();
    history.add(shift);
    await prefs.setString(
      _prefHistory,
      jsonEncode(history.map((e) => e.toJson()).toList()),
    );
  }

  /// Starts a shift in [roomId]. If an active shift exists in another room,
  /// automatically closes it (Baustellenwechsel) and returns it as [switchedFrom].
  static Future<({ActiveWorkShift active, CompletedWorkShift? switchedFrom})> startShift({
    required String roomId,
    required String roomName,
    DateTime? now,
  }) async {
    final ts = now ?? DateTime.now();
    final existing = await getActiveShift();
    CompletedWorkShift? switchedFrom;

    if (existing != null) {
      if (existing.roomId == roomId) {
        if (existing.isPaused) {
          final resumed = await resumeShift(now: ts);
          return (active: resumed ?? existing, switchedFrom: null);
        }
        return (active: existing, switchedFrom: null);
      }
      switchedFrom = _finalize(
        existing,
        ts,
        standardBreakMinutes: 0,
        note: 'Automatischer Baustellenwechsel → $roomName',
      );
      await _appendHistory(switchedFrom);
    }

    final started = ActiveWorkShift(
      roomId: roomId,
      roomName: roomName,
      startTime: ts,
    );
    await _saveActiveShift(started);
    _notify();
    return (active: started, switchedFrom: switchedFrom);
  }

  static Future<ActiveWorkShift?> pauseShift({DateTime? now}) async {
    final ts = now ?? DateTime.now();
    final existing = await getActiveShift();
    if (existing == null || existing.isPaused) return existing;
    final paused = ActiveWorkShift(
      roomId: existing.roomId,
      roomName: existing.roomName,
      startTime: existing.startTime,
      pauseStarted: ts,
      breakMinutes: existing.breakMinutes,
    );
    await _saveActiveShift(paused);
    _notify();
    return paused;
  }

  static Future<ActiveWorkShift?> resumeShift({DateTime? now}) async {
    final ts = now ?? DateTime.now();
    final existing = await getActiveShift();
    if (existing == null || !existing.isPaused) return existing;
    final addMin = ts.difference(existing.pauseStarted!).inMinutes;
    final resumed = ActiveWorkShift(
      roomId: existing.roomId,
      roomName: existing.roomName,
      startTime: existing.startTime,
      pauseStarted: null,
      breakMinutes: existing.breakMinutes + (addMin > 0 ? addMin : 0),
    );
    await _saveActiveShift(resumed);
    _notify();
    return resumed;
  }

  static Future<CompletedWorkShift?> stopShift({
    int standardBreakMinutes = 0,
    String note = '',
    DateTime? now,
  }) async {
    final ts = now ?? DateTime.now();
    final existing = await getActiveShift();
    if (existing == null) return null;
    final completed = _finalize(
      existing,
      ts,
      standardBreakMinutes: standardBreakMinutes,
      note: note,
    );
    await _saveActiveShift(null);
    await _appendHistory(completed);
    _notify();
    return completed;
  }

  /// Stops an active shift only if it belongs to [roomId] (e.g. when a project room is archived/dissolved).
  static Future<CompletedWorkShift?> stopShiftForRoom(
    String roomId, {
    String note = 'Automatisch beendet (Auftrag archiviert)',
    DateTime? now,
  }) async {
    final existing = await getActiveShift();
    if (existing == null || existing.roomId != roomId) return null;
    return stopShift(note: note, now: now);
  }

  static CompletedWorkShift _finalize(
    ActiveWorkShift active,
    DateTime endTime, {
    int standardBreakMinutes = 0,
    String note = '',
  }) {
    final effectiveEnd = endTime.isBefore(active.startTime) ? active.startTime : endTime;
    final grossMin = effectiveEnd.difference(active.startTime).inMinutes;
    int breakMin = active.currentBreakMinutes(effectiveEnd);
    bool usedStandard = false;
    if (standardBreakMinutes > 0 && breakMin == 0) {
      breakMin = standardBreakMinutes;
      usedStandard = true;
    }
    if (breakMin > grossMin) {
      breakMin = grossMin;
    }
    final netMin = grossMin - breakMin;
    final netHours = ((netMin / 60.0) * 100).round() / 100.0;

    final d = active.startTime;
    final dateStr =
        '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

    return CompletedWorkShift(
      id: '${d.millisecondsSinceEpoch}_${effectiveEnd.millisecondsSinceEpoch}',
      date: dateStr,
      roomId: active.roomId,
      roomName: active.roomName,
      startTime: active.startTime,
      endTime: effectiveEnd,
      grossMinutes: grossMin,
      breakMinutes: breakMin,
      netMinutes: netMin,
      netHours: netHours,
      standardBreak: usedStandard,
      note: note.trim(),
    );
  }

  static Future<List<CompletedWorkShift>> getMonthShifts(String month) async {
    final all = await getAllHistory();
    final filtered = all.where((s) => s.date.startsWith(month)).toList();
    filtered.sort((a, b) => a.startTime.compareTo(b.startTime));
    return filtered;
  }

  static String formatDurationHm(int minutes) {
    final h = minutes ~/ 60;
    final m = minutes % 60;
    return '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}';
  }

  static String formatClockHm(DateTime dt) {
    return '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
  }

  static String currentMonthString([DateTime? now]) {
    final d = now ?? DateTime.now();
    return '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}';
  }
}
