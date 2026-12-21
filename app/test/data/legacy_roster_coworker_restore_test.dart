import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/data/schedule_backup.dart';
import 'package:shift_study/data/schedule_backup_restore_service.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/data/work_occurrence_coworker_repository.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/domain/work_occurrence_coworkers.dart';

void main() {
  test(
    'legacy restore recovers only source-backed dated coworker links once',
    () async {
      final db = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final date = const CivilDate(2026, 12, 15);
      ScheduleItem shift(
        String id, {
        bool imported = true,
        bool recurring = false,
      }) => ScheduleItem(
        id: id,
        kind: ScheduleKind.work,
        workCategory: WorkCategory.shift,
        title: 'Synthetic PM',
        code: 'PM',
        employerName: 'Synthetic workplace',
        startDate: date,
        intervals: [EventInterval.sameDay(startMinute: 840, endMinute: 1080)],
        coworkers: const ['Synthetic coworker'],
        recurrence: recurring
              ? WeeklyRecurrence(weekdays: const {DateTime.tuesday}, until: null)
            : null,
        importProvenance: imported
            ? ScheduleImportProvenance(
                format: 'Shift & Study CSV v1',
                uid: id,
                sourceName: 'synthetic.csv',
                sourceText: 'synthetic source row $id',
                importedAt: DateTime.utc(2026, 12, 1),
              )
            : null,
      );

      final original = shift('legacy-import');
      final explicit = shift('explicit-import');
      final manual = shift('manual', imported: false);
      final recurring = shift('recurring', recurring: true);
      final backup = ScheduleBackup(
        createdAt: DateTime.utc(2026, 12, 16),
        items: [original, explicit, manual, recurring],
        occurrenceCoworkers: [
          WorkOccurrenceCoworkers(
            shiftItemId: explicit.id,
            occurrenceDate: date,
            rosterCode: 'PM',
            employerName: explicit.employerName,
            coworkers: const ['Explicit dated coworker'],
          ),
        ],
      );
      final links = WorkOccurrenceCoworkerRepository(db);
      for (final replace in [true, false, false]) {
        await const ScheduleBackupRestoreService().restore(
          db,
          backup,
          replaceExisting: replace,
        );
        final rows = await links.getAll();
        expect(rows, hasLength(2));
        expect(
          rows.singleWhere((row) => row.shiftItemId == original.id).coworkers,
          const ['Synthetic coworker'],
        );
        expect(
          rows.singleWhere((row) => row.shiftItemId == explicit.id).coworkers,
          const ['Explicit dated coworker'],
        );
        expect(rows.every((row) => row.occurrenceDate == date), isTrue);
      }
    },
  );
}
