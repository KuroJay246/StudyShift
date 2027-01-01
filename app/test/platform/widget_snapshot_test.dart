import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/application/schedule_queries.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/domain/schedule_engine.dart';
import 'package:shift_study/domain/work_overtime.dart';
import 'package:shift_study/domain/work_session.dart';
import 'package:shift_study/platform/widget_snapshot.dart';
import 'package:shift_study/platform/widget_snapshot_publisher.dart';
import 'package:shift_study/platform/widget_snapshot_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('app.shiftstudy/widget_snapshot');

  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null),
  );

  test('Plans stay distinct from future split roster and tracked time', () {
    final day = CivilDate(2030, 1, 2);
    final snapshot = WidgetSnapshot.forSchedule(
      queries: ScheduleQueries(const ScheduleEngine()),
      now: DateTime(2030, 1, 2, 7),
      items: [
        ScheduleItem(
          id: 'split', title: 'Shift', kind: ScheduleKind.work,
          workCategory: WorkCategory.shift, startDate: day, timeZoneId: 'UTC',
          intervals: [
            EventInterval.sameDay(startMinute: 480, endMinute: 600),
            EventInterval.sameDay(startMinute: 720, endMinute: 780),
          ],
        ),
        ScheduleItem(
          id: 'plan', title: 'Plan', kind: ScheduleKind.personal,
          startDate: day, timeZoneId: 'UTC',
          intervals: [EventInterval.sameDay(startMinute: 840, endMinute: 900)],
        ),
      ],
    );
    final payload = jsonDecode(snapshot.encode());
    expect(payload['nextByFilter']['personal']['id'], 'plan');
    expect(payload['nextByFilter']['all']['id'], 'split');
    expect(snapshot.monthDays.whereType<WidgetMonthDay>()
        .singleWhere((cell) => cell.date == day).countForFilter('personal'), 1);
    expect(payload['workSummary']['scheduledMinutes'], 180);
    expect(payload['workSummary']['actualTrackedMinutes'], 0);
    expect(payload['workSummary']['recordedMinutes'], 0);
  });

  test('snapshot preserves overnight interval dates and upcoming identity', () {
    final day = CivilDate(2026, 11, 5);
    final shift = ScheduleItem(
      id: 'synthetic-shift',
      kind: ScheduleKind.work,
      title: 'Ramp duty',
      startDate: day,
      intervals: [
        EventInterval.overnight(startMinute: 22 * 60 + 30, endMinute: 6 * 60),
      ],
      code: 'SIM',
      location: 'Test location',
      timeZoneId: 'America/Barbados',
    );
    final queries = ScheduleQueries(const ScheduleEngine());
    final now = DateTime(2026, 11, 5, 12);
    final snapshot = WidgetSnapshot.forSchedule(
      items: [shift],
      queries: queries,
      now: now,
    );

    final json = jsonDecode(snapshot.encode()) as Map<String, dynamic>;
    expect(json['schemaVersion'], 8);
    expect(json['localDate'], '2026-11-05');
    expect(json['today'], hasLength(1));
    expect(json['next']['id'], 'synthetic-shift');
    expect(json['next']['timeZoneId'], 'America/Barbados');
    expect(json['upcoming'], hasLength(1));
    expect(json['upcoming'][0]['localDate'], '2026-11-05');
    expect(json['throughDate'], '2026-12-05');
    expect(
      json['today'][0]['intervals'][0]['endEpochMillis'],
      DateTime.utc(2026, 11, 6, 10).millisecondsSinceEpoch,
    );
  });

  test(
    'open session dates preserve paused carryover without personal details',
    () {
      final day = CivilDate(2033, 2, 10);
      final now = DateTime.utc(2033, 2, 10, 8);
      WorkSession standalone(String id, int date) => WorkSession(
        id: id,
        occurrenceDate: day.addDays(date - 10),
        title: 'Private fixture',
        category: WorkCategory.shift,
        intervals: [
          WorkSessionInterval(
            startedAt: DateTime.utc(2033, 2, date, 7),
            endedAt: DateTime.utc(2033, 2, date, 7, 0, 25),
          ),
        ],
      );
      final snapshot = WidgetSnapshot.forSchedule(
        items: const [],
        queries: ScheduleQueries(const ScheduleEngine()),
        now: now,
        workSessions: [standalone('first', 9), standalone('second', 10)],
      );
      final data = jsonDecode(snapshot.encode()) as Map<String, dynamic>;
      expect(data['openSessionDates'], {'0': '2033-02-09', '1': '2033-02-10'});
      final rows = data['actualWorkSessions'] as List;
      expect(rows.first, {
        'state': 'paused',
        'unscheduled': true,
        'actualMinutes': 0,
      });
      expect(data['today'], isEmpty);
      expect(snapshot.encode(), isNot(contains('Private fixture')));
    },
  );

  test('midnight refresh retains open work without moving its occurrence', () {
    final yesterday = CivilDate(2026, 11, 1); // Sunday
    final now = DateTime.utc(2026, 11, 2, 0, 30);
    final stopped = DateTime.utc(2026, 11, 2, 0, 10);
    Map<String, dynamic> refresh({
      required bool linked,
      required String state,
      int rosterEnd = 0,
    }) {
      final shift = ScheduleItem(
        id: 'synthetic-late',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.shift,
        title: 'Late shift',
        startDate: yesterday,
        intervals: [
          EventInterval.overnight(startMinute: 22 * 60, endMinute: rosterEnd),
        ],
      );
      final session = WorkSession(
        id: 'synthetic-open',
        scheduleItemId: linked ? shift.id : null,
        occurrenceDate: yesterday,
        title: 'Private session title',
        category: WorkCategory.shift,
        intervals: [
          WorkSessionInterval(
            startedAt: DateTime.utc(2026, 11, 1, 23),
            endedAt: state == 'active' ? null : stopped,
          ),
        ],
        completedAt: state == 'completed' ? stopped : null,
      );
      final snapshot = WidgetSnapshot.forSchedule(
        items: [if (linked) shift],
        queries: ScheduleQueries(const ScheduleEngine()),
        now: now,
        workSessions: [session],
      );
      return jsonDecode(snapshot.encode()) as Map<String, dynamic>;
    }

    for (final state in ['active', 'paused']) {
      for (final linked in [true, false]) {
        final data = refresh(linked: linked, state: state);
        final rows = data['today'] as List;
        final sessions = data['actualWorkSessions'] as List;
        expect(data['upcoming'], isEmpty);
        expect(data['week'], isEmpty);
        expect(data['workSummary']['actualTrackedMinutes'], 0);
        if (linked) {
          expect(rows, hasLength(1));
          expect(rows.single['id'], 'synthetic-late');
          expect(rows.single['localDate'], '2026-11-01');
        } else {
          expect(rows, isEmpty);
          expect(sessions, hasLength(1));
        }
        final actual = linked ? rows.single['actualWork'] : sessions.single;
        expect(actual, {
          'state': state,
          'unscheduled': !linked,
          'actualMinutes': state == 'active' ? 90 : 70,
        });
      }
    }
    for (final linked in [true, false]) {
      final finished = refresh(linked: linked, state: 'completed');
      expect(finished['today'], isEmpty);
      expect(finished['actualWorkSessions'], isEmpty);
    }
    final overnight = refresh(linked: true, state: 'active', rosterEnd: 60);
    expect(overnight['today'], hasLength(1));
  });

  test(
    'split roster refresh keeps open tracking separate from worked totals',
    () {
      const day = CivilDate(2026, 11, 2);
      final split = ScheduleItem(
        id: 'synthetic-split',
        kind: ScheduleKind.work,
        title: 'Split shift',
        startDate: day,
        timeZoneId: 'UTC',
        intervals: [
          EventInterval.sameDay(startMinute: 8 * 60, endMinute: 11 * 60),
          EventInterval.sameDay(startMinute: 13 * 60, endMinute: 16 * 60),
        ],
      );
      final completed = ScheduleItem(
        id: 'synthetic-done',
        kind: ScheduleKind.work,
        title: 'Earlier shift',
        startDate: day,
        timeZoneId: 'UTC',
        intervals: [
          EventInterval.sameDay(startMinute: 6 * 60, endMinute: 7 * 60),
        ],
        isCompleted: true,
      );
      final start = DateTime.utc(2026, 11, 2, 8);
      final paused = WorkSession(
        id: 'synthetic-open',
        scheduleItemId: split.id,
        occurrenceDate: day,
        title: split.title,
        category: WorkCategory.shift,
        intervals: [
          WorkSessionInterval(
            startedAt: start,
            endedAt: DateTime.utc(2026, 11, 2, 10),
          ),
        ],
      );
      WidgetWorkSummary refresh(
        DateTime now, {
        WorkSession? session,
        bool includeCompleted = false,
      }) => WidgetSnapshot.forSchedule(
        items: [split, if (includeCompleted) completed],
        queries: ScheduleQueries(const ScheduleEngine()),
        now: now,
        workSessions: [?session],
      ).workSummary;

      final secondBlock = DateTime.utc(2026, 11, 2, 14);
      // Without a tracker, keep the existing in-progress roster estimate.
      expect(refresh(secondBlock).recordedMinutes, 240);
      for (final now in [
        DateTime.utc(2026, 11, 2, 12, 59),
        secondBlock,
        DateTime.utc(2026, 11, 2, 16),
      ]) {
        final summary = refresh(now, session: paused);
        expect(summary.actualTrackedMinutes, 120);
        expect(summary.recordedMinutes, 0, reason: 'Still paused at $now');
        expect(summary.workedShiftCount, 0);
      }

      final resumed = paused.copyWith(
        intervals: [
          ...paused.intervals,
          WorkSessionInterval(startedAt: DateTime.utc(2026, 11, 2, 13, 30)),
        ],
      );
      final mixed = refresh(
        secondBlock,
        session: resumed,
        includeCompleted: true,
      );
      expect(mixed.actualTrackedMinutes, 150);
      expect(mixed.workedShiftCount, 1);
      expect(mixed.recordedMinutes, 60);
      expect(mixed.actualAdditionalMinutes, 0);
    },
  );

  test('week agenda retains unscheduled history without creating shifts', () {
    WorkSession session(String id, int day, int hour) {
      final end = DateTime.utc(2027, 1, day, hour + 1);
      return WorkSession(
        id: id,
        occurrenceDate: CivilDate(2027, 1, day),
        title: 'Private title',
        employerName: 'Private employer',
        category: WorkCategory.shift,
        intervals: [
          WorkSessionInterval(
            startedAt: DateTime.utc(2027, 1, day, hour),
            endedAt: end,
          ),
        ],
        completedAt: end,
      );
    }

    final snapshot = WidgetSnapshot.forSchedule(
      items: const [],
      queries: ScheduleQueries(const ScheduleEngine()),
      now: DateTime.utc(2027, 1, 5, 8),
      workSessions: [
        session('previous-sunday', 3, 10),
        session('first', 4, 10),
        session('second', 4, 12),
      ],
    );
    final data = jsonDecode(snapshot.encode()) as Map<String, dynamic>;
    final week = data['week'] as List;
    expect(week.map((row) => row['id']), unorderedEquals(['first', 'second']));
    for (final row in week) {
      expect(row['localDate'], '2027-01-04');
      expect(row['kind'], 'work');
      expect(row['title'], 'Unscheduled work');
      expect(row['intervals'], isEmpty);
      expect(row['actualWork']['unscheduled'], isTrue);
      expect(row['actualWork']['state'], 'completed');
    }
    expect(snapshot.encode(), isNot(contains('Private')));
    expect(data['workSummary']['unscheduledActualMinutes'], 120);
    expect(data['workSummary']['workedShiftCount'], 0);
    expect(data['today'], isEmpty);
    expect(data['upcoming'], isEmpty);
    expect(data['next'], isNull);
    expect(data['actualWorkSessions'], isEmpty);
  });

  test(
    'week widget projection includes the full local Monday to Sunday range',
    () {
      final monday = CivilDate(2026, 12, 7);
      final mondayShift = ScheduleItem(
        id: 'synthetic-week-monday',
        kind: ScheduleKind.work,
        title: 'Monday shift',
        startDate: monday,
        intervals: [
          EventInterval.sameDay(startMinute: 8 * 60, endMinute: 16 * 60),
        ],
        timeZoneId: 'America/Barbados',
      );
      final completedTuesday = ScheduleItem(
        id: 'synthetic-week-completed',
        kind: ScheduleKind.work,
        title: 'Completed Tuesday',
        startDate: monday.addDays(1),
        intervals: [
          EventInterval.sameDay(startMinute: 8 * 60, endMinute: 16 * 60),
        ],
        isCompleted: true,
        timeZoneId: 'America/Barbados',
      );
      final sundayClass = ScheduleItem(
        id: 'synthetic-week-sunday',
        kind: ScheduleKind.classSession,
        title: 'Sunday class',
        startDate: monday.addDays(6),
        intervals: [
          EventInterval.sameDay(startMinute: 9 * 60, endMinute: 10 * 60),
        ],
        timeZoneId: 'America/Barbados',
      );
      final snapshot = WidgetSnapshot.forSchedule(
        items: [mondayShift, completedTuesday, sundayClass],
        queries: ScheduleQueries(const ScheduleEngine()),
        now: DateTime(2026, 12, 9, 12),
      );

      final json = jsonDecode(snapshot.encode()) as Map<String, dynamic>;
      final weekEvents = json['week'] as List;

      expect(weekEvents.map((event) => event['localDate']), [
        '2026-12-07',
        '2026-12-08',
        '2026-12-13',
      ]);
      expect(weekEvents.map((event) => event['id']), [
        mondayShift.id,
        completedTuesday.id,
        sundayClass.id,
      ]);
      expect(weekEvents.map((event) => event['isCompleted']), [
        false,
        true,
        false,
      ]);
      expect((json['upcoming'] as List).map((event) => event['id']), [
        sundayClass.id,
      ]);
    },
  );

  test(
    'call-out appears in agenda and work widgets without overtime credit',
    () {
      final day = CivilDate(2026, 11, 5);
      final callOut = ScheduleItem(
        id: 'synthetic-call-out-widget',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.callOut,
        title: 'Extra work session',
        startDate: day,
        intervals: [
          EventInterval.sameDay(startMinute: 10 * 60, endMinute: 14 * 60),
        ],
        timeZoneId: 'America/Barbados',
      );
      final snapshot = WidgetSnapshot.forSchedule(
        items: [callOut],
        queries: ScheduleQueries(const ScheduleEngine()),
        now: DateTime(2026, 11, 5, 8),
      );

      final json = jsonDecode(snapshot.encode()) as Map<String, dynamic>;
      final byFilter = json['nextByFilter'] as Map<String, dynamic>;
      final summary = json['workSummary'] as Map<String, dynamic>;
      final monthDays = json['monthDays'] as List<dynamic>;
      final todayCell = monthDays.whereType<Map>().singleWhere(
        (cell) => cell['date'] == day.toString(),
      );

      expect((json['today'] as List), hasLength(1));
      expect((json['today'] as List).single['workCategory'], 'callOut');
      expect((byFilter['work'] as Map)['id'], callOut.id);
      expect((json['upcoming'] as List).single['id'], callOut.id);
      expect(todayCell['eventCounts'], {'work': 1});
      expect(summary['regularMinutes'], 0);
      expect(summary['actualAdditionalMinutes'], 0);
      expect(summary['creditedAdditionalMinutes'], 0);
      expect(summary['premiumEligibleMinutes'], 0);
    },
  );

  test('month projection spans the month and marks only scheduled dates', () {
    final today = CivilDate(2026, 3, 1); // Sunday; a six-row month grid.
    final sundayShift = ScheduleItem(
      id: 'synthetic-sunday-shift',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.shift,
      title: 'Morning shift',
      startDate: today,
      intervals: [
        EventInterval.sameDay(startMinute: 8 * 60, endMinute: 14 * 60),
      ],
    );
    final monthEndClass = ScheduleItem(
      id: 'synthetic-month-end-class',
      kind: ScheduleKind.classSession,
      title: 'Lab',
      startDate: CivilDate(2026, 3, 31),
      intervals: [
        EventInterval.sameDay(startMinute: 9 * 60, endMinute: 10 * 60),
      ],
    );
    final snapshot = WidgetSnapshot.forSchedule(
      items: [sundayShift, monthEndClass],
      queries: ScheduleQueries(const ScheduleEngine()),
      now: DateTime(2026, 3, 1, 7),
    );
    final json = jsonDecode(snapshot.encode()) as Map<String, dynamic>;
    final days = json['monthDays'] as List;

    expect(json['month'], '2026-03');
    expect(days, hasLength(42));
    expect(days.take(6), everyElement(isNull));
    expect(days[6], {
      'date': '2026-03-01',
      'eventCounts': {'work': 1},
      'eventCount': 1,
      'isToday': true,
    });
    expect(days[36], {
      'date': '2026-03-31',
      'eventCounts': {'classSession': 1},
      'eventCount': 1,
      'isToday': false,
    });
    expect(days.last, isNull);
  });

  test('widget rollover: keep Sunday carryover out of Monday totals', () {
    const sunday = CivilDate(2027, 1, 31);
    final overnight = ScheduleItem(
      id: 'previous-week',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.shift,
      title: 'Overnight shift',
      startDate: sunday,
      intervals: [
        EventInterval.overnight(startMinute: 22 * 60, endMinute: 2 * 60),
      ],
      isCompleted: true,
    );
    final monday = ScheduleItem(
      id: 'this-week',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.shift,
      title: 'Morning shift',
      startDate: sunday.addDays(1),
      intervals: [
        EventInterval.sameDay(startMinute: 8 * 60, endMinute: 11 * 60),
      ],
      isCompleted: true,
    );
    final snapshot = WidgetSnapshot.forSchedule(
      items: [overnight, monday],
      queries: ScheduleQueries(const ScheduleEngine()),
      now: DateTime.utc(2027, 2, 1, 12),
    );

    // The timeline still has both rows. Only Monday started this week.
    expect(snapshot.today.map((row) => row.item.id), contains(overnight.id));
    expect(
      snapshot.week.map((row) => row.occurrence.item.id),
      unorderedEquals([overnight.id, monday.id]),
    );
    expect(snapshot.workSummary.recordedMinutes, 180);
    expect(snapshot.workSummary.workedShiftCount, 1);
  });

  test('weekly work widget projection reuses WorkHoursSummary rules', () {
    final monday = CivilDate(2026, 11, 2);
    final completedShift = ScheduleItem(
      id: 'synthetic-completed-shift',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.shift,
      title: 'Example employer PM',
      employerName: 'Example employer',
      startDate: monday,
      intervals: [
        EventInterval.sameDay(startMinute: 8 * 60, endMinute: 14 * 60),
      ],
      isCompleted: true,
    );
    final overtime = WorkOvertimeAdjustment(
      shiftItemId: completedShift.id,
      occurrenceDate: monday,
      minutes: 3 * 60,
      isCompleted: true,
    );
    final training = ScheduleItem(
      id: 'synthetic-training',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.training,
      title: 'Training',
      startDate: monday.addDays(1),
      intervals: [
        EventInterval.sameDay(startMinute: 8 * 60, endMinute: 16 * 60),
      ],
      isCompleted: true,
    );
    final snapshot = WidgetSnapshot.forSchedule(
      items: [completedShift, training],
      queries: ScheduleQueries(const ScheduleEngine()),
      now: DateTime(2026, 11, 4, 12),
      overtimeAdjustments: [overtime],
      overtimeThresholdForItem: (item) =>
          item.employerName == null ? null : 8 * 60,
    );
    final json = jsonDecode(snapshot.encode()) as Map<String, dynamic>;
    final summary = json['workSummary'] as Map<String, dynamic>;

    expect(summary['period'], 'This week');
    expect(summary['regularMinutes'], 6 * 60);
    expect(summary['recordedMinutes'], 9 * 60);
    expect(summary['actualAdditionalMinutes'], 3 * 60);
    expect(summary['creditedAdditionalMinutes'], 3 * 60);
    expect(summary['standardRateTopUpMinutes'], 2 * 60);
    expect(summary['premiumEligibleMinutes'], 1 * 60);
    expect(summary['workedShiftCount'], 1);
    expect(summary['creditedTotalMinutes'], 9 * 60);
  });

  test(
    'work and daily widget projections include actual sessions separately',
    () {
      final day = CivilDate(2026, 11, 2);
      final shift = ScheduleItem(
        id: 'synthetic-session-shift',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.shift,
        title: 'Synthetic shift',
        startDate: day,
        intervals: [
          EventInterval.sameDay(startMinute: 8 * 60, endMinute: 16 * 60),
        ],
      );
      final linkedSession = WorkSession(
        id: 'synthetic-linked-session',
        scheduleItemId: shift.id,
        occurrenceDate: day,
        title: shift.title,
        category: WorkCategory.shift,
        intervals: [
          WorkSessionInterval(
            startedAt: DateTime.utc(2026, 11, 2, 8),
            endedAt: DateTime.utc(2026, 11, 2, 17),
          ),
        ],
        completedAt: DateTime.utc(2026, 11, 2, 17),
      );
      final unscheduledSession = WorkSession(
        id: 'synthetic-unscheduled-session',
        occurrenceDate: day,
        title: 'Private unscheduled title',
        category: WorkCategory.shift,
        intervals: [
          WorkSessionInterval(
            startedAt: DateTime.utc(2026, 11, 2, 17),
            endedAt: DateTime.utc(2026, 11, 2, 18),
          ),
        ],
        completedAt: DateTime.utc(2026, 11, 2, 18),
      );
      final snapshot = WidgetSnapshot.forSchedule(
        items: [shift],
        queries: ScheduleQueries(const ScheduleEngine()),
        now: DateTime(2026, 11, 2, 19),
        overtimeAdjustments: [
          WorkOvertimeAdjustment(
            shiftItemId: shift.id,
            occurrenceDate: day,
            minutes: 30,
            isCompleted: true,
          ),
        ],
        workSessions: [linkedSession, unscheduledSession],
      );
      final json = jsonDecode(snapshot.encode()) as Map<String, dynamic>;
      final summary = json['workSummary'] as Map<String, dynamic>;

      expect(summary['regularMinutes'], 8 * 60);
      expect(summary['actualAdditionalMinutes'], 30);
      expect(summary['creditedAdditionalMinutes'], 60);
      expect(summary['creditedTotalMinutes'], 9 * 60);
      expect(summary['actualTrackedMinutes'], 10 * 60);
      expect(summary['unscheduledActualMinutes'], 60);
      final todayEvent = (json['today'] as List).single as Map<String, dynamic>;
      expect(todayEvent['actualWork']['actualMinutes'], 9 * 60);
      expect(todayEvent['actualWork']['state'], 'completed');
      final actualSessions = json['actualWorkSessions'] as List;
      expect(actualSessions, hasLength(2));
      expect(
        actualSessions.any(
          (entry) => (entry as Map<String, dynamic>).containsKey('title'),
        ),
        isFalse,
      );
    },
  );

  test(
    'snapshot removes an early-completed shift from active widget content',
    () {
      final day = CivilDate(2026, 11, 5);
      final shift = ScheduleItem(
        id: 'synthetic-early-finish',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.shift,
        title: 'Example PM shift',
        startDate: day,
        intervals: [
          EventInterval.sameDay(startMinute: 8 * 60, endMinute: 16 * 60),
        ],
      );
      final completion = WorkOvertimeAdjustment(
        shiftItemId: shift.id,
        occurrenceDate: day,
        minutes: 0,
        isCompleted: true,
      );
      final laterShift = ScheduleItem(
        id: 'synthetic-later-shift',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.shift,
        title: 'Later PM shift',
        startDate: day,
        intervals: [
          EventInterval.sameDay(startMinute: 13 * 60, endMinute: 17 * 60),
        ],
      );

      final json = jsonDecode(
        WidgetSnapshot.forSchedule(
          items: [shift, laterShift],
          queries: ScheduleQueries(const ScheduleEngine()),
          now: DateTime(2026, 11, 5, 12),
          overtimeAdjustments: [completion],
        ).encode(),
      ) as Map<String, dynamic>;

      final todayEvents = json['today'] as List;
      expect(
        todayEvents.firstWhere(
          (event) => event['id'] == shift.id,
        )['isCompleted'],
        isTrue,
      );
      expect((json['upcoming'] as List).map((event) => event['id']), [
        laterShift.id,
      ]);
      expect((json['next'] as Map)['id'], laterShift.id);
      final nextByFilter = json['nextByFilter'] as Map<String, dynamic>;
      expect((nextByFilter['work'] as Map)['id'], laterShift.id);

      // The session stream can update before the overtime stream.
      final finish = DateTime(2026, 11, 5, 11).toUtc();
      final sessionOnly = WidgetSnapshot.forSchedule(
        items: [shift, laterShift],
        queries: ScheduleQueries(const ScheduleEngine()),
        now: DateTime(2026, 11, 5, 12),
        workSessions: [
          WorkSession(
            id: 'linked-finished',
            scheduleItemId: shift.id,
            occurrenceDate: day,
            title: shift.title,
            category: WorkCategory.shift,
            intervals: [
              WorkSessionInterval(
                startedAt: DateTime(2026, 11, 5, 8).toUtc(),
                endedAt: finish,
              ),
            ],
            completedAt: finish,
          ),
        ],
      );
      final payload = jsonDecode(sessionOnly.encode()) as Map<String, dynamic>;
      expect(payload['next']['id'], laterShift.id);
      expect(payload['nextByFilter']['work']['id'], laterShift.id);
      expect((payload['upcoming'] as List).single['id'], laterShift.id);
      expect((payload['today'] as List).first['isCompleted'], isTrue);
    },
  );

  test('work summary stops accruing after early completion and keeps rostered hours', () {
    final day = CivilDate(2026, 11, 5);
    final shift = ScheduleItem(
      id: 'synthetic-frozen-early-finish',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.shift,
      title: 'Synthetic early finish',
      startDate: day,
      timeZoneId: 'America/Halifax',
      intervals: [
        EventInterval.sameDay(startMinute: 8 * 60, endMinute: 16 * 60),
      ],
    );
    final completion = WorkOvertimeAdjustment(
      shiftItemId: shift.id,
      occurrenceDate: day,
      minutes: 0,
      isCompleted: true,
      completedAt: DateTime(2026, 11, 5, 12).toUtc(),
    );
    final snapshot = WidgetSnapshot.forSchedule(
      items: [shift],
      queries: ScheduleQueries(const ScheduleEngine()),
      now: DateTime(2026, 11, 5, 14),
      overtimeAdjustments: [completion],
    );
    final summary =
        (jsonDecode(snapshot.encode()) as Map)['workSummary'] as Map;

    expect(summary['recordedMinutes'], 8 * 60);
    expect(summary['regularMinutes'], 8 * 60);
    expect(summary['workedShiftCount'], 1);
  });

  test(
    'completed split shift during its break is not the next widget event',
    () {
      final day = CivilDate(2026, 11, 5);
      final completedSplitShift = ScheduleItem(
        id: 'synthetic-completed-split-shift',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.shift,
        title: 'Completed split shift',
        startDate: day,
        intervals: [
          EventInterval.sameDay(startMinute: 8 * 60, endMinute: 11 * 60),
          EventInterval.sameDay(startMinute: 13 * 60, endMinute: 17 * 60),
        ],
      );
      final laterWork = ScheduleItem(
        id: 'synthetic-later-work',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.training,
        title: 'Later training',
        startDate: day,
        intervals: [
          EventInterval.sameDay(startMinute: 14 * 60, endMinute: 16 * 60),
        ],
      );
      final completion = WorkOvertimeAdjustment(
        shiftItemId: completedSplitShift.id,
        occurrenceDate: day,
        minutes: 0,
        isCompleted: true,
      );

      final json = jsonDecode(
        WidgetSnapshot.forSchedule(
          items: [completedSplitShift, laterWork],
          queries: ScheduleQueries(const ScheduleEngine()),
          now: DateTime(2026, 11, 5, 12),
          overtimeAdjustments: [completion],
        ).encode(),
      ) as Map<String, dynamic>;

      expect((json['next'] as Map)['id'], laterWork.id);
      final completed = (json['week'] as List).singleWhere(
        (event) => event['id'] == completedSplitShift.id,
      );
      expect(completed['isCompleted'], isTrue);
      expect(completed['intervals'], hasLength(2));
      final nextByFilter = json['nextByFilter'] as Map<String, dynamic>;
      expect((nextByFilter['all'] as Map)['id'], laterWork.id);
      expect((nextByFilter['work'] as Map)['id'], laterWork.id);
      expect((json['upcoming'] as List).map((event) => event['id']), [
        laterWork.id,
      ]);
    },
  );

  test('weekly work widget keeps empty and unconfirmed records separate', () {
    final monday = CivilDate(2026, 11, 2);
    final unconfirmedShift = ScheduleItem(
      id: 'synthetic-unconfirmed-shift',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.shift,
      title: 'Unconfirmed shift',
      startDate: monday,
      intervals: [
        EventInterval.sameDay(startMinute: 8 * 60, endMinute: 16 * 60),
      ],
    );
    final overtime = WorkOvertimeAdjustment(
      shiftItemId: unconfirmedShift.id,
      occurrenceDate: monday,
      minutes: 60,
    );
    final snapshot = WidgetSnapshot.forSchedule(
      items: [unconfirmedShift],
      queries: ScheduleQueries(const ScheduleEngine()),
      now: DateTime(2026, 11, 4, 12),
      overtimeAdjustments: [overtime],
    );
    final summary =
        (jsonDecode(snapshot.encode()) as Map)['workSummary'] as Map;

    expect(summary['recordedMinutes'], 0);
    expect(summary['actualAdditionalMinutes'], 0);
    expect(summary['workedShiftCount'], 0);
  });

  test(
    'snapshot labels future recurrence dates for native widget rollover',
    () {
      final day = CivilDate(2026, 11, 5);
      final classEntry = ScheduleItem(
        id: 'synthetic-weekly-class',
        kind: ScheduleKind.classSession,
        title: 'Weekly lab',
        startDate: day,
        intervals: [
          EventInterval.sameDay(startMinute: 10 * 60, endMinute: 11 * 60),
        ],
        recurrence: WeeklyRecurrence(
          weekdays: {DateTime.saturday},
          until: CivilDate(2026, 11, 14),
        ),
      );
      final snapshot = WidgetSnapshot.forSchedule(
        items: [classEntry],
        queries: ScheduleQueries(const ScheduleEngine()),
        now: DateTime(2026, 11, 5, 9),
      );

      final json = jsonDecode(snapshot.encode()) as Map<String, dynamic>;
      expect(json['today'], isEmpty);
      expect((json['upcoming'] as List).map((entry) => entry['localDate']), [
        '2026-11-07',
        '2026-11-14',
      ]);
    },
  );

  test(
    'snapshot keeps the next event by widget filter beyond its 30-day window',
    () {
      final today = CivilDate(2026, 11, 5);
      ScheduleItem timedEvent({
        required String id,
        required ScheduleKind kind,
        required int daysAhead,
      }) => ScheduleItem(
        id: id,
        kind: kind,
        title: id,
        startDate: today.addDays(daysAhead),
        intervals: [
          EventInterval.sameDay(startMinute: 9 * 60, endMinute: 10 * 60),
        ],
      );
      final snapshot = WidgetSnapshot.forSchedule(
        items: [
          timedEvent(
            id: 'far-personal',
            kind: ScheduleKind.personal,
            daysAhead: 35,
          ),
          timedEvent(id: 'far-work', kind: ScheduleKind.work, daysAhead: 40),
          timedEvent(
            id: 'far-class',
            kind: ScheduleKind.classSession,
            daysAhead: 45,
          ),
        ],
        queries: ScheduleQueries(const ScheduleEngine()),
        now: DateTime(2026, 11, 5, 8),
      );

      final json = jsonDecode(snapshot.encode()) as Map<String, dynamic>;
      final filteredNext = json['nextByFilter'] as Map<String, dynamic>;
      expect(json['upcoming'], isEmpty);
      expect((json['next'] as Map)['id'], 'far-personal');
      expect((filteredNext['all'] as Map)['id'], 'far-personal');
      expect((filteredNext['work'] as Map)['id'], 'far-work');
      expect((filteredNext['study'] as Map)['id'], 'far-class');
    },
  );

  test('widget rollover: completed deadline cannot mask a later one', () {
    const today = CivilDate(2027, 2, 1);
    ScheduleItem deadline(String id, int offset, bool done) => ScheduleItem(
      id: id,
      kind: ScheduleKind.deadline,
      deadlineType: DeadlineType.assignment,
      title: 'Assignment',
      startDate: today.addDays(offset),
      intervals: const [],
      isCompleted: done,
    );
    final snapshot = WidgetSnapshot.forSchedule(
      items: [deadline('done', 0, true), deadline('open', 40, false)],
      queries: ScheduleQueries(const ScheduleEngine()),
      now: DateTime.utc(2027, 2, 1, 12),
    );
    final json = jsonDecode(snapshot.encode()) as Map<String, dynamic>;
    expect(json['upcoming'], isEmpty);
    expect(json['nextAllDayByFilter']['deadline']['id'], 'open');
  });

  test('snapshot exposes the next date-only deadline beyond 30 days', () {
    final today = CivilDate(2026, 11, 5);
    final assignment = ScheduleItem(
      id: 'synthetic-far-assignment',
      kind: ScheduleKind.deadline,
      deadlineType: DeadlineType.assignment,
      title: 'Long-range project submission',
      startDate: today.addDays(45),
      intervals: const [],
    );
    final snapshot = WidgetSnapshot.forSchedule(
      items: [assignment],
      queries: ScheduleQueries(const ScheduleEngine()),
      now: DateTime(2026, 11, 5, 8),
    );

    final json = jsonDecode(snapshot.encode()) as Map<String, dynamic>;
    final filtered = json['nextAllDayByFilter'] as Map<String, dynamic>;
    expect(json['upcoming'], isEmpty);
    expect(filtered['deadline']['id'], assignment.id);
    expect(filtered['deadline']['localDate'], '2026-12-20');
    expect(filtered['deadline']['intervals'], isEmpty);
  });

  test('snapshot separates next classes from upcoming deadlines', () {
    final today = CivilDate(2026, 11, 5);
    ScheduleItem event({
      required String id,
      required ScheduleKind kind,
      required int startMinute,
    }) => ScheduleItem(
      id: id,
      kind: kind,
      title: id,
      startDate: today.addDays(1),
      intervals: [
        EventInterval.sameDay(
          startMinute: startMinute,
          endMinute: startMinute + 60,
        ),
      ],
    );
    final snapshot = WidgetSnapshot.forSchedule(
      items: [
        event(
          id: 'class',
          kind: ScheduleKind.classSession,
          startMinute: 11 * 60,
        ),
        event(id: 'deadline', kind: ScheduleKind.deadline, startMinute: 9 * 60),
        event(id: 'shift', kind: ScheduleKind.work, startMinute: 8 * 60),
      ],
      queries: ScheduleQueries(const ScheduleEngine()),
      now: DateTime(2026, 11, 5, 8),
    );

    final nextByFilter = jsonDecode(snapshot.encode())['nextByFilter'] as Map;
    expect(nextByFilter['class']['id'], 'class');
    expect(nextByFilter['deadline']['id'], 'deadline');
  });

  test('oversized current day declares incomplete coverage without false totals', () {
    final snapshot = WidgetSnapshot.forSchedule(
      items: const [],
      queries: ScheduleQueries(const ScheduleEngine()),
      now: DateTime(2030, 1, 2),
    );
    final data = jsonDecode(snapshot.encode(maxCodeUnits: 180, deviceTimeZoneId: 'UTC'));
    expect(data['coverageIncomplete'], true);
    expect(data['deviceTimeZoneId'], 'UTC');
    expect(data['today'], isNull);
  });

  test('5000 distinct events retain their identities when launcher coverage is exceeded', () {
    final day = CivilDate(2030, 1, 2);
    final items = [
      for (var i = 0; i < 5000; i++)
        ScheduleItem(
          id: 'dense-$i',
          title: 'Synthetic class $i',
          kind: ScheduleKind.classSession,
          timeZoneId: 'UTC',
          startDate: day,
          intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 600)],
        ),
    ];
    final projection = WidgetSnapshot.forSchedule(
      items: items, queries: ScheduleQueries(const ScheduleEngine()), now: DateTime(2030, 1, 2, 8),
    );
    final encoded = projection.encode(maxCodeUnits: WidgetSnapshotStore.maxCodeUnits, deviceTimeZoneId: 'UTC');
    expect(encoded.length, lessThanOrEqualTo(WidgetSnapshotStore.maxCodeUnits));
    expect(jsonDecode(encoded)['coverageIncomplete'], isTrue);
    expect(items.map((item) => item.id).toSet().length, 5000);
    expect((projection.toJsonMap()['today'] as List).length, 5000);
  });

  test('reset retires reads reserved before native cleanup', () async {
    final store = WidgetSnapshotStore(channel: channel);
    final generation = store.reserveGeneration();
    store.invalidatePending();
    expect(store.superseded(generation), isTrue);
    await store.save('{}', generation: generation);
  });

  test(
    'dense widget schedules publish complete days within Android limit',
    () async {
      final day = CivilDate(2096, 3, 5);
      final items = [
        for (var offset = 0; offset <= 30; offset++)
          for (var slot = 0; slot < 8; slot++)
            ScheduleItem(
              id: 'entry-$offset-$slot',
              kind: ScheduleKind.classSession,
              title: 'Synthetic workshop $slot',
              timeZoneId: 'UTC',
              startDate: day.addDays(offset),
              intervals: [
                EventInterval.sameDay(
                  startMinute: 480 + slot * 60,
                  endMinute: 540 + slot * 60,
                ),
              ],
            ),
      ];
      late String saved;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            saved = call.arguments as String;
            if (saved.length > 64000) {
              throw PlatformException(code: 'invalid_snapshot');
            }
            return true;
          });
      final publisher = WidgetSnapshotPublisher(
        queries: ScheduleQueries(const ScheduleEngine()),
        store: WidgetSnapshotStore(channel: channel),
      );
      await publisher.publish(items, DateTime.utc(2096, 3, 5, 7));
      final snapshot = jsonDecode(saved) as Map;
      final through = DateTime.parse('${snapshot['throughDate']}T00:00:00Z');
      final days = through.difference(DateTime.utc(2096, 3, 5)).inDays + 1;
      expect(days, greaterThanOrEqualTo(8 - day.weekday));
      expect(snapshot['today'], hasLength(8));
      expect(snapshot['week'], hasLength((8 - day.weekday) * 8));
      expect(snapshot['nextByFilter']['class']['id'], 'entry-0-0');
      final agenda = snapshot['upcoming'] as List;
      expect(
        agenda.map((row) => row['id']),
        unorderedEquals([
          for (var offset = 0; offset < days; offset++)
            for (var slot = 0; slot < 8; slot++) 'entry-$offset-$slot',
        ]),
      );
    },
  );

  test(
    'widget retry recovers once and never replaces a newer snapshot',
    () async {
      final calls = <String>[];
      final store = WidgetSnapshotStore(channel: channel);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call.arguments as String);
            if (calls.length == 1 || calls.length == 3) {
              throw PlatformException(code: 'widget_refresh_failed');
            }
            return true;
          });
      final first = store.save('first');
      // A newer read that fails before save cannot cancel this retry.
      store.reserveGeneration();
      await first;
      expect(calls, ['first', 'first']);
      await Future.wait([store.save('older'), store.save('latest')]);
      expect(calls, ['first', 'first', 'older', 'latest']);
    },
  );

  test('persistent widget write failures stop after one retry', () async {
    var writes = 0;
    final store = WidgetSnapshotStore(channel: channel);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          writes++;
          throw PlatformException(code: 'snapshot_write_failed');
        });
    await expectLater(
      store.save('{}'),
      throwsA(
        isA<PlatformException>().having(
          (e) => e.code,
          'code',
          'snapshot_write_failed',
        ),
      ),
    );
    expect(writes, 2);
    await expectLater(
      store.save('x' * 64001),
      throwsA(
        isA<PlatformException>().having(
          (e) => e.code,
          'code',
          'invalid_snapshot',
        ),
      ),
    );
    expect(writes, 2, reason: 'Never send a partial current day.');
  });

  test('snapshot store reports native persistence failure', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => false);
    await expectLater(
      WidgetSnapshotStore(channel: channel).save('{}'),
      throwsA(isA<PlatformException>()),
    );
  });

  test(
    'snapshot exposes unresolved wall times instead of inventing instants',
    () {
      final day = CivilDate(2026, 11, 1);
      final item = ScheduleItem(
        id: 'ambiguous-class',
        kind: ScheduleKind.classSession,
        title: 'Synthetic repeated-hour class',
        startDate: day,
        timeZoneId: 'America/New_York',
        intervals: [EventInterval.sameDay(startMinute: 90, endMinute: 150)],
      );
      final snapshot = WidgetSnapshot.forSchedule(
        items: [item],
        queries: ScheduleQueries(const ScheduleEngine()),
        now: DateTime(2026, 11, 1, 12),
      );

      final json = jsonDecode(snapshot.encode()) as Map<String, dynamic>;
      expect(json['today'].single['intervals'], isEmpty);
      expect(json['today'].single['timeIssues'], ['ambiguousStart']);
      expect(json['next'], isNull);
    },
  );

  test(
    'publisher uses the shared query service and writes its snapshot',
    () async {
      String? savedJson;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            expect(call.method, 'saveSnapshot');
            savedJson = call.arguments as String;
            return true;
          });
      final day = CivilDate(2026, 11, 5);
      final classEntry = ScheduleItem(
        id: 'synthetic-class',
        kind: ScheduleKind.classSession,
        title: 'Discrete Mathematics',
        startDate: day,
        intervals: [
          EventInterval.sameDay(startMinute: 9 * 60, endMinute: 10 * 60),
        ],
        code: 'MATH-SIM',
      );
      final publisher = WidgetSnapshotPublisher(
        queries: ScheduleQueries(const ScheduleEngine()),
        store: WidgetSnapshotStore(channel: channel),
      );

      await publisher.publish([classEntry], DateTime(2026, 11, 5, 8));

      final json = jsonDecode(savedJson!) as Map<String, dynamic>;
      expect(json['today'].single['id'], 'synthetic-class');
      expect(json['next']['kind'], 'classSession');
    },
  );
}
