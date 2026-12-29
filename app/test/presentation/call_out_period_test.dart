import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/application/dependencies.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/data/schedule_repository.dart';
import 'package:shift_study/data/work_overtime_repository.dart';
import 'package:shift_study/data/work_session_repository.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/presentation/app_theme.dart';
import 'package:shift_study/presentation/screens/schedule_pages.dart';

void main() {
  for (final mode in ['pending', 'completed', 'tracked']) {
    final tracked = mode == 'tracked';
    final scenario = tracked
        ? '14:00–23:00 tracked includes the five logged extra hours'
        : '14:00–18:00 plus five logged extra hours';
    testWidgets('Work call-out totals ($mode): $scenario', (tester) async {
      final db = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      const day = CivilDate(2026, 11, 23);
      final callOut = ScheduleItem(
        id: 'synthetic-call-out',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.callOut,
        title: 'Synthetic call-out',
        startDate: day,
        timeZoneId: 'America/Barbados',
        intervals: [
          EventInterval.sameDay(startMinute: 14 * 60, endMinute: 18 * 60),
        ],
      );
      await ScheduleRepository(db).save(callOut);
      final overtime = WorkOvertimeRepository(db);
      if (tracked) {
        final sessions = WorkSessionRepository(db);
        // Barbados is UTC-4. The local finish falls on the next UTC day.
        await sessions.startScheduled(
          callOut,
          day,
          startedAt: DateTime.utc(2026, 11, 23, 18),
        );
        await sessions.finishScheduledOccurrence(
          callOut,
          day,
          finishedAt: DateTime.utc(2026, 11, 24, 3),
        );
      } else if (mode == 'completed') {
        await overtime.completeOccurrence(callOut, day);
      }
      await overtime.setForOccurrence(callOut, day, 5 * 60);

      final container = ProviderContainer(
        overrides: [scheduleDatabaseProvider.overrideWith((ref) => db)],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(
              body: WorkPage(clock: () => DateTime.utc(2026, 11, 24, 12)),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      if (mode == 'pending') {
        expect(find.text('5h extra awaiting confirmation'), findsOneWidget);
        await tester.tap(find.text('Overtime'));
        await tester.pumpAndSettle();
        expect(find.textContaining('Estimated: 9h at 1.5\u00d7'), findsOneWidget);
        await tester.tap(find.text('Hours worked').first);
        await tester.pumpAndSettle();
        expect(find.text('Call-out hours worked'), findsNothing);
        expect(find.text('Unconfirmed extra hours'), findsOneWidget);
        return;
      }
      await tester.tap(find.text('Hours worked').first);
      await tester.pumpAndSettle();

      for (final label in [
        'Hours worked',
        'Call-out hours worked',
        'Call-out at 1.5×',
      ]) {
        final row = find.byKey(ValueKey('work-summary-row-$label'));
        expect(
          find.descendant(of: row, matching: find.text('9h')),
          findsOneWidget,
          reason: label,
        );
      }
      expect(find.text('14h'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}
