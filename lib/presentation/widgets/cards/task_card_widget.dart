import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../core/crypto/encryption_helper.dart';
import '../../../core/l10n/app_localizations.dart';
import '../../../core/theme/color_utils.dart';
import '../encrypted_image.dart';

class TaskCardWidget extends StatelessWidget {
  final String textPayload;
  final String? extraJson;
  final String fileUrl;
  final String? roomKey;
  final String? roomId;

  const TaskCardWidget({
    super.key,
    required this.textPayload,
    this.extraJson,
    required this.fileUrl,
    required this.roomKey,
    this.roomId,
  });

  String _getRecurrenceLabel(String rec) {
    switch (rec) {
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
        return rec;
    }
  }

  @override
  Widget build(BuildContext context) {
    Map<String, dynamic> taskData = {};
    if (extraJson != null && extraJson!.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(extraJson!);
        if (decoded is Map<String, dynamic>) {
          taskData = decoded;
        } else if (decoded is Map) {
          taskData = Map<String, dynamic>.from(decoded);
        }
      } catch (_) {}
    }

    if (taskData.isEmpty && textPayload.trim().startsWith('{') && textPayload.trim().endsWith('}')) {
      try {
        final decoded = jsonDecode(textPayload.trim());
        if (decoded is Map<String, dynamic>) {
          taskData = decoded;
        } else if (decoded is Map) {
          taskData = Map<String, dynamic>.from(decoded);
        }
      } catch (_) {}
    }

    String rawTitle = taskData['title']?.toString() ?? taskData['name']?.toString() ?? '';
    String date = taskData['date']?.toString() ?? '';
    String time = taskData['time']?.toString() ?? '';
    final due = taskData['due']?.toString() ?? '';
    if (due.isNotEmpty) {
      final parts = due.split(' ');
      if (date.isEmpty && parts.isNotEmpty) date = parts[0];
      if (time.isEmpty && parts.length > 1) {
        final tp = parts[1].split(':');
        if (tp.length >= 2) time = '${tp[0]}:${tp[1]}';
      }
    }

    if (rawTitle.isEmpty || date.isEmpty) {
      String cleanText = textPayload.trim();
      if (cleanText.startsWith('📅') || cleanText.startsWith('📌')) {
        final colonIdx = cleanText.indexOf(':');
        if (colonIdx >= 0) {
          cleanText = cleanText.substring(colonIdx + 1).trim();
        }
      }

      final match = RegExp(r'^(.*?)\s*\((.*?)\)$').firstMatch(cleanText);
      if (match != null) {
        if (rawTitle.isEmpty) rawTitle = match.group(1)!.trim();
        final inside = match.group(2)!.trim();
        final dateRegex = RegExp(r'(\d{4}-\d{2}-\d{2}|\d{2}\.\d{2}\.\d{4})');
        final dMatch = dateRegex.firstMatch(inside);
        if (dMatch != null && date.isEmpty) {
          date = dMatch.group(1)!;
        }
        final timeRegex = RegExp(r'(\d{1,2}:\d{2})');
        final tMatch = timeRegex.firstMatch(inside);
        if (tMatch != null && time.isEmpty) {
          time = tMatch.group(1)!;
        }
      } else if (rawTitle.isEmpty) {
        rawTitle = cleanText;
      }
    }

    final title = rawTitle.isNotEmpty ? rawTitle : tr('Aufgabe / Termin', 'Task / Event');
    final endTime = taskData['endTime']?.toString() ?? '';
    final durationMode = taskData['durationMode']?.toString() ?? '';
    final durationMinutes = taskData['durationMinutes'] is int
        ? taskData['durationMinutes'] as int
        : int.tryParse(taskData['durationMinutes']?.toString() ?? '');
    final bool isAllDay = taskData['isAllDay'] == true || durationMode == 'allDay';
    final recurrence = taskData['recurrence']?.toString() ?? 'none';
    final recurrenceEndDate = taskData['recurrenceEndDate']?.toString() ?? '';
    final List assignedTo = taskData['assignedTo'] is List ? taskData['assignedTo'] : [];
    final taskRoomKey = (taskData['room_key']?.toString().isNotEmpty == true ? taskData['room_key']?.toString() : null) ??
        (taskData['roomKey']?.toString().isNotEmpty == true ? taskData['roomKey']?.toString() : null);
    final effectiveRoomKey = taskRoomKey ??
        ((roomKey != null && roomKey!.isNotEmpty)
            ? roomKey!
            : (roomId != null ? EncryptionHelper.deriveDeterministicRoomKey(roomId!) : ''));

    final pBase64 = taskData['photoBase64']?.toString() ?? taskData['photo_base64']?.toString() ?? taskData['image']?.toString() ?? taskData['photo']?.toString();
    final taskFileUrl = taskData['fileUrl']?.toString() ?? taskData['file_url']?.toString() ?? '';
    String effectivePhotoUrl = fileUrl.isNotEmpty ? fileUrl : taskFileUrl;
    if (effectivePhotoUrl.isEmpty && pBase64 != null && pBase64.isNotEmpty) {
      effectivePhotoUrl = pBase64.startsWith('data:') ? pBase64 : 'data:image/jpeg;base64,$pBase64';
    } else if (effectivePhotoUrl.isNotEmpty && effectivePhotoUrl.startsWith('/') && !kIsWeb && !File(effectivePhotoUrl).existsSync()) {
      if (pBase64 != null && pBase64.isNotEmpty) {
        effectivePhotoUrl = pBase64.startsWith('data:') ? pBase64 : 'data:image/jpeg;base64,$pBase64';
      } else if (taskFileUrl.isNotEmpty && (!taskFileUrl.startsWith('/') || (!kIsWeb && File(taskFileUrl).existsSync()))) {
        effectivePhotoUrl = taskFileUrl;
      } else {
        effectivePhotoUrl = '';
      }
    }

    String dateFormatted = date;
    if (date.isNotEmpty) {
      if (date.contains('-')) {
        final parts = date.split('-');
        if (parts.length == 3) {
          dateFormatted = '${parts[2]}.${parts[1]}.${parts[0]}';
        }
      }
    }

    String recEndDateFormatted = recurrenceEndDate;
    if (recurrenceEndDate.isNotEmpty) {
      if (recurrenceEndDate.contains('-')) {
        final rParts = recurrenceEndDate.split('-');
        if (rParts.length == 3) {
          recEndDateFormatted = '${rParts[2]}.${rParts[1]}.${rParts[0]}';
        }
      }
    }

    String timeAndDurationDisplay = '';
    if (isAllDay) {
      timeAndDurationDisplay = tr('Ganztägig', 'All day');
    } else if (time.isNotEmpty) {
      if (endTime.isNotEmpty) {
        String durLabel = '';
        if (durationMinutes != null && durationMinutes > 0) {
          if (durationMinutes % 60 == 0) {
            durLabel = tr(' (${durationMinutes ~/ 60} Std.)', ' (${durationMinutes ~/ 60} h)');
          } else if (durationMinutes < 60) {
            durLabel = tr(' ($durationMinutes Min.)', ' ($durationMinutes min)');
          } else {
            durLabel = tr(' (${durationMinutes ~/ 60} Std. ${durationMinutes % 60} Min.)', ' (${durationMinutes ~/ 60} h ${durationMinutes % 60} min)');
          }
        }
        timeAndDurationDisplay = tr('$time - $endTime Uhr$durLabel', '$time - $endTime$durLabel');
      } else {
        timeAndDurationDisplay = tr('$time Uhr', time);
      }
    }

    return Container(
      width: 260,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF12202C),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF00B4D8).withValues(alpha: 0.35), width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: const Color(0xFF00B4D8).withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(Icons.event_available, color: Color(0xFF00E5FF), size: 20),
              ),
              const SizedBox(width: 8),
              Text(
                tr('AUFGABE / TERMIN', 'TASK / EVENT'),
                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF00E5FF), letterSpacing: 1),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            title,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white),
          ),
          if (taskData['description'] != null && taskData['description'].toString().trim().isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              taskData['description'].toString().trim(),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, color: Colors.white60),
            ),
          ],
          if (dateFormatted.isNotEmpty || timeAndDurationDisplay.isNotEmpty) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: const Color(0xFF0F172A),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFF00B4D8).withValues(alpha: 0.4), width: 1),
              ),
              child: Row(
                children: [
                  Icon(
                    isAllDay ? Icons.wb_sunny_rounded : Icons.schedule_rounded,
                    size: 15,
                    color: const Color(0xFF00E5FF),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      dateFormatted.isNotEmpty && timeAndDurationDisplay.isNotEmpty
                          ? '$dateFormatted  •  $timeAndDurationDisplay'
                          : (dateFormatted.isNotEmpty ? dateFormatted : timeAndDurationDisplay),
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFFE2E8F0),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (recurrence != 'none' && recurrence.isNotEmpty) ...[
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: const Color(0xFF10B981).withValues(alpha: 0.2),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFF10B981).withValues(alpha: 0.5)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.repeat, size: 13, color: Color(0xFF34D399)),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      '${tr('Serientermin:', 'Recurring:')} ${_getRecurrenceLabel(recurrence)}${recEndDateFormatted.isNotEmpty ? ' (${tr('bis', 'until')} $recEndDateFormatted)' : ''}',
                      style: const TextStyle(fontSize: 11, color: Color(0xFF34D399), fontWeight: FontWeight.bold),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (assignedTo.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 4,
              runSpacing: 4,
              children: assignedTo.map<Widget>((name) {
                final nameStr = name.toString();
                final personColor = getDistinctPersonColor(nameStr);
                return Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: personColor.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: personColor.withValues(alpha: 0.6)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.person, size: 12, color: personColor),
                      const SizedBox(width: 4),
                      Text(nameStr, style: TextStyle(fontSize: 11, color: personColor, fontWeight: FontWeight.bold)),
                    ],
                  ),
                );
              }).toList(),
            ),
          ],
          if (effectivePhotoUrl.isNotEmpty) ...[
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: EncryptedImage(
                fileUrl: effectivePhotoUrl,
                roomKey: effectiveRoomKey,
                height: 140,
              ),
            ),
          ],
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: const Color(0xFF00E5FF),
                side: const BorderSide(color: Color(0xFF00E5FF)),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                padding: const EdgeInsets.symmetric(vertical: 8),
              ),
              icon: const Icon(Icons.calendar_month, size: 16),
              label: Text(tr('In AdlosCal öffnen', 'Open in AdlosCal'), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
              onPressed: () async {
                String? pBase64 = taskData['photoBase64']?.toString() ?? taskData['photo_base64']?.toString() ?? taskData['image']?.toString() ?? taskData['photo']?.toString();
                if ((pBase64 == null || pBase64.isEmpty) && effectivePhotoUrl.isNotEmpty) {
                  try {
                    String cleanPath = effectivePhotoUrl.startsWith('file://') ? effectivePhotoUrl.replaceFirst('file://', '') : effectivePhotoUrl;
                    if (!kIsWeb && cleanPath.startsWith('/') && File(cleanPath).existsSync()) {
                      final raw = await File(cleanPath).readAsBytes();
                      final decrypted = (effectiveRoomKey.isNotEmpty) ? EncryptionHelper.decryptBytes(raw, effectiveRoomKey) : raw;
                      pBase64 = base64Encode(decrypted);
                    }
                  } catch (e) {
                    debugPrint("Fehler beim Extrahieren von photoBase64 in TaskCardWidget: $e");
                  }
                }
                final pBase64Param = (pBase64 != null && pBase64.isNotEmpty) ? '&photoBase64=${Uri.encodeComponent(pBase64)}' : '';
                final durParam = '&durationMode=${Uri.encodeComponent(durationMode)}&durationMinutes=${durationMinutes ?? ''}&endTime=${Uri.encodeComponent(endTime)}&isAllDay=$isAllDay&recurrence=${Uri.encodeComponent(recurrence)}&recurrenceEndDate=${Uri.encodeComponent(recurrenceEndDate)}';
                final taskIdParam = (taskData['id'] != null && taskData['id'].toString().isNotEmpty) ? '&id=${Uri.encodeComponent(taskData['id'].toString())}' : '';
                final dueParam = (due.isNotEmpty) ? '&due=${Uri.encodeComponent(due)}' : '';
                final String uriStr = 'adloscal://add_task?title=${Uri.encodeComponent(title)}&date=${Uri.encodeComponent(date)}&time=${Uri.encodeComponent(time)}&persons=${Uri.encodeComponent(assignedTo.join(','))}&fileUrl=${Uri.encodeComponent(effectivePhotoUrl)}&roomKey=${Uri.encodeComponent(effectiveRoomKey)}&roomId=${Uri.encodeComponent(roomId ?? '')}$pBase64Param$durParam$taskIdParam$dueParam';
                final uri = Uri.parse(uriStr);
                try {
                  final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
                  if (!launched) {
                    Clipboard.setData(ClipboardData(text: uriStr));
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text(tr('AdlosCal Link in Zwischenablage kopiert', 'AdlosCal link copied to clipboard'))),
                      );
                    }
                  }
                } catch (_) {
                  Clipboard.setData(ClipboardData(text: uriStr));
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(tr('AdlosCal Link in Zwischenablage kopiert', 'AdlosCal link copied to clipboard'))),
                    );
                  }
                }
              },
            ),
          ),
        ],
      ),
    );
  }
}

// --- GROUP INVITE CARD WIDGET ---
