import 'dart:convert';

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
import 'package:shift_study/domain/work_session_projection.dart';
import 'package:shift_study/platform/widget_snapshot.dart';
import 'package:shift_study/presentation/app_theme.dart';
import 'package:shift_study/presentation/screens/schedule_pages.dart';
import 'package:shift_study/presentation/widgets/schedule_event_tile.dart';

void main() {
  testWidgets(
    'one saved week agrees across Today, Calendar, Work and widget data',
    (tester) async {
      final db = ScheduleDatabase.forTesting(NativeDatabase.memory());
      final container = ProviderContainer(
        overrides: [scheduleDatabaseProvider.overrideWith((ref) => db)],
      );
      addTearDown(db.close);
      addTearDown(container.dispose);
      final schedule = ScheduleRepository(db);
      final sessions = WorkSessionRepository(db);
      final now = DateTime.utc(2034, 3, 23, 10);
      final day = CivilDate.fromDateTime(now);
      EventInterval slot(int start, int end) =>
          EventInterval.sameDay(startMinute: start, endMinute: end);
      ScheduleItem item(
        String id,
        List<EventInterval> slots, {
        ScheduleKind kind = ScheduleKind.work,
        int offset = 0,
        bool off = false,
        WeeklyRecurrence? repeat,
      }) => ScheduleItem(
        id: id,
        title: 'Synthetic $id',
        kind: kind,
        startDate: day.addDays(offset),
        timeZoneId: 'UTC',
        intervals: slots,
        isDayOff: off,
        recurrence: repeat,
        deadlineType: kind == ScheduleKind.deadline
            ? DeadlineType.assignment
            : null,
      );
      final done = item('done', [slot(240, 360)]);
      final fixture = [
        item('night', [
          EventInterval.overnight(startMinute: 1320, endMinute: 120),
        ], offset: -1),
        done,
        item('split', [slot(480, 660), slot(800, 890)]),
        for (final id in ['east', 'west']) item(id, [slot(900, 960)]),
        item('off', [], offset: 1, off: true),
        item(
          'lab',
          [slot(1030, 1140)],
          kind: ScheduleKind.classSession,
          offset: -7,
          repeat: WeeklyRecurrence(
            weekdays: {day.weekday},
            until: day.addDays(7),
          ),
        ),
        item('due', [], kind: ScheduleKind.deadline),
        item('plan', [slot(1170, 1200)], kind: ScheduleKind.personal),
      ];
      for (final entry in fixture) {
        await schedule.save(entry);
      }
      final started = await sessions.startScheduled(
        done,
        day,
        startedAt: DateTime.utc(2034, 3, 23, 4),
      );
      await sessions.pause(started.id, pausedAt: DateTime.utc(2034, 3, 23, 5));
      await sessions.resume(
        started.id,
        resumedAt: DateTime.utc(2034, 3, 23, 5, 10),
      );
      await sessions.finishScheduledOccurrence(
        done,
        day,
        finishedAt: DateTime.utc(2034, 3, 23, 6),
      );

      final saved = await schedule.getItems();
      final recorded = await sessions.getAll();
      final queries = container.read(scheduleQueriesProvider);
      final today = queries.forDay(saved, day);
      final week = queries.forWeek(saved, day.addDays(1 - day.weekday));
      final snapshot = WidgetSnapshot.forSchedule(
        items: saved,
        queries: queries,
        now: now,
        workSessions: recorded,
        overtimeAdjustments: await WorkOvertimeRepository(db).getAll(),
      );
      final data = jsonDecode(
        snapshot.encode(deviceTimeZoneId: 'UTC'),
      ) as Map<String, dynamic>;
      List<Map<String, dynamic>> rows(String name) =>
          (data[name] as List).cast<Map<String, dynamic>>();
      final todayIds = [
        'night',
        'done',
        'split',
        'east',
        'west',
        'lab',
        'due',
        'plan',
      ];
      expect(today.map((o) => o.item.id), unorderedEquals(todayIds));
      expect(week.map((o) => o.item.id), unorderedEquals([...todayIds, 'off']));
      for (final (section, events) in [('today', today), ('week', week)]) {
        final entries = rows(section);
        expect(entries, hasLength(events.length));
        for (final occurrence in events) {
          final id = occurrence.item.id;
          final row = entries.singleWhere(
            (r) =>
                r['id'] == id && r['localDate'] == occurrence.date.toString(),
          );
          expect(row['isCompleted'], id == 'done');
          expect(row['isDayOff'], id == 'off');
          expect(row['intervals'], [
            for (final slot in queries.resolveOccurrence(occurrence).intervals)
              {
                'startEpochMillis': slot.start.millisecondsSinceEpoch,
                'endEpochMillis': slot.end.millisecondsSinceEpoch,
              },
          ]);
          if (occurrence.item.kind == ScheduleKind.work) {
            final actual =
                WorkOccurrenceHoursProjection.actualMinutesForOccurrence(
                  item: occurrence.item,
                  occurrenceDate: occurrence.date,
                  sessions: recorded,
                  now: now,
                );
            expect(actual, id == 'done' ? 110 : null);
            expect(row['actualWork']?['actualMinutes'], actual);
          }
        }
      }
      expect(
        rows('today').singleWhere((r) => r['id'] == 'night')['localDate'],
        '2034-03-22',
      );
      expect(
        rows('today').singleWhere((r) => r['id'] == 'split')['intervals'],
        hasLength(2),
      );
      expect(rows('upcoming').where((r) => r['id'] == 'done'), isEmpty);
      expect(
        rows('upcoming')
            .where((r) => r['id'] == 'lab')
            .map((r) => r['localDate']),
        ['2034-03-23', '2034-03-30'],
      );
      expect(snapshot.workSummary.actualTrackedMinutes, 110);
      expect(data['nextAllDayByFilter']['deadline']['id'], 'due');

      // Real pages subscribe to the same in-memory repository. Use a tall
      // viewport to materialize every lazy tile for identity comparisons.
      await tester.binding.setSurfaceSize(const Size(411, 3000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      Future<void> show(Widget page) async {
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: AppTheme.light(),
              home: Scaffold(body: page),
            ),
          ),
        );
        // Today has a live status animation. Wait for provider data and
        // entry transitions without waiting for that animation to stop.
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
      }

      Iterable<ScheduleEventTile> tiles() =>
          tester.widgetList<ScheduleEventTile>(find.byType(ScheduleEventTile));
      await show(
        TodayPage(
          selectedDay: day,
          clock: () => now,
          onSelectedDateChanged: (_) {},
        ),
      );
      expect(tiles().map((t) => t.item.id), unorderedEquals(todayIds));
      for (final row in rows('today')) {
        final tile = tester.widget<ScheduleEventTile>(
          find.byKey(ValueKey("${row['id']}|${row['localDate']}")),
        );
        expect(tile.item.id, row['id']);
        expect(tile.statusLabel == 'Completed', row['isCompleted']);
      }
      await show(WeekPage(focusDate: day, onFocusDateChanged: (_) {}));
      await tester.tap(find.text('Month'));
      await tester.pumpAndSettle();
      expect(tiles().map((t) => t.item.id), unorderedEquals(todayIds));
      await show(WorkPage(clock: () => now));
      expect(find.text('Synthetic split'), findsOneWidget);
      expect((await sessions.getAll()).single.id, started.id);
      expect(
        (await schedule.getItems()).map((e) => e.id),
        unorderedEquals(fixture.map((e) => e.id)),
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(Duration.zero);
      expect(tester.takeException(), isNull);
    },
  );
}
