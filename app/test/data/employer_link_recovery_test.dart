import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/data/schedule_repository.dart';
import 'package:shift_study/data/schedule_backup.dart';
import 'package:shift_study/data/schedule_backup_restore_service.dart';
import 'package:shift_study/data/work_occurrence_coworker_repository.dart';
import 'package:shift_study/data/work_overtime_repository.dart';
import 'package:shift_study/data/work_session_repository.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/domain/work_occurrence_coworkers.dart';

void main() {
  const service = ScheduleBackupRestoreService();
  late ScheduleDatabase db;
  late ScheduleRepository repo;
  late ScheduleBackup backup;
  final date = CivilDate(2034, 2, 6);
  ScheduleItem shift(String id, {String? employer}) => ScheduleItem(
    id: id,
    kind: ScheduleKind.work,
    workCategory: WorkCategory.shift,
    title: 'Gallery',
    startDate: date,
    timeZoneId: 'UTC',
    employerName: employer,
    intervals: [EventInterval.sameDay(startMinute: 480, endMinute: 720)],
  );
  setUp(() async {
    db = ScheduleDatabase.forTesting(NativeDatabase.memory());
    repo = ScheduleRepository(db);
    for (final id in ['a', 'b', 'c', 'd', 'e']) {
      await repo.save(shift(id, employer: id == 'c' ? 'Other' : null));
    }
    await repo.save(shift('d').copyWith(title: 'Manually corrected'));
    await WorkSessionRepository(
      db,
    ).startScheduled(shift('e'), date, startedAt: DateTime.utc(2034, 2, 6, 8));
    backup = ScheduleBackup(
      createdAt: DateTime.utc(2034, 2, 7),
      items: [
        for (final id in ['a', 'b', 'c', 'd', 'e', 'unrelated'])
          shift(id, employer: 'Museum'),
      ],
    );
  });
  tearDown(() => db.close());

  test('employer links require unchanged identity and preserve newer facts on retry', () async {
    final preview = await service.missingEmployers(db, backup);
    expect(preview.map((i) => i.id), unorderedEquals(['a', 'b']));
    final overtime = WorkOvertimeRepository(db);
    await overtime.setForOccurrence(shift('a'), date, 35);
    final before = await overtime.getAll();
    await service.linkMissingEmployers(db, backup, preview);
    expect(await service.missingEmployers(db, backup), isEmpty);
    await expectLater(
      service.linkMissingEmployers(db, backup, preview),
      throwsFormatException,
    );
    final items = {for (final i in await repo.getItems()) i.id: i};
    expect(items.length, 5);
    expect(items['c']!.employerName, 'Other');
    expect(items['d']!.title, 'Manually corrected');
    expect(items['e']!.employerName, isNull);
    expect((await WorkSessionRepository(db).getAll()).single.isActive, isTrue);
    expect(await overtime.getAll(), before);
    expect(items['a']!.employerName, 'Museum');
    expect(items['b']!.employerName, 'Museum');
  });

  test(
    'employer recovery checks every dated coworker link on both sides',
    () async {
      final local = shift('moved').copyWith(code: 'Q7');
      await repo.save(local);
      final links = WorkOccurrenceCoworkerRepository(db);
      WorkOccurrenceCoworkers row({String? employer, bool history = false}) =>
          WorkOccurrenceCoworkers(
            shiftItemId: local.id,
            occurrenceDate: history ? date.addDays(-1) : date,
            rosterCode: 'Q7',
            employerName: employer,
            coworkers: const ['Sample Worker'],
            historical: history,
          );
      ScheduleBackup source(List<WorkOccurrenceCoworkers> rows) =>
          ScheduleBackup(
            createdAt: DateTime.utc(2034, 2, 7),
            items: [local.copyWith(employerName: 'Museum')],
            occurrenceCoworkers: rows,
          );

      final current = row();
      final saved = row(employer: 'Museum');
      final history = row(employer: 'Earlier site', history: true);
      await links.restoreItems([current], replaceExisting: false);
      final clean = source([saved]);
      final preview = await service.missingEmployers(db, clean);
      expect(preview.single.id, local.id);
      for (final rows in [
        [history, saved],
        [saved, history],
      ]) {
        expect(await service.missingEmployers(db, source(rows)), isEmpty);
      }

      // History can arrive locally between the preview and the transaction.
      for (final rows in [
        [history, current],
        [current, history],
      ]) {
        await links.restoreItems(rows, replaceExisting: true);
        await expectLater(
          service.linkMissingEmployers(db, clean, preview),
          throwsFormatException,
        );
        expect(
          (await links.getForOccurrence(local.id, date))!.employerName,
          isNull,
        );
        expect(
          (await links.getForOccurrence(
            local.id,
            date.addDays(-1),
          ))!.historical,
          isTrue,
        );
        expect(
          (await repo.getItems())
              .singleWhere((s) => s.id == local.id)
              .employerName,
          isNull,
        );
      }
    },
  );

  test('a stale employer preview and a failed second write both leave all links alone', () async {
    final preview = await service.missingEmployers(db, backup);
    await repo.save(shift('b').copyWith(title: 'Changed'));
    await expectLater(
      service.linkMissingEmployers(db, backup, preview),
      throwsFormatException,
    );
    expect(
      (await repo.getItems()).singleWhere((s) => s.id == 'a').employerName,
      isNull,
    );
    await repo.save(shift('b'));
    await db.customStatement("""
    CREATE TRIGGER simulate_write_failure BEFORE UPDATE OF employer_name ON schedule_rows
    WHEN NEW.id='${preview.last.id}' BEGIN SELECT RAISE(ABORT, 'synthetic write failure'); END
    """);
    await expectLater(
      service.linkMissingEmployers(db, backup, preview),
      throwsA(
        predicate((e) => e.toString().contains('synthetic write failure')),
      ),
    );
    expect(
      (await service.missingEmployers(db, backup)).map((s) => s.id),
      unorderedEquals(['a', 'b']),
    );
  });
}
