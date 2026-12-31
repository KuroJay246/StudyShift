import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/data/schedule_repository.dart';
import 'package:shift_study/data/work_occurrence_coworker_repository.dart';
import 'package:shift_study/domain/schedule.dart';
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
