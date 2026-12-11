import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:image_picker/image_picker.dart';
import 'package:image/image.dart' as img;
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import 'package:pocketbase/pocketbase.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../domain/models/contact.dart';
import '../../data/repositories/contact_repository.dart';
import '../../data/services/sync_service.dart';
import '../../core/network/pocketbase_manager.dart';
import '../../core/events/app_events.dart';
import '../../core/session/user_session.dart';
import '../../core/theme/color_utils.dart';
import '../../core/crypto/encryption_helper.dart';
import '../../core/l10n/app_localizations.dart';
import '../../data/datasources/local/database_helper.dart';

// --- TASK ASSIGNMENT DIALOG ---
class TaskAssignmentDialog extends StatefulWidget {
  final String roomId;
  final String roomName;
  final String serverUrl;
  final String? roomKey;
  final PocketBase pb;
  final Contact? currentContact;

  const TaskAssignmentDialog({
    super.key,
    required this.roomId,
    required this.roomName,
    required this.serverUrl,
    required this.roomKey,
    required this.pb,
    this.currentContact,
  });

  @override
  State<TaskAssignmentDialog> createState() => _TaskAssignmentDialogState();
}

class _TaskAssignmentDialogState extends State<TaskAssignmentDialog> {
  final _titleController = TextEditingController();
  DateTime? _selectedDate = DateTime.now();
  late TimeOfDay _selectedTime;
  late TimeOfDay _manualEndTime;
  String _selectedDurationMode = '1h'; // '30min', '1h', 'allDay', 'manual'
  String _selectedRecurrence = 'none'; // 'none', 'daily', 'weekly', 'biweekly', 'monthly', 'yearly'
  bool _hasRecurrenceEndDate = false;
  DateTime? _recurrenceEndDate;
  List<Contact> _availableContacts = [];
  final Set<String> _selectedContactIds = {};
  Uint8List? _selectedPhotoBytes;
  bool _isSending = false;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    final nextHour = now.minute > 30 ? (now.hour + 1) % 24 : now.hour;
    final nextMinute = now.minute > 30 ? 0 : 30;
    _selectedTime = TimeOfDay(hour: nextHour, minute: nextMinute);
    _manualEndTime = _calculateEndTime(_selectedTime, 60);
    _loadContacts();
  }

  void _loadContacts() async {
    final contacts = await getContacts();
    if (mounted) {
      setState(() {
        _availableContacts = contacts;
        if (widget.currentContact != null) {
          if (!_availableContacts.any((c) => c.id == widget.currentContact!.id)) {
            _availableContacts.insert(0, widget.currentContact!);
          }
          _selectedContactIds.add(widget.currentContact!.id);
        } else if (_availableContacts.isNotEmpty) {
          _selectedContactIds.add(_availableContacts.first.id);
        }
      });
    }
  }

  TimeOfDay _calculateEndTime(TimeOfDay start, int addMinutes) {
    final startTotal = start.hour * 60 + start.minute;
    final endTotal = (startTotal + addMinutes) % (24 * 60);
    return TimeOfDay(hour: endTotal ~/ 60, minute: endTotal % 60);
  }

  int _calculateManualDurationMinutes(TimeOfDay start, TimeOfDay end) {
    int startTotal = start.hour * 60 + start.minute;
    int endTotal = end.hour * 60 + end.minute;
    if (endTotal < startTotal) {
      endTotal += 24 * 60;
    }
    return endTotal - startTotal;
  }

  Future<void> _pickPhoto(ImageSource source) async {
    try {
      if (!kIsWeb && Platform.isAndroid && source == ImageSource.camera) {
        var status = await Permission.camera.request();
        if (status.isDenied || status.isPermanentlyDenied) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(tr('Kamerarecht wurde abgelehnt. Bitte in den Einstellungen erlauben.', 'Camera permission was denied. Please allow it in settings.'))),
            );
          }
          return;
        }
      }

      final picker = ImagePicker();
      final XFile? file = await picker.pickImage(
        source: source,
        imageQuality: 70,
        maxWidth: 1920,
        maxHeight: 1920,
      );
      if (file != null) {
        final bytes = await file.readAsBytes();
        if (mounted) {
          setState(() {
            _selectedPhotoBytes = bytes;
          });
        }
      }
    } catch (e) {
      debugPrint("Fehler beim Auswählen des Fotos: $e");
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tr('Foto konnte nicht geladen werden: $e', 'Photo could not be loaded: $e'))),
        );
      }
    }
  }

  void _submitTask() async {
    final title = _titleController.text.trim();

    if (title.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(tr('Bitte gib einen Namen für die Aufgabe / den Termin ein', 'Please enter a name for the task / event')),
          backgroundColor: Colors.redAccent,
        ),
      );
      return;
    }

    setState(() => _isSending = true);

    try {
      final selectedDate = _selectedDate ?? DateTime.now();
      final selectedTime = _selectedTime ?? const TimeOfDay(hour: 12, minute: 0);

      final selectedContacts = _availableContacts.where((c) => _selectedContactIds.contains(c.id)).toList();
      List<String> assignedNames = selectedContacts.map((c) => c.name).toList();
      if (assignedNames.isEmpty) {
        assignedNames = [widget.roomName.isNotEmpty ? widget.roomName : 'Alle'];
      }

      final dateStr = '${selectedDate.year}-${selectedDate.month.toString().padLeft(2, '0')}-${selectedDate.day.toString().padLeft(2, '0')}';
      
      final bool isAllDay = _selectedDurationMode == 'allDay';
      String timeStr;
      String endTimeStr;
      int durationMinutes;

      if (isAllDay) {
        timeStr = '00:00';
        endTimeStr = '23:59';
        durationMinutes = 1440;
      } else if (_selectedDurationMode == '30min') {
        timeStr = '${selectedTime.hour.toString().padLeft(2, '0')}:${selectedTime.minute.toString().padLeft(2, '0')}';
        final end = _calculateEndTime(selectedTime, 30);
        endTimeStr = '${end.hour.toString().padLeft(2, '0')}:${end.minute.toString().padLeft(2, '0')}';
        durationMinutes = 30;
      } else if (_selectedDurationMode == '1h') {
        timeStr = '${selectedTime.hour.toString().padLeft(2, '0')}:${selectedTime.minute.toString().padLeft(2, '0')}';
        final end = _calculateEndTime(selectedTime, 60);
        endTimeStr = '${end.hour.toString().padLeft(2, '0')}:${end.minute.toString().padLeft(2, '0')}';
        durationMinutes = 60;
      } else {
        // manual
        timeStr = '${selectedTime.hour.toString().padLeft(2, '0')}:${selectedTime.minute.toString().padLeft(2, '0')}';
        final end = _manualEndTime ?? _calculateEndTime(selectedTime, 60);
        endTimeStr = '${end.hour.toString().padLeft(2, '0')}:${end.minute.toString().padLeft(2, '0')}';
        durationMinutes = _calculateManualDurationMinutes(selectedTime, end);
      }

      String? recurrenceEndDateStr;
      if (_selectedRecurrence != 'none' && _hasRecurrenceEndDate && _recurrenceEndDate != null) {
        recurrenceEndDateStr = '${_recurrenceEndDate!.year}-${_recurrenceEndDate!.month.toString().padLeft(2, '0')}-${_recurrenceEndDate!.day.toString().padLeft(2, '0')}';
      }

      final taskId = 'task_${DateTime.now().millisecondsSinceEpoch}';
      final Map<String, dynamic> taskPayload = {
        'id': taskId,
        'type': 'task',
        'title': title,
        'date': dateStr,
        'time': timeStr.isNotEmpty ? timeStr : '12:00',
        'endTime': endTimeStr,
        'durationMode': _selectedDurationMode,
        'durationMinutes': durationMinutes,
        'isAllDay': isAllDay,
        'recurrence': _selectedRecurrence,
        if (recurrenceEndDateStr != null) 'recurrenceEndDate': recurrenceEndDateStr,
        'assignedTo': assignedNames,
        'assignedToIds': _selectedContactIds.toList(),
        'hasPhoto': _selectedPhotoBytes != null,
      };

      final effectiveKey = widget.roomKey ?? (await EncryptionHelper.getRoomKey(widget.roomId));
      final jsonString = jsonEncode(taskPayload);
      String textToSend = jsonString;
      if (effectiveKey.isNotEmpty) {
        textToSend = EncryptionHelper.encryptText(jsonString, effectiveKey);
      }

      http.MultipartFile? multipartFile;

      if (_selectedPhotoBytes != null) {
        try {
          final timestamp = DateTime.now().millisecondsSinceEpoch;
          Uint8List bytes = _selectedPhotoBytes!;

          if (bytes.length > 4 * 1024 * 1024) {
            try {
              final decoded = img.decodeImage(bytes);
              if (decoded != null) {
                img.Image resized = decoded;
                if (decoded.width > 2048 || decoded.height > 2048) {
                  resized = img.copyResize(decoded, width: decoded.width > decoded.height ? 2048 : null, height: decoded.height >= decoded.width ? 2048 : null);
                }
                bytes = Uint8List.fromList(img.encodeJpg(resized, quality: 80));
              }
            } catch (e) {
              debugPrint("Fehler beim Komprimieren des Fotos: $e");
            }
          }

          final encryptedBytes = effectiveKey.isNotEmpty
              ? EncryptionHelper.encryptBytes(bytes, effectiveKey)
              : bytes;

          multipartFile = http.MultipartFile.fromBytes(
            'file',
            encryptedBytes,
            filename: 'task_photo_$timestamp.jpg',
            contentType: MediaType('image', 'jpeg'),
          );
        } catch (e) {
          debugPrint("Fehler bei Foto-Verarbeitung: $e");
        }
      }

      final prefs = await SharedPreferences.getInstance();
      final senderName = getSavedUsername(prefs);
      final effectiveSender = senderName.isNotEmpty ? senderName : (myUsername.isNotEmpty ? myUsername : 'Du');

      final newRecord = await widget.pb.collection('messages').create(
        body: {
          'room': widget.roomId,
          'type': 'task',
          'text': textToSend,
          'sender': effectiveSender,
        },
        files: multipartFile != null ? [multipartFile] : [],
      );

      String localSavedFilePath = '';
      if (_selectedPhotoBytes != null) {
        try {
          final mediaDir = await ChatDatabaseHelper.getLocalMediaDirectory();
          final localFile = File('$mediaDir/${newRecord.id}_task_photo.jpg');
          await localFile.writeAsBytes(_selectedPhotoBytes!);
          localSavedFilePath = localFile.path;
        } catch (err) {
          debugPrint("Fehler beim lokalen Speichern des Task-Fotos in Chad: $err");
        }
      }

      // Save to SQLite for local chat history
      final localMsg = LocalChatMessage(
        id: newRecord.id,
        roomId: widget.roomId,
        sender: effectiveSender,
        type: 'task',
        text: jsonString,
        fileLocalPath: localSavedFilePath,
        created: newRecord.created.isNotEmpty ? newRecord.created : DateTime.now().toUtc().toIso8601String(),
        updated: newRecord.updated.isNotEmpty ? newRecord.updated : DateTime.now().toUtc().toIso8601String(),
        isMe: 1,
        isRead: 1,
      );
      await ChatDatabaseHelper.instance.insertOrUpdateMessage(localMsg);

      // Save locally to scheduled_tasks as well
      final uploadedFileField = newRecord.getStringValue('file');
      String taskFileUrl = localSavedFilePath;
      if (taskFileUrl.isEmpty && uploadedFileField.isNotEmpty) {
        taskFileUrl = widget.pb.files.getUrl(newRecord, uploadedFileField).toString();
      }
      final localPhotoBase64 = _selectedPhotoBytes != null ? base64Encode(_selectedPhotoBytes!) : null;
      await saveIncomingTaskForCalendar(
        taskPayload,
        newRecord.id,
        effectiveSender,
        fileUrl: taskFileUrl,
        roomKey: effectiveKey,
        roomId: widget.roomId,
        photoBase64: localPhotoBase64,
      );

      globalMessageStream.add(newRecord);
      mirrorOutgoingMessageToSyncRoom(
        targetRoomId: widget.roomId,
        originalMessageId: newRecord.id,
        type: 'task',
        text: jsonString,
        sender: effectiveSender,
        created: localMsg.created,
        mediaBytes: _selectedPhotoBytes,
        fileName: _selectedPhotoBytes != null ? 'task_photo.jpg' : null,
      );
      try {
        await widget.pb.collection('messages').update(newRecord.id, body: {'updated': DateTime.now().toUtc().toIso8601String()});
      } catch (_) {}

      if (mounted) {
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tr('Aufgabe / Termin erfolgreich zugewiesen!', 'Task / event assigned successfully!'))),
        );
      }
    } catch (e) {
      debugPrint("Fehler beim Erstellen der Aufgabe: $e");
      if (mounted) {
        setState(() => _isSending = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tr('Fehler beim Zuweisen der Aufgabe: $e', 'Error assigning task: $e'))),
        );
      }
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dateDisplay = _selectedDate == null
        ? tr('Datum auswählen *', 'Select date *')
        : '${_selectedDate!.day.toString().padLeft(2, '0')}.${_selectedDate!.month.toString().padLeft(2, '0')}.${_selectedDate!.year}';
    
    final startTime = _selectedTime ?? const TimeOfDay(hour: 12, minute: 0);
    final startTimeDisplay = tr(
      '${startTime.hour.toString().padLeft(2, '0')}:${startTime.minute.toString().padLeft(2, '0')} Uhr',
      '${startTime.hour.toString().padLeft(2, '0')}:${startTime.minute.toString().padLeft(2, '0')}',
    );

    final screenWidth = MediaQuery.of(context).size.width;
    final dialogWidth = screenWidth > 450 ? 420.0 : (screenWidth * 0.90);

    return AlertDialog(
      backgroundColor: const Color(0xFF12202C),
      title: Row(
        children: [
          const Icon(Icons.event_available, color: Color(0xFF00E5FF)),
          const SizedBox(width: 8),
          Text(tr('Aufgabe / Termin zuweisen', 'Assign Task / Event'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        ],
      ),
      content: SizedBox(
        width: dialogWidth,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tr('Person(en) zuweisen *', 'Assign person(s) *'),
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.grey),
              ),
              const SizedBox(height: 6),
              if (_availableContacts.isEmpty)
                Text(tr('Keine Kontakte vorhanden', 'No contacts available'), style: const TextStyle(color: Colors.grey, fontSize: 13))
              else
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: _availableContacts.map((contact) {
                    final isSelected = _selectedContactIds.contains(contact.id);
                    final color = getDistinctPersonColor(contact.name);
                    return FilterChip(
                      label: Text(contact.name),
                      selected: isSelected,
                      selectedColor: color.withValues(alpha: 0.3),
                      checkmarkColor: color,
                      labelStyle: TextStyle(
                        color: isSelected ? color : Colors.white70,
                        fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                      ),
                      onSelected: (selected) {
                        setState(() {
                          if (selected) {
                            _selectedContactIds.add(contact.id);
                          } else {
                            _selectedContactIds.remove(contact.id);
                          }
                        });
                      },
                    );
                  }).toList(),
                ),
              const SizedBox(height: 16),
              TextField(
                controller: _titleController,
                decoration: InputDecoration(
                  labelText: tr('Name der Aufgabe / des Termins *', 'Task / Event name *'),
                  hintText: tr('z.B. Einkaufen, Zahnarzt...', 'e.g. Groceries, Dentist...'),
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 16),
              
              // --- DATUM ---
              Text(
                tr('Datum *', 'Date *'),
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.grey),
              ),
              const SizedBox(height: 6),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.calendar_today, size: 18),
                  label: Text(dateDisplay, style: const TextStyle(fontSize: 13)),
                  onPressed: () async {
                    final picked = await showDatePicker(
                      context: context,
                      initialDate: _selectedDate ?? DateTime.now(),
                      firstDate: DateTime.now().subtract(const Duration(days: 365)),
                      lastDate: DateTime.now().add(const Duration(days: 3650)),
                    );
                    if (picked != null) {
                      setState(() => _selectedDate = picked);
                    }
                  },
                ),
              ),
              const SizedBox(height: 16),

              // --- DAUER DES TERMINS ---
              Text(
                tr('Dauer des Termins *', 'Event duration *'),
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.grey),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  ChoiceChip(
                    label: Text(tr('30 Min.', '30 min')),
                    selected: _selectedDurationMode == '30min',
                    onSelected: (selected) {
                      if (selected) setState(() => _selectedDurationMode = '30min');
                    },
                  ),
                  ChoiceChip(
                    label: Text(tr('1 Std.', '1 hr')),
                    selected: _selectedDurationMode == '1h',
                    onSelected: (selected) {
                      if (selected) setState(() => _selectedDurationMode = '1h');
                    },
                  ),
                  ChoiceChip(
                    label: Text(tr('Ganztägig', 'All day')),
                    selected: _selectedDurationMode == 'allDay',
                    onSelected: (selected) {
                      if (selected) setState(() => _selectedDurationMode = 'allDay');
                    },
                  ),
                  ChoiceChip(
                    label: Text(tr('Manuell', 'Manual')),
                    selected: _selectedDurationMode == 'manual',
                    onSelected: (selected) {
                      if (selected) setState(() => _selectedDurationMode = 'manual');
                    },
                  ),
                ],
              ),
              const SizedBox(height: 10),

              // Zeit-Auswahl basierend auf Dauer-Modus
              if (_selectedDurationMode == 'allDay') ...[
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0xFF00B4D8).withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFF00B4D8).withValues(alpha: 0.3)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.wb_sunny_outlined, size: 18, color: Color(0xFF00E5FF)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          tr('Ganztägiger Termin (keine Uhrzeit erforderlich)', 'All-day event (no time required)'),
                          style: const TextStyle(fontSize: 12, color: Colors.white70),
                        ),
                      ),
                    ],
                  ),
                ),
              ] else if (_selectedDurationMode == 'manual') ...[
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.access_time, size: 16),
                        label: Text('${tr('Von:', 'From:')} $startTimeDisplay', style: const TextStyle(fontSize: 12)),
                        onPressed: () async {
                          final picked = await showTimePicker(
                            context: context,
                            initialTime: _selectedTime ?? TimeOfDay.now(),
                          );
                          if (picked != null) {
                            setState(() => _selectedTime = picked);
                          }
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.access_time_filled, size: 16),
                        label: Text(
                          '${tr('Bis:', 'To:')} ${_manualEndTime != null ? tr('${_manualEndTime!.hour.toString().padLeft(2, '0')}:${_manualEndTime!.minute.toString().padLeft(2, '0')} Uhr', '${_manualEndTime!.hour.toString().padLeft(2, '0')}:${_manualEndTime!.minute.toString().padLeft(2, '0')}') : tr('Endzeit', 'End time')}',
                          style: const TextStyle(fontSize: 12),
                        ),
                        onPressed: () async {
                          final picked = await showTimePicker(
                            context: context,
                            initialTime: _manualEndTime ?? _calculateEndTime(startTime, 60),
                          );
                          if (picked != null) {
                            setState(() => _manualEndTime = picked);
                          }
                        },
                      ),
                    ),
                  ],
                ),
              ] else ...[
                // 30min or 1h
                OutlinedButton.icon(
                  icon: const Icon(Icons.access_time, size: 18),
                  label: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('Start: $startTimeDisplay', style: const TextStyle(fontSize: 12)),
                      Text(
                        '${tr('Ende:', 'End:')} ${_selectedDurationMode == '30min' ? _calculateEndTime(startTime, 30).hour.toString().padLeft(2, '0') + ':' + _calculateEndTime(startTime, 30).minute.toString().padLeft(2, '0') : _calculateEndTime(startTime, 60).hour.toString().padLeft(2, '0') + ':' + _calculateEndTime(startTime, 60).minute.toString().padLeft(2, '0')}${tr(' Uhr', '')}',
                        style: const TextStyle(fontSize: 12, color: Colors.grey),
                      ),
                    ],
                  ),
                  onPressed: () async {
                    final picked = await showTimePicker(
                      context: context,
                      initialTime: _selectedTime ?? TimeOfDay.now(),
                    );
                    if (picked != null) {
                      setState(() => _selectedTime = picked);
                    }
                  },
                ),
              ],
              const SizedBox(height: 16),

              // --- SERIENTERMIN / WIEDERHOLUNG ---
              Text(
                tr('Wiederholung (Serientermin)', 'Recurrence (Recurring event)'),
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.grey),
              ),
              const SizedBox(height: 6),
              DropdownButtonFormField<String>(
                value: _selectedRecurrence,
                isExpanded: true,
                dropdownColor: const Color(0xFF162736),
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                  prefixIcon: Icon(Icons.repeat, size: 18, color: Color(0xFF00E5FF)),
                  contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  isDense: true,
                ),
                items: [
                  DropdownMenuItem(value: 'none', child: Text(tr('Einmalig (Keine)', 'One-time (None)'), style: const TextStyle(fontSize: 13), overflow: TextOverflow.ellipsis)),
                  DropdownMenuItem(value: 'daily', child: Text(tr('Täglich', 'Daily'), style: const TextStyle(fontSize: 13), overflow: TextOverflow.ellipsis)),
                  DropdownMenuItem(value: 'weekly', child: Text(tr('Wöchentlich', 'Weekly'), style: const TextStyle(fontSize: 13), overflow: TextOverflow.ellipsis)),
                  DropdownMenuItem(value: 'biweekly', child: Text(tr('Alle 2 Wochen', 'Every 2 weeks'), style: const TextStyle(fontSize: 13), overflow: TextOverflow.ellipsis)),
                  DropdownMenuItem(value: 'monthly', child: Text(tr('Monatlich', 'Monthly'), style: const TextStyle(fontSize: 13), overflow: TextOverflow.ellipsis)),
                  DropdownMenuItem(value: 'yearly', child: Text(tr('Jährlich', 'Yearly'), style: const TextStyle(fontSize: 13), overflow: TextOverflow.ellipsis)),
                ],
                onChanged: (val) {
                  if (val != null) {
                    setState(() => _selectedRecurrence = val);
                  }
                },
              ),

              if (_selectedRecurrence != 'none') ...[
                const SizedBox(height: 8),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(tr('Enddatum für Wiederholung festlegen', 'Set end date for recurrence'), style: const TextStyle(fontSize: 12, color: Colors.white70)),
                  value: _hasRecurrenceEndDate,
                  activeColor: const Color(0xFF00E5FF),
                  controlAffinity: ListTileControlAffinity.leading,
                  onChanged: (val) {
                    setState(() {
                      _hasRecurrenceEndDate = val ?? false;
                      if (_hasRecurrenceEndDate && _recurrenceEndDate == null) {
                        _recurrenceEndDate = DateTime.now().add(const Duration(days: 90));
                      }
                    });
                  },
                ),
                if (_hasRecurrenceEndDate) ...[
                  OutlinedButton.icon(
                    icon: const Icon(Icons.event_busy, size: 16),
                    label: Text(
                      _recurrenceEndDate == null
                          ? tr('Enddatum auswählen', 'Select end date')
                          : '${tr('Wiederholen bis:', 'Repeat until:')} ${_recurrenceEndDate!.day.toString().padLeft(2, '0')}.${_recurrenceEndDate!.month.toString().padLeft(2, '0')}.${_recurrenceEndDate!.year}',
                      style: const TextStyle(fontSize: 12),
                    ),
                    onPressed: () async {
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: _recurrenceEndDate ?? DateTime.now().add(const Duration(days: 90)),
                        firstDate: _selectedDate ?? DateTime.now(),
                        lastDate: DateTime.now().add(const Duration(days: 3650)),
                      );
                      if (picked != null) {
                        setState(() => _recurrenceEndDate = picked);
                      }
                    },
                  ),
                ],
              ],
              const SizedBox(height: 16),

              Text(
                tr('Foto hinzufügen (optional)', 'Add photo (optional)'),
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.grey),
              ),
              const SizedBox(height: 6),
              if (_selectedPhotoBytes != null)
                Stack(
                  alignment: Alignment.topRight,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Image.memory(
                        _selectedPhotoBytes!,
                        height: 120,
                        width: double.infinity,
                        fit: BoxFit.cover,
                      ),
                    ),
                    IconButton(
                      icon: const CircleAvatar(
                        backgroundColor: Colors.black54,
                        child: Icon(Icons.close, color: Colors.white, size: 18),
                      ),
                      onPressed: () => setState(() {
                        _selectedPhotoBytes = null;
                      }),
                    ),
                  ],
                )
              else
                Row(
                  children: [
                    ElevatedButton.icon(
                      icon: const Icon(Icons.photo_library, size: 18),
                      label: Text(tr('Galerie', 'Gallery')),
                      onPressed: () => _pickPhoto(ImageSource.gallery),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton.icon(
                      icon: const Icon(Icons.camera_alt, size: 18),
                      label: Text(tr('Kamera', 'Camera')),
                      onPressed: () => _pickPhoto(ImageSource.camera),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _isSending ? null : () => Navigator.pop(context),
          child: Text(tr('Abbrechen', 'Cancel')),
        ),
        FilledButton.icon(
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFF00B4D8),
          ),
          icon: _isSending
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : const Icon(Icons.send),
          label: Text(tr('Zuweisen', 'Assign')),
          onPressed: _isSending ? null : _submitTask,
        ),
      ],
    );
  }
}

// --- INCOMING TASK DEEPLINK HANDLING ---
class IncomingTaskData {
  final String id;
  final String title;
  final String date;
  final String time;
  final String endTime;
  final String durationMode;
  final int durationMinutes;
  final String persons;
  final String description;
  final bool isAllDay;
  final String recurrence;
  final String? recurrenceEndDate;
  final String? photoBase64;

  IncomingTaskData({
    this.id = '',
    required this.title,
    required this.date,
    required this.time,
    required this.endTime,
    required this.durationMode,
    required this.durationMinutes,
    required this.persons,
    required this.description,
    required this.isAllDay,
    required this.recurrence,
    this.recurrenceEndDate,
    this.photoBase64,
  });

  factory IncomingTaskData.fromUri(Uri uri) {
    final q = uri.queryParameters;
    final id = q['id']?.trim() ?? '';
    final title = q['title']?.trim().isNotEmpty == true ? q['title']!.trim() : 'Aufgabe / Termin';
    final now = DateTime.now();
    final todayStr = '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    final date = q['date']?.trim().isNotEmpty == true ? q['date']!.trim() : todayStr;
    final time = q['time']?.trim() ?? '';
    final durationMode = q['durationMode']?.trim().isNotEmpty == true ? q['durationMode']!.trim() : (q['isAllDay'] == 'true' ? 'allDay' : '1h');
    final isAllDay = q['isAllDay'] == 'true' || durationMode == 'allDay';
    final endTime = q['endTime']?.trim().isNotEmpty == true ? q['endTime']!.trim() : (isAllDay ? '23:59' : '');
    final durationMinutesStr = q['durationMinutes'];
    final durationMinutes = int.tryParse(durationMinutesStr ?? '') ?? (durationMode == '30min' ? 30 : (durationMode == 'allDay' ? 1440 : 60));
    final persons = q['persons']?.trim() ?? '';
    final description = q['description']?.trim() ?? '';
    final recurrence = q['recurrence']?.trim().isNotEmpty == true ? q['recurrence']!.trim() : 'none';
    final recurrenceEndDate = q['recurrenceEndDate']?.trim().isNotEmpty == true ? q['recurrenceEndDate']!.trim() : null;
    final photoBase64 = q['photoBase64']?.trim().isNotEmpty == true ? q['photoBase64']!.trim() : null;

    return IncomingTaskData(
      id: id,
      title: title,
      date: date,
      time: time,
      endTime: endTime,
      durationMode: durationMode,
      durationMinutes: durationMinutes,
      persons: persons,
      description: description,
      isAllDay: isAllDay,
      recurrence: recurrence,
      recurrenceEndDate: recurrenceEndDate,
      photoBase64: photoBase64,
    );
  }
}

class IncomingTaskDialog extends StatefulWidget {
  final IncomingTaskData data;

  const IncomingTaskDialog({super.key, required this.data});

  @override
  State<IncomingTaskDialog> createState() => _IncomingTaskDialogState();
}

class _IncomingTaskDialogState extends State<IncomingTaskDialog> {
  List<Contact> _availableRooms = [];
  Contact? _selectedRoom;
  bool _isLoading = true;
  bool _isSending = false;

  @override
  void initState() {
    super.initState();
    _loadRooms();
  }

  Future<void> _loadRooms() async {
    final contacts = await getContacts();
    final validRooms = contacts.where((c) => c.id != 'homeassistant_bot').toList();

    validRooms.sort((a, b) {
      if (a.isGroup && !b.isGroup) return -1;
      if (!a.isGroup && b.isGroup) return 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });

    Contact? defaultSelection;
    if (validRooms.isNotEmpty) {
      defaultSelection = validRooms.firstWhere((c) => c.isGroup, orElse: () => validRooms.first);
    }

    if (mounted) {
      setState(() {
        _availableRooms = validRooms;
        _selectedRoom = defaultSelection;
        _isLoading = false;
      });
    }
  }

  String _formatDate(String dateStr) {
    try {
      final parts = dateStr.split('-');
      if (parts.length == 3) {
        return '${parts[2]}.${parts[1]}.${parts[0]}';
      }
    } catch (_) {}
    return dateStr;
  }

  String _getRecurrenceLabel(String r) {
    switch (r) {
      case 'daily':
        return tr('Täglich', 'Daily');
      case 'weekly':
        return tr('Wöchentlich', 'Weekly');
      case 'biweekly':
        return tr('Alle 2 Wochen', 'Every 2 weeks');
      case 'monthly':
        return tr('Monatlich', 'Monthly');
      case 'yearly':
        return tr('Jährlich', 'Yearly');
      default:
        return tr('Keine', 'None');
    }
  }

  Future<void> _sendTask() async {
    if (_selectedRoom == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('Bitte wähle einen Ziel-Chat aus.', 'Please select a target chat.')), backgroundColor: Colors.orange),
      );
      return;
    }

    setState(() => _isSending = true);

    try {
      final targetContact = _selectedRoom!;
      final prefs = await SharedPreferences.getInstance();
      final curContactId = prefs.getString('my_contact_id') ?? myContactId;
      final curUsername = getSavedUsername(prefs);
      final effectiveSender = curUsername.isNotEmpty ? curUsername : (myUsername.isNotEmpty ? myUsername : 'Du');

      // 1. Determine roomId
      final targetRoomId = (targetContact.id == 'homeassistant_bot' || targetContact.isGroup)
          ? targetContact.id
          : (targetContact.isSelf ? 'self_$curContactId' : EncryptionHelper.deriveRoomId(curContactId, targetContact.id));

      // 2. Get encryption key
      final effectiveKey = await EncryptionHelper.getRoomKey(targetRoomId);

      // 3. Prepare assignedTo
      List<String> assignedNames = [];
      if (widget.data.persons.isNotEmpty) {
        assignedNames = widget.data.persons.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
      }
      if (assignedNames.isEmpty) {
        assignedNames = [targetContact.isGroup ? targetContact.name : targetContact.name];
      }

      // 4. Photo processing
      Uint8List? photoBytes;
      if (widget.data.photoBase64 != null && widget.data.photoBase64!.isNotEmpty) {
        try {
          photoBytes = base64Decode(widget.data.photoBase64!);
        } catch (e) {
          debugPrint("Fehler beim Dekodieren des Base64-Fotos: $e");
        }
      }

      final Map<String, dynamic> taskPayload = {
        if (widget.data.id.isNotEmpty) 'id': widget.data.id,
        'type': 'task',
        'title': widget.data.title,
        'date': widget.data.date,
        'time': widget.data.time,
        'endTime': widget.data.endTime,
        'durationMode': widget.data.durationMode,
        'durationMinutes': widget.data.durationMinutes,
        'isAllDay': widget.data.isAllDay,
        'recurrence': widget.data.recurrence,
        if (widget.data.recurrenceEndDate != null && widget.data.recurrenceEndDate!.isNotEmpty)
          'recurrenceEndDate': widget.data.recurrenceEndDate,
        if (widget.data.description.isNotEmpty)
          'description': widget.data.description,
        'assignedTo': assignedNames,
        'hasPhoto': photoBytes != null,
      };

      final jsonString = jsonEncode(taskPayload);
      String textToSend = jsonString;
      if (effectiveKey.isNotEmpty) {
        textToSend = EncryptionHelper.encryptText(jsonString, effectiveKey);
      }

      http.MultipartFile? multipartFile;
      if (photoBytes != null) {
        try {
          final timestamp = DateTime.now().millisecondsSinceEpoch;
          Uint8List bytes = photoBytes;
          if (bytes.length > 4 * 1024 * 1024) {
            try {
              final decoded = img.decodeImage(bytes);
              if (decoded != null) {
                img.Image resized = decoded;
                if (decoded.width > 2048 || decoded.height > 2048) {
                  resized = img.copyResize(decoded,
                      width: decoded.width > decoded.height ? 2048 : null,
                      height: decoded.height >= decoded.width ? 2048 : null);
                }
                bytes = Uint8List.fromList(img.encodeJpg(resized, quality: 80));
              }
            } catch (e) {
              debugPrint("Fehler beim Komprimieren des Task-Fotos: $e");
            }
          }

          final encryptedBytes = effectiveKey.isNotEmpty
              ? EncryptionHelper.encryptBytes(bytes, effectiveKey)
              : bytes;

          multipartFile = http.MultipartFile.fromBytes(
            'file',
            encryptedBytes,
            filename: 'task_photo_$timestamp.jpg',
            contentType: MediaType('image', 'jpeg'),
          );
        } catch (e) {
          debugPrint("Fehler bei Task-Foto-Verarbeitung: $e");
        }
      }

      final targetServerUrl = targetContact.serverUrl.isNotEmpty ? targetContact.serverUrl : serverUrl;
      final pbClient = PocketBaseManager.getClient(targetServerUrl);

      // 5. Send message to PocketBase
      final newRecord = await pbClient.collection('messages').create(
        body: {
          'room': targetRoomId,
          'type': 'task',
          'text': textToSend,
          'sender': effectiveSender,
        },
        files: multipartFile != null ? [multipartFile] : [],
      );

      // 6. Save local photo if present
      String localSavedFilePath = '';
      if (photoBytes != null) {
        try {
          final mediaDir = await ChatDatabaseHelper.getLocalMediaDirectory();
          final localFile = File('$mediaDir/${newRecord.id}_task_photo.jpg');
          await localFile.writeAsBytes(photoBytes);
          localSavedFilePath = localFile.path;
        } catch (err) {
          debugPrint("Fehler beim lokalen Speichern des Task-Fotos: $err");
        }
      }

      // 7. Save to local SQLite database
      final localMsg = LocalChatMessage(
        id: newRecord.id,
        roomId: targetRoomId,
        sender: effectiveSender,
        type: 'task',
        text: jsonString,
        fileLocalPath: localSavedFilePath,
        created: newRecord.getStringValue('created').isNotEmpty ? newRecord.getStringValue('created') : DateTime.now().toUtc().toIso8601String(),
        updated: newRecord.getStringValue('updated').isNotEmpty ? newRecord.getStringValue('updated') : DateTime.now().toUtc().toIso8601String(),
        isMe: 1,
        isRead: 1,
      );
      await ChatDatabaseHelper.instance.insertOrUpdateMessage(localMsg);

      // 8. Save locally to scheduled_tasks
      final uploadedFileField = newRecord.getStringValue('file');
      String taskFileUrl = localSavedFilePath;
      if (taskFileUrl.isEmpty && uploadedFileField.isNotEmpty) {
        taskFileUrl = pbClient.files.getUrl(newRecord, uploadedFileField).toString();
      }
      await saveIncomingTaskForCalendar(
        taskPayload,
        newRecord.id,
        effectiveSender,
        fileUrl: taskFileUrl,
        roomKey: effectiveKey,
        roomId: targetRoomId,
        photoBase64: widget.data.photoBase64,
      );

      // 9. Add room to active_chats
      final activeIds = prefs.getStringList('active_chats') ?? [];
      if (!activeIds.contains(targetContact.id)) {
        activeIds.add(targetContact.id);
        await prefs.setStringList('active_chats', activeIds);
      }

      // 10. Notify global streams
      globalMessageStream.add(newRecord);
      mirrorOutgoingMessageToSyncRoom(
        targetRoomId: targetRoomId,
        originalMessageId: newRecord.id,
        type: 'task',
        text: jsonString,
        sender: effectiveSender,
        created: localMsg.created,
        mediaBytes: photoBytes,
        fileName: photoBytes != null ? 'task_photo.jpg' : null,
      );
      try {
        await pbClient.collection('messages').update(newRecord.id, body: {'updated': DateTime.now().toUtc().toIso8601String()});
      } catch (_) {}

      if (mounted) {
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(tr('Termin "${widget.data.title}" erfolgreich an "${targetContact.name}" gesendet!', 'Event "${widget.data.title}" successfully sent to "${targetContact.name}"!')),
            backgroundColor: const Color(0xFF10B981),
          ),
        );
      }
    } catch (e) {
      debugPrint("Fehler beim Senden des Termins: $e");
      if (mounted) {
        setState(() => _isSending = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tr('Fehler beim Senden: $e', 'Error sending: $e')), backgroundColor: Colors.redAccent),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: const Color(0xFF12202C),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Header
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFF00B4D8).withValues(alpha: 0.15),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(Icons.event_available_rounded, color: Color(0xFF00E5FF), size: 28),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            tr('Termin aus AdlosCal', 'Event from AdlosCal'),
                            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white),
                          ),
                          Text(
                            tr('In einen Chat teilen', 'Share to a chat'),
                            style: const TextStyle(fontSize: 13, color: Colors.white60),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                const Divider(color: Colors.white12),
                const SizedBox(height: 12),

                // Termin-Details Card
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFF162736),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: const Color(0xFF00B4D8).withValues(alpha: 0.2)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.data.title,
                        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: Colors.white),
                      ),
                      const SizedBox(height: 10),
                      // Datum & Zeit
                      Wrap(
                        spacing: 12,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.calendar_today_rounded, size: 15, color: Color(0xFF00E5FF)),
                              const SizedBox(width: 6),
                              Text(
                                _formatDate(widget.data.date),
                                style: const TextStyle(fontSize: 13, color: Colors.white),
                              ),
                            ],
                          ),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.access_time_rounded, size: 15, color: Color(0xFF00E5FF)),
                              const SizedBox(width: 6),
                              Text(
                                widget.data.isAllDay
                                    ? tr('Ganztägig', 'All day')
                                    : (widget.data.endTime.isNotEmpty
                                        ? '${widget.data.time} - ${widget.data.endTime}'
                                        : widget.data.time),
                                style: const TextStyle(fontSize: 13, color: Colors.white),
                              ),
                            ],
                          ),
                        ],
                      ),
                      // Personen
                      if (widget.data.persons.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            const Icon(Icons.people_alt_outlined, size: 15, color: Color(0xFF10B981)),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                widget.data.persons,
                                style: const TextStyle(fontSize: 13, color: Colors.white70),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ],
                      // Wiederholung
                      if (widget.data.recurrence != 'none') ...[
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            const Icon(Icons.repeat_rounded, size: 15, color: Color(0xFF38BDF8)),
                            const SizedBox(width: 8),
                            Text(
                              '${tr('Wiederholung:', 'Recurrence:')} ${_getRecurrenceLabel(widget.data.recurrence)}',
                              style: const TextStyle(fontSize: 13, color: Colors.white70),
                            ),
                          ],
                        ),
                      ],
                      // Beschreibung
                      if (widget.data.description.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Icon(Icons.notes_rounded, size: 15, color: Colors.white54),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                widget.data.description,
                                style: const TextStyle(fontSize: 13, color: Colors.white70),
                              ),
                            ),
                          ],
                        ),
                      ],
                      // Foto Vorschau
                      if (widget.data.photoBase64 != null && widget.data.photoBase64!.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxHeight: 120),
                            child: Image.memory(
                              base64Decode(widget.data.photoBase64!),
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 16),

                // Raumauswahl
                Text(
                  tr('Ziel-Chat auswählen:', 'Select target chat:'),
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Colors.white70),
                ),
                const SizedBox(height: 8),

                if (_isLoading)
                  const Center(
                    child: Padding(
                      padding: EdgeInsets.all(16),
                      child: CircularProgressIndicator(),
                    ),
                  )
                else if (_availableRooms.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text(tr('Keine Chats gefunden.', 'No chats found.'), style: const TextStyle(color: Colors.white54)),
                  )
                else
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0F1B24),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFF00B4D8).withValues(alpha: 0.2)),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<Contact>(
                        value: _selectedRoom,
                        isExpanded: true,
                        dropdownColor: const Color(0xFF162736),
                        icon: const Icon(Icons.arrow_drop_down, color: Color(0xFF00E5FF)),
                        items: _availableRooms.map((c) {
                          return DropdownMenuItem<Contact>(
                            value: c,
                            child: Row(
                              children: [
                                CircleAvatar(
                                  radius: 14,
                                  backgroundColor: c.isGroup
                                      ? const Color(0xFF10B981).withValues(alpha: 0.2)
                                      : (c.isSelf
                                          ? const Color(0xFF00E5FF).withValues(alpha: 0.2)
                                          : const Color(0xFF38BDF8).withValues(alpha: 0.15)),
                                  backgroundImage: getAvatarProvider(c),
                                  child: getAvatarProvider(c) != null
                                      ? null
                                      : Icon(
                                          c.isGroup
                                              ? Icons.group
                                              : (c.isSelf ? Icons.bookmark_rounded : Icons.person),
                                          size: 16,
                                          color: c.isGroup
                                              ? const Color(0xFF34D399)
                                              : (c.isSelf ? const Color(0xFF00E5FF) : const Color(0xFF38BDF8)),
                                        ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    c.name,
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontWeight: c.isGroup ? FontWeight.bold : FontWeight.normal,
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                if (c.isGroup)
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFF10B981).withValues(alpha: 0.2),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      tr('Gruppe', 'Group'),
                                      style: const TextStyle(fontSize: 10, color: Color(0xFF34D399), fontWeight: FontWeight.bold),
                                    ),
                                  ),
                              ],
                            ),
                          );
                        }).toList(),
                        onChanged: _isSending ? null : (c) {
                          if (c != null) setState(() => _selectedRoom = c);
                        },
                      ),
                    ),
                  ),

                const SizedBox(height: 20),

                // Buttons
                Wrap(
                  alignment: WrapAlignment.end,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    TextButton(
                      onPressed: _isSending ? null : () => Navigator.pop(context),
                      child: Text(tr('Abbrechen', 'Cancel'), style: const TextStyle(color: Colors.white60)),
                    ),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF00B4D8),
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      onPressed: (_isSending || _selectedRoom == null) ? null : _sendTask,
                      icon: _isSending
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                            )
                          : const Icon(Icons.send_rounded, size: 16),
                      label: Text(
                        _isSending ? tr('Wird gesendet...', 'Sending...') : tr('In Chat senden', 'Send to chat'),
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}