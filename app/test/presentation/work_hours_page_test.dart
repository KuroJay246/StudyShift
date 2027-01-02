import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/application/dependencies.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/data/schedule_repository.dart';
import 'package:shift_study/data/work_session_repository.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/domain/work_overtime.dart';
import 'package:shift_study/presentation/screens/work_hours_page.dart';

void main() {
  testWidgets('double day shows the base equivalent separately from extra time', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const MaterialApp(
      home: WorkHoursPage(
        shiftTitle: 'Store cover',
        date: CivilDate(2031, 3, 4),
        rosteredMinutes: 480,
        extraMinutes: 60,
        totalMinutes: null,
        estimatedMinutes: 540,
        doubleDay: true,
        trainingMinutes: 0,
        dailySummary: WorkHoursSummary(
          scheduledMinutes: 480,
          overtimeMinutes: 60,
          regularMinutes: 480,
          premiumEligibleMinutes: 60,
          standardDayMinutes: 480,
        ),
      ),
    ));
    expect(find.text('Double day · 8h × 2'), findsOneWidget);
    expect(find.text('16h'), findsOneWidget);
    expect(find.text('9h'), findsNWidgets(2));
    expect(find.text('Normal-pay equivalent, excluding extra time'), findsOneWidget);
    expect(find.text('Time-and-a-half hours'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('work hours stack measured values at 320dp and double text', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: const WorkHoursPage(
          shiftTitle: 'Store cover',
          date: CivilDate(2031, 3, 4),
          rosteredMinutes: 450,
          extraMinutes: 60,
          totalMinutes: null,
          estimatedMinutes: 510,
          trainingMinutes: 215,
          dailySummary: null,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.text('8h 30m')).dy,
      greaterThanOrEqualTo(
        tester.getBottomLeft(find.text('Estimated hours worked')).dy,
      ),
    );
    expect(find.text('Total actual hours worked'), findsNothing);
    await tester.scrollUntilVisible(find.text('Training hours'), 180);
    expect(
      tester.getTopLeft(find.text('3h 35m')).dy,
      greaterThanOrEqualTo(
        tester.getBottomLeft(find.text('Training hours')).dy,
      ),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'standard preview identifies tracked gap work without logged extra',
    (tester) async {
      final db = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      const date = CivilDate(2035, 4, 3);
      final shift = ScheduleItem(
        id: 'synthetic-workshop',
        kind: ScheduleKind.work,
        title: 'Workshop',
        employerName: 'Example Works',
        startDate: date,
        timeZoneId: 'UTC',
        intervals: [
          EventInterval.sameDay(startMinute: 480, endMinute: 660),
          EventInterval.sameDay(startMinute: 810, endMinute: 990),
        ],
      );
      await ScheduleRepository(db).save(shift);
      final work = WorkSessionRepository(db);
      await work.startScheduled(
        shift,
        date,
        startedAt: DateTime.utc(2035, 4, 3, 8),
      );
      final end = DateTime.utc(2035, 4, 3, 16, 30);
      await work.finishScheduledOccurrence(shift, date, finishedAt: end);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [scheduleDatabaseProvider.overrideWithValue(db)],
          child: MaterialApp(
            home: WorkHoursPage(
              trackedItemId: shift.id,
              clock: () => end,
              shiftTitle: shift.title,
              date: date,
              rosteredMinutes: 360,
              extraMinutes: 0,
              totalMinutes: 510,
              trainingMinutes: 0,
              dailySummary: WorkHoursSummary.fromMinutes(
                scheduledMinutes: 510,
                overtimeMinutes: 0,
                standardDayMinutes: 480,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Total actual hours worked'), findsOneWidget);
      expect(find.text('Worked outside roster'), findsOneWidget);
      expect(find.text('2h 30m'), findsOneWidget);
      expect(find.text('Credit from logged extra'), findsOneWidget);
      expect(find.text('8h 30m'), findsNWidgets(2));
      expect(find.text('30m'), findsOneWidget);
      expect(
        find.textContaining('already includes 2h 30m outside'),
        findsOneWidget,
      );
      expect(find.textContaining('20 minutes or more'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('work hours page remains readable in landscape at large text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(854, 393);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(1.75)),
        child: const MaterialApp(
          home: WorkHoursPage(
            shiftTitle: 'Synthetic ramp shift',
            date: CivilDate(2026, 11, 24),
            rosteredMinutes: 420,
            extraMinutes: 180,
            totalMinutes: 600,
            trainingMinutes: 420,
            dailySummary: WorkHoursSummary(
              scheduledMinutes: 420,
              overtimeMinutes: 180,
              regularMinutes: 480,
              premiumEligibleMinutes: 120,
              standardDayMinutes: 480,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Work hours'), findsOneWidget);
    expect(find.text('Hours breakdown'), findsOneWidget);
    expect(find.text('Logged extra'), findsOneWidget);
    expect(find.text('Total actual hours worked'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Daily credit preview for this employer'),
      260,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Daily credit preview for this employer'), findsOneWidget);
    expect(find.text('Regular hours'), findsOneWidget);
    expect(find.text('Additional hours credited'), findsOneWidget);
    expect(find.text('Total credited working hours'), findsOneWidget);
    expect(find.text('Standard-rate top-up'), findsOneWidget);
    expect(find.text('Time-and-a-half hours'), findsOneWidget);
    expect(find.text('Reported hours'), findsNothing);
    await tester.scrollUntilVisible(
      find.text('Training (separate)'),
      260,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('Training (separate)'), findsOneWidget);
    expect(find.text('Shown separately from shift hours.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('zero training does not add an empty training section', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: WorkHoursPage(
          shiftTitle: 'Synthetic shift',
          date: CivilDate(2026, 11, 24),
          rosteredMinutes: 420,
          extraMinutes: 0,
          totalMinutes: 420,
          trainingMinutes: 0,
          dailySummary: null,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Rostered hours'), findsOneWidget);
    expect(find.text('Logged extra'), findsOneWidget);
    expect(find.text('Total actual hours worked'), findsOneWidget);
    expect(find.text('Training (separate)'), findsNothing);
    expect(find.text('Training hours'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('work hours page names premium hours using the saved rate', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: WorkHoursPage(
          shiftTitle: 'Synthetic shift',
          date: CivilDate(2026, 11, 24),
          rosteredMinutes: 480,
          extraMinutes: 60,
          totalMinutes: 540,
          trainingMinutes: 0,
          overtimeMultiplier: 2,
          dailySummary: WorkHoursSummary(
            scheduledMinutes: 480,
            overtimeMinutes: 60,
            regularMinutes: 480,
            premiumEligibleMinutes: 60,
            standardDayMinutes: 480,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Premium hours (2×)'),
      240,
      scrollable: find.byType(Scrollable).first,
    );

    expect(find.text('Premium hours (2×)'), findsOneWidget);
    expect(find.text('Time-and-a-half hours'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
