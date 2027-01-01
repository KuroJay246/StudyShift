import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/data/schedule_backup.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/data/schedule_repository.dart';
import 'package:shift_study/data/work_occurrence_coworker_repository.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/domain/work_occurrence_coworkers.dart';

void main() {
  test(
    'confirmed replacement reconciles only invalid occurrence coworker links',
    () async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      final scheduleRepository = ScheduleRepository(database);
      final coworkerRepository = WorkOccurrenceCoworkerRepository(database);
      final movedDate = CivilDate(2026, 12, 8);
      final replacementDate = CivilDate(2026, 12, 9);
      final recurringStart = CivilDate(2026, 12, 7);
      final retainedRecurringDate = CivilDate(2026, 12, 14);
      final removedRecurringDate = CivilDate(2026, 12, 21);
      final unrelatedDate = CivilDate(2026, 12, 10);

      ScheduleItem importedShift({
        required String id,
        required CivilDate date,
        required String code,
        required String employer,
        WeeklyRecurrence? recurrence,
      }) => ScheduleItem(
        id: id,
        kind: ScheduleKind.work,
        workCategory: WorkCategory.shift,
        title: 'Synthetic $code shift',
        startDate: date,
        intervals: [EventInterval.sameDay(startMinute: 780, endMinute: 1230)],
        code: code,
        employerName: employer,
        recurrence: recurrence,
        importProvenance: ScheduleImportProvenance(
          format: 'Shift & Study CSV v1',
          uid: id,
          sourceName: 'synthetic-roster.csv',
          sourceText: 'synthetic source row for $id on $date',
          importedAt: DateTime.utc(2026, 12, 7),
        ),
      );

      const movedId = 'csv-synthetic-moved-WORK-001';
      const recurringId = 'csv-synthetic-recurring-WORK-002';
      const unrelatedId = 'csv-synthetic-unrelated-WORK-003';
      final oldMovedShift = importedShift(
        id: movedId,
        date: movedDate,
        code: 'PM',
        employer: 'Synthetic workplace',
      );
      final oldRecurringShift = importedShift(
        id: recurringId,
        date: recurringStart,
        code: 'A1',
        employer: 'Synthetic workplace',
        recurrence: WeeklyRecurrence(
          weekdays: const {DateTime.monday},
          until: CivilDate(2026, 12, 31),
        ),
      );
      final unrelatedShift = importedShift(
        id: unrelatedId,
        date: unrelatedDate,
        code: 'D1',
        employer: 'Other synthetic workplace',
      );
      await scheduleRepository.save(oldMovedShift);
      await scheduleRepository.save(oldRecurringShift);
      await scheduleRepository.save(unrelatedShift);

      await coworkerRepository.restoreItems([
        WorkOccurrenceCoworkers(
          shiftItemId: movedId,
          occurrenceDate: movedDate,
          rosterCode: 'PM',
          employerName: 'Synthetic workplace',
          coworkers: const ['Moved shift coworker'],
        ),
        WorkOccurrenceCoworkers(
          shiftItemId: recurringId,
          occurrenceDate: retainedRecurringDate,
          rosterCode: 'A1',
          employerName: 'Synthetic workplace',
          coworkers: const ['Retained recurring coworker'],
        ),
        WorkOccurrenceCoworkers(
          shiftItemId: recurringId,
          occurrenceDate: removedRecurringDate,
          rosterCode: 'A1',
          employerName: 'Synthetic workplace',
          coworkers: const ['Expired recurring coworker'],
        ),
        WorkOccurrenceCoworkers(
          shiftItemId: unrelatedId,
          occurrenceDate: unrelatedDate,
          rosterCode: 'D1',
          employerName: 'Other synthetic workplace',
          coworkers: const ['Unrelated coworker'],
        ),
      ], replaceExisting: false);

      final movedReplacement = importedShift(
        id: movedId,
        date: replacementDate,
        code: 'PM',
        employer: 'Synthetic workplace',
      );
      // A source ID alone cannot authorize moving an occurrence to another
      // employer. Even the earlier valid change must roll back.
      await expectLater(
        scheduleRepository.applyRosterImport(
          eventItems: [
            movedReplacement,
            importedShift(
              id: recurringId,
              date: recurringStart,
              code: 'A2',
              employer: 'Revised synthetic workplace',
            ),
          ],
          coworkerUpdates: const [],
          replaceExisting: true,
        ),
        throwsA(isA<FormatException>().having(
          (error) => error.message, 'reason', contains('different employer'),
        )),
      );
      expect(await coworkerRepository.getAll(), hasLength(4));
      final original = await scheduleRepository.getItems();
      expect(original.singleWhere((item) => item.id == movedId).startDate, movedDate);
      expect(original.singleWhere((item) => item.id == recurringId).code, 'A1');

      final recurringReplacement = importedShift(
        id: recurringId,
        date: recurringStart,
        code: 'A2',
        employer: 'Synthetic workplace',
        recurrence: WeeklyRecurrence(
          weekdays: const {DateTime.monday},
          until: retainedRecurringDate,
        ),
      );
      final replacementResult = await scheduleRepository.applyRosterImport(
        eventItems: [movedReplacement, recurringReplacement],
        coworkerUpdates: const [],
        replaceExisting: true,
      );

      expect(replacementResult.replaced, 2);
      var links = await coworkerRepository.getAll();
      expect(links, hasLength(2));
      expect(links.any((link) => link.shiftItemId == movedId), isFalse);
      final retainedRecurring = links.singleWhere(
        (link) => link.shiftItemId == recurringId,
      );
      expect(retainedRecurring.occurrenceDate, retainedRecurringDate);
      expect(retainedRecurring.rosterCode, 'A2');
      expect(retainedRecurring.employerName, 'Synthetic workplace');
      expect(retainedRecurring.coworkers, ['Retained recurring coworker']);
      expect(
        links.singleWhere((link) => link.shiftItemId == unrelatedId).coworkers,
        ['Unrelated coworker'],
      );

      final skippedResult = await scheduleRepository.applyRosterImport(
        eventItems: [
          importedShift(
            id: unrelatedId,
            date: CivilDate(2026, 12, 11),
            code: 'D1',
            employer: 'Other synthetic workplace',
          ),
        ],
        coworkerUpdates: const [],
        replaceExisting: false,
      );
      expect(skippedResult.skipped, 1);
      links = await coworkerRepository.getAll();
      expect(links, hasLength(2));
      expect(
        links
            .singleWhere((link) => link.shiftItemId == unrelatedId)
            .occurrenceDate,
        unrelatedDate,
      );

      // The same validated relationship set must remain portable after the
      // confirmed source replacement and the skipped follow-up import.
      await const ScheduleBackupCodec().encode(
        await scheduleRepository.getItems(),
        passphrase: 'synthetic-safe-backup-passphrase',
        occurrenceCoworkers: links,
      );
    },
  );
}
