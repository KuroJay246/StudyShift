import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/data/academic_term_repository.dart';
import 'package:shift_study/data/schedule_backup.dart';
import 'package:shift_study/data/schedule_backup_restore_service.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/data/schedule_repository.dart';
import 'package:shift_study/data/supervisor_repository.dart';
import 'package:shift_study/data/work_code_legend_repository.dart';
import 'package:shift_study/data/work_occurrence_coworker_repository.dart';
import 'package:shift_study/data/work_overtime_repository.dart';
import 'package:shift_study/domain/academic_term.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/domain/supervisor_profile.dart';
import 'package:shift_study/domain/work_code_legend.dart';
import 'package:shift_study/domain/work_occurrence_coworkers.dart';
import 'package:shift_study/domain/work_overtime.dart';

void main() {
  test('schema 26 upgrade preserves linked schedule data through encrypted backup restore', () async {
    final directory = await Directory.systemTemp.createTemp(
      'studyshift-v26-migration-',
    );
    addTearDown(() => directory.delete(recursive: true));
    final file = File(
      '${directory.path}${Platform.pathSeparator}schedule.sqlite',
    );
    const shiftId = 'synthetic-v26-shift';
    const classId = 'synthetic-v26-class';
    const termId = 'synthetic-v26-term';
    const coworkerName = 'Synthetic Coworker';
    const supervisorName = 'Synthetic Supervisor';
    const occurrenceDate = CivilDate(2026, 12, 2);
    const passphrase = 'synthetic-v26-backup-passphrase';

    final original = ScheduleDatabase.forTesting(NativeDatabase(file));
    final term = AcademicTerm(
      id: termId,
      institution: 'Synthetic College',
      name: 'Synthetic Fall Term',
      startDate: const CivilDate(2026, 9, 1),
      endDate: const CivilDate(2026, 12, 20),
    );
    await AcademicTermRepository(original).save(term);
    final shift = ScheduleItem(
      id: shiftId,
      kind: ScheduleKind.work,
      workCategory: WorkCategory.shift,
      title: 'Synthetic QX shift',
      startDate: occurrenceDate,
      intervals: const [
        EventInterval(
          startDayOffset: 0,
          startMinute: 480,
          endDayOffset: 0,
          endMinute: 960,
        ),
      ],
      employerName: 'Synthetic Transit',
      code: 'QX',
      codeMeaning: 'Synthetic rostered shift',
      supervisorName: supervisorName,
    );
    final classSession = ScheduleItem(
      id: classId,
      kind: ScheduleKind.classSession,
      title: 'Synthetic linked lecture',
      startDate: const CivilDate(2026, 12, 3),
      intervals: const [
        EventInterval(
          startDayOffset: 0,
          startMinute: 600,
          endDayOffset: 0,
          endMinute: 660,
        ),
      ],
      academicTermId: termId,
    );
    await ScheduleRepository(original).save(shift);
    await ScheduleRepository(original).save(classSession);
    await WorkCodeLegendRepository(original).save(
      const WorkCodeLegend(
        id: 'synthetic-v26-code',
        employer: 'Synthetic Transit',
        code: 'QX',
        assignmentDetails: 'Synthetic shift definition',
      ),
    );
    await SupervisorRepository(original).save(
      const SupervisorProfile(
        id: 'synthetic-v26-supervisor',
        name: supervisorName,
        type: SupervisorType.acting,
      ),
    );
    await WorkOvertimeRepository(original).restoreItems([
      WorkOvertimeAdjustment(
        shiftItemId: shiftId,
        occurrenceDate: occurrenceDate,
        minutes: 95,
        isCompleted: true,
      ),
    ], replaceExisting: true);
    await WorkOccurrenceCoworkerRepository(original).restoreItems([
      WorkOccurrenceCoworkers(
        shiftItemId: shiftId,
        occurrenceDate: occurrenceDate,
        rosterCode: 'QX',
        employerName: 'Synthetic Transit',
        coworkers: const [coworkerName],
      ),
    ], replaceExisting: true);
    await original.close();

    // Recreate the version-26 overtime table shape. Versions 27 and 28 add
    // these nullable/details columns; the original linked rows stay intact.
    final migrated = ScheduleDatabase.forTesting(
      NativeDatabase(
        file,
        setup: (db) {
          db.execute(
            'ALTER TABLE work_overtime_rows DROP COLUMN actual_working_times',
          );
          db.execute(
            'ALTER TABLE work_overtime_rows DROP COLUMN flight_assignment',
          );
          db.execute(
            'ALTER TABLE work_overtime_rows DROP COLUMN supervisor_name',
          );
          db.execute(
            'ALTER TABLE work_overtime_rows DROP COLUMN submission_status',
          );
          db.execute('ALTER TABLE work_overtime_rows DROP COLUMN notes');
          db.execute('ALTER TABLE work_overtime_rows DROP COLUMN completed_at');
          db.execute('PRAGMA user_version = 26');
        },
      ),
    );
    var migratedClosed = false;
    addTearDown(() async {
      if (!migratedClosed) await migrated.close();
    });

    final migratedItems = await ScheduleRepository(migrated).getItems();
    final migratedShift = migratedItems.singleWhere(
      (item) => item.id == shiftId,
    );
    final migratedClass = migratedItems.singleWhere(
      (item) => item.id == classId,
    );
    expect(migratedShift.intervals, const [
      EventInterval(
        startDayOffset: 0,
        startMinute: 480,
        endDayOffset: 0,
        endMinute: 960,
      ),
    ]);
    expect(migratedShift.code, 'QX');
    expect(migratedShift.supervisorName, supervisorName);
    expect(migratedClass.academicTermId, termId);
    final migratedTerms = await AcademicTermRepository(migrated).getItems();
    expect(migratedTerms, hasLength(1));
    expect(migratedTerms.single.id, termId);
    expect(migratedTerms.single.institution, term.institution);
    expect(migratedTerms.single.name, term.name);
    expect(migratedTerms.single.startDate, term.startDate);
    expect(migratedTerms.single.endDate, term.endDate);
    expect(
      (await WorkCodeLegendRepository(migrated).getItems()).single.code,
      'QX',
    );
    expect(
      (await SupervisorRepository(migrated).getItems()).single.name,
      supervisorName,
    );
    final migratedOvertime = (await WorkOvertimeRepository(
      migrated,
    ).getAll()).single;
    expect(migratedOvertime.shiftItemId, shiftId);
    expect(migratedOvertime.occurrenceDate, occurrenceDate);
    expect(migratedOvertime.minutes, 95);
    expect(migratedOvertime.isCompleted, isTrue);
    expect(migratedOvertime.actualWorkingTimes, isNull);
    expect(migratedOvertime.completedAt, isNull);
    final migratedCoworkers = (await WorkOccurrenceCoworkerRepository(
      migrated,
    ).getAll()).single;
    expect(migratedCoworkers.shiftItemId, shiftId);
    expect(migratedCoworkers.occurrenceDate, occurrenceDate);
    expect(migratedCoworkers.rosterCode, 'QX');
    expect(migratedCoworkers.employerName, 'Synthetic Transit');
    expect(migratedCoworkers.coworkers, [coworkerName]);
    expect(
      await migrated.customSelect('PRAGMA foreign_key_check').get(),
      isEmpty,
    );

    const codec = ScheduleBackupCodec();
    final encrypted = await codec.encode(
      migratedItems,
      passphrase: passphrase,
      workCodeLegends: await WorkCodeLegendRepository(migrated).getItems(),
      academicTerms: await AcademicTermRepository(migrated).getItems(),
      supervisors: await SupervisorRepository(migrated).getItems(),
      overtimeAdjustments: await WorkOvertimeRepository(migrated).getAll(),
      occurrenceCoworkers: await WorkOccurrenceCoworkerRepository(migrated)
          .getAll(),
    );
    await migrated.close();
    migratedClosed = true;
    final decoded = await codec.decode(encrypted, passphrase: passphrase);
    final restored = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(restored.close);
    await const ScheduleBackupRestoreService().restore(
      restored,
      decoded,
      replaceExisting: true,
    );

    final restoredItems = await ScheduleRepository(restored).getItems();
    expect(restoredItems, hasLength(2));
    final restoredShift = restoredItems.singleWhere(
      (item) => item.id == shiftId,
    );
    final restoredClass = restoredItems.singleWhere(
      (item) => item.id == classId,
    );
    expect(restoredShift.title, migratedShift.title);
    expect(restoredShift.startDate, occurrenceDate);
    expect(restoredShift.intervals, migratedShift.intervals);
    expect(restoredShift.code, 'QX');
    expect(restoredShift.employerName, 'Synthetic Transit');
    expect(restoredShift.supervisorName, supervisorName);
    expect(restoredClass.title, migratedClass.title);
    expect(restoredClass.academicTermId, termId);
    expect(restoredClass.intervals, migratedClass.intervals);
    final restoredTerms = await AcademicTermRepository(restored).getItems();
    expect(restoredTerms, hasLength(1));
    expect(restoredTerms.single.id, termId);
    expect(restoredTerms.single.institution, term.institution);
    expect(restoredTerms.single.name, term.name);
    expect(restoredTerms.single.startDate, term.startDate);
    expect(restoredTerms.single.endDate, term.endDate);
    expect(
      (await WorkCodeLegendRepository(restored).getItems()).single.code,
      'QX',
    );
    expect(
      (await SupervisorRepository(restored).getItems()).single.name,
      supervisorName,
    );
    expect(
      (await WorkOvertimeRepository(restored).getAll()).single.minutes,
      95,
    );
    expect(
      (await WorkOvertimeRepository(restored).getAll()).single.isCompleted,
      isTrue,
    );
    final restoredCoworkers = (await WorkOccurrenceCoworkerRepository(
      restored,
    ).getAll()).single;
    expect(restoredCoworkers.shiftItemId, shiftId);
    expect(restoredCoworkers.occurrenceDate, occurrenceDate);
    expect(restoredCoworkers.rosterCode, 'QX');
    expect(restoredCoworkers.employerName, 'Synthetic Transit');
    expect(restoredCoworkers.coworkers, [coworkerName]);
    expect(
      await restored.customSelect('PRAGMA foreign_key_check').get(),
      isEmpty,
    );
  });
}
