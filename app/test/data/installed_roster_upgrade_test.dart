import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/data/schedule_backup.dart';
import 'package:shift_study/data/schedule_backup_restore_service.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/data/schedule_repository.dart';
import 'package:shift_study/data/work_occurrence_coworker_repository.dart';
import 'package:shift_study/data/work_session_repository.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/domain/work_occurrence_coworkers.dart';
import 'package:shift_study/presentation/widgets/roster_team.dart';

const date = CivilDate(2032, 5, 12);
ScheduleItem cell(String key, {String code = 'Z7', bool recurring = false}) {
  final id = 'roster-correction-$key';
  return ScheduleItem(
    id: id,
    kind: ScheduleKind.work,
    title: 'Workshop $key',
    code: code,
    employerName: 'Example Workshop',
    startDate: date,
    timeZoneId: 'UTC',
    intervals: [EventInterval.sameDay(startMinute: 480, endMinute: 660)],
    coworkers: const ['Worker A'],
    reminderMinutesBefore: 15,
    recurrence: recurring
        ? WeeklyRecurrence(weekdays: {date.weekday}, until: null)
        : null,
    importProvenance: ScheduleImportProvenance(
      format: 'xlsx-roster-table',
      uid: id,
      sourceName: 'synthetic.xlsx',
      sourceText: 'Roster cell Z? corrected to Z7',
      importedAt: DateTime.utc(2032, 5, 1),
    ),
  );
}

void main() {
  test('installed records gain only missing corrected links and survive reopen and backup', () async {
    final dir = await Directory.systemTemp.createTemp('synthetic-upgrade-');
    addTearDown(() => dir.delete(recursive: true));
    ScheduleDatabase open() => ScheduleDatabase.forTesting(
      NativeDatabase(File('${dir.path}/local.sqlite')),
    );
    final old = open();
    final shift = cell('dated'), cleared = cell('cleared');
    final items = [
      shift,
      cleared,
      cell('edited', code: 'Y8'),
      cell('recurring', recurring: true),
    ];
    final start = DateTime.utc(2032, 5, 12, 8);
    final sessions = WorkSessionRepository(old);
    for (final item in items) {
      await ScheduleRepository(old).save(item);
    }
    await WorkOccurrenceCoworkerRepository(old).restoreItems([
      WorkOccurrenceCoworkers(
        shiftItemId: cleared.id,
        occurrenceDate: date,
        rosterCode: 'Z7',
        employerName: cleared.employerName,
        coworkers: const [],
      ),
    ], replaceExisting: false);
    final active = await sessions.startScheduled(shift, date, startedAt: start);
    await sessions.pause(
      active.id,
      pausedAt: start.add(const Duration(minutes: 47)),
    );
    await old.setPreference('example', 'keep');
    await old.close();

    late ScheduleBackup copy;
    const service = ScheduleBackupRestoreService();
    for (final first in [true, false]) {
      final db = open();
      try {
        final notices = <Set<String>>[];
        final after = await ScheduleRepository(db)
            .watchItems(onShiftRefresh: notices.add)
            .first;
        expect(
          notices,
          first
              ? [
                  {shift.id},
                ]
              : isEmpty,
        );
        expect(after, hasLength(items.length));
        for (final before in items) {
          expect(
            ScheduleBackupCodec.eventContentsMatch(
              before,
              after.singleWhere((s) => s.id == before.id),
            ),
            isTrue,
          );
        }
        final links = await WorkOccurrenceCoworkerRepository(db).getAll();
        expect(links, hasLength(2));
        expect(links.singleWhere((l) => l.shiftItemId == shift.id).coworkers, [
          'Worker A',
        ]);
        expect(
          links.singleWhere((l) => l.shiftItemId == cleared.id).coworkers,
          isEmpty,
        );
        expect((await db.getPreferences())['example'], 'keep');
        final paused = (await WorkSessionRepository(db).getAll()).single;
        expect(paused.id, active.id);
        expect(paused.isPaused, isTrue);
        expect(
          paused
              .workedDurationAt(start.add(const Duration(hours: 4)))
              .inMinutes,
          47,
        );
        expect(
          await db.customSelect('PRAGMA foreign_key_check').get(),
          isEmpty,
        );
        if (!first) {
          const key = 'synthetic-only-fixture';

          final bytes = await service.createBackup(db, passphrase: key);
          copy = await const ScheduleBackupCodec().decode(
            bytes,
            passphrase: key,
          );
        }
      } finally {
        await db.close();
      }
    }
    final target = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(target.close);
    await service.restore(target, copy, replaceExisting: true);
    expect((await WorkSessionRepository(target).getAll()).single.id, active.id);
    expect(
      (await WorkOccurrenceCoworkerRepository(
        target,
      ).getAll()).map((l) => l.shiftItemId),
      unorderedEquals([shift.id, cleared.id]),
    );
  });

  test('an explicitly cleared corrected roster beats the old source list in search and detail', () {
    final item = cell('cleared');
    final cleared = WorkOccurrenceCoworkers(
      shiftItemId: item.id,
      occurrenceDate: date,
      rosterCode: 'Z7',
      employerName: item.employerName,
      coworkers: const [],
    );
    expect(RosterTeam.searchNames(item, [cleared]), isEmpty);
    expect(
      RosterTeam.forShift(item, date, cleared, legacy: item.coworkers).isEmpty,
      isTrue,
    );
  });

  test('history from another date prevents reattachment during upgrade and restore', () async {
    final db = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final shift = cell('moved');
    final repo = ScheduleRepository(db);
    await repo.save(shift);
    final links = WorkOccurrenceCoworkerRepository(db);
    final previous = WorkOccurrenceCoworkers(
      shiftItemId: shift.id,
      occurrenceDate: date.addDays(-1),
      rosterCode: 'Z7',
      employerName: shift.employerName,
      coworkers: shift.coworkers,
      historical: true,
    );
    await links.restoreItems([previous], replaceExisting: false);
    await repo.watchItems().first;
    await links.restoreLegacyItemCoworkers([shift]);
    final retained = (await links.getAll()).single;
    expect(retained.occurrenceDate, previous.occurrenceDate);
    expect(retained.historical, isTrue);
  });

  test('failed link repair is atomic, leaves shifts readable and retries on next open', () async {
    final db = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final repo = ScheduleRepository(db);
    for (final id in ['one', 'two']) {
      await repo.save(cell(id));
    }
    await db.customStatement("""CREATE TRIGGER deny_second BEFORE INSERT ON work_occurrence_coworker_rows
    WHEN (SELECT COUNT(*) FROM work_occurrence_coworker_rows) > 0
    BEGIN SELECT RAISE(ABORT, 'synthetic failure'); END""");
    final notices = <Set<String>>[];
    expect(
      await repo.watchItems(onShiftRefresh: notices.add).first,
      hasLength(2),
    );
    expect(notices.single, isEmpty);
    final links = WorkOccurrenceCoworkerRepository(db);
    expect(await links.getAll(), isEmpty);
    await db.customStatement('DROP TRIGGER deny_second');
    await repo.watchItems().first;
    expect(await links.getAll(), hasLength(2));
  });
}
