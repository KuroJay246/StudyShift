import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/data/schedule_repository.dart';
import 'package:shift_study/data/work_occurrence_coworker_repository.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/domain/work_occurrence_coworkers.dart';

void main() {
  test(
    'version 31 backfills only original-date legacy coworkers idempotently',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'studyshift-v31-coworker-migration-',
      );
      final file = File(
        '${directory.path}${Platform.pathSeparator}studyshift.db',
      );
      var database = ScheduleDatabase.forTesting(NativeDatabase(file));

      try {
        final repository = ScheduleRepository(database);
        final baseDate = CivilDate(2026, 12, 7);
        final recurringDate = CivilDate(2026, 12, 14);

        final existingAssignmentShift = _shift(
          id: 'legacy-existing-assignment',
          date: baseDate,
          coworkers: const ['Legacy coworker'],
        );
        final recurringShift = _shift(
          id: 'legacy-recurring-assignment',
          date: baseDate,
          coworkers: const ['Recurring legacy coworker'],
          recurrence: WeeklyRecurrence(
            weekdays: const {1},
            until: CivilDate(2027, 1, 31),
          ),
        );
        final training = _shift(
          id: 'legacy-training',
          date: baseDate,
          coworkers: const ['Training coworker'],
          workCategory: WorkCategory.training,
        );
        final dayOff = _shift(
          id: 'legacy-day-off',
          date: baseDate,
          coworkers: const ['Day-off coworker'],
          workCategory: WorkCategory.dayOff,
          intervals: const [],
        );
        final noCoworkerShift = _shift(
          id: 'legacy-no-coworkers',
          date: baseDate,
        );

        for (final item in [
          existingAssignmentShift,
          recurringShift,
          training,
          dayOff,
          noCoworkerShift,
        ]) {
          await repository.save(item);
        }

        final coworkerRepository = WorkOccurrenceCoworkerRepository(database);
        await coworkerRepository.restoreItems([
          WorkOccurrenceCoworkers(
            shiftItemId: existingAssignmentShift.id,
            occurrenceDate: baseDate,
            rosterCode: 'PM',
            employerName: 'Synthetic workplace',
            coworkers: const ['Already saved coworker'],
          ),
          WorkOccurrenceCoworkers(
            shiftItemId: recurringShift.id,
            occurrenceDate: recurringDate,
            rosterCode: 'PM',
            employerName: 'Synthetic workplace',
            coworkers: const ['Explicit later-date coworker'],
          ),
        ], replaceExisting: false);

        // Simulate opening a schema-v30 database with current tables and
        // legacy row-level coworker lists, so only the v31 data migration runs.
        await database.customStatement('PRAGMA user_version = 30');
        await database.close();
        database = ScheduleDatabase.forTesting(NativeDatabase(file));

        var assignments = await WorkOccurrenceCoworkerRepository(database)
            .getAll();
        expect(assignments, hasLength(3));
        expect(
          assignments
              .singleWhere(
                (row) => row.shiftItemId == existingAssignmentShift.id,
              )
              .coworkers,
          ['Already saved coworker'],
        );
        expect(
          assignments
              .singleWhere(
                (row) =>
                    row.shiftItemId == recurringShift.id &&
                    row.occurrenceDate == baseDate,
              )
              .coworkers,
          ['Recurring legacy coworker'],
        );
        expect(
          assignments
              .singleWhere(
                (row) =>
                    row.shiftItemId == recurringShift.id &&
                    row.occurrenceDate == recurringDate,
              )
              .coworkers,
          ['Explicit later-date coworker'],
        );
        expect(
          assignments
              .where((row) => row.shiftItemId == recurringShift.id)
              .map((row) => row.occurrenceDate)
              .toSet(),
          {baseDate, recurringDate},
        );
        expect(
          assignments.any(
            (row) => {
              training.id,
              dayOff.id,
              noCoworkerShift.id,
            }.contains(row.shiftItemId),
          ),
          isFalse,
        );

        // Replaying the same migration is safe: the original-date link is
        // still unique, existing assignments are unchanged, and recurrence
        // dates are not expanded from the legacy item-level list.
        await database.customStatement('PRAGMA user_version = 30');
        await database.close();
        database = ScheduleDatabase.forTesting(NativeDatabase(file));
        assignments = await WorkOccurrenceCoworkerRepository(database).getAll();

        expect(assignments, hasLength(3));
        expect(
          assignments
              .singleWhere(
                (row) => row.shiftItemId == existingAssignmentShift.id,
              )
              .coworkers,
          ['Already saved coworker'],
        );
        expect(
          assignments
              .singleWhere(
                (row) =>
                    row.shiftItemId == recurringShift.id &&
                    row.occurrenceDate == baseDate,
              )
              .coworkers,
          ['Recurring legacy coworker'],
        );
        expect(
          assignments
              .singleWhere(
                (row) =>
                    row.shiftItemId == recurringShift.id &&
                    row.occurrenceDate == recurringDate,
              )
              .coworkers,
          ['Explicit later-date coworker'],
        );
      } finally {
        await database.close();
        await directory.delete(recursive: true);
      }
    },
  );
}

ScheduleItem _shift({
  required String id,
  required CivilDate date,
  Iterable<String> coworkers = const [],
  WorkCategory workCategory = WorkCategory.shift,
  List<EventInterval> intervals = const [
    EventInterval(
      startDayOffset: 0,
      startMinute: 9 * 60,
      endDayOffset: 0,
      endMinute: 17 * 60,
    ),
  ],
  WeeklyRecurrence? recurrence,
}) => ScheduleItem(
  id: id,
  kind: ScheduleKind.work,
  title: 'Synthetic shift',
  startDate: date,
  intervals: intervals,
  code: 'PM',
  employerName: 'Synthetic workplace',
  coworkers: coworkers.toList(growable: false),
  workCategory: workCategory,
  recurrence: recurrence,
);
