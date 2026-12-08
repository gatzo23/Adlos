import 'dart:convert';

class TaskModel {
  final String id;
  final String title;
  final String date;
  final String time;
  final String endTime;
  final String durationMode;
  final int durationMinutes;
  final bool isAllDay;
  final String recurrence;
  final String? recurrenceEndDate;
  final List<String> assignedTo;
  final List<String> assignedToIds;
  final bool hasPhoto;
  final String? fileUrl;
  final String? photoBase64;
  final String? roomKey;
  final String? roomId;
  final String sender;
  final bool isDone;
  final String due;
  final Map<String, dynamic> extra;

  TaskModel({
    required this.id,
    required this.title,
    this.date = '',
    this.time = '',
    this.endTime = '',
    this.durationMode = '1h',
    this.durationMinutes = 60,
    this.isAllDay = false,
    this.recurrence = 'none',
    this.recurrenceEndDate,
    this.assignedTo = const [],
    this.assignedToIds = const [],
    this.hasPhoto = false,
    this.fileUrl,
    this.photoBase64,
    this.roomKey,
    this.roomId,
    this.sender = '',
    this.isDone = false,
    String? due,
    this.extra = const {},
  }) : due = due ?? ((date.isNotEmpty) ? (time.isNotEmpty ? '$date $time:00' : date) : '');

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'title': title,
      'name': title,
      'date': date,
      'time': time,
      'endTime': endTime,
      'durationMode': durationMode,
      'durationMinutes': durationMinutes,
      'isAllDay': isAllDay,
      'recurrence': recurrence,
      if (recurrenceEndDate != null) 'recurrenceEndDate': recurrenceEndDate,
      'assignedTo': assignedTo,
      'assignedToIds': assignedToIds,
      'hasPhoto': hasPhoto,
      if (fileUrl != null) 'fileUrl': fileUrl,
      if (photoBase64 != null) 'photoBase64': photoBase64,
      if (roomKey != null) 'roomKey': roomKey,
      if (roomId != null) 'roomId': roomId,
      'sender': sender,
      'senderName': sender,
      'isDone': isDone,
      'status': isDone ? 'done' : 'open',
      'due': due,
      ...extra,
    };
  }

  factory TaskModel.fromMap(Map<String, dynamic> map) {
    final title = map['title']?.toString() ?? map['name']?.toString() ?? 'Aufgabe / Termin';
    String dateStr = map['date']?.toString() ?? '';
    String timeStr = map['time']?.toString() ?? '';
    final dueStr = map['due']?.toString() ?? '';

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

    final isAllDay = map['isAllDay'] == true || map['durationMode'] == 'allDay';
    final durationMode = map['durationMode']?.toString() ?? (isAllDay ? 'allDay' : '1h');
    final durationMinutes = (map['durationMinutes'] as num?)?.toInt() ?? 60;

    List<String> assignedTo = [];
    if (map['assignedTo'] is List) {
      assignedTo = (map['assignedTo'] as List).map((e) => e.toString()).toList();
    }

    List<String> assignedToIds = [];
    if (map['assignedToIds'] is List) {
      assignedToIds = (map['assignedToIds'] as List).map((e) => e.toString()).toList();
    }

    final isDone = map['isDone'] == true || map['status'] == 'done';
    final sender = map['sender']?.toString() ?? map['senderName']?.toString() ?? map['creator']?.toString() ?? '';

    return TaskModel(
      id: map['id']?.toString() ?? '',
      title: title,
      date: dateStr,
      time: timeStr,
      endTime: map['endTime']?.toString() ?? '',
      durationMode: durationMode,
      durationMinutes: durationMinutes,
      isAllDay: isAllDay,
      recurrence: map['recurrence']?.toString() ?? 'none',
      recurrenceEndDate: map['recurrenceEndDate']?.toString(),
      assignedTo: assignedTo,
      assignedToIds: assignedToIds,
      hasPhoto: map['hasPhoto'] == true || map['photoBase64'] != null || (map['fileUrl'] != null && map['fileUrl'].toString().isNotEmpty),
      fileUrl: map['fileUrl']?.toString(),
      photoBase64: map['photoBase64']?.toString(),
      roomKey: map['roomKey']?.toString(),
      roomId: map['roomId']?.toString(),
      sender: sender,
      isDone: isDone,
      due: dueStr.isNotEmpty ? dueStr : null,
      extra: Map<String, dynamic>.from(map)..removeWhere((key, _) => [
        'id', 'title', 'name', 'date', 'time', 'endTime', 'durationMode',
        'durationMinutes', 'isAllDay', 'recurrence', 'recurrenceEndDate',
        'assignedTo', 'assignedToIds', 'hasPhoto', 'fileUrl', 'photoBase64',
        'roomKey', 'roomId', 'sender', 'senderName', 'isDone', 'status', 'due'
      ].contains(key)),
    );
  }

  factory TaskModel.fromJson(String jsonStr) => TaskModel.fromMap(jsonDecode(jsonStr));
  String toJson() => jsonEncode(toMap());

  TaskModel copyWith({
    String? id,
    String? title,
    String? date,
    String? time,
    String? endTime,
    String? durationMode,
    int? durationMinutes,
    bool? isAllDay,
    String? recurrence,
    String? recurrenceEndDate,
    List<String>? assignedTo,
    List<String>? assignedToIds,
    bool? hasPhoto,
    String? fileUrl,
    String? photoBase64,
    String? roomKey,
    String? roomId,
    String? sender,
    bool? isDone,
    String? due,
    Map<String, dynamic>? extra,
  }) {
    return TaskModel(
      id: id ?? this.id,
      title: title ?? this.title,
      date: date ?? this.date,
      time: time ?? this.time,
      endTime: endTime ?? this.endTime,
      durationMode: durationMode ?? this.durationMode,
      durationMinutes: durationMinutes ?? this.durationMinutes,
      isAllDay: isAllDay ?? this.isAllDay,
      recurrence: recurrence ?? this.recurrence,
      recurrenceEndDate: recurrenceEndDate ?? this.recurrenceEndDate,
      assignedTo: assignedTo ?? this.assignedTo,
      assignedToIds: assignedToIds ?? this.assignedToIds,
      hasPhoto: hasPhoto ?? this.hasPhoto,
      fileUrl: fileUrl ?? this.fileUrl,
      photoBase64: photoBase64 ?? this.photoBase64,
      roomKey: roomKey ?? this.roomKey,
      roomId: roomId ?? this.roomId,
      sender: sender ?? this.sender,
      isDone: isDone ?? this.isDone,
      due: due ?? this.due,
      extra: extra ?? this.extra,
    );
  }
}
