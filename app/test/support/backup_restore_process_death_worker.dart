import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/common.dart';
import 'package:shift_study/data/academic_term_repository.dart';
import 'package:shift_study/data/schedule_backup.dart';
import 'package:shift_study/data/schedule_backup_restore_service.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/data/schedule_repository.dart';
import 'package:shift_study/data/supervisor_repository.dart';
import 'package:shift_study/data/work_code_legend_repository.dart';
import 'package:shift_study/data/work_occurrence_coworker_repository.dart';
import 'package:shift_study/data/work_overtime_repository.dart';
import 'package:shift_study/data/work_session_repository.dart';
import 'package:shift_study/domain/academic_term.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/domain/supervisor_profile.dart';
import 'package:shift_study/domain/work_code_legend.dart';
import 'package:shift_study/domain/work_occurrence_coworkers.dart';
import 'package:shift_study/domain/work_overtime.dart';
import 'package:shift_study/domain/work_session.dart';

const _modeEnvironmentKey = 'STUDYSHIFT_RESTORE_PROCESS_MODE';
const _databaseEnvironmentKey = 'STUDYSHIFT_RESTORE_CRASH_DATABASE';
const _barrierEnvironmentKey = 'STUDYSHIFT_RESTORE_CRASH_BARRIER';
const _barrierFunction = 'qa_wait_during_restore';

void main() {
  final mode = Platform.environment[_modeEnvironmentKey];
  if (mode == 'seed') {
    test(
      'seed isolated original restore state',
      () => seedOriginalState(_databaseFile()),
    );
  } else if (mode == 'interrupt' || mode == 'interrupt-merge') {
    test(
      'pause selected restore inside its transaction for process termination',
      () => _pauseRestore(replace: mode == 'interrupt'),
      timeout: const Timeout(Duration(minutes: 5)),
    );
  } else if (mode == 'verify') {
    test(
      'reopen and verify original data after process death',
      () => verifyOriginalState(_databaseFile()),
    );
  } else {
    test('requires a supported isolated mode', () {
      fail('Set $_modeEnvironmentKey to seed, interrupt, or verify.');
    });
  }
}

File _databaseFile() {
  final path = Platform.environment[_databaseEnvironmentKey];
  if (path == null || path.isEmpty) {
    throw StateError('The process-death test database path is missing.');
  }
  return File(path);
}

Future<void> seedOriginalState(File file) async {
  final database = ScheduleDatabase.forTesting(NativeDatabase(file));
  try {
    final term = _originalTerm();
    final shift = _originalShift();
    final classItem = ScheduleItem(
      id: 'original-class',
      kind: ScheduleKind.classSession,
      title: 'Original synthetic class',
      startDate: CivilDate(2026, 11, 3),
      intervals: [EventInterval.sameDay(startMinute: 600, endMinute: 660)],
      academicTermId: term.id,
    );
    await AcademicTermRepository(database)
        .restoreItems([term], replaceExisting: true);
    await ScheduleRepository(database)
        .restoreItems([shift, classItem], replaceExisting: true);
    await WorkCodeLegendRepository(database).restoreItems(const [
      WorkCodeLegend(
        id: 'original-code',
        employer: 'Original employer',
        code: 'OX',
        assignmentDetails: 'Original code definition',
      ),
    ], replaceExisting: true);
    await SupervisorRepository(database).restoreItems(const [
      SupervisorProfile(id: 'original-supervisor', name: 'Original supervisor'),
    ], replaceExisting: true);
    await WorkOvertimeRepository(database).restoreItems([
      WorkOvertimeAdjustment(
        shiftItemId: shift.id,
        occurrenceDate: shift.startDate,
        minutes: 30,
      ),
    ], replaceExisting: true);
    await WorkOvertimeRepository(database).replaceFinishTimeCorrections([
      WorkFinishTimeCorrection(
        id: 'original-finish-correction',
        shiftItemId: shift.id,
        occurrenceDate: shift.startDate,
        previousCompletedAt: DateTime.utc(2026, 11, 2, 16),
        correctedCompletedAt: DateTime.utc(2026, 11, 2, 16, 5),
        correctedAt: DateTime.utc(2026, 11, 2, 17),
      ),
    ]);
    await WorkOccurrenceCoworkerRepository(database).restoreItems([
      WorkOccurrenceCoworkers(
        shiftItemId: shift.id,
        occurrenceDate: shift.startDate,
        rosterCode: 'OX',
        employerName: 'Original employer',
        coworkers: const ['Original coworker'],
      ),
    ], replaceExisting: true);
    await WorkSessionRepository(database).restoreItems([
      WorkSession(
        id: 'original-work-session',
        occurrenceDate: shift.startDate,
        title: 'Original actual work',
        category: WorkCategory.shift,
        scheduleItemId: shift.id,
        intervals: [
          WorkSessionInterval(
            startedAt: DateTime.utc(2026, 11, 2, 8),
            endedAt: DateTime.utc(2026, 11, 2, 16),
          ),
        ],
        completedAt: DateTime.utc(2026, 11, 2, 16),
      ),
    ], replaceExisting: true);
  } finally {
    await database.close();
  }
}

Future<void> _pauseRestore({required bool replace}) async {
  final barrierPath = Platform.environment[_barrierEnvironmentKey];
  if (barrierPath == null || barrierPath.isEmpty) {
    throw StateError('The process-death test barrier path is missing.');
  }
  await pauseRestore(_databaseFile(), File(barrierPath), replace: replace);
}

Future<void> pauseRestore(File file, File barrier, {required bool replace}) async {
  final database = ScheduleDatabase.forTesting(
    NativeDatabase(file, setup: (db) => _registerBarrier(db, barrier)),
  );
  try {
    await database.customStatement('''
      CREATE TRIGGER pause_synthetic_restore_before_coworker
      BEFORE INSERT ON work_occurrence_coworker_rows
      BEGIN
        SELECT $_barrierFunction();
      END
    ''');
    final replacementTerm = AcademicTerm(
      id: 'replacement-term',
      institution: 'Replacement Institute',
      name: 'Replacement term',
      startDate: CivilDate(2026, 12, 1),
      endDate: CivilDate(2027, 1, 31),
    );
    final replacementShift = ScheduleItem(
      id: 'replacement-shift',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.shift,
      title: 'Replacement synthetic shift',
      startDate: CivilDate(2026, 12, 2),
      intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 1020)],
      employerName: 'Replacement employer',
      code: 'RX',
    );
    final replacementClass = ScheduleItem(
      id: 'replacement-class',
      kind: ScheduleKind.classSession,
      title: 'Replacement synthetic class',
      startDate: CivilDate(2026, 12, 3),
      intervals: [EventInterval.sameDay(startMinute: 720, endMinute: 780)],
      academicTermId: replacementTerm.id,
    );

    await const ScheduleBackupRestoreService().restore(
      database,
      ScheduleBackup(
        createdAt: DateTime.utc(2026, 12, 12),
        items: [replacementShift, replacementClass],
        academicTerms: [replacementTerm],
        workCodeLegends: const [
          WorkCodeLegend(
            id: 'replacement-code',
            employer: 'Replacement employer',
            code: 'RX',
            assignmentDetails: 'Replacement code definition',
          ),
        ],
        supervisors: const [
          SupervisorProfile(
            id: 'replacement-supervisor',
            name: 'Replacement supervisor',
          ),
        ],
        overtimeAdjustments: [
          WorkOvertimeAdjustment(
            shiftItemId: replacementShift.id,
            occurrenceDate: replacementShift.startDate,
            minutes: 45,
          ),
        ],
        finishTimeCorrections: [
          WorkFinishTimeCorrection(
            id: 'replacement-finish-correction',
            shiftItemId: replacementShift.id,
            occurrenceDate: replacementShift.startDate,
            previousCompletedAt: DateTime.utc(2026, 12, 2, 17),
            correctedCompletedAt: DateTime.utc(2026, 12, 2, 17, 10),
            correctedAt: DateTime.utc(2026, 12, 2, 18),
          ),
        ],
        occurrenceCoworkers: [
          WorkOccurrenceCoworkers(
            shiftItemId: replacementShift.id,
            occurrenceDate: replacementShift.startDate,
            rosterCode: 'RX',
            employerName: 'Replacement employer',
            coworkers: const ['Replacement coworker'],
          ),
        ],
        workSessions: [
          WorkSession(
            id: 'replacement-work-session',
            occurrenceDate: replacementShift.startDate,
            title: 'Replacement actual work',
            category: WorkCategory.shift,
            scheduleItemId: replacementShift.id,
            intervals: [
              WorkSessionInterval(
                startedAt: DateTime.utc(2026, 12, 2, 9),
                endedAt: DateTime.utc(2026, 12, 2, 17),
              ),
            ],
            completedAt: DateTime.utc(2026, 12, 2, 17),
          ),
        ],
      ),
      replaceExisting: replace,
    );
    fail('Restore unexpectedly committed; crash barrier was missed.');
  } finally {
    await database.close();
  }
}

Future<void> verifyOriginalState(File file) async {
  final database = ScheduleDatabase.forTesting(NativeDatabase(file));
  try {
    final items = await ScheduleRepository(database).getItems();
    expect(items.map((item) => item.id).toSet(), {
      'original-shift',
      'original-class',
    });
    expect(
      items.singleWhere((item) => item.id == 'original-shift').title,
      'Original synthetic shift',
    );
    expect(
      items.singleWhere((item) => item.id == 'original-class').academicTermId,
      'original-term',
    );
    expect(
      (await AcademicTermRepository(
        database,
      ).getItems()).map((term) => term.id).toSet(),
      {'original-term'},
    );
    expect(
      (await WorkCodeLegendRepository(
        database,
      ).getItems()).map((code) => code.id).toSet(),
      {'original-code'},
    );
    expect(
      (await SupervisorRepository(
        database,
      ).getItems()).map((supervisor) => supervisor.id).toSet(),
      {'original-supervisor'},
    );
    expect(
      (await WorkOvertimeRepository(
        database,
      ).getAll()).map((adjustment) => adjustment.shiftItemId).toSet(),
      {'original-shift'},
    );
    expect(
      (await WorkOvertimeRepository(
        database,
      ).getFinishTimeCorrections()).map((correction) => correction.id).toSet(),
      {'original-finish-correction'},
    );
    final coworkers = await WorkOccurrenceCoworkerRepository(database).getAll();
    expect(coworkers.map((link) => link.shiftItemId).toSet(), {
      'original-shift',
    });
    expect(coworkers.single.coworkers, ['Original coworker']);
    final sessions = await WorkSessionRepository(database).getAll();
    expect(sessions.map((session) => session.id).toSet(), {
      'original-work-session',
    });
    expect(sessions.single.title, 'Original actual work');
    expect(sessions.single.scheduleItemId, 'original-shift');
    final interval = sessions.single.intervals.single;
    expect(interval.startedAt.toUtc(), DateTime.utc(2026, 11, 2, 8));
    expect(interval.endedAt?.toUtc(), DateTime.utc(2026, 11, 2, 16));
    expect(
      (await WorkOvertimeRepository(database).getAll()).single.minutes,
      30,
    );

    final integrity = await database
        .customSelect('PRAGMA integrity_check')
        .get();
    expect(integrity.single.data.values.single, 'ok');
    expect(
      await database.customSelect('PRAGMA foreign_key_check').get(),
      isEmpty,
    );
  } finally {
    await database.close();
  }
}

AcademicTerm _originalTerm() => AcademicTerm(
  id: 'original-term',
  institution: 'Synthetic Institute',
  name: 'Original term',
  startDate: CivilDate(2026, 11, 1),
  endDate: CivilDate(2026, 12, 31),
);

ScheduleItem _originalShift() => ScheduleItem(
  id: 'original-shift',
  kind: ScheduleKind.work,
  workCategory: WorkCategory.shift,
  title: 'Original synthetic shift',
  startDate: CivilDate(2026, 11, 2),
  intervals: [EventInterval.sameDay(startMinute: 480, endMinute: 960)],
  employerName: 'Original employer',
  code: 'OX',
);

void _registerBarrier(CommonDatabase database, File barrier) {
  database.createFunction(
    functionName: _barrierFunction,
    directOnly: false,
    function: (_) {
      barrier.writeAsStringSync('restore-transaction-active', flush: true);
      while (true) {
        sleep(const Duration(milliseconds: 50));
      }
    },
  );
}
