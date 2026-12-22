import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/data/schedule_import_history_repository.dart';
import 'package:shift_study/data/schedule_repository.dart';
import 'package:shift_study/data/work_code_legend_repository.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/domain/work_code_legend.dart';
import 'package:shift_study/domain/work_occurrence_coworkers.dart';

void main() {
  test('repeated roster definition is counted once and skipped once', () async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    WorkCodeLegend code(String id) => _definition(
      id: id,
      code: 'PM',
      startMinute: 780,
      endMinute: 1260,
      start: CivilDate(2027, 1, 1),
      end: CivilDate(2027, 1, 15),
    );
    await ScheduleRepository(database).applyRosterImport(
      eventItems: const [],
      coworkerUpdates: const [],
      codeDefinitions: [code('first'), code('second')],
      replaceExisting: false,
      historyDraft: ScheduleImportHistoryDraft(
        sourceType: ScheduleImportSourceType.pdfOcr,
        parserVersion: '1',
        proposedCount: 2,
        rejectedCount: 0,
        skippedCount: 0,
        warningsCount: 0,
        importedAt: DateTime.utc(2027, 1, 5),
      ),
    );
    expect(await WorkCodeLegendRepository(database).getItems(), hasLength(1));
    final history = await ScheduleImportHistoryRepository(database).getEntries();
    expect(history.single.acceptedCount, 1);
    expect(history.single.skippedCount, 1);
  });

  test('older roster keeps newer codes but adds missing codes', () async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final repository = ScheduleRepository(database);
    final legends = WorkCodeLegendRepository(database);
    await legends.save(
      _definition(
        id: 'current',
        code: 'PM',
        startMinute: 780,
        endMinute: 1260,
        start: CivilDate(2027, 1, 1),
        end: CivilDate(2027, 1, 15),
      ),
    );

    final result = await repository.applyRosterImport(
      eventItems: const [],
      coworkerUpdates: const [],
      codeDefinitions: [
        _definition(
          id: 'current',
          code: ' pm ',
          startMinute: 720,
          endMinute: 1200,
          start: CivilDate(2026, 12, 16),
          end: CivilDate(2026, 12, 31),
        ),
        _definition(
          id: 'missing',
          code: 'VA',
          startMinute: 720,
          endMinute: 1200,
          start: CivilDate(2026, 12, 16),
          end: CivilDate(2026, 12, 31),
        ),
      ],
      replaceExisting: false,
      historyDraft: ScheduleImportHistoryDraft(
        sourceType: ScheduleImportSourceType.pdfOcr,
        parserVersion: '1',
        proposedCount: 2,
        rejectedCount: 0,
        skippedCount: 0,
        warningsCount: 0,
        importedAt: DateTime.utc(2027, 1, 5),
      ),
    );

    expect(result.codeDefinitionsSaved, 1);
    expect(result.codeDefinitionsSkipped, 1);
    expect(result.skipped, 0);
    final saved = await legends.getItems();
    expect(saved.map((entry) => entry.code), unorderedEquals(['PM', 'VA']));
    final pm = saved.singleWhere((entry) => entry.code == 'PM');
    expect(pm.timeWindows.single.startMinute, 780);
    expect(pm.effectiveEndDate, CivilDate(2027, 1, 15));
    final history = await ScheduleImportHistoryRepository(database).getEntries();
    expect(history.single.acceptedCount, 1);
    expect(history.single.skippedCount, 1);
  });

  test('refresh keeps historical shift meaning and unrelated codes', () async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final repository = ScheduleRepository(database);
    final legends = WorkCodeLegendRepository(database);
    final oldDate = CivilDate(2026, 12, 3);
    await legends.save(
      WorkCodeLegend(
        id: 'old-va',
        employer: 'Synthetic employer',
        code: 'VA',
        assignmentDetails: 'Old assignment',
        timeWindows: const [
          WorkCodeTimeWindow(startMinute: 720, endMinute: 1200),
        ],
        effectiveStartDate: CivilDate(2026, 12, 1),
        effectiveEndDate: CivilDate(2026, 12, 15),
      ),
    );
    await legends.save(
      WorkCodeLegend(
        id: 'other-code',
        employer: 'Synthetic employer',
        code: 'PM',
        assignmentDetails: 'Unchanged assignment',
        timeWindows: const [
          WorkCodeTimeWindow(startMinute: 780, endMinute: 1140),
        ],
      ),
    );
    await repository.save(
      ScheduleItem(
        id: 'old-shift',
        kind: ScheduleKind.work,
        title: 'Old shift',
        employerName: 'Synthetic employer',
        code: 'VA',
        startDate: oldDate,
        intervals: [EventInterval.sameDay(startMinute: 720, endMinute: 1200)],
      ),
    );

    await repository.save(
      ScheduleItem(
        id: 'future-va',
        kind: ScheduleKind.work,
        title: 'Already arranged shift',
        employerName: 'Synthetic employer',
        code: 'VA',
        codeMeaning: 'Agreed assignment',
        startDate: CivilDate(2027, 1, 7),
        intervals: [EventInterval.sameDay(startMinute: 600, endMinute: 960)],
      ),
    );

    // A newer source can update a code and backfill a source-identified
    // historical coworker occurrence. Reimporting it must be idempotent.
    for (var attempt = 0; attempt < 2; attempt++) {
      await repository.applyRosterImport(
        eventItems: const [],
        coworkerUpdates: const [],
        occurrenceCoworkerUpdates: [
          WorkOccurrenceCoworkers(
            shiftItemId: 'old-shift',
            occurrenceDate: oldDate,
            rosterCode: 'VA',
            employerName: 'Synthetic employer',
            coworkers: const ['Jordan Sample', 'Riley Taylor'],
          ),
        ],
        codeDefinitions: [
          _definition(
            id: 'new-va',
            code: 'VA',
            startMinute: 750,
            endMinute: 1230,
            start: CivilDate(2027, 1, 1),
            end: CivilDate(2027, 1, 15),
          ),
        ],
        replaceExisting: false,
      );
    }

    final saved = await legends.getItems();
    expect(
      saved.map((entry) => entry.id),
      containsAll(['new-va', 'other-code']),
    );
    expect(saved.map((entry) => entry.id), isNot(contains('old-va')));
    final shifts = await repository.getItems();
    expect(shifts, hasLength(2));
    final upcoming = shifts.singleWhere((item) => item.id == 'future-va');
    expect(upcoming.codeMeaning, 'Agreed assignment');
    expect(upcoming.intervals.single.startMinute, 600);
    expect(upcoming.intervals.single.endMinute, 960);
    final historical = shifts.singleWhere((item) => item.id == 'old-shift');
    expect(historical.codeMeaning, 'Old assignment');
    expect(historical.intervals.single.startMinute, 720);
    expect(historical.intervals.single.endMinute, 1200);
    final links = await database.select(database.workOccurrenceCoworkerRows).get();
    expect(links, hasLength(1));
    expect(links.single.shiftItemId, 'old-shift');
    expect(links.single.occurrenceDate, '2026-12-03');
    expect(links.single.coworkersJson, '["Jordan Sample","Riley Taylor"]');
  });
  test(
    'imports dated leave definitions without inventing working times',
    () async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      final repository = ScheduleRepository(database);
      final legendRepository = WorkCodeLegendRepository(database);
      final start = CivilDate(2026, 12, 16);
      final end = CivilDate(2026, 12, 31);
      final definitions = [
        WorkCodeLegend(
          id: 'synthetic-bereavement',
          code: 'BL',
          assignmentDetails: 'Bereavement leave',
          effectiveStartDate: start,
          effectiveEndDate: end,
        ),
        WorkCodeLegend(
          id: 'synthetic-personal-leave',
          code: 'PL',
          assignmentDetails: 'Leave',
          effectiveStartDate: start,
          effectiveEndDate: end,
        ),
        WorkCodeLegend(
          id: 'synthetic-training',
          code: 'TR',
          assignmentDetails: 'Training',
          timeWindows: const [
            WorkCodeTimeWindow(startMinute: 630, endMinute: 870),
          ],
          effectiveStartDate: start,
          effectiveEndDate: end,
        ),
      ];

      await repository.applyRosterImport(
        eventItems: const [],
        coworkerUpdates: const [],
        codeDefinitions: definitions,
        replaceExisting: false,
      );

      final saved = await legendRepository.getItems();
      expect(saved, hasLength(3));
      expect(saved.where((entry) => entry.timeWindows.isEmpty), hasLength(2));
      expect(
        saved.singleWhere((entry) => entry.code == 'TR').timeWindows,
        hasLength(1),
      );
    },
  );

  test('still rejects an unexplained code without working times', () async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final repository = ScheduleRepository(database);

    await expectLater(
      repository.applyRosterImport(
        eventItems: const [],
        coworkerUpdates: const [],
        codeDefinitions: [
          WorkCodeLegend(
            id: 'synthetic-unknown',
            code: 'ZX',
            assignmentDetails: 'Unidentified assignment',
            effectiveStartDate: CivilDate(2026, 12, 16),
            effectiveEndDate: CivilDate(2026, 12, 31),
          ),
        ],
        replaceExisting: false,
      ),
      throwsA(
        isA<FormatException>().having(
          (error) => error.message,
          'message',
          contains('Code ZX has no working times'),
        ),
      ),
    );
  });

  test(
    'names the invalid code pattern and keeps saved data untouched',
    () async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      final repository = ScheduleRepository(database);
      final definition = WorkCodeLegend(
        id: 'synthetic-three-blocks',
        code: 'Q7',
        timeWindows: const [
          WorkCodeTimeWindow(startMinute: 360, endMinute: 480),
          WorkCodeTimeWindow(startMinute: 600, endMinute: 720),
          WorkCodeTimeWindow(startMinute: 840, endMinute: 960),
        ],
        effectiveStartDate: CivilDate(2026, 12, 16),
        effectiveEndDate: CivilDate(2026, 12, 31),
      );

      await expectLater(
        repository.applyRosterImport(
          eventItems: const [],
          coworkerUpdates: const [],
          codeDefinitions: [definition],
          replaceExisting: false,
        ),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'message',
            contains('Code Q7 has 3 time blocks'),
          ),
        ),
      );
      expect(await WorkCodeLegendRepository(database).getItems(), isEmpty);
    },
  );

  test('reuses a repeated import with the same definition ID', () async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final repository = ScheduleRepository(database);
    final legendRepository = WorkCodeLegendRepository(database);
    final definition = _definition(
      id: 'stable-va-definition',
      code: 'VA',
      startMinute: 720,
      endMinute: 1200,
      start: CivilDate(2026, 12, 1),
      end: CivilDate(2026, 12, 15),
    );
    await legendRepository.save(definition);

    await repository.applyRosterImport(
      eventItems: const [],
      coworkerUpdates: const [],
      codeDefinitions: [definition],
      replaceExisting: false,
    );

    final saved = await legendRepository.getItems();
    expect(saved, hasLength(1));
    expect(saved.single.id, definition.id);
  });

  test('new roster replaces a reused code ID when its time changes', () async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final repository = ScheduleRepository(database);
    final legendRepository = WorkCodeLegendRepository(database);
    await legendRepository.save(
      _definition(
        id: 'stable-va-definition',
        code: 'VA',
        startMinute: 720,
        endMinute: 1200,
        start: CivilDate(2026, 12, 1),
        end: CivilDate(2026, 12, 15),
      ),
    );

    await repository.applyRosterImport(
      eventItems: const [],
      coworkerUpdates: const [],
      codeDefinitions: [
        _definition(
          id: 'stable-va-definition',
          code: 'VA',
          startMinute: 750,
          endMinute: 1230,
          start: CivilDate(2027, 1, 1),
          end: CivilDate(2027, 1, 15),
        ),
      ],
      replaceExisting: false,
    );
    final saved = await legendRepository.getItems();
    expect(saved, hasLength(1));
    expect(saved.single.timeWindows.single.startMinute, 750);
    expect(await legendRepository.getItems(), hasLength(1));
  });

  test(
    'replaces the same normalized code even when the roster period changes',
    () async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      final repository = ScheduleRepository(database);
      final legendRepository = WorkCodeLegendRepository(database);

      await legendRepository.save(
        _definition(
          id: 'saved-va-december',
          code: 'VA',
          startMinute: 720,
          endMinute: 1200,
          start: CivilDate(2026, 12, 1),
          end: CivilDate(2026, 12, 15),
        ),
      );

      await repository.applyRosterImport(
        eventItems: const [],
        coworkerUpdates: const [],
        codeDefinitions: [
          _definition(
            id: 'incoming-va-january',
            code: ' va ',
            startMinute: 720,
            endMinute: 1200,
            start: CivilDate(2027, 1, 1),
            end: CivilDate(2027, 1, 15),
          ),
        ],
        replaceExisting: false,
      );

      final saved = await legendRepository.getItems();
      expect(saved, hasLength(1));
      expect(saved.single.id, 'incoming-va-january');
      expect(
        saved
            .singleWhere((entry) => entry.id == 'incoming-va-january')
            .appliesOn(CivilDate(2027, 1, 7)),
        isTrue,
      );
    },
  );

  test('replaces an old period when the code times change', () async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final repository = ScheduleRepository(database);
    final legendRepository = WorkCodeLegendRepository(database);

    await legendRepository.save(
      _definition(
        id: 'saved-va-december',
        code: 'VA',
        startMinute: 720,
        endMinute: 1200,
        start: CivilDate(2026, 12, 1),
        end: CivilDate(2026, 12, 15),
      ),
    );

    await repository.applyRosterImport(
      eventItems: const [],
      coworkerUpdates: const [],
      codeDefinitions: [
        _definition(
          id: 'incoming-va-january',
          code: 'VA',
          startMinute: 750,
          endMinute: 1230,
          start: CivilDate(2027, 1, 1),
          end: CivilDate(2027, 1, 15),
        ),
      ],
      replaceExisting: false,
    );

    final saved = await legendRepository.getItems();
    expect(saved, hasLength(1));
    expect(saved.map((entry) => entry.id), contains('incoming-va-january'));
  });

  test('dated roster definition replaces an earlier manual fallback', () async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final repository = ScheduleRepository(database);
    final legendRepository = WorkCodeLegendRepository(database);

    await legendRepository.save(
      const WorkCodeLegend(
        id: 'saved-va-general',
        employer: 'Synthetic employer',
        code: 'VA',
        assignmentDetails: 'Earlier general assignment',
        timeWindows: [WorkCodeTimeWindow(startMinute: 720, endMinute: 1200)],
      ),
    );

    await repository.applyRosterImport(
      eventItems: const [],
      coworkerUpdates: const [],
      codeDefinitions: [
        _definition(
          id: 'incoming-va-december',
          code: 'VA',
          startMinute: 840,
          endMinute: 1200,
          start: CivilDate(2026, 12, 1),
          end: CivilDate(2026, 12, 15),
        ),
      ],
      replaceExisting: false,
    );

    final saved = await legendRepository.getItems();
    expect(saved, hasLength(1));
    expect(saved.single.id, 'incoming-va-december');
    expect(
      saved
          .singleWhere((entry) => entry.id == 'incoming-va-december')
          .timeWindows,
      [const WorkCodeTimeWindow(startMinute: 840, endMinute: 1200)],
    );
  });

  test('deduplicates identical proposals within one roster batch', () async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final repository = ScheduleRepository(database);
    final legendRepository = WorkCodeLegendRepository(database);

    await repository.applyRosterImport(
      eventItems: const [],
      coworkerUpdates: const [],
      codeDefinitions: [
        _definition(
          id: 'incoming-va-december',
          code: 'VA',
          startMinute: 720,
          endMinute: 1200,
          start: CivilDate(2026, 12, 1),
          end: CivilDate(2026, 12, 15),
        ),
        _definition(
          id: 'incoming-va-january',
          code: ' va ',
          startMinute: 720,
          endMinute: 1200,
          start: CivilDate(2026, 12, 1),
          end: CivilDate(2026, 12, 15),
        ),
      ],
      replaceExisting: false,
    );

    final saved = await legendRepository.getItems();
    expect(saved, hasLength(1));
    expect(saved.single.id, 'incoming-va-december');
  });

  test(
    'replaces an overlapping old definition with the new roster definition',
    () async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      final repository = ScheduleRepository(database);
      final legendRepository = WorkCodeLegendRepository(database);

      await legendRepository.save(
        _definition(
          id: 'saved-va-december',
          code: 'VA',
          startMinute: 720,
          endMinute: 1200,
          start: CivilDate(2026, 12, 1),
          end: CivilDate(2026, 12, 15),
        ),
      );

      await repository.applyRosterImport(
        eventItems: const [],
        coworkerUpdates: const [],
        codeDefinitions: [
          _definition(
            id: 'incoming-va-overlap',
            code: 'va',
            startMinute: 750,
            endMinute: 1230,
            start: CivilDate(2026, 12, 1),
            end: CivilDate(2026, 12, 15),
          ),
        ],
        replaceExisting: false,
      );

      final definitions = await legendRepository.getItems();
      expect(definitions, hasLength(1));
      expect(definitions.single.id, 'incoming-va-overlap');
    },
  );
}

WorkCodeLegend _definition({
  required String id,
  required String code,
  required int startMinute,
  required int endMinute,
  required CivilDate start,
  required CivilDate end,
}) => WorkCodeLegend(
  id: id,
  employer: 'Synthetic employer',
  code: code,
  assignmentDetails: 'Synthetic work detail',
  timeWindows: [
    WorkCodeTimeWindow(startMinute: startMinute, endMinute: endMinute),
  ],
  effectiveStartDate: start,
  effectiveEndDate: end,
);
