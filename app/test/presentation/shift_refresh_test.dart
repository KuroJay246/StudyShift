import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/application/dependencies.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/domain/shift_refresh.dart';
import 'package:shift_study/data/schedule_repository.dart';
import 'package:shift_study/presentation/app_theme.dart';
import 'package:shift_study/presentation/screens/work_code_legend_page.dart';

final _pair = [
  for (final (period, start, end) in [
    ('Morning', 450, 630),
    ('Afternoon', 790, 1000),
  ])
    ScheduleItem(
      id: 'sample-$period',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.shift,
      title: 'Example AB - $period block',
      employerName: 'Example',
      code: 'AB',
      timeZoneId: 'UTC',
      codeMeaning: 'Split shift',
      startDate: const CivilDate(2023, 3, 9),
      intervals: [EventInterval.sameDay(startMinute: start, endMinute: end)],
      notes: 'Keep this note',
    ),
];

Future<ProviderContainer> _open(WidgetTester t) async {
  final db = ScheduleDatabase.forTesting(NativeDatabase.memory());
  final container = ProviderContainer(
    overrides: [
      scheduleDatabaseProvider.overrideWith((ref) {
        ref.onDispose(db.close);
        return db;
      }),
    ],
  );
  addTearDown(container.dispose);
  for (final item in _pair) {
    await container.read(scheduleRepositoryProvider).save(item);
  }
  await t.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: AppTheme.dark(),
        home: const WorkCodeLegendPage(),
      ),
    ),
  );
  await t.pumpAndSettle();
  return container;
}

void main() {
  test(
    'a changed second record or partial selection rolls back the entire update',
    () async {
      final db = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = ScheduleRepository(db);
      for (final item in _pair) {
        await repo.save(item.copyWith(isCompleted: true));
      }
      final review = shiftRefreshSuggestions(await repo.getItems());
      expect(review, hasLength(2));
      await expectLater(
        repo.applyShiftRefresh([review.first]),
        throwsFormatException,
      );
      await repo.save(review.last.before.copyWith(notes: 'Later edit'));
      await expectLater(repo.applyShiftRefresh(review), throwsFormatException);
      final stored = await repo.getItems();
      expect(
        stored.map((row) => row.title),
        unorderedEquals(_pair.map((row) => row.title)),
      );
      expect(stored.every((row) => row.isCompleted), isTrue);
      expect(
        stored.singleWhere((row) => row.id == review.last.before.id).notes,
        'Later edit',
      );
    },
  );

  testWidgets(
    'opening the schedule upgrades old pairs without asking or repeating',
    (t) async {
      final container = await _open(t);
      final repo = container.read(scheduleRepositoryProvider);
      expect(find.text('Review older split shifts'), findsNothing);
      expect(find.byType(Checkbox), findsNothing);
      final after = await repo.getItems();
      expect(
        after.map((r) => r.title),
        unorderedEquals([
          'Example AB - Morning shift',
          'Example AB - Afternoon shift',
        ]),
      );
      expect(
        after.map((r) => r.codeMeaning),
        everyElement('Split shift: 07:30-10:30 and 13:10-16:40'),
      );
      expect(after.map((r) => r.notes), everyElement('Keep this note'));
      expect(after.map((r) => r.id), unorderedEquals(_pair.map((r) => r.id)));
      expect(shiftRefreshSuggestions(await repo.watchItems().first), isEmpty);
      expect(t.takeException(), isNull);
    },
  );

  test('a failed second write keeps both original rows readable and retries on next open', () async {
    final db = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final repo = ScheduleRepository(db);
    for (final item in _pair) {
      await repo.save(item);
    }
    await db.customStatement(
      "CREATE TRIGGER fail_second BEFORE UPDATE OF title ON schedule_rows WHEN OLD.id='sample-Afternoon' BEGIN SELECT RAISE(ABORT, 'test error'); END",
    );
    expect(
      (await repo.watchItems().first).map((r) => r.title),
      unorderedEquals(_pair.map((r) => r.title)),
    );
    expect(
      (await repo.getItems()).map((r) => r.title),
      unorderedEquals(_pair.map((r) => r.title)),
    );
    await db.customStatement('DROP TRIGGER fail_second');
    expect(shiftRefreshSuggestions(await repo.watchItems().first), isEmpty);
  });
}
