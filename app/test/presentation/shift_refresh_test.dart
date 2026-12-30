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
import 'package:shift_study/presentation/screens/schedule_pages.dart';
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

Future<ProviderContainer> _open(
  WidgetTester t, {
  Widget page = const WorkCodeLegendPage(),
}) async {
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
        home: page,
      ),
    ),
  );
  await t.pumpAndSettle();
  return container;
}

void main() {
  testWidgets(
    'Work explains a committed refresh once and links both source entries',
    (t) async {
      final container = await _open(t, page: const Scaffold(body: WorkPage()));
      final notice = find.text('2 older shift entries updated');
      expect(notice, findsOneWidget);
      await t.tap(notice);
      await t.pumpAndSettle();
      expect(find.text('All dates · Hours unchanged'), findsOneWidget);
      expect(find.text('Example AB - Morning shift'), findsOneWidget);
      expect(find.text('Example AB - Afternoon shift'), findsOneWidget);
      await t.tap(find.byType(CloseButton));
      await t.pumpAndSettle();
      expect(notice, findsNothing);
      container.invalidate(scheduleItemsProvider);
      await t.pumpAndSettle();
      expect(notice, findsNothing);
    },
  );

  test(
    'unscoped split captions persist once without assigning an employer',
    () async {
      final db = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = ScheduleRepository(db);
      for (final item in _pair) {
        await repo.save(item.copyWith(employerName: null));
      }
      final notices = <Set<String>>[];
      for (var open = 0; open < 2; open++) {
        final saved = await ScheduleRepository(db)
            .watchItems(onShiftRefresh: notices.add)
            .first;
        expect(saved, hasLength(2));
        for (final item in _pair) {
          final updated = saved.singleWhere((s) => s.id == item.id);
          expect(updated.employerName, isNull);
          expect(updated.title, item.title.replaceFirst('block', 'shift'));
          expect(
            updated.codeMeaning,
            item == _pair.first
                ? 'Morning shift: 07:30-10:30'
                : 'Afternoon shift: 13:10-16:40',
          );
          expect(updated.notes, item.notes);
          expect(updated.intervals, item.intervals);
        }
        expect(notices, [_pair.map((s) => s.id).toSet()]);
      }
    },
  );

  test(
    'legacy lowercase split details refresh only for the matching half',
    () async {
      final db = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = ScheduleRepository(db);
      for (final item in _pair) {
        final period = item == _pair.first ? 'morning' : 'afternoon';
        await repo.save(
          item.copyWith(codeMeaning: 'Split shift - $period block'),
        );
      }
      final saved = await repo.watchItems().first;
      expect(
        saved.map((item) => item.title),
        unorderedEquals([
          'Example AB - Morning shift',
          'Example AB - Afternoon shift',
        ]),
      );
      expect(
        saved.map((item) => item.codeMeaning),
        everyElement('Split shift: 07:30-10:30 and 13:10-16:40'),
      );
      expect(saved.map((item) => item.notes), everyElement('Keep this note'));
      for (final custom in [
        'Split shift - morning block',
        'Split shift - afternoon block (cover)',
      ]) {
        expect(
          shiftRefreshSuggestions([
            _pair.first,
            _pair.last.copyWith(codeMeaning: custom),
          ]),
          isEmpty,
        );
      }
    },
  );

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
    final notices = <Set<String>>[];
    expect(
      (await repo.watchItems(onShiftRefresh: notices.add).first).map(
        (r) => r.title,
      ),
      unorderedEquals(_pair.map((r) => r.title)),
    );
    expect(
      (await repo.getItems()).map((r) => r.title),
      unorderedEquals(_pair.map((r) => r.title)),
    );
    expect(notices.single, isEmpty);
    await db.customStatement('DROP TRIGGER fail_second');
    expect(
      shiftRefreshSuggestions(
        await repo.watchItems(onShiftRefresh: notices.add).first,
      ),
      isEmpty,
    );
    expect(notices.last, unorderedEquals(_pair.map((item) => item.id)));
  });
}
