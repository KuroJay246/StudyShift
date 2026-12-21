import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/data/csv_schedule_import.dart';
import 'package:shift_study/data/coworker_roster_matcher.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/domain/work_occurrence_coworkers.dart';

void main() {
  const matcher = CoworkerRosterMatcher();
  final assignment = CoworkerRosterAssignment(
    date: const CivilDate(2026, 11, 24),
    code: 'A1',
    coworkers: const ['Synthetic Sam', 'Synthetic Lee'],
    sourceRows: const [2],
  );

  test('updates coworkers on a unique date and code match only', () {
    final existing = _shift(
      id: 'saved-shift',
      title: 'Saved ramp shift',
      coworkers: const ['Synthetic Sam'],
    );

    final result = matcher.match(assignment, [existing]);

    expect(result.status, CoworkerRosterMatchStatus.matched);
    expect(result.existingShift?.id, 'saved-shift');
    expect(result.updatedCoworkers, ['Synthetic Sam', 'Synthetic Lee']);
    expect(result.updatedShift, isNull);
    expect(result.occurrenceDate, assignment.date);
    expect(existing.coworkers, ['Synthetic Sam']);
  });

  test('does not create a shift when no saved date and code match exists', () {
    final result = matcher.match(assignment, const []);

    expect(result.status, CoworkerRosterMatchStatus.unmatched);
    expect(result.updatedShift, isNull);
  });

  test('marks repeated matching shifts ambiguous without changing either', () {
    final result = matcher.match(assignment, [
      _shift(id: 'first', title: 'First shift'),
      _shift(id: 'second', title: 'Second shift'),
    ]);

    expect(result.status, CoworkerRosterMatchStatus.ambiguous);
    expect(result.existingShift, isNull);
    expect(result.updatedShift, isNull);
  });

  test('matches a recurring shift occurrence without changing its series', () {
    final recurring = _shift(
      id: 'weekly-shift',
      title: 'Weekly shift',
      recurrence: WeeklyRecurrence(
        weekdays: {DateTime.tuesday},
        until: const CivilDate(2026, 12, 31),
      ),
    );

    final result = matcher.match(assignment, [recurring]);

    expect(result.status, CoworkerRosterMatchStatus.matched);
    expect(result.existingShift?.id, 'weekly-shift');
    expect(result.occurrenceDate, assignment.date);
    expect(result.updatedCoworkers, ['Synthetic Sam', 'Synthetic Lee']);
    expect(result.updatedShift, isNull);
    expect(recurring.coworkers, isEmpty);
  });

  test('reimport merges existing names for only the linked occurrence', () {
    final recurring = _shift(
      id: 'weekly-shift',
      title: 'Weekly shift',
      recurrence: WeeklyRecurrence(
        weekdays: {DateTime.tuesday},
        until: const CivilDate(2026, 12, 31),
      ),
    );
    final existingLink = WorkOccurrenceCoworkers(
      shiftItemId: recurring.id,
      occurrenceDate: assignment.date,
      rosterCode: 'A1',
      employerName: 'Synthetic employer',
      coworkers: const ['Synthetic Existing', 'Synthetic Sam'],
    );
    final otherDateLink = WorkOccurrenceCoworkers(
      shiftItemId: recurring.id,
      occurrenceDate: const CivilDate(2026, 12, 1),
      rosterCode: 'A1',
      employerName: 'Synthetic employer',
      coworkers: const ['Other Date Coworker'],
    );

    final result = matcher.match(
      assignment,
      [recurring],
      occurrenceAssignments: [existingLink, otherDateLink],
    );

    expect(result.status, CoworkerRosterMatchStatus.matched);
    expect(result.updatedShift, isNull);
    expect(result.updatedCoworkers, [
      'Synthetic Existing',
      'Synthetic Sam',
      'Synthetic Lee',
    ]);
    expect(result.updatedCoworkers, isNot(contains('Other Date Coworker')));
    expect(existingLink.coworkers, ['Synthetic Existing', 'Synthetic Sam']);
  });

  test('does not match a cancelled recurring occurrence', () {
    final recurring = _shift(
      id: 'weekly-shift',
      title: 'Weekly shift',
      recurrence: WeeklyRecurrence(
        weekdays: {DateTime.tuesday},
        until: const CivilDate(2026, 12, 31),
        exceptionDates: {assignment.date},
      ),
    );

    final result = matcher.match(assignment, [recurring]);

    expect(result.status, CoworkerRosterMatchStatus.unmatched);
    expect(recurring.coworkers, isEmpty);
  });
}

ScheduleItem _shift({
  required String id,
  required String title,
  List<String> coworkers = const [],
  WeeklyRecurrence? recurrence,
}) => ScheduleItem(
  id: id,
  kind: ScheduleKind.work,
  title: title,
  startDate: const CivilDate(2026, 11, 24),
  intervals: const [
    EventInterval(
      startDayOffset: 0,
      startMinute: 9 * 60,
      endDayOffset: 0,
      endMinute: 17 * 60,
    ),
  ],
  timeZoneId: 'America/Barbados',
  code: 'A1',
  employerName: 'Synthetic employer',
  coworkers: coworkers,
  recurrence: recurrence,
  workCategory: WorkCategory.shift,
);
