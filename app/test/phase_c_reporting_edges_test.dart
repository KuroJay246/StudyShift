import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/application/dependencies.dart';
import 'package:shift_study/application/schedule_queries.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/data/schedule_repository.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/domain/schedule_engine.dart';
import 'package:shift_study/presentation/app_theme.dart';
import 'package:shift_study/presentation/screens/schedule_pages.dart';

import 'package:shift_study/data/work_session_repository.dart';
import 'package:shift_study/data/work_overtime_repository.dart';
import 'package:shift_study/domain/work_overtime.dart';

const last = CivilDate(2026, 12, 31);
const first = CivilDate(2027, 1, 1);
ScheduleItem duty(
  String id,
  List<EventInterval> blocks, {
  CivilDate day = last,
  WorkCategory kind = WorkCategory.shift,
  bool done = false,
  WeeklyRecurrence? rule,
}) => ScheduleItem(
  id: id,
  kind: ScheduleKind.work,
  workCategory: kind,
  title: id,
  startDate: day,
  intervals: blocks,
  isCompleted: done,
  timeZoneId: 'America/Los_Angeles',
  recurrence: rule,
);

void main() {
  const queries = ScheduleQueries(ScheduleEngine());
  final split = duty('Year end split', [
    EventInterval.sameDay(startMinute: 1080, endMinute: 1200),
    const EventInterval(
      startDayOffset: 1,
      startMinute: 30,
      endDayOffset: 1,
      endMinute: 150,
    ),
  ], done: true);
  final call = duty(
    'Night cover',
    [EventInterval.overnight(startMinute: 1320, endMinute: 60)],
    kind: WorkCategory.callOut,
    done: true,
  );
  final weekly = duty(
    'Weekly exception',
    [EventInterval.sameDay(startMinute: 420, endMinute: 480)],
    day: const CivilDate(2026, 12, 24),
    rule: WeeklyRecurrence(
      weekdays: {DateTime.thursday},
      until: const CivilDate(2027, 1, 7),
      exceptionDates: {last},
    ),
  );
  test(
    'Year-end carryovers keep original zone and skip cancelled recurrence',
    () {
      final rows = queries.forDay([split, call, weekly], first);
      expect(rows.map((e) => e.item.id), unorderedEquals([split.id, call.id]));
      expect(rows.every((e) => e.date == last), isTrue);
      final night = queries.resolveOccurrence(
        rows.firstWhere((e) => e.item.id == call.id),
      );
      expect(night.issues, isEmpty);
      expect(night.intervals.single.start.toUtc(), DateTime.utc(2027, 1, 1, 6));
      expect(night.intervals.single.end.toUtc(), DateTime.utc(2027, 1, 1, 9));
      expect(
        queries
            .forRange([weekly], weekly.startDate, const CivilDate(2027, 1, 7))
            .map((e) => e.date),
        [weekly.startDate, const CivilDate(2027, 1, 7)],
      );
    },
  );
  test('Threshold credits at 20 minutes without changing worked time', () {
    for (final extra in [19, 20, 79, 80]) {
      final hours = WorkHoursSummary.fromMinutes(
        scheduledMinutes: 480,
        overtimeMinutes: extra,
        standardDayMinutes: 480,
      );
      expect(hours.totalMinutes, 480 + extra);
      expect(
        hours.premiumEligibleMinutes,
        {19: 0, 20: 60, 79: 60, 80: 120}[extra],
      );
    }
    expect(
      doubleDayPayMinutes(
        doubleDayBaseMinutes(scheduledMinutes: 480, actualMinutes: 240),
      ),
      480,
    );
  });
  Future<void> open(
    WidgetTester tester,
    Future<void> Function(ScheduleDatabase) seed,
  ) async {
    final db = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(db.close);
          return db;
        }),
      ],
    );
    addTearDown(container.dispose);
    await seed(db);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(
            body: WorkPage(clock: () => DateTime.utc(2027, 1, 9, 16)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  void total(String text) => expect(
    find.descendant(
      of: find.byKey(const ValueKey('work-overview-summary')),
      matching: find.text(text),
    ),
    findsOneWidget,
  );
  Future<void> previous(WidgetTester t) async {
    await t.tap(find.byKey(const ValueKey('work-overview-previous-month')));
    await t.pumpAndSettle();
  }

  testWidgets(
    'Work assigns split, call-out and unrostered night to start year only',
    (t) async {
      await open(t, (db) async {
        for (final item in [weekly, call, split]) {
          await ScheduleRepository(db).save(item);
        }
        final sessions = WorkSessionRepository(db);
        final session = await sessions.startUnscheduled(
          title: 'Independent cover',
          category: WorkCategory.shift,
          occurrenceDate: last,
          startedAt: DateTime.utc(2026, 12, 31, 23, 30),
        );
        await sessions.finish(
          session.id,
          finishedAt: DateTime.utc(2027, 1, 1, 0, 30),
        );
      });
      total('1');
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('work-overview-summary')),
          matching: find.text('0h'),
        ),
        findsNWidgets(2),
      );
      await previous(t);
      total('4');
      total('8h');
    },
  );
  testWidgets(
    'Tracked early and late minutes include linked extra once and count distinct overtime',
    (t) async {
      await open(t, (db) async {
        final shift = duty('Regular assignment', [
          EventInterval.sameDay(startMinute: 480, endMinute: 960),
        ]);
        final sessions = WorkSessionRepository(db);
        await ScheduleRepository(db).save(shift);
        await sessions.startScheduled(
          shift,
          last,
          startedAt: DateTime.utc(2026, 12, 31, 15, 30),
        );
        await sessions.finishScheduledOccurrence(
          shift,
          last,
          finishedAt: DateTime.utc(2027, 1, 1, 0, 30),
        );
        await WorkOvertimeRepository(db).setForOccurrence(shift, last, 60);
        await ScheduleRepository(db).save(
          duty(
            'Separate late assignment',
            [EventInterval.sameDay(startMinute: 1080, endMinute: 1140)],
            kind: WorkCategory.overtime,
            done: true,
          ),
        );
      });
      await previous(t);
      total('10h');
      await t.tap(find.text('Hours worked').first);
      await t.pumpAndSettle();
      for (final row in {
        'Shift hours counted': '9h',
        'Extra time counted': '1h',
        'Rostered total': '8h',
      }.entries) {
        expect(
          find.descendant(
            of: find.byKey(ValueKey('work-summary-row-${row.key}')),
            matching: find.text(row.value),
          ),
          findsOneWidget,
        );
      }
    },
  );

  testWidgets(
    'Pending review opens the chosen recurring shift and returns to Work',
    (t) async {
      final item = duty(
        'Two Mondays',
        [EventInterval.sameDay(startMinute: 540, endMinute: 600)],
        day: const CivilDate(2026, 12, 21),
        rule: WeeklyRecurrence(
          weekdays: {DateTime.monday},
          until: const CivilDate(2026, 12, 28),
        ),
      );
      await open(t, (db) async {
        await ScheduleRepository(db).save(item);
        await WorkOvertimeRepository(db)
            .setForOccurrence(item, const CivilDate(2026, 12, 28), 30);
      });
      await previous(t);
      await t.tap(find.text('30m extra awaiting confirmation'));
      await t.pumpAndSettle();
      final chosen = find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('Two Mondays'),
      );
      expect(chosen, findsOneWidget);
      await t.tap(chosen);
      await t.pumpAndSettle();
      expect(find.text('Shift detail'), findsOneWidget);
      expect(find.textContaining('Dec 28'), findsWidgets);
      expect(find.text('Edit shift'), findsNothing);
      await t.pageBack();
      await t.pumpAndSettle();
      expect(find.text('December 2026'), findsOneWidget);
      expect(find.text('2h rostered awaiting confirmation'), findsOneWidget);
    },
  );

  testWidgets(
    'Still working after rostered finish is not awaiting confirmation',
    (t) async {
      final late = duty('Late finish', [
        EventInterval.sameDay(startMinute: 300, endMinute: 420),
      ], day: const CivilDate(2027, 1, 9));
      await open(t, (db) async {
        await ScheduleRepository(db).save(late);
        await WorkSessionRepository(db).startScheduled(
          late,
          late.startDate,
          startedAt: DateTime.utc(2027, 1, 9, 13),
        );
      });
      total('3h');
    expect(find.text('Working'), findsOneWidget);
    expect(find.text('Upcoming shifts'), findsNothing);
    expect(find.text('Past shifts'), findsNothing);
      expect(
        find.textContaining('rostered awaiting confirmation'),
        findsNothing,
      );
    },
  );

  testWidgets('Early active shift is not also upcoming rostered time', (
    t,
  ) async {
    final early = duty('Early start', [
      EventInterval.sameDay(startMinute: 540, endMinute: 660),
    ], day: const CivilDate(2027, 1, 9));
    await open(t, (db) async {
      await ScheduleRepository(db).save(early);
      await WorkSessionRepository(db).startScheduled(
        early,
        early.startDate,
        startedAt: DateTime.utc(2027, 1, 9, 15),
      );
    });
    total('1h');
    expect(find.text('Working'), findsOneWidget);
    expect(find.text('Upcoming shifts'), findsNothing);
    expect(find.text('Past shifts'), findsNothing);
    await t.tap(find.text('Hours worked').first);
    await t.pumpAndSettle();
    expect(find.text('Upcoming rostered hours'), findsNothing);
  });
}
