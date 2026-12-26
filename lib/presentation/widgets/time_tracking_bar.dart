import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:open_filex/open_filex.dart';

import '../../core/l10n/app_localizations.dart';
import '../../core/services/time_tracking_service.dart';
import '../../core/services/work_lockscreen_service.dart';
import '../../core/theme/app_theme.dart';

class TimeTrackingBar extends StatefulWidget {
  final String roomId;
  final String roomName;
  final String employeeName;
  final bool isGroupCreator;
  final void Function(String commandText) onSendTimeEvent;
  final void Function(String commandText) onSendCommand;
  final Future<void> Function()? onCompleteOrder;

  const TimeTrackingBar({
    super.key,
    required this.roomId,
    required this.roomName,
    required this.employeeName,
    this.isGroupCreator = false,
    required this.onSendTimeEvent,
    required this.onSendCommand,
    this.onCompleteOrder,
  });

  @override
  State<TimeTrackingBar> createState() => _TimeTrackingBarState();
}

class _TimeTrackingBarState extends State<TimeTrackingBar> {
  ActiveWorkShift? _activeShift;
  Timer? _tickTimer;

  @override
  void initState() {
    super.initState();
    _loadState();
    TimeTrackingService.revision.addListener(_loadState);
    _tickTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted && _activeShift != null) {
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    TimeTrackingService.revision.removeListener(_loadState);
    _tickTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadState() async {
    final shift = await TimeTrackingService.getActiveShift();
    if (mounted) {
      setState(() => _activeShift = shift);
    }
  }

  Future<void> _handleStart() async {
    final res = await TimeTrackingService.startShift(
      roomId: widget.roomId,
      roomName: widget.roomName,
    );
    widget.onSendTimeEvent('/time start');
    WorkLockscreenService.syncActiveShiftNotification();
    if (!mounted) return;
    if (res.switchedFrom != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr(
              'Baustelle gewechselt: ${res.switchedFrom!.roomName} beendet (${res.switchedFrom!.netHours.toStringAsFixed(2).replaceAll('.', ',')} h), ${widget.roomName} gestartet.',
              'Switched site: ${res.switchedFrom!.roomName} stopped (${res.switchedFrom!.netHours.toStringAsFixed(2)} h), ${widget.roomName} started.',
            ),
          ),
        ),
      );
    }
  }

  Future<void> _handleCompleteOrder() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: Row(
          children: [
            const Icon(Icons.check_circle_outline_rounded, color: Color(0xFF10B981)),
            const SizedBox(width: 8),
            Text(tr('Auftrag schließen', 'Close order')),
          ],
        ),
        content: Text(
          tr(
            'Auftrag ist abgeschlossen, der Auftrag wird geschlossen.',
            'Order is completed, the order will be closed.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx, false),
            child: Text(tr('Abbrechen', 'Cancel')),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFF10B981)),
            onPressed: () => Navigator.pop(dialogCtx, true),
            child: Text(tr('Schließen', 'Close')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    // Stop any running shift in this room first so no open shift remains.
    if (_activeShift != null && _activeShift!.roomId == widget.roomId) {
      await TimeTrackingService.stopShift(note: 'Auftrag abgeschlossen');
      WorkLockscreenService.syncActiveShiftNotification();
    }

    widget.onSendTimeEvent('/complete');
    if (widget.onCompleteOrder != null) {
      await widget.onCompleteOrder!();
    }
  }

  Future<void> _handlePause() async {
    await TimeTrackingService.pauseShift();
    widget.onSendTimeEvent('/time pause');
    WorkLockscreenService.syncActiveShiftNotification();
  }

  Future<void> _handleResume() async {
    await TimeTrackingService.resumeShift();
    widget.onSendTimeEvent('/time resume');
    WorkLockscreenService.syncActiveShiftNotification();
  }

  Future<void> _handleStop() async {
    final active = _activeShift;
    if (active == null) return;
    final now = DateTime.now();
    final recordedBreak = active.currentBreakMinutes(now);
    final grossMin = now.difference(active.startTime).inMinutes;

    // Suggest standard break if employee didn't clock a pause during the shift.
    int suggestedStdBreak = 0;
    if (recordedBreak == 0) {
      if (grossMin >= 9 * 60) {
        suggestedStdBreak = 45;
      } else if (grossMin >= 6 * 60) {
        suggestedStdBreak = 30;
      }
    }

    int selectedStdBreak = suggestedStdBreak;
    final noteController = TextEditingController();

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) {
        final ac = dialogCtx.adlosColors;
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            final effectiveBreak = recordedBreak > 0 ? recordedBreak : selectedStdBreak;
            final previewNet = (grossMin - effectiveBreak).clamp(0, 24 * 60);
            return AlertDialog(
              title: Row(
                children: [
                  const Icon(Icons.stop_circle_outlined, color: Colors.redAccent),
                  const SizedBox(width: 8),
                  Text(tr('Feierabend buchen', 'Clock out')),
                ],
              ),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${widget.roomName} · ${TimeTrackingService.formatClockHm(active.startTime)}–${TimeTrackingService.formatClockHm(now)}',
                      style: TextStyle(fontWeight: FontWeight.bold, color: Theme.of(ctx).colorScheme.onSurface),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      tr(
                        'Netto-Arbeitszeit: ${TimeTrackingService.formatDurationHm(previewNet)} h (Pause: $effectiveBreak min)',
                        'Net work time: ${TimeTrackingService.formatDurationHm(previewNet)} h (Break: $effectiveBreak min)',
                      ),
                      style: TextStyle(fontSize: 13, color: ac.textSecondary),
                    ),
                    if (recordedBreak == 0) ...[
                      const SizedBox(height: 14),
                      Text(
                        tr('Keine Pause gestempelt – Standardpause abziehen?', 'No break clocked – deduct standard break?'),
                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [0, 15, 30, 45, 60].map((mins) {
                          final selected = selectedStdBreak == mins;
                          return ChoiceChip(
                            label: Text(mins == 0 ? tr('Keine', 'None') : '$mins min'),
                            selected: selected,
                            onSelected: (_) => setDialogState(() => selectedStdBreak = mins),
                          );
                        }).toList(),
                      ),
                    ],
                    const SizedBox(height: 14),
                    TextField(
                      controller: noteController,
                      maxLines: 2,
                      decoration: InputDecoration(
                        labelText: tr('Tätigkeit / Notiz (optional)', 'Activity / Note (optional)'),
                        border: const OutlineInputBorder(),
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogCtx, false),
                  child: Text(tr('Abbrechen', 'Cancel')),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(dialogCtx, true),
                  child: Text(tr('Feierabend buchen', 'Confirm clock out')),
                ),
              ],
            );
          },
        );
      },
    );

    if (confirmed != true) {
      noteController.dispose();
      return;
    }

    final note = noteController.text.trim();
    noteController.dispose();

    final stdBreakToApply = recordedBreak == 0 ? selectedStdBreak : 0;
    await TimeTrackingService.stopShift(
      standardBreakMinutes: stdBreakToApply,
      note: note,
      now: now,
    );

    final cmdParts = <String>['/time stop'];
    if (stdBreakToApply > 0) {
      cmdParts.add('pause=$stdBreakToApply');
    }
    if (note.isNotEmpty) {
      cmdParts.add(note);
    }
    widget.onSendTimeEvent(cmdParts.join(' '));
    WorkLockscreenService.syncActiveShiftNotification();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr('Feierabend still gebucht & im Stundenzettel gespeichert.', 'Clock-out logged silently & saved to timesheet.'),
          ),
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final ac = context.adlosColors;
    final active = _activeShift;
    final isHere = active != null && active.roomId == widget.roomId;
    final isElsewhere = active != null && active.roomId != widget.roomId;
    final now = DateTime.now();

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: ac.surfaceAlt,
        border: Border(
          bottom: BorderSide(color: ac.borderSubtle),
        ),
      ),
      child: Row(
        children: [
          Icon(
            isHere
                ? (active.isPaused ? Icons.coffee_rounded : Icons.timer_rounded)
                : Icons.access_time_rounded,
            size: 18,
            color: isHere
                ? (active.isPaused ? Colors.amber : ac.success)
                : ac.accent,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (isHere) ...[
                  Text(
                    active.isPaused
                        ? tr(
                            'Pause läuft (seit ${TimeTrackingService.formatClockHm(active.pauseStarted!)})',
                            'On break (since ${TimeTrackingService.formatClockHm(active.pauseStarted!)})',
                          )
                        : tr(
                            'Aktiv · ${TimeTrackingService.formatDurationHm(active.currentNetMinutes(now))} h (seit ${TimeTrackingService.formatClockHm(active.startTime)})',
                            'Active · ${TimeTrackingService.formatDurationHm(active.currentNetMinutes(now))} h (since ${TimeTrackingService.formatClockHm(active.startTime)})',
                          ),
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: Theme.of(context).colorScheme.onSurface,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ] else if (isElsewhere) ...[
                  Text(
                    tr(
                      'Aktiv in ${active.roomName} · Start wechselt hierher',
                      'Active in ${active.roomName} · Start switches here',
                    ),
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: Colors.amber.shade700,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ] else ...[
                  Text(
                    tr('Arbeitszeiterfassung', 'Work time tracking'),
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: ac.textSecondary,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 6),
          if (!isHere) ...[
            FilledButton.tonalIcon(
              style: FilledButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              ),
              icon: const Icon(Icons.play_arrow_rounded, size: 16),
              label: Text(
                isElsewhere ? tr('Wechseln', 'Switch') : tr('Start', 'Start'),
                style: const TextStyle(fontSize: 12),
              ),
              onPressed: _handleStart,
            ),
            if (widget.onCompleteOrder != null) ...[
              const SizedBox(width: 6),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  foregroundColor: const Color(0xFF10B981),
                  side: const BorderSide(color: Color(0xFF10B981)),
                ),
                icon: const Icon(Icons.check_circle_outline_rounded, size: 15),
                label: Text(tr('Schließen', 'Close'), style: const TextStyle(fontSize: 12)),
                onPressed: _handleCompleteOrder,
              ),
            ],
          ] else ...[
            if (active.isPaused)
              FilledButton.tonalIcon(
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                ),
                icon: const Icon(Icons.play_arrow_rounded, size: 16),
                label: Text(tr('Weiter', 'Resume'), style: const TextStyle(fontSize: 12)),
                onPressed: _handleResume,
              )
            else
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                ),
                icon: const Icon(Icons.coffee_outlined, size: 15),
                label: Text(tr('Pause', 'Break'), style: const TextStyle(fontSize: 12)),
                onPressed: _handlePause,
              ),
            const SizedBox(width: 6),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: Colors.redAccent,
                foregroundColor: Colors.white,
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              ),
              icon: const Icon(Icons.stop_rounded, size: 16),
              label: Text(tr('Ende', 'Stop'), style: const TextStyle(fontSize: 12)),
              onPressed: _handleStop,
            ),
          ],
          const SizedBox(width: 4),
          if (widget.isGroupCreator)
            IconButton(
              visualDensity: VisualDensity.compact,
              icon: Icon(Icons.bar_chart_rounded, size: 20, color: ac.accent),
              tooltip: tr('Heutige Baustellen-Stunden abrufen', 'Fetch today\'s site hours'),
              onPressed: () => widget.onSendCommand('/time heute'),
            ),
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: Icon(Icons.assignment_outlined, size: 20, color: ac.textSecondary),
            tooltip: tr('Mein Monatsnachweis', 'My monthly timesheet'),
            onPressed: () => showMonthlyTimesheetDialog(
              context,
              employeeName: widget.employeeName,
              onRequestServerPdf: (month) => widget.onSendCommand('/time report $month'),
              onRequestSitePdf: widget.isGroupCreator ? (month) => widget.onSendCommand('/time baustelle $month') : null,
            ),
          ),
        ],
      ),
    );
  }
}

/// Shows the employee's personal cross-room monthly timesheet with local CSV export
/// and optional 1-click server Branded PDF requests.
Future<void> showMonthlyTimesheetDialog(
  BuildContext context, {
  required String employeeName,
  void Function(String month)? onRequestServerPdf,
  void Function(String month)? onRequestSitePdf,
}) async {
  DateTime selectedMonth = DateTime(DateTime.now().year, DateTime.now().month, 1);

  String monthKey(DateTime dt) =>
      '${dt.year.toString().padLeft(4, '0')}-${dt.month.toString().padLeft(2, '0')}';

  await showDialog(
    context: context,
    builder: (dialogCtx) {
      return StatefulBuilder(
        builder: (ctx, setDialogState) {
          final ac = ctx.adlosColors;
          final month = monthKey(selectedMonth);
          return AlertDialog(
            title: Row(
              children: [
                Icon(Icons.assignment_outlined, color: ac.accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    tr('Mein Stundenzettel', 'My Timesheet'),
                    style: const TextStyle(fontSize: 18),
                  ),
                ),
              ],
            ),
            content: SizedBox(
              width: 420,
              child: FutureBuilder<List<CompletedWorkShift>>(
                future: TimeTrackingService.getMonthShifts(month),
                builder: (c, snap) {
                  final shifts = snap.data ?? const <CompletedWorkShift>[];
                  final totalNet = shifts.fold<double>(0.0, (acc, s) => acc + s.netHours);
                  final totalBreak = shifts.fold<int>(0, (acc, s) => acc + s.breakMinutes);
                  final perRoom = <String, double>{};
                  for (final s in shifts) {
                    perRoom[s.roomName] = (perRoom[s.roomName] ?? 0.0) + s.netHours;
                  }

                  return SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            IconButton(
                              icon: const Icon(Icons.chevron_left),
                              onPressed: () => setDialogState(() {
                                selectedMonth = DateTime(selectedMonth.year, selectedMonth.month - 1, 1);
                              }),
                            ),
                            Text(
                              month,
                              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                            ),
                            IconButton(
                              icon: const Icon(Icons.chevron_right),
                              onPressed: () => setDialogState(() {
                                selectedMonth = DateTime(selectedMonth.year, selectedMonth.month + 1, 1);
                              }),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: ac.surfaceAlt,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: ac.borderSubtle),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                tr(
                                  'Gesamt: ${totalNet.toStringAsFixed(2).replaceAll('.', ',')} h (${shifts.length} Schichten)',
                                  'Total: ${totalNet.toStringAsFixed(2)} h (${shifts.length} shifts)',
                                ),
                                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                tr('Pausen gesamt: $totalBreak min', 'Total breaks: $totalBreak min'),
                                style: TextStyle(fontSize: 12, color: ac.textSecondary),
                              ),
                              if (perRoom.isNotEmpty) ...[
                                const Divider(height: 16),
                                ...perRoom.entries.map(
                                  (e) => Padding(
                                    padding: const EdgeInsets.symmetric(vertical: 2),
                                    child: Row(
                                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                      children: [
                                        Expanded(child: Text(e.key, style: const TextStyle(fontSize: 12.5))),
                                        Text(
                                          '${e.value.toStringAsFixed(2).replaceAll('.', ',')} h',
                                          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),
                        if (shifts.isEmpty)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            child: Text(
                              tr('Keine lokalen Einträge in diesem Monat.', 'No local entries in this month.'),
                              style: TextStyle(fontSize: 13, color: ac.textSecondary),
                            ),
                          )
                        else
                          ...shifts.reversed.take(20).map((s) {
                            return ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              title: Text(
                                '${s.date} · ${s.roomName}',
                                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                              ),
                              subtitle: Text(
                                '${TimeTrackingService.formatClockHm(s.startTime)}–${TimeTrackingService.formatClockHm(s.endTime)} · Pause ${s.breakMinutes}m${s.standardBreak ? " (Std.)" : ""}${s.note.isNotEmpty ? " · ${s.note}" : ""}',
                                style: TextStyle(fontSize: 11.5, color: ac.textSecondary),
                              ),
                              trailing: Text(
                                '${s.netHours.toStringAsFixed(2).replaceAll('.', ',')} h',
                                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                              ),
                            );
                          }),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            if (onRequestServerPdf != null)
                              FilledButton.icon(
                                icon: const Icon(Icons.picture_as_pdf_outlined, size: 16),
                                label: Text(tr('Monats-PDF vom Server', 'Monthly PDF from server')),
                                onPressed: () {
                                  Navigator.pop(dialogCtx);
                                  onRequestServerPdf(month);
                                },
                              ),
                            if (onRequestSitePdf != null)
                              OutlinedButton.icon(
                                icon: const Icon(Icons.business_outlined, size: 16),
                                label: Text(tr('Baustellen-PDF', 'Site PDF')),
                                onPressed: () {
                                  Navigator.pop(dialogCtx);
                                  onRequestSitePdf(month);
                                },
                              ),
                            if (!kIsWeb && shifts.isNotEmpty)
                              OutlinedButton.icon(
                                icon: const Icon(Icons.table_chart_outlined, size: 16),
                                label: Text(tr('Lokale CSV öffnen', 'Open local CSV')),
                                onPressed: () async {
                                  final file = await TimeTrackingService.exportMonthCsv(
                                    month: month,
                                    employeeName: employeeName,
                                  );
                                  if (file != null) {
                                    await OpenFilex.open(file.path);
                                  }
                                },
                              ),
                          ],
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogCtx),
                child: Text(tr('Schließen', 'Close')),
              ),
            ],
          );
        },
      );
    },
  );
}
