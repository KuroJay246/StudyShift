import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/data/schedule_repository.dart';
import 'package:shift_study/data/work_code_legend_repository.dart';
import 'package:shift_study/data/work_occurrence_coworker_repository.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/domain/work_code_legend.dart';
import 'package:shift_study/domain/work_occurrence_coworkers.dart';

void main() {
  const date = CivilDate(2026, 12, 16);
  ScheduleItem shift(String id) => ScheduleItem(
    id: id,
    kind: ScheduleKind.work,
    title: 'Synthetic shift',
    startDate: date,
    code: 'DA',
    intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 600)],
    importProvenance: ScheduleImportProvenance(
      format: 'csv-roster-table',
      uid: 'roster-cell-$id',
      sourceName: 'synthetic.csv',
      sourceText: 'Roster cell DA',
      importedAt: DateTime.utc(2026, 12, 16),
    ),
  );

  late ScheduleDatabase database;
  late ScheduleRepository repository;
  setUp(() async {
    database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    repository = ScheduleRepository(database);
    await repository.save(shift('target'));
  });

  test('draft receipt commits once and rolls back with rejected changes', () async {
    const first = '0123456789abcdef0123456789abcdef';
    const second = 'abcdef0123456789abcdef0123456789';

    Future<ScheduleImportResult> commit(String token, String id) =>
        repository.applyRosterImport(
          draftId: token,
          eventItems: [shift(id)],
          reviewedItems: {id: null},
          coworkerUpdates: const [],
          replaceExisting: false,
        );

    await commit(first, 'one');
    expect(await repository.wasImportDraftCommitted(first), isTrue);
    await expectLater(commit(second, 'target'), throwsFormatException);
    expect(await repository.wasImportDraftCommitted(second), isFalse);
    expect(await repository.wasImportDraftCommitted(first), isTrue);
    await expectLater(commit(first, 'replay'), throwsFormatException);
    expect((await repository.getItems()).map((item) => item.id),
        unorderedEquals(['target', 'one']));

    await commit(second, 'two');
    expect(await repository.wasImportDraftCommitted(second), isTrue);
    expect(await repository.wasImportDraftCommitted(first), isFalse);
    expect((await database.getPreferences()).length, 1);
  });

  group('event-only import using a saved directory definition', () {
    const employer = 'Synthetic employer';
    const other = 'Independent employer';
    const token = 'abcdef0123456789abcdef0123456789';
    late WorkCodeLegendRepository codes;
    late List<WorkCodeLegend> reviewed;

    WorkCodeLegend definition(String workplace, int end) => WorkCodeLegend(
      id: 'legend-$workplace',
      employer: workplace,
      code: 'DA',
      assignmentDetails: 'Packing',
      timeWindows: [WorkCodeTimeWindow(startMinute: 540, endMinute: end)],
      effectiveStartDate: date,
      effectiveEndDate: date,
    );

    setUp(() async {
      codes = WorkCodeLegendRepository(database);
      await codes.save(definition(employer, 600));
      await codes.save(definition(other, 600));
      reviewed = await codes.getItems();
    });

    Future<ScheduleImportResult> commit() => repository.applyRosterImport(
      draftId: token,
      eventItems: [
        shift('incoming').copyWith(employerName: employer, codeMeaning: 'Packing'),
      ],
      reviewedItems: const {'incoming': null},
      coworkerUpdates: const [],
      reviewedCodeDefinitions: reviewed,
      replaceExisting: false,
    );

    test('changed reused hours reject the event and receipt', () async {
      await codes.save(definition(employer, 660));
      await expectLater(commit(), throwsFormatException);
      expect((await repository.getItems()).single.id, 'target');
      expect(await repository.wasImportDraftCommitted(token), isFalse);
    });

    test('same code changed at another employer permits the event', () async {
      await codes.save(definition(other, 660));
      await commit();
      final incoming = (await repository.getItems()).singleWhere(
        (item) => item.id == 'incoming',
      );
      expect(incoming.employerName, employer);
      expect(incoming.intervals.single.endMinute, 600);
      expect(await repository.wasImportDraftCommitted(token), isTrue);
    });
  });

  for (final change in ['edited', 'deleted', 'newly occupied']) {
    test('stale roster target ($change) rejects the entire batch', () async {
      final original = (await repository.getItems()).single;
      if (change == 'deleted') {
        await repository.delete(original.id);
      } else {
        await repository.save(original.copyWith(coworkers: ['Later edit']));
      }
      await expectLater(
        repository.applyRosterImport(
          eventItems: [shift('other'), shift('target')],
          reviewedItems: {
            'other': null,
            'target': change == 'newly occupied' ? null : original,
          },
          coworkerUpdates: const [],
          replaceExisting: true,
        ),
        throwsFormatException,
      );
      final saved = await repository.getItems();
      if (change == 'deleted') {
        expect(saved, isEmpty);
      } else {
        expect(saved.single.coworkers, ['Later edit']);
      }
    });
  }

  test('resumed B+C roster cannot silently remove a later D', () async {
    await repository.save(shift('target').copyWith(coworkers: ['A', 'B']));
    final reviewed = (await repository.getItems()).single;
    final proposed = reviewed.copyWith(coworkers: ['B', 'C']);
    await repository.save(reviewed.copyWith(coworkers: ['A', 'B', 'D']));

    await expectLater(
      repository.applyRosterImport(
        eventItems: const [],
        reviewedItems: {'target': reviewed},
        coworkerUpdates: [proposed],
        replaceExisting: true,
      ),
      throwsFormatException,
    );
    expect((await repository.getItems()).single.coworkers, ['A', 'B', 'D']);
  });

  test('full event reimport protects a later dated staffing revision', () async {
    const id = 'roster-ocr-revised';
    final original = shift(id).copyWith(coworkers: ['First']);
    await repository.save(original);
    final reviewed = (await repository.getItems()).singleWhere((e) => e.id == id);
    final links = WorkOccurrenceCoworkerRepository(database);
    await repository.updateCoworkersAtomically(
      const [],
      occurrenceUpdates: [
        WorkOccurrenceCoworkers(
          shiftItemId: id,
          occurrenceDate: date,
          rosterCode: 'DA',
          coworkers: ['First', 'Later'],
        ),
      ],
    );

    Future<ScheduleImportResult> revise(List<String>? seen) =>
        repository.applyRosterImport(
          eventItems: [
            shift('other'),
            reviewed.copyWith(coworkers: ['First', 'Incoming']),
          ],
          reviewedItems: {'other': null, id: reviewed},
          reviewedOccurrenceNames: {(id, date): ?seen},
          coworkerUpdates: const [],
          replaceExisting: true,
        );

    await expectLater(revise(['First']), throwsFormatException);
    await expectLater(revise(null), throwsFormatException);
    expect((await links.getAll()).single.coworkers, ['First', 'Later']);
    expect(
      (await repository.getItems()).map((e) => e.id),
      isNot(contains('other')),
    );
    final accepted = await revise(['First', 'Later']);
    expect(accepted.replaced, 1);
    expect((await links.getAll()).single.coworkers, ['First', 'Incoming']);
  });

  test('independent dated edits require fresh coworker review', () async {
    final original = (await repository.getItems()).single;
    final links = WorkOccurrenceCoworkerRepository(database);
    Future<void> save(List<String>? seen, String name) async {
      await repository.applyRosterImport(
        eventItems: const [],
        reviewedItems: {'target': original},
        reviewedOccurrenceNames: {('target', date): seen},
        coworkerUpdates: const [],
        occurrenceCoworkerUpdates: [
          WorkOccurrenceCoworkers(
            shiftItemId: 'target',
            occurrenceDate: date,
            rosterCode: 'DA',
            coworkers: [name],
          ),
        ],
        replaceExisting: false,
      );
    }

    await save(null, 'First');
    await save(['First'], 'Second');
    await expectLater(save(['First'], 'Stale'), throwsFormatException);
    expect((await links.getAll()).single.coworkers, ['Second']);
    await save(['Second'], 'Second');
    expect((await links.getAll()).single.coworkers, ['Second']);
  });
}
