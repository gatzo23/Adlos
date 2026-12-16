import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:adlos/core/services/time_tracking_service.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('defaults to enabled and toggles cleanly', () async {
    expect(await TimeTrackingService.isEnabled(), isTrue);
    await TimeTrackingService.setEnabled(false);
    expect(await TimeTrackingService.isEnabled(), isFalse);
  });

  test('auto-switches site and applies standard break on stop', () async {
    final t0 = DateTime(2026, 12, 16, 8, 0);
    final res1 = await TimeTrackingService.startShift(
      roomId: 'room_a',
      roomName: 'Baustelle Nord',
      now: t0,
    );
    expect(res1.switchedFrom, isNull);
    expect(res1.active.roomId, 'room_a');

    // Switch to Baustelle Süd at 10:30 (2.5h)
    final t1 = t0.add(const Duration(minutes: 150));
    final res2 = await TimeTrackingService.startShift(
      roomId: 'room_b',
      roomName: 'Baustelle Süd',
      now: t1,
    );
    expect(res2.switchedFrom, isNotNull);
    expect(res2.switchedFrom!.roomName, 'Baustelle Nord');
    expect(res2.switchedFrom!.netHours, 2.5);

    // Stop at 17:00 (6.5h gross) with 30m standard break -> 6.0h net
    final t2 = t1.add(const Duration(minutes: 390));
    final completed = await TimeTrackingService.stopShift(
      standardBreakMinutes: 30,
      note: 'Dachstuhl',
      now: t2,
    );
    expect(completed, isNotNull);
    expect(completed!.standardBreak, isTrue);
    expect(completed.breakMinutes, 30);
    expect(completed.netHours, 6.0);
    expect(completed.arbzgWarning, isEmpty);

    final monthShifts = await TimeTrackingService.getMonthShifts('2026-12');
    expect(monthShifts.length, 2);
  });
}
