import 'package:drift/native.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/data/schedule_backup.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/data/work_code_legend_repository.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/domain/work_code_legend.dart';

void main() {
  test('saves and backs up an intentionally code-only definition', () async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final repository = WorkCodeLegendRepository(database);
    const entry = WorkCodeLegend(id: 'synthetic-opaque-code', code: 'PM');

    await repository.save(entry);
    final saved = (await repository.getItems()).single;
    expect(saved.code, 'PM');
    expect(saved.assignmentDetails, isEmpty);
    expect(saved.timeWindows, isEmpty);

    const codec = ScheduleBackupCodec();
    final bytes = await codec.encode(
      const [],
      passphrase: 'A strong synthetic passphrase',
      createdAt: DateTime.utc(2026, 12, 5),
      workCodeLegends: [saved],
    );
    final restored = await codec.decode(
      bytes,
      passphrase: 'A strong synthetic passphrase',
    );
    expect(restored.workCodeLegends.single.code, 'PM');
    expect(restored.workCodeLegends.single.assignmentDetails, isEmpty);
    expect(restored.workCodeLegends.single.timeWindows, isEmpty);
  });

  test(
    'does not discard unreadable saved work references during backup reads',
    () async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      await database
          .into(database.workCodeLegendRows)
          .insert(
            WorkCodeLegendRowsCompanion.insert(
              id: 'synthetic-unreadable-references',
              employer: '',
              code: 'A1',
              meaning: 'Synthetic assignment',
              flightIdsJson: Value('{"reference":"AA123"}'),
            ),
          );

      await expectLater(
        WorkCodeLegendRepository(database).getItems(),
        throwsA(isA<FormatException>()),
      );
    },
  );

  test('does not discard an unreadable saved time-window structure', () async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    await database
        .into(database.workCodeLegendRows)
        .insert(
          WorkCodeLegendRowsCompanion.insert(
            id: 'synthetic-unreadable-window',
            employer: '',
            code: 'A2',
            meaning: 'Synthetic assignment',
            timeWindowsJson: Value('[{"startMinute":420}]'),
          ),
        );

    await expectLater(
      WorkCodeLegendRepository(database).getItems(),
      throwsA(isA<FormatException>()),
    );
  });

  test(
    'recovers a valid legacy time range when stored window JSON is damaged',
    () async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      await database
          .into(database.workCodeLegendRows)
          .insert(
            WorkCodeLegendRowsCompanion.insert(
              id: 'synthetic-legacy-window-fallback',
              employer: 'Synthetic Employer',
              code: 'A1',
              meaning: 'Synthetic assignment',
              startMinute: Value(420),
              endMinute: Value(780),
              timeWindowsJson: Value('{damaged-json'),
            ),
          );

      final entry = (await WorkCodeLegendRepository(
        database,
      ).getItems()).single;

      expect(entry.timeWindows, const [
        WorkCodeTimeWindow(startMinute: 420, endMinute: 780),
      ]);
      final codec = ScheduleBackupCodec();
      final bytes = await codec.encode(
        const [],
        passphrase: 'A strong synthetic passphrase',
        createdAt: DateTime.utc(2026, 12, 5),
        workCodeLegends: [entry],
      );
      final restored = await codec.decode(
        bytes,
        passphrase: 'A strong synthetic passphrase',
      );
      expect(restored.workCodeLegends.single.timeWindows, entry.timeWindows);
    },
  );

  test('rejects legacy code times outside the valid day range', () async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final repository = WorkCodeLegendRepository(database);

    await expectLater(
      repository.save(
        const WorkCodeLegend(
          id: 'synthetic-invalid-legacy-time',
          code: 'A1',
          assignmentDetails: 'Synthetic work code',
          startMinute: 1500,
          endMinute: 1600,
        ),
      ),
      throwsA(isA<FormatException>()),
    );
  });

  test('work reference validation uses job-neutral wording', () async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final repository = WorkCodeLegendRepository(database);

    await expectLater(
      repository.save(
        WorkCodeLegend(
          id: 'synthetic-long-reference',
          code: 'A1',
          assignmentDetails: 'Synthetic work code',
          flightIds: [List.filled(33, 'R').join()],
        ),
      ),
      throwsA(
        isA<FormatException>()
            .having((error) => error.message, 'message', contains('reference'))
            .having(
              (error) => error.message,
              'message',
              isNot(contains('flight')),
            ),
      ),
    );

    await expectLater(
      repository.save(
        WorkCodeLegend(
          id: 'synthetic-too-many-references',
          code: 'A2',
          assignmentDetails: 'Synthetic work code',
          flightIds: List.generate(101, (index) => 'REF$index'),
        ),
      ),
      throwsA(
        isA<FormatException>()
            .having((error) => error.message, 'message', contains('references'))
            .having(
              (error) => error.message,
              'message',
              isNot(contains('flight')),
            ),
      ),
    );
  });

  test('same roster code can have non-overlapping dated variants', () async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final repository = WorkCodeLegendRepository(database);

    await repository.save(
      const WorkCodeLegend(
        id: 'al-summer',
        employer: 'Synthetic Airport Services',
        code: 'AL',
        assignmentDetails: 'Synthetic earlier-season flight duties',
        effectiveStartDate: CivilDate(2026, 11, 1),
        effectiveEndDate: CivilDate(2026, 11, 15),
        timeWindows: [
          WorkCodeTimeWindow(startMinute: 360, endMinute: 540),
          WorkCodeTimeWindow(startMinute: 780, endMinute: 960),
        ],
      ),
    );
    await repository.save(
      const WorkCodeLegend(
        id: 'al-winter',
        employer: 'Synthetic Airport Services',
        code: 'AL',
        assignmentDetails: 'Synthetic winter-season flight duties',
        effectiveStartDate: CivilDate(2026, 11, 16),
        effectiveEndDate: CivilDate(2026, 11, 30),
        timeWindows: [
          WorkCodeTimeWindow(startMinute: 255, endMinute: 435),
          WorkCodeTimeWindow(startMinute: 720, endMinute: 960),
        ],
      ),
    );

    final entries = await repository.getItems();
    expect(entries, hasLength(2));
    expect(entries.map((entry) => entry.effectiveStartDate), [
      const CivilDate(2026, 11, 1),
      const CivilDate(2026, 11, 16),
    ]);
    expect(entries.last.timeWindows.first.startMinute, 255);
  });

  test('dated roster variant can override a general saved code', () async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final repository = WorkCodeLegendRepository(database);
    const employer = 'Synthetic Airport Services';

    await repository.save(
      const WorkCodeLegend(
        id: 'va-general',
        employer: employer,
        code: 'VA',
        assignmentDetails: 'Earlier general assignment',
        timeWindows: [WorkCodeTimeWindow(startMinute: 720, endMinute: 1200)],
      ),
    );
    await repository.save(
      const WorkCodeLegend(
        id: 'va-december',
        employer: employer,
        code: 'VA',
        assignmentDetails: 'New roster assignment',
        effectiveStartDate: CivilDate(2026, 12, 1),
        effectiveEndDate: CivilDate(2026, 12, 15),
        timeWindows: [WorkCodeTimeWindow(startMinute: 840, endMinute: 1200)],
      ),
    );

    final entries = await repository.getItems();
    expect(entries, hasLength(2));
    expect(
      entries.singleWhere((entry) => entry.id == 'va-general').timeWindows,
      [const WorkCodeTimeWindow(startMinute: 720, endMinute: 1200)],
    );
    expect(
      entries.singleWhere((entry) => entry.id == 'va-december').timeWindows,
      [const WorkCodeTimeWindow(startMinute: 840, endMinute: 1200)],
    );
  });

  test(
    'same roster code can have multiple time variants in one period',
    () async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      final repository = WorkCodeLegendRepository(database);

      await repository.save(
        const WorkCodeLegend(
          id: 'a1-period-one',
          employer: 'Synthetic Airport Services',
          code: 'A1',
          assignmentDetails: 'Synthetic early time variant',
          effectiveStartDate: CivilDate(2026, 12, 1),
          effectiveEndDate: CivilDate(2026, 12, 15),
          timeWindows: [WorkCodeTimeWindow(startMinute: 360, endMinute: 900)],
        ),
      );

      await repository.save(
        const WorkCodeLegend(
          id: 'a1-period-two',
          employer: 'Synthetic Airport Services',
          code: 'A1',
          assignmentDetails: 'Synthetic late time variant',
          effectiveStartDate: CivilDate(2026, 12, 1),
          effectiveEndDate: CivilDate(2026, 12, 15),
          timeWindows: [WorkCodeTimeWindow(startMinute: 720, endMinute: 1020)],
        ),
      );

      expect(await repository.getItems(), hasLength(2));
    },
  );

  test(
    'restoring preserves same-code time variants and merge avoids repeats',
    () async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      final repository = WorkCodeLegendRepository(database);
      const early = WorkCodeLegend(
        id: 'synthetic-a1-early',
        employer: 'Synthetic workplace',
        code: 'A1',
        assignmentDetails: 'Synthetic early shift',
        effectiveStartDate: CivilDate(2026, 12, 1),
        effectiveEndDate: CivilDate(2026, 12, 15),
        timeWindows: [WorkCodeTimeWindow(startMinute: 360, endMinute: 900)],
      );
      const late = WorkCodeLegend(
        id: 'synthetic-a1-late',
        employer: 'Synthetic workplace',
        code: 'A1',
        assignmentDetails: 'Synthetic late shift',
        effectiveStartDate: CivilDate(2026, 12, 1),
        effectiveEndDate: CivilDate(2026, 12, 15),
        timeWindows: [WorkCodeTimeWindow(startMinute: 720, endMinute: 1020)],
      );

      await repository.restoreItems([early], replaceExisting: true);
      await repository.restoreItems([early, late], replaceExisting: false);

      final saved = await repository.getItems();
      expect(saved, hasLength(2));
      expect(saved.map((entry) => entry.id), containsAll([early.id, late.id]));
    },
  );

  test('merge rejects a reused definition ID with changed contents', () async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final repository = WorkCodeLegendRepository(database);
    const saved = WorkCodeLegend(
      id: 'synthetic-stable-id',
      employer: 'Synthetic workplace',
      code: 'AM',
      assignmentDetails: 'Synthetic morning block',
      timeWindows: [WorkCodeTimeWindow(startMinute: 360, endMinute: 900)],
    );
    await repository.restoreItems([saved], replaceExisting: true);

    await expectLater(
      repository.restoreItems([
        saved.copyWith(
          assignmentDetails: 'Different synthetic arrangement',
          timeWindows: [
            const WorkCodeTimeWindow(startMinute: 420, endMinute: 960),
          ],
        ),
      ], replaceExisting: false),
      throwsA(isA<FormatException>()),
    );

    final remaining = (await repository.getItems()).single;
    expect(remaining.id, saved.id);
    expect(remaining.assignmentDetails, saved.assignmentDetails);
    expect(remaining.timeWindows, saved.timeWindows);
  });

  test('legend stores multiple time windows with overnight offsets', () async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final repository = WorkCodeLegendRepository(database);
    const entry = WorkCodeLegend(
      id: 'synthetic-split-code',
      employer: 'Synthetic Airport Services',
      code: 'A1',
      assignmentDetails: 'Synthetic morning and afternoon duties',
      timeWindows: [
        WorkCodeTimeWindow(startMinute: 360, endMinute: 540),
        WorkCodeTimeWindow(startMinute: 720, endMinute: 960),
      ],
    );

    await repository.save(entry);

    final saved = (await repository.getItems()).single;
    expect(saved.timeWindows, entry.timeWindows);
    expect(saved.startMinute, isNull);
    expect(saved.endMinute, isNull);
  });

  test(
    'legend entries persist, update, delete, and allow employer-specific codes',
    () async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      final repository = WorkCodeLegendRepository(database);
      final first = WorkCodeLegend(
        id: 'synthetic-legend-1',
        employer: 'Synthetic Airport Services',
        code: 'RA',
        assignmentDetails: 'Synthetic arrivals and departures',
        startMinute: 360,
        endMinute: 840,
        flightIds: ['QQ100', 'QQ200'],
      );
      await repository.save(first);
      await repository.save(
        WorkCodeLegend(
          id: 'synthetic-legend-2',
          employer: 'Synthetic Airport Services',
          code: 'TR',
          assignmentDetails: 'Synthetic training assignment',
        ),
      );
      await repository.save(
        WorkCodeLegend(
          id: 'synthetic-legend-3',
          employer: 'Synthetic Cargo Group',
          code: 'RA',
          assignmentDetails: 'Synthetic alternate assignment',
        ),
      );

      await repository.save(
        first.copyWith(assignmentDetails: 'Updated synthetic assignment'),
      );
      final entries = await repository.getItems();
      expect(entries, hasLength(3));
      expect(
        entries.singleWhere((entry) => entry.id == first.id).assignmentDetails,
        'Updated synthetic assignment',
      );
      expect(
        entries.singleWhere((entry) => entry.id == first.id).startMinute,
        360,
      );
      expect(
        entries.singleWhere((entry) => entry.id == first.id).endMinute,
        840,
      );
      expect(entries.singleWhere((entry) => entry.id == first.id).flightIds, [
        'QQ100',
        'QQ200',
      ]);
      await repository.save(
        first.copyWith(flightIds: [' QQ100 ', 'QQ100', 'QQ200']),
      );
      expect(
        (await repository.getItems())
            .singleWhere((entry) => entry.id == first.id)
            .flightIds,
        ['QQ100', 'QQ200'],
      );
      await expectLater(
        repository.save(
          WorkCodeLegend(
            id: 'synthetic-duplicate',
            employer: 'Synthetic Airport Services',
            code: 'ra',
            assignmentDetails: 'Duplicate code',
          ),
        ),
        throwsA(isA<FormatException>()),
      );

      await expectLater(
        repository.save(
          const WorkCodeLegend(
            id: 'synthetic-invalid-range',
            code: 'BAD',
            assignmentDetails: 'Synthetic assignment',
            startMinute: 360,
          ),
        ),
        throwsA(isA<FormatException>()),
      );

      await repository.delete(first.id);
      expect((await repository.getItems()).map((entry) => entry.id), {
        'synthetic-legend-2',
        'synthetic-legend-3',
      });
    },
  );
}
