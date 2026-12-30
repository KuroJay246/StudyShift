import 'dart:io';

import 'package:drift/drift.dart'
    show CouldNotRollBackException, DriftWrappedException;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/common.dart' show SqlError;
import 'package:shift_study/data/pay_profile_repository.dart';
import 'package:shift_study/data/schedule_backup.dart';
import 'package:shift_study/data/schedule_backup_restore_service.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/data/schedule_import_history_repository.dart';
import 'package:shift_study/data/schedule_repository.dart';
import 'package:shift_study/data/academic_term_repository.dart';
import 'package:shift_study/data/supervisor_repository.dart';
import 'package:shift_study/data/work_code_legend_repository.dart';
import 'package:shift_study/data/work_occurrence_coworker_repository.dart';
import 'package:shift_study/data/work_overtime_repository.dart';
import 'package:shift_study/data/work_session_repository.dart';
import 'package:shift_study/domain/academic_term.dart';
import 'package:shift_study/domain/hour_evidence.dart'
    show occurrenceLink, sessionLink;
import 'package:shift_study/domain/pay_profile.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/domain/supervisor_profile.dart';
import 'package:shift_study/domain/work_code_legend.dart';
import 'package:shift_study/domain/work_occurrence_coworkers.dart';
import 'package:shift_study/domain/work_overtime.dart';
import 'package:shift_study/domain/work_session.dart';
import 'package:shift_study/domain/widget_configuration_profile.dart';

void main() {
  test(
    'encrypted backup preserves explicit work interval end reasons',
    () async {
      const date = CivilDate(2026, 12, 12);
      final pausedAt = DateTime.utc(2026, 12, 12, 10);
      final finishedAt = DateTime.utc(2026, 12, 12, 13);
      final pausedCompletion = WorkSession(
        id: 'synthetic-backup-paused-completion',
        occurrenceDate: date,
        title: 'Synthetic paused work',
        category: WorkCategory.shift,
        intervals: [
          WorkSessionInterval(
            startedAt: DateTime.utc(2026, 12, 12, 8),
            endedAt: pausedAt,
            endReason: WorkSessionIntervalEndReason.pause,
          ),
        ],
        completedAt: pausedAt,
      );
      final trackedCompletion = WorkSession(
        id: 'synthetic-backup-tracked-completion',
        occurrenceDate: date,
        title: 'Synthetic tracked work',
        category: WorkCategory.callOut,
        intervals: [
          WorkSessionInterval(
            startedAt: DateTime.utc(2026, 12, 12, 11),
            endedAt: finishedAt,
            endReason: WorkSessionIntervalEndReason.finish,
          ),
        ],
        completedAt: finishedAt,
      );
      const codec = ScheduleBackupCodec();
      const passphrase = 'synthetic-interval-reason';
      final encrypted = await codec.encode(
        const [],
        passphrase: passphrase,
        workSessions: [pausedCompletion, trackedCompletion],
      );
      final decoded = await codec.decode(encrypted, passphrase: passphrase);
      expect(decoded.workSessions, [pausedCompletion, trackedCompletion]);

      final restoredDatabase = ScheduleDatabase.forTesting(
        NativeDatabase.memory(),
      );
      addTearDown(restoredDatabase.close);
      await const ScheduleBackupRestoreService().restore(
        restoredDatabase,
        decoded,
        replaceExisting: true,
      );
      expect((await WorkSessionRepository(restoredDatabase).getAll()).toSet(), {
        pausedCompletion,
        trackedCompletion,
      });
    },
  );

  test(
    'shift to call-out preserves occurrence links through encrypted restore',
    () async {
      final source = ScheduleDatabase.forTesting(NativeDatabase.memory());
      final target = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(source.close);
      addTearDown(target.close);
      final schedule = ScheduleRepository(source);
      final people = WorkOccurrenceCoworkerRepository(source);
      final shift = ScheduleItem(
        id: 'synthetic-converted-callout',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.shift,
        title: 'Synthetic PM',
        employerName: 'Synthetic employer',
        code: 'PM',
        startDate: const CivilDate(2026, 12, 15),
        intervals: [EventInterval.sameDay(startMinute: 840, endMinute: 1080)],
      );
      final assignment = WorkOccurrenceCoworkers(
        shiftItemId: shift.id,
        occurrenceDate: shift.startDate,
        rosterCode: 'PM',
        employerName: shift.employerName,
        coworkers: const ['Synthetic teammate'],
      );
      await schedule.save(shift);
      await schedule.updateCoworkersAtomically(
        const [],
        occurrenceUpdates: [assignment],
      );
      final callOut = ScheduleItem(
        id: shift.id,
        kind: shift.kind,
        workCategory: WorkCategory.callOut,
        title: shift.title,
        employerName: shift.employerName,
        code: shift.code,
        startDate: shift.startDate,
        intervals: shift.intervals,
        timeZoneId: shift.timeZoneId,
      );
      await schedule.save(callOut);
      expect((await people.getAll()).single.coworkers, assignment.coworkers);
      await schedule.updateCoworkersAtomically(
        const [],
        occurrenceUpdates: [assignment],
      );
      await schedule.applyRosterImport(
        eventItems: const [],
        coworkerUpdates: const [],
        occurrenceCoworkerUpdates: [assignment],
        replaceExisting: false,
      );
      expect(await people.getAll(), hasLength(1));
      const codec = ScheduleBackupCodec();
      const passphrase = 'synthetic-callout-roundtrip';
      final encrypted = await codec.encode(
        await schedule.getItems(),
        occurrenceCoworkers: await people.getAll(),
        passphrase: passphrase,
      );
      final decoded = await codec.decode(encrypted, passphrase: passphrase);
      for (final replace in [true, false, false]) {
        await const ScheduleBackupRestoreService().restore(
          target,
          decoded,
          replaceExisting: replace,
        );
        final restored = (await ScheduleRepository(target).getItems()).single;
        final links = await WorkOccurrenceCoworkerRepository(target).getAll();
        expect(restored.id, shift.id);
        expect(restored.workCategory, WorkCategory.callOut);
        expect(restored.intervals, shift.intervals);
        expect(links, hasLength(1));
        expect(links.single.occurrenceDate, shift.startDate);
        expect(links.single.coworkers, assignment.coworkers);
      }
    },
  );

  test('merge restore rejects linked data when an existing event ID has changed content', () async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final date = CivilDate(2026, 12, 1);
    final existingShift = ScheduleItem(
      id: 'synthetic-collision-shift',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.shift,
      title: 'Example employer PM',
      employerName: 'Example employer',
      code: 'PM',
      startDate: date,
      intervals: [
        EventInterval.sameDay(startMinute: 8 * 60, endMinute: 16 * 60),
      ],
    );
    await ScheduleRepository(database).save(existingShift);
    await WorkOccurrenceCoworkerRepository(database).restoreItems([
      WorkOccurrenceCoworkers(
        shiftItemId: existingShift.id,
        occurrenceDate: date,
        rosterCode: 'PM',
        employerName: 'Example employer',
        coworkers: const ['Existing coworker'],
      ),
    ], replaceExisting: false);
    final conflictingBackupShift = ScheduleItem(
      id: existingShift.id,
      kind: ScheduleKind.work,
      workCategory: WorkCategory.shift,
      title: 'Different PM assignment',
      employerName: 'Example employer',
      code: 'PM',
      startDate: date,
      intervals: [
        EventInterval.sameDay(startMinute: 8 * 60, endMinute: 17 * 60),
      ],
    );
    final backup = ScheduleBackup(
      createdAt: DateTime.utc(2026, 12, 1),
      items: [conflictingBackupShift],
      overtimeAdjustments: [
        WorkOvertimeAdjustment(
          shiftItemId: conflictingBackupShift.id,
          occurrenceDate: date,
          minutes: 60,
        ),
      ],
      occurrenceCoworkers: [
        WorkOccurrenceCoworkers(
          shiftItemId: conflictingBackupShift.id,
          occurrenceDate: date,
          rosterCode: 'PM',
          employerName: 'Example employer',
          coworkers: const ['Wrongly linked coworker'],
        ),
      ],
    );

    await expectLater(
      const ScheduleBackupRestoreService().restore(
        database,
        backup,
        replaceExisting: false,
      ),
      throwsA(isA<FormatException>()),
    );

    expect(
      (await ScheduleRepository(database).getItems()).single.title,
      existingShift.title,
    );
    expect(await WorkOvertimeRepository(database).getAll(), isEmpty);
    expect(
      (await WorkOccurrenceCoworkerRepository(
        database,
      ).getAll()).single.coworkers,
      ['Existing coworker'],
    );
  });

  test('merge rejects linked work without its source event', () async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final date = CivilDate(2026, 12, 2);
    const collidingId = 'synthetic-missing-source-event';
    await ScheduleRepository(database).save(
      ScheduleItem(
        id: collidingId,
        kind: ScheduleKind.work,
        workCategory: WorkCategory.shift,
        title: 'Local shift',
        startDate: date,
        intervals: [
          EventInterval.sameDay(startMinute: 9 * 60, endMinute: 17 * 60),
        ],
      ),
    );
    final incompleteBackup = ScheduleBackup(
      createdAt: DateTime.utc(2026, 12, 2),
      items: const [],
      overtimeAdjustments: [
        WorkOvertimeAdjustment(
          shiftItemId: collidingId,
          occurrenceDate: date,
          minutes: 60,
        ),
      ],
    );

    await expectLater(
      const ScheduleBackupRestoreService().restore(
        database,
        incompleteBackup,
        replaceExisting: false,
      ),
      throwsA(isA<FormatException>()),
    );
    expect(
      (await ScheduleRepository(database).getItems()).single.title,
      'Local shift',
    );
    expect(await WorkOvertimeRepository(database).getAll(), isEmpty);
  });

  test(
    'merge and replace restore actual work sessions with linked shifts',
    () async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      final date = CivilDate(2026, 12, 3);
      final shift = ScheduleItem(
        id: 'synthetic-session-backup-shift',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.shift,
        title: 'Example employer PM',
        startDate: date,
        intervals: [
          EventInterval.sameDay(startMinute: 14 * 60, endMinute: 22 * 60),
        ],
      );
      final scheduledSession = WorkSession(
        id: 'synthetic-scheduled-session',
        scheduleItemId: shift.id,
        occurrenceDate: date,
        title: shift.title,
        category: WorkCategory.shift,
        intervals: [
          WorkSessionInterval(
            startedAt: DateTime.utc(2026, 12, 3, 13, 45),
            endedAt: DateTime.utc(2026, 12, 3, 22, 15),
          ),
        ],
        completedAt: DateTime.utc(2026, 12, 3, 22, 15),
      );
      final callOutSession = WorkSession(
        id: 'synthetic-unscheduled-callout',
        occurrenceDate: date,
        title: 'Unscheduled call-out',
        category: WorkCategory.callOut,
        intervals: [
          WorkSessionInterval(
            startedAt: DateTime.utc(2026, 12, 4, 8),
            endedAt: DateTime.utc(2026, 12, 4, 12),
          ),
        ],
        completedAt: DateTime.utc(2026, 12, 4, 12),
      );
      final service = const ScheduleBackupRestoreService();
      await service.restore(
        database,
        ScheduleBackup(
          createdAt: DateTime.utc(2026, 12, 5),
          items: [shift],
          workSessions: [scheduledSession, callOutSession],
        ),
        replaceExisting: false,
      );
      expect((await WorkSessionRepository(database).getAll()).toSet(), {
        scheduledSession,
        callOutSession,
      });

      await service.restore(
        database,
        ScheduleBackup(
          createdAt: DateTime.utc(2026, 12, 6),
          items: [shift],
          workSessions: [scheduledSession],
        ),
        replaceExisting: true,
      );
      expect(await WorkSessionRepository(database).getAll(), [
        scheduledSession,
      ]);
    },
  );

  test(
    'merge restore restores links for an exact event already on the device',
    () async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      final shift = ScheduleItem(
        id: 'synthetic-matching-shift',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.shift,
        title: 'Example employer AM',
        employerName: 'Example employer',
        code: 'AM',
        startDate: CivilDate(2026, 12, 2),
        intervals: [
          EventInterval.sameDay(startMinute: 7 * 60, endMinute: 15 * 60),
        ],
      );
      await ScheduleRepository(database).save(shift);
      final backup = ScheduleBackup(
        createdAt: DateTime.utc(2026, 12, 2),
        items: [shift],
        overtimeAdjustments: [
          WorkOvertimeAdjustment(
            shiftItemId: shift.id,
            occurrenceDate: shift.startDate,
            minutes: 30,
          ),
        ],
        occurrenceCoworkers: [
          WorkOccurrenceCoworkers(
            shiftItemId: shift.id,
            occurrenceDate: shift.startDate,
            rosterCode: 'AM',
            employerName: 'Example employer',
            coworkers: const ['Synthetic coworker'],
          ),
        ],
      );

      final result = await const ScheduleBackupRestoreService().restore(
        database,
        backup,
        replaceExisting: false,
      );

      expect(result.skipped, 1);
      expect(
        (await WorkOvertimeRepository(database).getAll()).single.minutes,
        30,
      );
      expect(
        (await WorkOccurrenceCoworkerRepository(
          database,
        ).getAll()).single.coworkers,
        ['Synthetic coworker'],
      );
    },
  );

  test(
    'finish-time correction history merges by id and replaces atomically',
    () async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      final shift = ScheduleItem(
        id: 'synthetic-correction-history-shift',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.shift,
        title: 'Synthetic shift',
        startDate: CivilDate(2026, 12, 6),
        intervals: [EventInterval.sameDay(startMinute: 480, endMinute: 960)],
      );
      await ScheduleRepository(database).save(shift);
      final repository = WorkOvertimeRepository(database);
      final local = WorkFinishTimeCorrection(
        id: 'synthetic-correction-existing',
        shiftItemId: shift.id,
        occurrenceDate: shift.startDate,
        previousCompletedAt: DateTime.utc(2026, 12, 6, 16),
        correctedCompletedAt: DateTime.utc(2026, 12, 6, 16, 15),
        correctedAt: DateTime.utc(2026, 12, 6, 17),
      );
      final incomingDuplicate = WorkFinishTimeCorrection(
        id: local.id,
        shiftItemId: shift.id,
        occurrenceDate: shift.startDate,
        previousCompletedAt: local.previousCompletedAt,
        correctedCompletedAt: DateTime.utc(2026, 12, 6, 16, 20),
        correctedAt: DateTime.utc(2026, 12, 6, 18),
      );
      final incomingNew = WorkFinishTimeCorrection(
        id: 'synthetic-correction-new',
        shiftItemId: shift.id,
        occurrenceDate: shift.startDate,
        previousCompletedAt: incomingDuplicate.correctedCompletedAt,
        correctedCompletedAt: DateTime.utc(2026, 12, 6, 16, 25),
        correctedAt: DateTime.utc(2026, 12, 6, 19),
      );
      await repository.replaceFinishTimeCorrections([local]);

      await const ScheduleBackupRestoreService().restore(
        database,
        ScheduleBackup(
          createdAt: DateTime.utc(2026, 12, 6),
          items: [shift],
          finishTimeCorrections: [incomingDuplicate, incomingNew],
        ),
        replaceExisting: false,
      );

      var saved = await repository.getFinishTimeCorrections();
      expect(saved.map((entry) => entry.id).toSet(), {
        local.id,
        incomingNew.id,
      });
      expect(
        saved.singleWhere((entry) => entry.id == local.id).correctedCompletedAt,
        local.correctedCompletedAt,
      );

      final replacementShift = ScheduleItem(
        id: 'synthetic-replacement-correction-shift',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.shift,
        title: 'Synthetic replacement shift',
        startDate: CivilDate(2026, 12, 7),
        intervals: [EventInterval.sameDay(startMinute: 480, endMinute: 960)],
      );
      final replacementCorrection = WorkFinishTimeCorrection(
        id: 'synthetic-correction-replacement',
        shiftItemId: replacementShift.id,
        occurrenceDate: replacementShift.startDate,
        previousCompletedAt: DateTime.utc(2026, 12, 7, 16),
        correctedCompletedAt: DateTime.utc(2026, 12, 7, 16, 10),
        correctedAt: DateTime.utc(2026, 12, 7, 17),
      );
      await const ScheduleBackupRestoreService().restore(
        database,
        ScheduleBackup(
          createdAt: DateTime.utc(2026, 12, 7),
          items: [replacementShift],
          finishTimeCorrections: [replacementCorrection],
        ),
        replaceExisting: true,
      );

      saved = await repository.getFinishTimeCorrections();
      expect(saved, hasLength(1));
      expect(saved.single.id, replacementCorrection.id);
      expect(saved.single.shiftItemId, replacementCorrection.shiftItemId);
      expect(saved.single.occurrenceDate, replacementCorrection.occurrenceDate);
      expect(
        saved.single.correctedCompletedAt,
        replacementCorrection.correctedCompletedAt,
      );
    },
  );

  test('encrypted backup restores an unmapped roster code unchanged', () async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    const codec = ScheduleBackupCodec();
    final bytes = await codec.encode(
      const [],
      passphrase: 'synthetic-backup-passphrase',
      workCodeLegends: const [
        WorkCodeLegend(id: 'synthetic-unmapped-code', code: 'AM'),
      ],
    );
    final backup = await codec.decode(
      bytes,
      passphrase: 'synthetic-backup-passphrase',
    );

    await const ScheduleBackupRestoreService().restore(
      database,
      backup,
      replaceExisting: true,
    );

    final restored = await WorkCodeLegendRepository(database).getItems();
    expect(restored, hasLength(1));
    expect(restored.single.id, 'synthetic-unmapped-code');
    expect(restored.single.code, 'AM');
    expect(restored.single.assignmentDetails, isEmpty);
    expect(restored.single.timeWindows, isEmpty);
  });

  test('legacy backup restores a partially recorded code time without inventing the missing endpoint', () async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final backup = ScheduleBackup(
      createdAt: DateTime.utc(2026, 12, 4),
      items: const [],
      workCodeLegends: const [
        WorkCodeLegend(id: 'legacy-partial-code', code: 'QX', startMinute: 420),
      ],
    );
    const codec = ScheduleBackupCodec();
    const passphrase = 'synthetic-backup-passphrase';
    final bytes = await codec.encode(
      backup.items,
      passphrase: passphrase,
      workCodeLegends: backup.workCodeLegends,
    );
    final decoded = await codec.decode(bytes, passphrase: passphrase);

    await const ScheduleBackupRestoreService().restore(
      database,
      decoded,
      replaceExisting: true,
    );

    final restored = (await WorkCodeLegendRepository(
      database,
    ).getItems()).single;
    expect(restored.startMinute, 420);
    expect(restored.endMinute, isNull);
    expect(restored.timeWindows, isEmpty);

    final secondBackupBytes = await codec.encode(
      const [],
      passphrase: passphrase,
      workCodeLegends: await WorkCodeLegendRepository(database).getItems(),
    );
    final secondBackup = await codec.decode(
      secondBackupBytes,
      passphrase: passphrase,
    );
    expect(secondBackup.workCodeLegends.single.startMinute, 420);
    expect(secondBackup.workCodeLegends.single.endMinute, isNull);
  });

  test(
    'schedule restore merges events without restoring legacy settings',
    () async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      await database.setPreference('theme', 'light');
      final repository = ScheduleRepository(database);
      await repository.save(
        ScheduleItem(
          id: 'synthetic-existing-event',
          kind: ScheduleKind.personal,
          title: 'Fresh setup event',
          startDate: CivilDate(2026, 12, 2),
          intervals: const [],
          allDay: true,
        ),
      );
      final backup = ScheduleBackup(
        createdAt: DateTime.utc(2026, 12, 1),
        items: [
          ScheduleItem(
            id: 'synthetic-backup-event',
            kind: ScheduleKind.personal,
            title: 'Restored schedule event',
            startDate: CivilDate(2026, 12, 3),
            intervals: const [],
            allDay: true,
          ),
        ],
        preferences: const {'theme': 'dark'},
      );

      final result = await const ScheduleBackupRestoreService().restore(
        database,
        backup,
        replaceExisting: false,
      );

      expect(result.inserted, 1);
      expect(await database.getPreferences(), {'theme': 'light'});
      expect((await repository.getItems()).map((item) => item.title).toSet(), {
        'Fresh setup event',
        'Restored schedule event',
      });
    },
  );

  test(
    'schedule restore replaces schedules but keeps fresh app settings',
    () async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      await database.setPreference('theme', 'light');
      await database.setPreference('schedule_mode', 'school');
      await ScheduleRepository(database).save(
        ScheduleItem(
          id: 'synthetic-old-schedule',
          kind: ScheduleKind.personal,
          title: 'Old local event',
          startDate: CivilDate(2026, 10, 1),
          intervals: const [],
          allDay: true,
        ),
      );

      final shift = ScheduleItem(
        id: 'synthetic-restored-shift',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.shift,
        title: 'Synthetic afternoon shift',
        startDate: CivilDate(2026, 11, 12),
        intervals: [EventInterval.sameDay(startMinute: 600, endMinute: 1080)],
        employerName: 'Synthetic employer',
        code: 'QX',
        academicTermId: null,
      );
      final training = ScheduleItem(
        id: 'synthetic-restored-training',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.training,
        title: 'Synthetic completed training',
        startDate: CivilDate(2026, 10, 6),
        intervals: [EventInterval.sameDay(startMinute: 480, endMinute: 1020)],
        isCompleted: true,
      );
      final term = AcademicTerm(
        id: 'synthetic-term',
        institution: 'Synthetic Institute',
        name: 'Synthetic term',
        startDate: CivilDate(2026, 9, 1),
        endDate: CivilDate(2026, 12, 31),
      );
      final classSession = ScheduleItem(
        id: 'synthetic-restored-class',
        kind: ScheduleKind.classSession,
        title: 'Synthetic linked class',
        startDate: CivilDate(2026, 11, 13),
        intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 600)],
        academicTermId: term.id,
      );
      final backup = ScheduleBackup(
        createdAt: DateTime.utc(2026, 12, 1),
        items: [shift, training, classSession],
        academicTerms: [term],
        workCodeLegends: const [
          WorkCodeLegend(
            id: 'synthetic-code',
            employer: 'Synthetic employer',
            code: 'QX',
            assignmentDetails: 'Synthetic shift',
          ),
        ],
        supervisors: const [
          SupervisorProfile(
            id: 'synthetic-supervisor',
            name: 'Synthetic supervisor',
          ),
        ],
        overtimeAdjustments: [
          WorkOvertimeAdjustment(
            shiftItemId: shift.id,
            occurrenceDate: shift.startDate,
            minutes: 60,
          ),
        ],
        occurrenceCoworkers: [
          WorkOccurrenceCoworkers(
            shiftItemId: shift.id,
            occurrenceDate: shift.startDate,
            rosterCode: 'QX',
            employerName: 'Synthetic employer',
            coworkers: const ['Synthetic coworker'],
          ),
        ],
        importHistory: [
          ScheduleImportHistoryEntry(
            id: 1,
            sourceType: ScheduleImportSourceType.csv,
            importedAt: DateTime.utc(2026, 11, 1),
            parserVersion: '1',
            proposedCount: 1,
            acceptedCount: 1,
            rejectedCount: 0,
            skippedCount: 0,
            warningsCount: 0,
          ),
        ],
        preferences: const {'theme': 'dark', 'schedule_mode': 'work'},
        widgetProfiles: const [
          WidgetConfigurationProfile(
            provider: 'today',
            type: 1,
            content: 1,
            appearance: 1,
            background: 1,
            opacity: 100,
          ),
        ],
      );

      const codec = ScheduleBackupCodec();
      const passphrase = 'synthetic-full-linked-backup';
      final encrypted = await codec.encode(
        backup.items,
        passphrase: passphrase,
        createdAt: backup.createdAt,
        academicTerms: backup.academicTerms,
        workCodeLegends: backup.workCodeLegends,
        supervisors: backup.supervisors,
        overtimeAdjustments: backup.overtimeAdjustments,
        occurrenceCoworkers: backup.occurrenceCoworkers,
      );
      final decoded = await codec.decode(encrypted, passphrase: passphrase);

      await const ScheduleBackupRestoreService().restore(
        database,
        decoded,
        replaceExisting: true,
      );

      expect(await database.getPreferences(), {
        'theme': 'light',
        'schedule_mode': 'school',
      });
      final restoredItems = await ScheduleRepository(database).getItems();
      expect(restoredItems.map((item) => item.title).toSet(), {
        'Synthetic afternoon shift',
        'Synthetic completed training',
        'Synthetic linked class',
      });
      final restoredShift = restoredItems.singleWhere(
        (item) => item.id == shift.id,
      );
      expect(restoredShift.code, 'QX');
      expect(restoredShift.employerName, 'Synthetic employer');
      final restoredClass = restoredItems.singleWhere(
        (item) => item.id == classSession.id,
      );
      expect(restoredClass.academicTermId, term.id);
      expect(
        (await AcademicTermRepository(database).getItems()).single.name,
        'Synthetic term',
      );
      expect(
        (await WorkCodeLegendRepository(database).getItems()).single.code,
        'QX',
      );
      expect(
        (await SupervisorRepository(database).getItems()).single.name,
        'Synthetic supervisor',
      );
      final restoredOvertime = await WorkOvertimeRepository(database).getAll();
      expect(restoredOvertime, hasLength(1));
      expect(restoredOvertime.single.shiftItemId, shift.id);
      expect(restoredOvertime.single.occurrenceDate, shift.startDate);
      expect(
        await ScheduleImportHistoryRepository(database).getEntries(),
        isEmpty,
      );
      final restoredCoworkers = await WorkOccurrenceCoworkerRepository(database)
          .getAll();
      expect(restoredCoworkers, hasLength(1));
      expect(restoredCoworkers.single.shiftItemId, shift.id);
      expect(restoredCoworkers.single.occurrenceDate, shift.startDate);
      expect(restoredCoworkers.single.coworkers, ['Synthetic coworker']);
    },
  );

  test(
    'legacy Replace cannot attach a retained pay assignment to different work',
    () async {
      final db = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      const service = ScheduleBackupRestoreService();
      const codec = ScheduleBackupCodec();
      const day = CivilDate(2031, 6, 4);
      final now = DateTime.utc(2031, 6, 4, 7);
      const employer = 'Example workshop';
      final original = ScheduleItem(
        id: 'same-id',
        kind: ScheduleKind.work,
        title: 'Workshop',
        employerName: employer,
        startDate: day,
        intervals: [EventInterval.sameDay(startMinute: 420, endMinute: 840)],
      );
      final schedules = ScheduleRepository(db);
      await schedules.save(original);
      final pay = PayProfileRepository(db, clock: () => now);
      final draft = PayProfile(
        id: 'contract',
        revision: 1,
        state: ProfileState.draft,
        employer: employer,
        contract: 'Workshop duty',
        currency: 'EUR',
        zone: 'UTC',
        effective: day,
        createdAt: now,
        evidence: const {PayRule.hourly: RuleConfidence.reported},
        hourly: '18',
      );
      await pay.save(draft);
      await pay.save(draft.transition(ProfileState.active, now));
      final pin = PayAssignment(
        link: occurrenceLink(original.id, day),
        date: day,
        employer: employer,
        profileId: draft.id,
        profileRevision: 2,
        revision: 1,
      );
      await pay.assign(pin);
      final sessions = WorkSessionRepository(db);
      final finish = now.add(const Duration(hours: 2));
      final session = WorkSession(
        id: 'separate',
        occurrenceDate: day,
        employerName: employer,
        category: WorkCategory.callOut,
        title: 'Independent task',
        intervals: [WorkSessionInterval(startedAt: now, endedAt: finish)],
        completedAt: finish,
      );
      await sessions.restoreItems([session], replaceExisting: false);
      final sessionPin = PayAssignment(
        link: sessionLink(session.id),
        date: day,
        employer: employer,
        profileId: draft.id,
        profileRevision: 2,
        revision: 1,
      );
      await pay.assign(sessionPin);
      final before = (await pay.assignments()).map((a) => a.toJson()).toList();
      Future<ScheduleBackup> legacy(ScheduleItem item) async {
        const passphrase = 'synthetic-legacy-work';
        final bytes = await codec.encode(
          [item],
          passphrase: passphrase,
          workSessions: [session],
        );
        return codec.decode(bytes, passphrase: passphrase);
      }

      // A pre-profile backup with identical work can keep the local assignment.
      final identical = await legacy(original);
      await service.restore(db, identical, replaceExisting: true);
      expect((await pay.assignments()).map((a) => a.toJson()), before);
      expect((await sessions.getAll()).single, session);

      // The same date, employer and ID would otherwise activate the workshop
      // profile for a different task and different hours without consent.
      final other = ScheduleItem(
        id: original.id,
        kind: ScheduleKind.work,
        title: 'Dispatch',
        employerName: employer,
        startDate: day,
        intervals: [EventInterval.sameDay(startMinute: 900, endMinute: 1140)],
      );
      final changedShift = await legacy(other);
      final changedSession = ScheduleBackup(
        createdAt: now,
        items: [original],
        workSessions: [session.copyWith(title: 'Unrelated task')],
      );
      for (final collision in [changedShift, changedSession]) {
        await expectLater(
          service.restore(db, collision, replaceExisting: true),
          throwsFormatException,
        );
        expect(
          ScheduleBackupCodec.eventContentsMatch(
            (await schedules.getItems()).single,
            original,
          ),
          isTrue,
        );
        expect((await sessions.getAll()).single, session);
        expect((await pay.assignments()).map((a) => a.toJson()), before);
      }

      // Merge keeps the existing event on an ID collision. It must not
      // silently attach an orphaned local assignment after the event is gone.
      final merge = await service.restore(
        db,
        changedShift,
        replaceExisting: false,
      );
      expect(merge.skipped, 1);
      await schedules.delete(original.id);
      await expectLater(
        service.restore(db, changedShift, replaceExisting: false),
        throwsFormatException,
      );
      expect(await schedules.getItems(), isEmpty);
      expect((await pay.assignments()).map((a) => a.toJson()), before);
    },
  );

  test(
    'disk-full Replace preserves linked data and retries after reopen',
    () async {
      final directory = await Directory.systemTemp.createTemp('full-restore-');
      addTearDown(() => directory.delete(recursive: true));
      final file = File('${directory.path}/synthetic.sqlite');
      ScheduleDatabase open() =>
          ScheduleDatabase.forTesting(NativeDatabase(file));
      const service = ScheduleBackupRestoreService();
      const day = CivilDate(2031, 6, 4);
      ScheduleItem shift(String id, {String? notes}) => ScheduleItem(
        id: id,
        kind: ScheduleKind.work,
        workCategory: WorkCategory.shift,
        title: 'Synthetic shift',
        startDate: day,
        intervals: [EventInterval.sameDay(startMinute: 420, endMinute: 840)],
        notes: notes,
      );
      final original = shift('keep');
      final note = 'x' * 12000;
      final backup = ScheduleBackup(
        createdAt: DateTime.utc(2031, 6, 5),
        items: [
          shift('first'),
          for (var i = 0; i < 8; i++) shift('incoming-$i', notes: note),
        ],
      );

      // SQLite can automatically roll back on SQLITE_FULL. Drift may wrap
      // the first error if a nested rollback then finds no active savepoint.
      bool diskFull(Object? error) => switch (error) {
        CouldNotRollBackException(:final cause) => diskFull(cause),
        DriftWrappedException(:final cause) => diskFull(cause),
        SqliteException(:final resultCode) =>
          resultCode == SqlError.SQLITE_FULL,
        _ => false,
      };

      final db = open();
      try {
        await ScheduleRepository(db).save(original);
        await WorkOvertimeRepository(db).saveSubmissionForOccurrence(
          original,
          day,
          minutes: 34,
          submissionStatus: WorkOvertimeSubmissionStatus.draft,
        );
        // Limit only this synthetic SQLite connection. No host disk filling.
        final pages = (await db.customSelect('PRAGMA page_count').getSingle())
            .read<int>('page_count');
        await db.customStatement('PRAGMA max_page_count = $pages');
        await expectLater(
          service.restore(db, backup, replaceExisting: true),
          throwsA(predicate<Object>(diskFull, 'SQLite storage limit reached')),
        );
      } finally {
        await db.close();
      }

      final reopened = open();
      addTearDown(reopened.close);
      final schedules = ScheduleRepository(reopened);
      final overtime = WorkOvertimeRepository(reopened);
      expect((await schedules.getItems()).single.id, original.id);
      final adjustment = (await overtime.getAll()).single;
      expect(adjustment.shiftItemId, original.id);
      expect(adjustment.occurrenceDate, day);
      expect(adjustment.minutes, 34);
      final check = await reopened
          .customSelect('PRAGMA integrity_check')
          .getSingle();
      expect(check.read<String>('integrity_check'), 'ok');
      expect(
        await reopened.customSelect('PRAGMA foreign_key_check').get(),
        isEmpty,
      );

      final result = await service.restore(
        reopened,
        backup,
        replaceExisting: true,
      );
      expect(result.inserted, backup.items.length);
      final restored = await schedules.getItems();
      expect(
        restored.map((row) => row.id),
        unorderedEquals(backup.items.map((row) => row.id)),
      );
      expect(restored.where((row) => row.notes == note), hasLength(8));
      expect(await overtime.getAll(), isEmpty);
    },
  );

  test('encrypted Merge rolls back a late write and retries after reopen',
      () async {
    final directory = await Directory.systemTemp.createTemp('merge-reopen-');
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/synthetic.sqlite');
    ScheduleDatabase open() => ScheduleDatabase.forTesting(NativeDatabase(file));
    ScheduleItem shift(String id, int day) => ScheduleItem(
          id: id,
          kind: ScheduleKind.work,
          workCategory: WorkCategory.shift,
          title: 'Synthetic shift $day',
          startDate: CivilDate(2026, 11, day),
          intervals: [EventInterval.sameDay(startMinute: 480, endMinute: 960)],
          employerName: 'Synthetic employer',
          code: 'AM',
        );
    final original = shift('existing', 1);
    final incoming = shift('incoming', 2);
    const codec = ScheduleBackupCodec();
    const passphrase = 'synthetic-merge-reopen';
    final encrypted = await codec.encode(
      [incoming],
      passphrase: passphrase,
      overtimeAdjustments: [
        WorkOvertimeAdjustment(
          shiftItemId: incoming.id,
          occurrenceDate: incoming.startDate,
          minutes: 25,
        ),
      ],
      occurrenceCoworkers: [
        WorkOccurrenceCoworkers(
          shiftItemId: incoming.id,
          occurrenceDate: incoming.startDate,
          rosterCode: 'AM',
          employerName: incoming.employerName,
          coworkers: const ['Synthetic coworker'],
        ),
      ],
    );
    Future<void> merge(ScheduleDatabase db) async {
      final backup = await codec.decode(encrypted, passphrase: passphrase);
      await const ScheduleBackupRestoreService().restore(
        db,
        backup,
        replaceExisting: false,
      );
    }

    final first = open();
    try {
      await ScheduleRepository(first).save(original);
      // TEMP confines the injected interruption to the first connection.
      await first.customStatement('''
        CREATE TEMP TRIGGER interrupt_merge
        BEFORE INSERT ON work_occurrence_coworker_rows
        BEGIN SELECT RAISE(ABORT, 'synthetic merge interruption'); END
      ''');
      await expectLater(
        merge(first),
        throwsA(predicate<Object>(
          (error) => error.toString().contains('synthetic merge interruption'),
        )),
      );
    } finally {
      await first.close();
    }

    final reopened = open();
    addTearDown(reopened.close);
    final schedules = ScheduleRepository(reopened);
    final overtime = WorkOvertimeRepository(reopened);
    final links = WorkOccurrenceCoworkerRepository(reopened);
    expect((await schedules.getItems()).single.id, original.id);
    expect(await overtime.getAll(), isEmpty);
    expect(await links.getAll(), isEmpty);

    await merge(reopened);
    expect(
      (await schedules.getItems()).map((item) => item.id),
      unorderedEquals([original.id, incoming.id]),
    );
    final adjustment = (await overtime.getAll()).single;
    expect(adjustment.shiftItemId, incoming.id);
    expect(adjustment.minutes, 25);
    final link = (await links.getAll()).single;
    expect(link.shiftItemId, incoming.id);
    expect(link.coworkers, ['Synthetic coworker']);
  });

  test('replace restore rolls back schedules and linked records after a late failure', () async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final oldShift = ScheduleItem(
      id: 'synthetic-old-shift',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.shift,
      title: 'Existing shift',
      startDate: CivilDate(2026, 11, 1),
      intervals: [EventInterval.sameDay(startMinute: 480, endMinute: 960)],
      employerName: 'Existing employer',
      code: 'AA',
    );
    await ScheduleRepository(database).save(oldShift);
    await WorkCodeLegendRepository(database).save(
      const WorkCodeLegend(
        id: 'existing-code',
        employer: 'Existing employer',
        code: 'AA',
        assignmentDetails: 'Existing code definition',
      ),
    );
    await SupervisorRepository(database).save(
      const SupervisorProfile(
        id: 'existing-supervisor',
        name: 'Existing supervisor',
      ),
    );
    await WorkOvertimeRepository(database).saveSubmissionForOccurrence(
      oldShift,
      oldShift.startDate,
      minutes: 35,
      submissionStatus: WorkOvertimeSubmissionStatus.draft,
    );
    final existingCorrection = WorkFinishTimeCorrection(
      id: 'synthetic-existing-finish-correction',
      shiftItemId: oldShift.id,
      occurrenceDate: oldShift.startDate,
      previousCompletedAt: DateTime.utc(2026, 11, 1, 16),
      correctedCompletedAt: DateTime.utc(2026, 11, 1, 16, 5),
      correctedAt: DateTime.utc(2026, 11, 1, 17),
    );
    await WorkOvertimeRepository(database)
        .replaceFinishTimeCorrections([existingCorrection]);
    await WorkOccurrenceCoworkerRepository(database).restoreItems([
      WorkOccurrenceCoworkers(
        shiftItemId: oldShift.id,
        occurrenceDate: oldShift.startDate,
        rosterCode: 'AA',
        employerName: oldShift.employerName,
        coworkers: const ['Existing coworker'],
      ),
    ], replaceExisting: false);

    final replacementShift = ScheduleItem(
      id: 'synthetic-replacement-shift',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.shift,
      title: 'Replacement shift',
      startDate: CivilDate(2026, 11, 2),
      intervals: [EventInterval.sameDay(startMinute: 600, endMinute: 1080)],
      employerName: 'Replacement employer',
      code: 'QX',
    );
    final backup = ScheduleBackup(
      createdAt: DateTime.utc(2026, 12, 4),
      items: [replacementShift],
      workCodeLegends: const [
        WorkCodeLegend(
          id: 'replacement-code',
          employer: 'Replacement employer',
          code: 'QX',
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
          minutes: 60,
        ),
      ],
      finishTimeCorrections: [
        WorkFinishTimeCorrection(
          id: 'synthetic-replacement-finish-correction',
          shiftItemId: replacementShift.id,
          occurrenceDate: replacementShift.startDate,
          previousCompletedAt: DateTime.utc(2026, 11, 2, 18),
          correctedCompletedAt: DateTime.utc(2026, 11, 2, 18, 10),
          correctedAt: DateTime.utc(2026, 11, 2, 19),
        ),
      ],
      occurrenceCoworkers: [
        WorkOccurrenceCoworkers(
          shiftItemId: replacementShift.id,
          occurrenceDate: replacementShift.startDate,
          rosterCode: 'QX',
          employerName: 'Replacement employer',
          coworkers: const ['Replacement coworker'],
        ),
      ],
    );
    await database.customStatement('''
        CREATE TRIGGER fail_synthetic_coworker_restore
        BEFORE INSERT ON work_occurrence_coworker_rows
        BEGIN SELECT RAISE(ABORT, 'synthetic restore failure'); END
      ''');

    await expectLater(
      const ScheduleBackupRestoreService().restore(
        database,
        backup,
        replaceExisting: true,
      ),
      throwsA(isA<Exception>()),
    );

    expect(
      (await ScheduleRepository(database).getItems()).map((item) => item.id),
      [oldShift.id],
    );
    expect(
      (await WorkCodeLegendRepository(database).getItems()).single.id,
      'existing-code',
    );
    expect(
      (await SupervisorRepository(database).getItems()).single.id,
      'existing-supervisor',
    );
    expect(
      (await WorkOvertimeRepository(database).getAll()).single.minutes,
      35,
    );
    expect(
      (await WorkOccurrenceCoworkerRepository(
        database,
      ).getAll()).single.coworkers,
      ['Existing coworker'],
    );
    final restoredCorrections = await WorkOvertimeRepository(database)
        .getFinishTimeCorrections();
    expect(restoredCorrections, hasLength(1));
    expect(restoredCorrections.single.id, existingCorrection.id);
    expect(
      restoredCorrections.single.correctedCompletedAt,
      existingCorrection.correctedCompletedAt,
    );
  });
}
