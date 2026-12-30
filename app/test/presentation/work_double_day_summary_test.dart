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
import 'package:shift_study/domain/work_overtime.dart';
import 'package:shift_study/presentation/app_theme.dart';
import 'package:shift_study/presentation/screens/schedule_pages.dart';

void main() {
  testWidgets('Double day separates eligible hours from time worked', (
    tester,
  ) async {
    final db = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final repository = ScheduleRepository(db);
    final adjustments = WorkOvertimeRepository(db);
    for (final day in [24, 25, 26, 27]) {
      final date = CivilDate(2026, 12, day);
      final shift = ScheduleItem(
        id: 'synthetic-$day',
        kind: ScheduleKind.work,
        workCategory: day == 26 ? WorkCategory.callOut : WorkCategory.shift,
        title: 'Synthetic $day',
        startDate: date,
        intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 780)],
        isCompleted: day == 24 || day == 26,
      );
      await repository.save(shift);
      if (day == 25) {
        final sessions = WorkSessionRepository(db);
        await sessions.startScheduled(
          shift, date, startedAt: DateTime.utc(2026, 12, 25, 13),
        );
        await sessions.finishScheduledOccurrence(
          shift, date, finishedAt: DateTime.utc(2026, 12, 25, 16),
        );
      }
      if (day != 24) {
        await adjustments.saveSubmissionForOccurrence(
          shift,
          date,
          minutes: day == 26 ? 60 : 0,
          doubleDay: true,
          submissionStatus: WorkOvertimeSubmissionStatus.draft,
        );
      }
    }
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(db.close);
          return db;
        }),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: WorkPage(clock: () => DateTime(2026, 12, 26, 18)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hours worked').first);
    await tester.pumpAndSettle();
    void expectRow(String label, String value) {
      expect(
        find.descendant(
          of: find.byKey(ValueKey('work-summary-row-$label')),
          matching: find.text(value),
        ),
        findsOneWidget,
      );
    }

    // 4h ordinary + 3h actual + 4h call-out + 1h genuine extra.
    expectRow('Hours worked', '12h');
    expectRow('Double day · 2×', '7h');
    expectRow('Double day at regular pay', '14h');
    await tester.tap(find.byType(CloseButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Overtime'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Double day: 3h × 2 = 6h at regular pay'), findsOneWidget);
    expect(find.textContaining('Double day: 4h × 2 = 8h at regular pay'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
