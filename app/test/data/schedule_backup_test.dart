import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/data/schedule_backup.dart';
import 'package:shift_study/data/schedule_backup_restore_service.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/data/work_code_legend_repository.dart';
import 'package:shift_study/data/work_session_repository.dart';
import 'package:shift_study/data/schedule_repository.dart';
import 'package:shift_study/data/preferences_repository.dart';
import 'package:shift_study/domain/academic_term.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/domain/supervisor_profile.dart';
import 'package:shift_study/domain/work_code_legend.dart';
import 'package:shift_study/domain/work_directory_preferences.dart';
import 'package:shift_study/domain/planner_personalization.dart';
import 'package:shift_study/domain/work_overtime.dart';
import 'package:shift_study/domain/work_occurrence_coworkers.dart';
import 'package:shift_study/domain/work_session.dart';

void main() {
  const codec = ScheduleBackupCodec();
  const passphrase = 'synthetic-backup-passphrase';

  test(
    'interrupted file write rejects partial backup and keeps v1 recoverable',
    () async {
      final directory = await Directory.systemTemp.createTemp('backup-write-');
      addTearDown(() => directory.delete(recursive: true));
      final previous = File('${directory.path}/previous.ssbackup');
      final current = File('${directory.path}/current.ssbackup');
      final legacy = await _legacyVersionOneBackup(passphrase);
      await previous.writeAsBytes(legacy, flush: true);
      final bytes = await codec.encode(const [], passphrase: passphrase);

      // Exercise real host file interruption, independent of Android's picker.
      final flutter =
          Platform.environment['FLUTTER_ROOT'] ?? '../.devtools/flutter';
      final executable = Platform.isWindows ? 'dart.exe' : 'dart';
      final sdk = File('$flutter/bin/cache/dart-sdk/bin/$executable');
      final writer = await Process.start(
        await sdk.exists() ? sdk.absolute.path : executable,
        ['test/support/backup_partial_writer.dart', current.path],
      );
      final errors = writer.stderr.transform(utf8.decoder).join();
      try {
        writer.stdin.add(bytes);
        await writer.stdin.close();
        final ready = await writer.stdout
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .first
            .timeout(const Duration(seconds: 10));
        expect(ready, 'partial');
      } finally {
        writer.kill(ProcessSignal.sigkill);
        await writer.exitCode.timeout(const Duration(seconds: 3));
      }
      expect(await writer.exitCode, isNot(0), reason: await errors);

      final partial = await current.readAsBytes();
      expect(partial, bytes.sublist(0, bytes.length ~/ 2));
      await expectLater(
        codec.decode(partial, passphrase: passphrase),
        throwsFormatException,
      );
      final intact = await previous.readAsBytes();
      expect(intact, legacy);
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      await const ScheduleBackupRestoreService().restore(
        database,
        await codec.decode(intact, passphrase: passphrase),
        replaceExisting: true,
      );
      final code = (await WorkCodeLegendRepository(database).getItems()).single;
      expect(code.id, 'legacy-code');
      expect(code.timeWindows, const [
        WorkCodeTimeWindow(startMinute: 360, endMinute: 540),
      ]);
    },
  );

  test('decode rejects a finished interval with a later completion time', () async {
    final finishedAt = DateTime.utc(2026, 12, 12, 10);
    final session = WorkSession(
      id: 'synthetic-invalid-finish-provenance',
      occurrenceDate: const CivilDate(2026, 12, 12),
      title: 'Synthetic completed work',
      category: WorkCategory.shift,
      intervals: [
        WorkSessionInterval(
          startedAt: DateTime.utc(2026, 12, 12, 8),
          endedAt: finishedAt,
          endReason: WorkSessionIntervalEndReason.finish,
        ),
      ],
      completedAt: finishedAt,
    );
    final valid = await codec.encode(
      const [],
      passphrase: passphrase,
      workSessions: [session],
    );
    final payload = await _decryptPayload(valid, passphrase);
    final workSessions = payload['workSessions'] as List;
    (workSessions.single as Map<String, dynamic>)['completedAt'] =
        DateTime.utc(2026, 12, 12, 11).toIso8601String();
    final malformed = await _encryptedBackupWithPayload(
      payload,
      passphrase,
      version: payload['version'] as int,
    );

    await expectLater(
      codec.decode(malformed, passphrase: passphrase),
      throwsA(isA<FormatException>()),
    );
  });

  test(
    'new backup excludes app settings, widget setup, and import history',
    () async {
      final bytes = await codec.encode(const [], passphrase: passphrase);

      final payload = await _decryptPayload(bytes, passphrase);
      expect(payload.keys, isNot(contains('preferences')));
      expect(payload.keys, isNot(contains('widgetProfiles')));
      expect(payload.keys, isNot(contains('importHistory')));
      final restored = await codec.decode(bytes, passphrase: passphrase);
      expect(restored.importHistory, isEmpty);
      expect(restored.preferences, isEmpty);
      expect(restored.widgetProfiles, isEmpty);
    },
  );

  test('backup preserves a code before its work details are known', () async {
    final bytes = await codec.encode(
      const [],
      passphrase: passphrase,
      workCodeLegends: const [
        WorkCodeLegend(id: 'synthetic-unmapped-code', code: 'AM'),
      ],
    );

    final restored = await codec.decode(bytes, passphrase: passphrase);
    expect(restored.workCodeLegends, hasLength(1));
    expect(restored.workCodeLegends.single.id, 'synthetic-unmapped-code');
    expect(restored.workCodeLegends.single.code, 'AM');
    expect(restored.workCodeLegends.single.assignmentDetails, isEmpty);
    expect(restored.workCodeLegends.single.timeWindows, isEmpty);
  });

  test(
    'legacy partial roster code survives restore and two backup generations',
    () async {
      final legacyBytes = await _encryptedBackupWithPayload(
        {
          'format': 'shift-study-schedule',
          'version': 3,
          'createdAt': '2026-12-01T12:00:00.000Z',
          'events': <Object>[],
          'workCodeLegends': [
            {
              'id': 'synthetic-legacy-partial-code',
              'code': 'QX',
              'startMinute': 420,
              // Employer, meaning, endMinute, timeWindows, flightIds, and
              // effective dates were absent from this legacy definition.
            },
          ],
        },
        passphrase,
        version: 3,
      );
      final decodedLegacy = await codec.decode(
        legacyBytes,
        passphrase: passphrase,
      );
      final firstDatabase = ScheduleDatabase.forTesting(
        NativeDatabase.memory(),
      );
      addTearDown(firstDatabase.close);

      await const ScheduleBackupRestoreService().restore(
        firstDatabase,
        decodedLegacy,
        replaceExisting: true,
      );
      final firstRestored = (await WorkCodeLegendRepository(
        firstDatabase,
      ).getItems()).single;
      expect(firstRestored.id, 'synthetic-legacy-partial-code');
      expect(firstRestored.employer, isEmpty);
      expect(firstRestored.assignmentDetails, isEmpty);
      expect(firstRestored.startMinute, 420);
      expect(firstRestored.endMinute, isNull);
      expect(firstRestored.timeWindows, isEmpty);
      expect(firstRestored.flightIds, isEmpty);
      expect(firstRestored.effectiveStartDate, isNull);
      expect(firstRestored.effectiveEndDate, isNull);

      final currentBytes = await codec.encode(
        const [],
        passphrase: passphrase,
        workCodeLegends: await WorkCodeLegendRepository(firstDatabase)
            .getItems(),
      );
      final decodedCurrent = await codec.decode(
        currentBytes,
        passphrase: passphrase,
      );
      await const ScheduleBackupRestoreService().restore(
        firstDatabase,
        decodedCurrent,
        replaceExisting: true,
      );

      final secondRestored = (await WorkCodeLegendRepository(
        firstDatabase,
      ).getItems()).single;
      expect(secondRestored.id, firstRestored.id);
      expect(secondRestored.employer, firstRestored.employer);
      expect(secondRestored.assignmentDetails, firstRestored.assignmentDetails);
      expect(secondRestored.startMinute, 420);
      expect(secondRestored.endMinute, isNull);
      expect(secondRestored.timeWindows, isEmpty);
      expect(secondRestored.flightIds, isEmpty);
      expect(secondRestored.effectiveStartDate, isNull);
      expect(secondRestored.effectiveEndDate, isNull);
    },
  );

  test(
    'malformed work-code metadata fails before restore changes saved records',
    () async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      final existingEvent = ScheduleItem(
        id: 'synthetic-existing-backup-sentinel',
        kind: ScheduleKind.personal,
        title: 'Synthetic existing event',
        startDate: CivilDate(2026, 12, 2),
        intervals: const [],
        allDay: true,
      );
      await ScheduleRepository(database).save(existingEvent);
      await WorkCodeLegendRepository(database).save(
        const WorkCodeLegend(
          id: 'synthetic-existing-code',
          employer: 'Synthetic workplace',
          code: 'KEEP',
        ),
      );
      final malformedBytes = await _encryptedBackupWithPayload(
        {
          'format': 'shift-study-schedule',
          'version': 10,
          'createdAt': '2026-12-02T12:00:00.000Z',
          'events': <Object>[
            {
              'id': 'synthetic-malformed-backup-event',
              'kind': 'personal',
              'title': 'Must not be restored',
              'startDate': '2026-12-03',
              'intervals': <Object>[],
              'allDay': true,
            },
          ],
          'workCodeLegends': [
            {
              'id': 'synthetic-malformed-code',
              'code': 'BAD',
              'timeWindows': [
                {
                  'startMinute': 420,
                  'endMinute': 900,
                  'endDayOffset': 'same-day',
                },
              ],
            },
          ],
        },
        passphrase,
        version: 10,
      );

      Future<void> decodeAndRestore() async {
        final backup = await codec.decode(
          malformedBytes,
          passphrase: passphrase,
        );
        await const ScheduleBackupRestoreService().restore(
          database,
          backup,
          replaceExisting: true,
        );
      }

      await expectLater(decodeAndRestore(), throwsA(isA<FormatException>()));

      final savedEvents = await ScheduleRepository(database).getItems();
      expect(savedEvents, hasLength(1));
      expect(savedEvents.single.id, existingEvent.id);
      expect(savedEvents.single.title, existingEvent.title);
      final definitions = await WorkCodeLegendRepository(database).getItems();
      expect(definitions, hasLength(1));
      expect(definitions.single.id, 'synthetic-existing-code');
      expect(definitions.single.code, 'KEEP');
    },
  );

  test('failed Replace rolls back schedules already written in transaction',
      () async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final repository = ScheduleRepository(database);
    final existing = ScheduleItem(
      id: 'synthetic-rollback-existing',
      kind: ScheduleKind.personal,
      title: 'Keep this event',
      startDate: CivilDate(2026, 12, 2),
      intervals: const [],
      allDay: true,
    );
    await repository.save(existing);

    final incoming = ScheduleItem(
      id: 'synthetic-rollback-incoming',
      kind: ScheduleKind.personal,
      title: 'Do not keep this event',
      startDate: CivilDate(2026, 12, 3),
      intervals: const [],
      allDay: true,
    );
    final invalidBackup = ScheduleBackup(
      createdAt: DateTime.utc(2026, 12, 3),
      items: [incoming],
      workCodeLegends: const [
        WorkCodeLegend(
          id: 'synthetic-invalid-code',
          employer: 'Synthetic workplace',
          code: '',
        ),
      ],
    );

    await expectLater(
      const ScheduleBackupRestoreService().restore(
        database,
        invalidBackup,
        replaceExisting: true,
      ),
      throwsA(isA<FormatException>()),
    );
    final saved = await repository.getItems();
    expect(saved, hasLength(1));
    expect(saved.single.id, existing.id);
    expect(saved.single.title, existing.title);
  });

  test(
    'schedule backup still round-trips events and linked schedule data',
    () async {
      final item = ScheduleItem(
        id: 'synthetic-schedule-only',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.training,
        title: 'Synthetic training session',
        startDate: CivilDate(2026, 10, 6),
        intervals: [EventInterval.sameDay(startMinute: 480, endMinute: 1020)],
        employerName: 'Synthetic workplace',
        code: 'TR',
        supervisorName: 'Synthetic supervisor',
      );
      final bytes = await codec.encode(
        [item],
        passphrase: passphrase,
        workCodeLegends: const [
          WorkCodeLegend(
            id: 'synthetic-training-code',
            employer: 'Synthetic workplace',
            code: 'TR',
            assignmentDetails: 'Training',
          ),
        ],
        supervisors: const [
          SupervisorProfile(
            id: 'synthetic-supervisor',
            name: 'Synthetic supervisor',
          ),
        ],
      );

      final restored = await codec.decode(bytes, passphrase: passphrase);
      expect(restored.items.single.title, item.title);
      expect(restored.items.single.workCategory, WorkCategory.training);
      expect(restored.items.single.supervisorName, item.supervisorName);
      expect(restored.workCodeLegends.single.code, 'TR');
      expect(restored.supervisors.single.name, 'Synthetic supervisor');
    },
  );

  test('encrypted backup round-trips a completed call-out', () async {
    final item = ScheduleItem(
      id: 'synthetic-completed-call-out',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.callOut,
      title: 'Call-out shift',
      startDate: CivilDate(2026, 12, 5),
      timeZoneId: 'America/Barbados',
      intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 780)],
      isCompleted: true,
      actualIntervals: [
        EventInterval.sameDay(startMinute: 540, endMinute: 810),
      ],
    );

    final bytes = await codec.encode([item], passphrase: passphrase);
    final restored = await codec.decode(bytes, passphrase: passphrase);

    expect(restored.items.single.workCategory, WorkCategory.callOut);
    expect(restored.items.single.isCompleted, isTrue);
    expect(restored.items.single.intervals, item.intervals);
    expect(restored.items.single.actualIntervals, item.actualIntervals);
  });

  test(
    'work-code definitions accepted by the directory remain backupable',
    () async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      const definition = WorkCodeLegend(
        id: 'synthetic-general-code',
        code: 'AM',
        assignmentDetails: 'Morning work block',
      );
      final repository = WorkCodeLegendRepository(database);
      await repository.save(definition);

      final bytes = await codec.encode(
        const [],
        passphrase: passphrase,
        workCodeLegends: await repository.getItems(),
      );
      final restored = await codec.decode(bytes, passphrase: passphrase);

      expect(restored.workCodeLegends.single.id, definition.id);
      expect(restored.workCodeLegends.single.employer, '');
      expect(restored.workCodeLegends.single.code, 'AM');
      expect(
        restored.workCodeLegends.single.assignmentDetails,
        'Morning work block',
      );
    },
  );

  test(
    'encrypted backup preserves same-code time variants in one period',
    () async {
      const variants = [
        WorkCodeLegend(
          id: 'synthetic-am-early',
          employer: 'Synthetic workplace',
          code: 'AM',
          assignmentDetails: 'Synthetic early work block',
          effectiveStartDate: CivilDate(2026, 12, 1),
          effectiveEndDate: CivilDate(2026, 12, 15),
          timeWindows: [WorkCodeTimeWindow(startMinute: 360, endMinute: 900)],
        ),
        WorkCodeLegend(
          id: 'synthetic-am-late',
          employer: 'Synthetic workplace',
          code: 'AM',
          assignmentDetails: 'Synthetic late work block',
          effectiveStartDate: CivilDate(2026, 12, 1),
          effectiveEndDate: CivilDate(2026, 12, 15),
          timeWindows: [WorkCodeTimeWindow(startMinute: 720, endMinute: 1020)],
        ),
      ];

      final bytes = await codec.encode(
        const [],
        passphrase: passphrase,
        workCodeLegends: variants,
      );
      final restored = await codec.decode(bytes, passphrase: passphrase);

      expect(restored.workCodeLegends, hasLength(2));
      expect(restored.workCodeLegends.map((entry) => entry.id), [
        'synthetic-am-early',
        'synthetic-am-late',
      ]);
      expect(
        restored.workCodeLegends.map(
          (entry) => entry.timeWindows.single.startMinute,
        ),
        [360, 720],
      );
    },
  );

  test(
    'backup encode rejects more work-code definitions than decode accepts',
    () async {
      final definitions = List<WorkCodeLegend>.generate(
        ScheduleBackupCodec.maxItems + 1,
        (index) => WorkCodeLegend(
          id: 'synthetic-code-$index',
          employer: 'Synthetic workplace $index',
          code: 'CODE$index',
          assignmentDetails: 'Synthetic work assignment',
        ),
        growable: false,
      );

      await expectLater(
        codec.encode(
          const [],
          passphrase: passphrase,
          workCodeLegends: definitions,
        ),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'message',
            'This backup contains too many roster codes.',
          ),
        ),
      );
    },
  );

  test('legacy backup rejects invalid import history totals', () async {
    final bytes = await _encryptedBackupWithPayload(
      {
        'format': 'shift-study-schedule',
        'version': 8,
        'createdAt': '2026-11-22T00:00:00.000Z',
        'events': <Object>[],
        'importHistory': [
          {
            'sourceType': 'csv',
            'importedAt': '2026-11-22T00:00:00.000Z',
            'parserVersion': '1',
            'proposedCount': 3,
            'acceptedCount': 1,
            'rejectedCount': 1,
            'skippedCount': 0,
            'warningsCount': 0,
          },
        ],
      },
      passphrase,
      version: 8,
    );
    await expectLater(
      codec.decode(bytes, passphrase: passphrase),
      throwsA(isA<FormatException>()),
    );
  });

  test(
    'encrypted backup round-trips split, overnight, recurrence and deadlines',
    () async {
      final source = [
        ScheduleItem(
          id: 'synthetic-overnight',
          kind: ScheduleKind.work,
          title: 'Synthetic split night shift',
          startDate: CivilDate(2026, 11, 6),
          timeZoneId: 'America/Halifax',
          intervals: [
            EventInterval(
              startDayOffset: 0,
              startMinute: 1320,
              endDayOffset: 1,
              endMinute: 120,
            ),
            EventInterval(
              startDayOffset: 1,
              startMinute: 600,
              endDayOffset: 1,
              endMinute: 720,
            ),
          ],
          workCategory: WorkCategory.shift,
          code: 'QX',
          employerName: 'Synthetic Air',
          departmentName: 'Synthetic ramp operations',
          jobRole: 'Ramp agent',
          codeMeaning: 'Synthetic ramp duty',
          coworkers: const ['Synthetic teammate'],
          reminderMinutesBefore: 30,
          reportingInstruction: 'Synthetic report at service desk',
          supervisorName: 'Synthetic supervisor',
          supervisorPhone: '+1 246 555 0100 ext 3',
          contactName: 'Synthetic operations desk',
          contactPhone: '+1 246 555 0101',
        ),
        ScheduleItem(
          id: 'synthetic-recurring-class',
          kind: ScheduleKind.classSession,
          title: 'Synthetic recurring class',
          academicTermId: 'synthetic-term-1',
          startDate: CivilDate(2026, 11, 2),
          timeZoneId: 'America/Halifax',
          intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 600)],
          code: 'SYN1000',
          location: 'Room 100',
          notes: 'Bring notes',
          recurrence: WeeklyRecurrence(
            weekdays: {DateTime.monday, DateTime.wednesday},
            until: CivilDate(2026, 12, 1),
            exceptionDates: {CivilDate(2026, 11, 4)},
          ),
        ),
        ScheduleItem(
          id: 'synthetic-assignment',
          kind: ScheduleKind.deadline,
          title: 'Synthetic assignment due',
          startDate: CivilDate(2026, 11, 12),
          intervals: const [],
          deadlineType: DeadlineType.assignment,
          isCompleted: true,
        ),
        ScheduleItem(
          id: 'synthetic-exam',
          kind: ScheduleKind.deadline,
          title: 'Synthetic examination',
          startDate: CivilDate(2026, 11, 20),
          intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 660)],
          deadlineType: DeadlineType.examination,
        ),
        ScheduleItem(
          id: 'synthetic-imported-all-day',
          kind: ScheduleKind.personal,
          title: 'Synthetic imported day',
          startDate: CivilDate(2026, 11, 21),
          intervals: const [],
          allDay: true,
          importProvenance: ScheduleImportProvenance(
            format: 'iCalendar 2.0',
            uid: 'qa-day@example.test',
            sourceName: 'synthetic.ics',
            sourceText:
                'BEGIN:VEVENT\\r\\nUID:qa-day@example.test\\r\\nEND:VEVENT',
            importedAt: DateTime.utc(2026, 11, 6, 12),
          ),
        ),
        ScheduleItem(
          id: 'synthetic-overtime',
          kind: ScheduleKind.work,
          title: 'Synthetic overtime cover',
          startDate: CivilDate(2026, 11, 22),
          timeZoneId: 'America/Barbados',
          intervals: [
            EventInterval.sameDay(startMinute: 1080, endMinute: 1260),
          ],
          workCategory: WorkCategory.overtime,
          isCompleted: true,
          actualIntervals: [
            EventInterval.sameDay(startMinute: 1080, endMinute: 1350),
          ],
        ),
        ScheduleItem(
          id: 'synthetic-confirmed-training',
          kind: ScheduleKind.work,
          title: 'Synthetic attended training',
          startDate: CivilDate(2026, 11, 5),
          intervals: [EventInterval.sameDay(startMinute: 600, endMinute: 1020)],
          workCategory: WorkCategory.training,
          isCompleted: true,
        ),
      ];
      final createdAt = DateTime.utc(2026, 11, 6, 12);
      final bytes = await codec.encode(
        source,
        passphrase: passphrase,
        createdAt: createdAt,
        workCodeLegends: const [
          WorkCodeLegend(
            id: 'synthetic-legend-qx',
            employer: 'Synthetic Air',
            code: 'QX',
            effectiveStartDate: CivilDate(2026, 11, 1),
            effectiveEndDate: CivilDate(2026, 11, 30),
            meaning: 'Synthetic ramp duty',
            timeWindows: [
              WorkCodeTimeWindow(startMinute: 360, endMinute: 540),
              WorkCodeTimeWindow(startMinute: 720, endMinute: 960),
            ],
            flightIds: ['QQ100', 'QQ200'],
          ),
        ],
        academicTerms: [
          AcademicTerm(
            id: 'synthetic-term-1',
            institution: 'Example University',
            name: 'Semester One',
            startDate: CivilDate(2026, 9, 1),
            endDate: CivilDate(2026, 12, 15),
          ),
        ],
        supervisors: const [
          SupervisorProfile(
            id: 'synthetic-supervisor-1',
            name: 'Sample Supervisor',
            type: SupervisorType.acting,
            phone: '555-0100',
            notes: 'Synthetic backup contact',
          ),
        ],
        overtimeAdjustments: [
          WorkOvertimeAdjustment(
            shiftItemId: 'synthetic-overnight',
            occurrenceDate: CivilDate(2026, 11, 6),
            minutes: 90,
            isCompleted: true,
            completedAt: DateTime.utc(2026, 11, 6, 22, 17),
            actualWorkingTimes: '22:00–06:30',
            flightAssignment: 'Synthetic airline · AB123',
            supervisorName: 'Synthetic supervisor',
            mealAllowanceReceived: true,
            doubleDay: true,
            submissionStatus: WorkOvertimeSubmissionStatus.submitted,
            notes: 'Synthetic submission note',
          ),
        ],
        finishTimeCorrections: [
          WorkFinishTimeCorrection(
            id: 'synthetic-finish-correction-1',
            shiftItemId: 'synthetic-overnight',
            occurrenceDate: CivilDate(2026, 11, 6),
            previousCompletedAt: DateTime.utc(2026, 11, 7, 5, 30),
            correctedCompletedAt: DateTime.utc(2026, 11, 7, 5, 45),
            correctedAt: DateTime.utc(2026, 11, 7, 12),
          ),
        ],
        occurrenceCoworkers: [
          WorkOccurrenceCoworkers(
            shiftItemId: 'synthetic-overnight',
            occurrenceDate: CivilDate(2026, 11, 6),
            rosterCode: 'QX',
            employerName: 'Synthetic Air',
            coworkers: const ['Synthetic Ramp Team'],
          ),
        ],
      );

      expect(utf8.decode(bytes), isNot(contains('Synthetic recurring class')));
      final decoded = await codec.decode(bytes, passphrase: passphrase);
      expect(decoded.createdAt, createdAt);
      expect(decoded.items, hasLength(source.length));
      expect(
        decoded.items.map((item) => item.id),
        source.map((item) => item.id),
      );
      expect(decoded.items.first.intervals, source.first.intervals);
      expect(decoded.items.first.reminderMinutesBefore, 30);
      expect(
        decoded.items
            .singleWhere((item) => item.id == 'synthetic-overtime')
            .workCategory,
        WorkCategory.overtime,
      );
      final overtime = decoded.items.singleWhere(
        (item) => item.id == 'synthetic-overtime',
      );
      expect(overtime.isCompleted, isTrue);
      expect(overtime.intervals.single.endMinute, 1260);
      expect(overtime.actualIntervals!.single.endMinute, 1350);
      expect(decoded.items.first.codeMeaning, 'Synthetic ramp duty');
      expect(decoded.items.first.employerName, 'Synthetic Air');
      expect(decoded.items.first.departmentName, 'Synthetic ramp operations');
      expect(decoded.items.first.jobRole, 'Ramp agent');
      expect(decoded.items.first.coworkers, ['Synthetic teammate']);
      expect(decoded.workCodeLegends.single.code, 'QX');
      expect(
        decoded.workCodeLegends.single.effectiveStartDate,
        const CivilDate(2026, 11, 1),
      );
      expect(
        decoded.workCodeLegends.single.effectiveEndDate,
        const CivilDate(2026, 11, 30),
      );
      expect(decoded.workCodeLegends.single.flightIds, ['QQ100', 'QQ200']);
      expect(decoded.workCodeLegends.single.timeWindows, const [
        WorkCodeTimeWindow(startMinute: 360, endMinute: 540),
        WorkCodeTimeWindow(startMinute: 720, endMinute: 960),
      ]);
      expect(decoded.academicTerms.single.name, 'Semester One');
      expect(decoded.supervisors, const [
        SupervisorProfile(
          id: 'synthetic-supervisor-1',
          name: 'Sample Supervisor',
          type: SupervisorType.acting,
          phone: '555-0100',
          notes: 'Synthetic backup contact',
        ),
      ]);
      expect(decoded.overtimeAdjustments, [
        WorkOvertimeAdjustment(
          shiftItemId: 'synthetic-overnight',
          occurrenceDate: CivilDate(2026, 11, 6),
          minutes: 90,
          isCompleted: true,
          completedAt: DateTime.utc(2026, 11, 6, 22, 17),
          actualWorkingTimes: '22:00–06:30',
          flightAssignment: 'Synthetic airline · AB123',
          supervisorName: 'Synthetic supervisor',
          mealAllowanceReceived: true,
          doubleDay: true,
          submissionStatus: WorkOvertimeSubmissionStatus.submitted,
          notes: 'Synthetic submission note',
        ),
      ]);
      expect(decoded.finishTimeCorrections, hasLength(1));
      final finishCorrection = decoded.finishTimeCorrections.single;
      expect(finishCorrection.id, 'synthetic-finish-correction-1');
      expect(finishCorrection.shiftItemId, 'synthetic-overnight');
      expect(finishCorrection.occurrenceDate, CivilDate(2026, 11, 6));
      expect(
        finishCorrection.previousCompletedAt,
        DateTime.utc(2026, 11, 7, 5, 30),
      );
      expect(
        finishCorrection.correctedCompletedAt,
        DateTime.utc(2026, 11, 7, 5, 45),
      );
      expect(finishCorrection.correctedAt, DateTime.utc(2026, 11, 7, 12));
      expect(decoded.occurrenceCoworkers.single.coworkers, [
        'Synthetic Ramp Team',
      ]);
      expect(decoded.preferences, isEmpty);
      expect(decoded.widgetProfiles, isEmpty);
      expect(decoded.importHistory, isEmpty);
      expect(decoded.items[1].academicTermId, 'synthetic-term-1');
      expect(
        decoded.items.first.reportingInstruction,
        'Synthetic report at service desk',
      );
      expect(decoded.items.first.supervisorName, 'Synthetic supervisor');
      expect(decoded.items.first.supervisorPhone, '+1 246 555 0100 ext 3');
      expect(decoded.items.first.contactName, 'Synthetic operations desk');
      expect(decoded.items.first.contactPhone, '+1 246 555 0101');
      expect(decoded.items[1].recurrence!.weekdays, {
        DateTime.monday,
        DateTime.wednesday,
      });
      expect(decoded.items[1].recurrence!.exceptionDates, {
        CivilDate(2026, 11, 4),
      });
      expect(decoded.items[2].hasNoTime, isTrue);
      expect(decoded.items[2].deadlineType, DeadlineType.assignment);
      expect(decoded.items[2].isCompleted, isTrue);
      expect(decoded.items[3].deadlineType, DeadlineType.examination);
      expect(decoded.items[4].allDay, isTrue);
      expect(
        decoded.items[4].importProvenance!.sourceText,
        source[4].importProvenance!.sourceText,
      );
      expect(decoded.items.last.workCategory, WorkCategory.training);
      expect(decoded.items.last.isCompleted, isTrue);

      await expectLater(
        codec.decode(bytes, passphrase: 'wrong-backup-passphrase'),
        throwsA(isA<FormatException>()),
      );
    },
  );

  test(
    'version 1 encrypted backup restores legacy single-window codes',
    () async {
      final bytes = await _legacyVersionOneBackup(passphrase);
      final decoded = await codec.decode(bytes, passphrase: passphrase);
      expect(decoded.workCodeLegends.single.timeWindows, const [
        WorkCodeTimeWindow(startMinute: 360, endMinute: 540),
      ]);
    },
  );

  test(
    'new backup envelope identifies the schedule-only format version',
    () async {
      final bytes = await codec.encode(const [], passphrase: passphrase);
      final envelope = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
      expect(envelope['version'], 11);
    },
  );

  test(
    'version 9 encrypted backup remains readable without correction history',
    () async {
      final bytes = await _encryptedBackupWithPayload(
        {
          'format': 'shift-study-schedule',
          'version': 9,
          'createdAt': '2026-11-23T12:00:00.000Z',
          'events': <Object>[],
        },
        passphrase,
        version: 9,
      );

      final restored = await codec.decode(bytes, passphrase: passphrase);

      expect(restored.finishTimeCorrections, isEmpty);
    },
  );

  test(
    'version 11 backup round-trips actual scheduled and unscheduled work',
    () async {
      final shift = ScheduleItem(
        id: 'synthetic-session-parent',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.shift,
        title: 'Synthetic rostered shift',
        startDate: const CivilDate(2026, 12, 12),
        intervals: [EventInterval.sameDay(startMinute: 480, endMinute: 960)],
      );
      final scheduled = WorkSession(
        id: 'synthetic-scheduled-session',
        scheduleItemId: shift.id,
        occurrenceDate: shift.startDate,
        title: shift.title,
        category: WorkCategory.shift,
        intervals: [
          WorkSessionInterval(
            startedAt: DateTime.utc(2026, 12, 12, 11),
            endedAt: DateTime.utc(2026, 12, 12, 15),
          ),
          WorkSessionInterval(
            startedAt: DateTime.utc(2026, 12, 12, 16),
            endedAt: DateTime.utc(2026, 12, 12, 21),
          ),
        ],
        completedAt: DateTime.utc(2026, 12, 12, 21),
      );
      final unscheduled = WorkSession(
        id: 'synthetic-unscheduled-callout',
        occurrenceDate: const CivilDate(2026, 12, 12),
        title: 'Synthetic extra cover',
        category: WorkCategory.callOut,
        employerName: 'Synthetic employer',
        code: 'PM',
        supervisorName: 'Synthetic supervisor',
        coworkers: const ['Synthetic coworker'],
        intervals: [
          WorkSessionInterval(
            startedAt: DateTime.utc(2026, 12, 12, 14),
            endedAt: DateTime.utc(2026, 12, 12, 18),
          ),
        ],
        completedAt: DateTime.utc(2026, 12, 12, 18),
      );

      final bytes = await codec.encode(
        [shift],
        passphrase: passphrase,
        workSessions: [scheduled, unscheduled],
      );
      final restored = await codec.decode(bytes, passphrase: passphrase);

      expect(restored.workSessions, [scheduled, unscheduled]);
      expect(restored.items.single.intervals, shift.intervals);
    },
  );

  group('backup restore parity', () {
    test('linked work retains the original shift title and code', () async {
      var db = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(() => db.close());
      const service = ScheduleBackupRestoreService();
      final shift = ScheduleItem(
        id: 'synthetic-long-shift',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.shift,
        title: 'Synthetic shift'.padRight(513, 'x'),
        code: 'REF'.padRight(257, 'y'),
        startDate: const CivilDate(2031, 6, 5),
        intervals: [EventInterval.sameDay(startMinute: 480, endMinute: 720)],
      );
      await ScheduleRepository(db).save(shift);
      final sessions = WorkSessionRepository(db);
      final earlier = await sessions.startUnscheduled(
        title: 'Synthetic earlier task',
        category: WorkCategory.shift,
        occurrenceDate: shift.startDate,
        startedAt: DateTime.utc(2031, 6, 5, 7),
      );
      final paused = await sessions.pause(
        earlier.id,
        pausedAt: DateTime.utc(2031, 6, 5, 7, 30),
      );
      final session = await sessions.startScheduled(
        shift,
        shift.startDate,
        startedAt: DateTime.utc(2031, 6, 5, 8),
      );
      await ScheduleRepository(db)
          .save(shift.copyWith(title: 'Revised title', code: 'Y'));
      final bytes = await service.createBackup(db, passphrase: passphrase);
      await db.close();
      db = ScheduleDatabase.forTesting(NativeDatabase.memory());
      final backup = await codec.decode(bytes, passphrase: passphrase);
      await service.restore(db, backup, replaceExisting: true);
      final item = (await ScheduleRepository(db).getItems()).single;
      expect(item.id, shift.id);
      expect(item.title, 'Revised title');
      expect(item.code, 'Y');
      expect(
        await WorkSessionRepository(db).getAll(),
        unorderedEquals([paused, session]),
      );
    });

    test('historical names retain their original assignment scope', () async {
      final shift = ScheduleItem(
        id: 'synthetic-historical-parent',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.shift,
        title: 'Synthetic duty',
        code: 'NEW',
        employerName: 'Employer B',
        startDate: const CivilDate(2031, 6, 5),
        intervals: [EventInterval.sameDay(startMinute: 480, endMinute: 720)],
      );
      final bytes = await codec.encode(
        [shift],
        passphrase: passphrase,
        occurrenceCoworkers: [
          WorkOccurrenceCoworkers(
            shiftItemId: shift.id,
            occurrenceDate: shift.startDate,
            historical: true,
            rosterCode: shift.code!,
            employerName: shift.employerName,
            originalRosterCode: 'OLD',
            originalEmployerName: 'Employer A',
            coworkers: const ['Synthetic worker'],
          ),
        ],
      );
      final backup = await codec.decode(bytes, passphrase: passphrase);
      final entry = backup.occurrenceCoworkers.single;
      expect(entry.historical, isTrue);
      expect(entry.associations, isEmpty);
      expect(entry.originalRosterCode, 'OLD');
      expect(entry.originalEmployerName, 'Employer A');
      expect(entry.matchesCurrentScope, isFalse);
    });

    test('oversized tracked text cannot create an unreadable file', () async {
      final session = WorkSession(
        id: 'synthetic-long-title',
        occurrenceDate: const CivilDate(2031, 6, 5),
        title: 'Synthetic'.padRight(16385, 'x'),
        category: WorkCategory.shift,
        intervals: [WorkSessionInterval(startedAt: DateTime.utc(2031, 6, 5))],
      );
      await expectLater(
        codec.encode(const [], passphrase: passphrase, workSessions: [session]),
        throwsFormatException,
      );
    });

    test('duplicate roster definition IDs fail before file creation', () async {
      await expectLater(
        codec.encode(
          const [],
          passphrase: passphrase,
          workCodeLegends: const [
            WorkCodeLegend(id: 'synthetic-duplicate', code: 'X'),
            WorkCodeLegend(id: 'synthetic-duplicate', code: 'Y'),
          ],
        ),
        throwsFormatException,
      );
    });

    test('two running timers fail before file creation', () async {
      WorkSession active(String id) => WorkSession(
        id: id,
        occurrenceDate: const CivilDate(2031, 6, 5),
        title: 'Synthetic task',
        category: WorkCategory.shift,
        intervals: [WorkSessionInterval(startedAt: DateTime.utc(2031, 6, 5))],
      );
      await expectLater(
        codec.encode(
          const [],
          passphrase: passphrase,
          workSessions: [active('synthetic-a'), active('synthetic-b')],
        ),
        throwsFormatException,
      );
    });
  });

  test('decode rejects malformed finish-time correction timestamps', () async {
    final shift = ScheduleItem(
      id: 'synthetic-correction-shift',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.shift,
      title: 'Synthetic shift',
      startDate: CivilDate(2026, 12, 4),
      intervals: [EventInterval.sameDay(startMinute: 480, endMinute: 960)],
    );
    final validBytes = await codec.encode([shift], passphrase: passphrase);
    final payload = await _decryptPayload(validBytes, passphrase);
    payload['workFinishTimeCorrections'] = [
      {
        'id': 'synthetic-invalid-correction',
        'shiftItemId': shift.id,
        'occurrenceDate': '2026-12-04',
        'previousCompletedAt': '2026-12-04T14:00:00.000Z',
        'correctedCompletedAt': 'not-a-time',
        'correctedAt': '2026-12-04T19:00:00.000Z',
      },
    ];
    final malformedBytes = await _encryptedBackupWithPayload(
      payload,
      passphrase,
      version: 10,
    );

    await expectLater(
      codec.decode(malformedBytes, passphrase: passphrase),
      throwsA(isA<FormatException>()),
    );
  });

  test(
    'decode rejects finish-time corrections linked to a missing shift',
    () async {
      final shift = ScheduleItem(
        id: 'synthetic-unlinked-correction-shift',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.shift,
        title: 'Synthetic shift',
        startDate: CivilDate(2026, 12, 4),
        intervals: [EventInterval.sameDay(startMinute: 480, endMinute: 960)],
      );
      final validBytes = await codec.encode([shift], passphrase: passphrase);
      final payload = await _decryptPayload(validBytes, passphrase);
      payload['workFinishTimeCorrections'] = [
        {
          'id': 'synthetic-unlinked-correction',
          'shiftItemId': 'not-in-backup',
          'occurrenceDate': '2026-12-04',
          'previousCompletedAt': '2026-12-04T14:00:00.000Z',
          'correctedCompletedAt': '2026-12-04T14:15:00.000Z',
          'correctedAt': '2026-12-04T19:00:00.000Z',
        },
      ];
      final unlinkedBytes = await _encryptedBackupWithPayload(
        payload,
        passphrase,
        version: 10,
      );

      await expectLater(
        codec.decode(unlinkedBytes, passphrase: passphrase),
        throwsA(isA<FormatException>()),
      );
    },
  );

  test('backup round-trips Call-out finish-time correction history', () async {
    final callOut = ScheduleItem(
      id: 'synthetic-call-out-backup-correction',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.callOut,
      title: 'Synthetic call-out',
      startDate: CivilDate(2026, 12, 4),
      intervals: [EventInterval.sameDay(startMinute: 480, endMinute: 960)],
    );
    final correction = WorkFinishTimeCorrection(
      id: 'synthetic-call-out-time-correction',
      shiftItemId: callOut.id,
      occurrenceDate: callOut.startDate,
      previousCompletedAt: DateTime.utc(2026, 12, 4, 14),
      correctedCompletedAt: DateTime.utc(2026, 12, 4, 14, 15),
      correctedAt: DateTime.utc(2026, 12, 4, 18),
    );

    final bytes = await codec.encode(
      [callOut],
      passphrase: passphrase,
      overtimeAdjustments: [
        WorkOvertimeAdjustment(
          shiftItemId: callOut.id,
          occurrenceDate: callOut.startDate,
          minutes: 0,
          isCompleted: true,
          completedAt: correction.correctedCompletedAt,
        ),
      ],
      finishTimeCorrections: [correction],
    );
    final decoded = await codec.decode(bytes, passphrase: passphrase);

    expect(decoded.overtimeAdjustments.single.minutes, 0);
    expect(decoded.overtimeAdjustments.single.isCompleted, isTrue);
    expect(
      decoded.overtimeAdjustments.single.completedAt,
      correction.correctedCompletedAt,
    );
    expect(decoded.finishTimeCorrections, [correction]);
  });

  test(
    'version 7 backup remains readable without widget setup profiles',
    () async {
      final bytes = await _encryptedBackupWithPayload(
        {
          'format': 'shift-study-schedule',
          'version': 7,
          'createdAt': '2026-11-23T12:00:00.000Z',
          'events': <Object>[],
        },
        passphrase,
        version: 7,
      );

      final restored = await codec.decode(bytes, passphrase: passphrase);
      expect(restored.widgetProfiles, isEmpty);
    },
  );

  test('schedule backup leaves newly chosen app settings untouched', () async {
    final sourceDatabase = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(sourceDatabase.close);

    final sourcePreferences = PreferencesRepository(sourceDatabase);
    await sourcePreferences.setScheduleMode(ScheduleMode.workAndSchool);
    await sourcePreferences.set24HourTime(true);
    await sourcePreferences.setTheme(ThemePreference.dark);
    await sourcePreferences.setAccentTheme(AccentTheme.violet);
    await sourcePreferences.setCalendarColor(
      CalendarColorCategory.work,
      0xff123456,
    );
    await sourcePreferences.setWeatherEnabled(true);
    await sourcePreferences.setWeatherLocation(
      '{"name":"Synthetic Bridgetown","latitude":13.1,"longitude":-59.6}',
    );
    await sourcePreferences.setWeatherLocations(
      '[{"name":"Synthetic Bridgetown"},{"name":"Synthetic Bristol"}]',
    );
    await sourcePreferences.setWeatherLayout(WeatherLayout.moreDetails);
    await sourcePreferences.setWeatherMetric(WeatherMetric.feelsLike, true);
    await sourcePreferences.setWeatherMetric(WeatherMetric.rainChance, false);
    await sourcePreferences.setOvertimeThreshold(
      'Synthetic Airport',
      8 * 60,
      multiplier: 1.75,
    );
    final directoryPreferences = WorkDirectoryPreferences.defaults
        .update(WorkDirectorySectionId.codes, label: 'Patterns')
        .update(WorkDirectorySectionId.coworkers, enabled: false);
    await sourcePreferences.setWorkDirectory(directoryPreferences);
    final plannerPreferences = PlannerPersonalizationPreferences(
      work: WorkProfilePreferences(
        industry: 'Synthetic industry',
        occupation: 'Synthetic role',
        usesRosterCodes: RosterCodeUsage.yes,
      ),
      study: StudyProfilePreferences(
        institution: 'Synthetic institute',
        courses: ['Synthetic course'],
      ),
    );
    await sourcePreferences.setPlannerPersonalization(plannerPreferences);

    final shift = ScheduleItem(
      id: 'synthetic-timezone-roundtrip',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.shift,
      title: 'Synthetic timezone shift',
      startDate: CivilDate(2026, 11, 24),
      timeZoneId: 'America/Barbados',
      intervals: [EventInterval.sameDay(startMinute: 600, endMinute: 1080)],
    );
    final sourceSchedule = ScheduleRepository(sourceDatabase);
    await sourceSchedule.save(shift);

    // Schedule-specific time zones are retained; app settings are not.
    final bytes = await codec.encode(
      await sourceSchedule.getItems(),
      passphrase: passphrase,
    );
    final decoded = await codec.decode(bytes, passphrase: passphrase);
    expect(decoded.preferences, isEmpty);
    await sourceDatabase.close();

    final restoredDatabase = ScheduleDatabase.forTesting(
      NativeDatabase.memory(),
    );
    addTearDown(restoredDatabase.close);

    final restoredSchedule = ScheduleRepository(restoredDatabase);
    await PreferencesRepository(restoredDatabase)
        .setTheme(ThemePreference.light);
    await restoredDatabase.transaction(() async {
      await restoredSchedule.restoreItems(decoded.items, replaceExisting: true);
    });

    expect(await restoredDatabase.getPreferences(), {'theme': 'light'});
    final restoredPreferences = await PreferencesRepository(restoredDatabase)
        .load();
    expect(restoredPreferences.theme, ThemePreference.light);
    expect(restoredPreferences.personalization.work.workplace, isNull);
    expect(restoredPreferences.personalization.study.institution, isNull);
    expect(
      (await restoredSchedule.getItems()).single.timeZoneId,
      'America/Barbados',
    );
  });

  test(
    'backup rejects occurrence coworkers on an invalid shift date',
    () async {
      await expectLater(
        codec.encode(
          [
            ScheduleItem(
              id: 'synthetic-once-shift',
              kind: ScheduleKind.work,
              workCategory: WorkCategory.shift,
              title: 'Synthetic one-time shift',
              startDate: CivilDate(2026, 11, 24),
              intervals: [
                EventInterval.sameDay(startMinute: 600, endMinute: 1020),
              ],
              code: 'A1',
              employerName: 'Synthetic employer',
            ),
          ],
          passphrase: passphrase,
          occurrenceCoworkers: [
            WorkOccurrenceCoworkers(
              shiftItemId: 'synthetic-once-shift',
              occurrenceDate: CivilDate(2026, 11, 25),
              rosterCode: 'A1',
              employerName: 'Synthetic employer',
              coworkers: const ['Synthetic Sam'],
            ),
          ],
        ),
        throwsA(isA<FormatException>()),
      );
    },
  );

  test('backup rejects overtime references to missing shifts', () async {
    await expectLater(
      codec.encode(
        const [],
        passphrase: passphrase,
        overtimeAdjustments: [
          WorkOvertimeAdjustment(
            shiftItemId: 'missing-shift',
            occurrenceDate: CivilDate(2026, 11, 22),
            minutes: 60,
          ),
        ],
      ),
      throwsA(isA<FormatException>()),
    );
  });

  test('double day with no extra time survives encrypted restore', () async {
    final shift = ScheduleItem(
      id: 'double-day',
      kind: ScheduleKind.work,
      title: 'Synthetic shift',
      startDate: CivilDate(2026, 12, 25),
      intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 780)],
      workCategory: WorkCategory.shift,
    );
    final adjustment = WorkOvertimeAdjustment(
      shiftItemId: shift.id,
      occurrenceDate: shift.startDate,
      minutes: 0,
      doubleDay: true,
    );
    final bytes = await codec.encode(
      [shift],
      passphrase: passphrase,
      overtimeAdjustments: [adjustment],
    );
    expect(jsonDecode(utf8.decode(bytes))['version'], 12);
    final restored = await codec.decode(bytes, passphrase: passphrase);
    expect(restored.overtimeAdjustments.single, adjustment);
    final payload = await _decryptPayload(bytes, passphrase);
    payload['workOvertimeAdjustments'].single['doubleDay'] = 'true';
    final invalid = await _encryptedBackupWithPayload(
      payload, passphrase, version: 12,
    );
    await expectLater(
      codec.decode(invalid, passphrase: passphrase),
      throwsA(isA<FormatException>()),
    );
  });

  test('backup rejects a non-boolean overtime completion flag', () async {
    final bytes = await _encryptedBackupWithPayload({
      'format': 'shift-study-schedule',
      'version': 2,
      'createdAt': '2026-11-23T12:00:00.000Z',
      'events': [
        {
          'id': 'synthetic-backup-shift',
          'kind': 'work',
          'title': 'Synthetic shift',
          'startDate': '2026-11-22',
          'intervals': [
            {
              'startDayOffset': 0,
              'startMinute': 540,
              'endDayOffset': 0,
              'endMinute': 600,
            },
          ],
          'workCategory': 'shift',
        },
      ],
      'workOvertimeAdjustments': [
        {
          'shiftItemId': 'synthetic-backup-shift',
          'occurrenceDate': '2026-11-22',
          'minutes': 60,
          'isCompleted': 'true',
        },
      ],
    }, passphrase);

    await expectLater(
      codec.decode(bytes, passphrase: passphrase),
      throwsA(isA<FormatException>()),
    );
  });

  test(
    'encrypted backup refuses a study event with an omitted term record',
    () async {
      final item = ScheduleItem(
        id: 'synthetic-class-with-term',
        kind: ScheduleKind.classSession,
        title: 'Synthetic term class',
        academicTermId: 'missing-term',
        startDate: CivilDate(2026, 9, 2),
        intervals: [EventInterval.sameDay(startMinute: 600, endMinute: 660)],
      );

      await expectLater(
        codec.encode([item], passphrase: passphrase),
        throwsFormatException,
      );
    },
  );

  test(
    'tampering, unsupported files and weak passphrases are rejected',
    () async {
      await expectLater(
        codec.encode(const [], passphrase: 'too short'),
        throwsA(isA<FormatException>()),
      );
      await expectLater(
        codec.decode(utf8.encode('{"version":2}'), passphrase: passphrase),
        throwsA(isA<FormatException>()),
      );
      final bytes = await codec.encode([
        ScheduleItem(
          id: 'synthetic-tamper-target',
          kind: ScheduleKind.personal,
          title: 'Synthetic tamper target',
          startDate: CivilDate(2026, 11, 6),
          intervals: [EventInterval.sameDay(startMinute: 600, endMinute: 660)],
        ),
      ], passphrase: passphrase);
      final envelope = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
      final ciphertext = base64Decode(envelope['ciphertext'] as String);
      ciphertext[0] ^= 1;
      envelope['ciphertext'] = base64Encode(ciphertext);
      await expectLater(
        codec.decode(utf8.encode(jsonEncode(envelope)), passphrase: passphrase),
        throwsA(isA<FormatException>()),
      );
    },
  );

  test(
    'restore merges only new IDs and replaces atomically when selected',
    () async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      final repository = ScheduleRepository(database);
      final existing = ScheduleItem(
        id: 'synthetic-existing',
        kind: ScheduleKind.work,
        title: 'Keep existing record',
        startDate: CivilDate(2026, 11, 6),
        intervals: [EventInterval.sameDay(startMinute: 480, endMinute: 960)],
      );
      await repository.save(existing);

      final merge = await repository.restoreItems([
        existing.copyWith(title: 'Must not overwrite'),
        ScheduleItem(
          id: 'synthetic-new',
          kind: ScheduleKind.deadline,
          title: 'New assignment',
          startDate: CivilDate(2026, 11, 13),
          intervals: const [],
          deadlineType: DeadlineType.assignment,
        ),
      ], replaceExisting: false);
      expect(merge.inserted, 1);
      expect(merge.skipped, 1);
      expect((await repository.getItems()).map((item) => item.title), {
        'Keep existing record',
        'New assignment',
      });

      final replace = await repository.restoreItems([
        ScheduleItem(
          id: 'synthetic-replacement',
          kind: ScheduleKind.personal,
          title: 'Replacement plan',
          startDate: CivilDate(2026, 11, 14),
          intervals: [EventInterval.sameDay(startMinute: 600, endMinute: 660)],
        ),
      ], replaceExisting: true);
      expect(replace.inserted, 1);
      expect(replace.removed, 2);
      expect(replace.skipped, 0);
      expect((await repository.getItems()).map((item) => item.id), {
        'synthetic-replacement',
      });
    },
  );
}

Future<List<int>> _legacyVersionOneBackup(String passphrase) async {
  const iterations = 600000;
  final salt = List<int>.generate(16, (index) => index + 1);
  final payload = utf8.encode(
    jsonEncode({
      'format': 'shift-study-schedule',
      'version': 1,
      'createdAt': '2026-11-17T12:00:00.000Z',
      'events': [],
      'workCodeLegends': [
        {
          'id': 'legacy-code',
          'employer': 'Synthetic Employer',
          'code': 'A1',
          'meaning': 'Synthetic split shift',
          'startMinute': 360,
          'endMinute': 540,
          'flightIds': <String>[],
        },
      ],
    }),
  );
  final key = await Pbkdf2.hmacSha256(
    iterations: iterations,
    bits: 256,
  ).deriveKeyFromPassword(password: passphrase, nonce: salt);
  final box = await AesGcm.with256bits().encrypt(
    payload,
    secretKey: key,
    nonce: List<int>.generate(12, (index) => 30 + index),
    aad: utf8.encode('ShiftStudy.ScheduleBackup.v1'),
  );
  return utf8.encode(
    jsonEncode({
      'format': 'shift-study-encrypted-backup',
      'version': 1,
      'cipher': 'AES-256-GCM',
      'kdf': 'PBKDF2-HMAC-SHA256',
      'iterations': iterations,
      'salt': base64Encode(salt),
      'nonce': base64Encode(box.nonce),
      'mac': base64Encode(box.mac.bytes),
      'ciphertext': base64Encode(box.cipherText),
    }),
  );
}

Future<List<int>> _encryptedBackupWithPayload(
  Map<String, Object?> payload,
  String passphrase, {
  int version = 2,
}) async {
  const iterations = 600000;
  final salt = List<int>.generate(16, (index) => index + 41);
  final key = await Pbkdf2.hmacSha256(
    iterations: iterations,
    bits: 256,
  ).deriveKeyFromPassword(password: passphrase, nonce: salt);
  final box = await AesGcm.with256bits().encrypt(
    utf8.encode(jsonEncode(payload)),
    secretKey: key,
    nonce: List<int>.generate(12, (index) => index + 61),
    aad: utf8.encode('ShiftStudy.ScheduleBackup.v$version'),
  );
  return utf8.encode(
    jsonEncode({
      'format': 'shift-study-encrypted-backup',
      'version': version,
      'cipher': 'AES-256-GCM',
      'kdf': 'PBKDF2-HMAC-SHA256',
      'iterations': iterations,
      'salt': base64Encode(salt),
      'nonce': base64Encode(box.nonce),
      'mac': base64Encode(box.mac.bytes),
      'ciphertext': base64Encode(box.cipherText),
    }),
  );
}

Future<Map<String, dynamic>> _decryptPayload(
  List<int> bytes,
  String passphrase,
) async {
  final envelope = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
  final salt = base64Decode(envelope['salt'] as String);
  final version = envelope['version'] as int;
  final key = await Pbkdf2.hmacSha256(
    iterations: 600000,
    bits: 256,
  ).deriveKeyFromPassword(password: passphrase, nonce: salt);
  final plaintext = await AesGcm.with256bits().decrypt(
    SecretBox(
      base64Decode(envelope['ciphertext'] as String),
      nonce: base64Decode(envelope['nonce'] as String),
      mac: Mac(base64Decode(envelope['mac'] as String)),
    ),
    secretKey: key,
    aad: utf8.encode('ShiftStudy.ScheduleBackup.v$version'),
  );
  return jsonDecode(utf8.decode(plaintext)) as Map<String, dynamic>;
}
