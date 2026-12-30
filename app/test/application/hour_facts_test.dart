import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/application/hour_facts.dart';
import 'package:shift_study/data/preferences_repository.dart';
import 'package:shift_study/domain/hour_evidence.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/domain/work_overtime.dart';
import 'package:shift_study/domain/work_session.dart';

void main() {
  const day = CivilDate(2028, 2, 29);
  const rules = AppPreferences(overtimeThresholdsByEmployer: {'example': 480});
  final now = DateTime.utc(2028, 2, 29, 20);
  ScheduleItem shift(
    String id, {
    WorkCategory category = WorkCategory.shift,
    String? employer = 'Example',
    bool completed = false,
    List<EventInterval>? intervals,
  }) => ScheduleItem(
    id: id,
    kind: ScheduleKind.work,
    workCategory: category,
    title: 'Example shift',
    startDate: day,
    isCompleted: completed,
    employerName: employer,
    intervals:
        intervals ?? [EventInterval.sameDay(startMinute: 480, endMinute: 720)],
  );

  WorkOvertimeAdjustment extra(
    String id,
    int minutes, {
    bool doubleDay = false,
  }) => WorkOvertimeAdjustment(
    shiftItemId: id,
    occurrenceDate: day,
    minutes: minutes,
    doubleDay: doubleDay,
  );

  WorkSession tracked(
    String? itemId, {
    int offset = 0,
    bool finished = true,
    WorkCategory category = WorkCategory.shift,
  }) {
    DateTime at(int hour) => DateTime.utc(2028, 2, 29, hour, offset);
    return WorkSession(
      id: 'session',
      scheduleItemId: itemId,
      occurrenceDate: day,
      title: 'Session',
      category: category,
      intervals: [
        WorkSessionInterval(startedAt: at(8), endedAt: at(12)),
        WorkSessionInterval(startedAt: at(13), endedAt: at(18)),
      ],
      completedAt: finished ? at(18) : null,
    );
  }

  List<HourFact> facts(
    List<ScheduleItem> items, {
    List<WorkSession> sessions = const [],
    List<WorkOvertimeAdjustment> adjustments = const [],
    CivilDate date = day,
    AppPreferences preferences = rules,
  }) => buildHourFacts(
    items: items,
    sessions: sessions,
    adjustments: adjustments,
    preferences: preferences,
    start: date,
    end: date,
    now: now,
  );

  test(
    'A1 empty records and unrelated entries never manufacture worked time',
    () {
      expect(facts([]), isEmpty);
      final row = facts(
        [shift('pending')],
        adjustments: [extra('pending', 30)],
      ).single;
      expect(row.pending, isTrue);
      expect(row.scheduledMinutes, 240);
      expect(row.values, isEmpty);
      expect(row.explanation.join(' '), contains('30m'));
    },
  );

  test(
    'A2 tracked intervals exclude pauses and logged extension only counts once',
    () {
      final row = facts(
        [shift('a')],
        sessions: [tracked('a')],
        adjustments: [extra('a', 300)],
      ).single;
      expect(row.values[(HourCategory.regular, HourUnit.worked)], 540);
      expect(row.explanation.join(' ').toLowerCase(), contains('pause'));
      expect(row.status.toLowerCase(), contains('track'));
      final untracked = facts(
        [shift('a', completed: true)],
        adjustments: [extra('a', 300)],
      ).single;
      expect(untracked.values[(HourCategory.regular, HourUnit.worked)], 540);
      expect(untracked.status.toLowerCase(), contains('estimat'));
    },
  );

  test(
    'F1 call-out extension and double day do not inflate worked minutes',
    () {
      for (final withSession in [true, false]) {
        final row = facts(
          [shift('a', category: WorkCategory.callOut, completed: !withSession)],
          sessions: [
            if (withSession) tracked('a', category: WorkCategory.callOut),
          ],
          adjustments: [extra('a', 300, doubleDay: true)],
        ).single;
        expect(row.values[(HourCategory.callOut, HourUnit.worked)], 540);
        expect(row.values[(HourCategory.doubleDay, HourUnit.base)], 240);
        expect(row.values[(HourCategory.doubleDay, HourUnit.equivalent)], 480);
        expect(
          row.values.containsKey((HourCategory.regular, HourUnit.worked)),
          isFalse,
        );
      }
    },
  );

  test('R6 equal clocks stay separate, split and overnight belong to start day only', () {
    final intervals = [
      EventInterval.sameDay(startMinute: 720, endMinute: 840),
      EventInterval.overnight(startMinute: 1320, endMinute: 60),
    ];
    final items = [
      shift('a', intervals: intervals, completed: true),
      shift('b', intervals: intervals, completed: true, employer: 'Another'),
    ];
    final rows = facts(items, sessions: [tracked(null)]);
    expect(
      rows.map((r) => r.link),
      unorderedEquals([
        occurrenceLink('a', day),
        occurrenceLink('b', day),
        sessionLink('session'),
      ]),
    );
    final independent = rows.singleWhere(
      (r) => r.link == sessionLink('session'),
    );
    expect(independent.scheduledMinutes, 0);
    expect(independent.employer, isEmpty);
    for (final row in rows.where((r) => r.scheduledMinutes > 0)) {
      expect(
        row.employer,
        row.link == occurrenceLink('a', day) ? 'Example' : 'Another',
      );
      expect(row.values[(HourCategory.regular, HourUnit.worked)], 300);
    }
    expect(facts(items, date: day.addDays(1)), isEmpty);
  });

  test(
    'R6 source fingerprints track factual edits, never irrelevant notes',
    () {
      final original = shift('a');
      HourFact row(ScheduleItem item, {int offset = 0}) =>
          facts([item], sessions: [tracked('a', offset: offset)]).single;
      final before = row(original);
      final annotated = row(original.copyWith(notes: 'Private note'));
      expect(annotated.fingerprint, before.fingerprint);
      expect(annotated.explanation.join(' '), isNot(contains('Private')));
      final moved = row(original, offset: 1);
      expect(moved.values, before.values);
      expect(moved.fingerprint, isNot(before.fingerprint));
    },
  );

  test('F1 known daily split is never allocated across assignments', () {
    final a = shift('a', completed: true);
    final adjustment = extra('a', 300);
    final withRule = facts([a], adjustments: [adjustment]).single;
    expect(withRule.values[(HourCategory.overtime, HourUnit.base)], 60);
    expect(withRule.values[(HourCategory.additional, HourUnit.credited)], 240);
    expect(withRule.unavailable, isEmpty);
    final mixed = facts([a, shift('b')], adjustments: [adjustment]);
    expect(
      mixed.first.values.containsKey((HourCategory.overtime, HourUnit.base)),
      isFalse,
    );
    final noRule = facts(
      [a],
      adjustments: [adjustment],
      preferences: const AppPreferences(),
    ).single;
    expect(
      noRule.values.containsKey((HourCategory.overtime, HourUnit.base)),
      isFalse,
    );
    for (final row in [
      noRule,
      mixed.singleWhere((r) => r.link == withRule.link),
    ]) {
      expect(row.unavailable, {
        (HourCategory.overtime, HourUnit.base),
        (HourCategory.additional, HourUnit.credited),
      });
    }
    expect(noRule.fingerprint, isNot(withRule.fingerprint));
    final other = facts(
      [a, shift('b', employer: 'Other')],
      adjustments: [adjustment],
    );
    expect(
      other.singleWhere((r) => r.link == withRule.link).fingerprint,
      withRule.fingerprint,
    );
  });

  test(
    'A2 paused time and standalone overtime stay pending until completion',
    () {
      final paused = facts(
        [shift('a')],
        sessions: [tracked('a', finished: false)],
      ).single;
      expect(paused.status, 'Paused');
      expect(paused.pending, isTrue);
      expect(paused.explanation.join(' '), contains('9h'));
      expect(paused.values, isEmpty);
      final overtime = shift('ot', category: WorkCategory.overtime);
      expect(facts([overtime]).single.values, isEmpty);
      final done = facts([overtime.copyWith(isCompleted: true)]).single;
      expect(done.values, {(HourCategory.overtime, HourUnit.worked): 240});
    },
  );
}
