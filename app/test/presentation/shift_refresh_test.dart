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
  await _tap(t, find.text('Review older split shifts'));
  return container;
}

Future<void> _tap(WidgetTester t, Finder target) async {
  await t.ensureVisible(target);
  await t.pumpAndSettle();
  await t.tap(target);
  await t.pumpAndSettle();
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
    'older split preview starts unchecked and cancel preserves both originals',
    (t) async {
      final container = await _open(t);
      expect(
        t.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
        isFalse,
      );
      expect(
        t
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Update selected (0)'),
            )
            .onPressed,
        isNull,
      );
      expect(find.text('Example AB - Morning block'), findsOneWidget);
      expect(find.text('Example AB - Morning shift'), findsOneWidget);
      expect(find.text('Example AB - Afternoon block'), findsOneWidget);
      expect(find.text('Example AB - Afternoon shift'), findsOneWidget);
      expect(find.text('Split shift'), findsNWidgets(2));
      expect(
        find.text('Split shift: 07:30-10:30 and 13:10-16:40'),
        findsNWidgets(2),
      );
      await _tap(t, find.byType(Checkbox));
      await _tap(t, find.text('Update selected (1)'));
      await _tap(t, find.text('Cancel'));
      await _tap(t, find.byType(CloseButton));
      final saved = await container.read(scheduleRepositoryProvider).getItems();
      expect(
        saved.map((s) => s.title),
        unorderedEquals(_pair.map((s) => s.title)),
      );
      expect(saved.map((s) => s.codeMeaning), everyElement('Split shift'));
      expect(find.text('Review older split shifts'), findsOneWidget);
    },
  );

  testWidgets(
    'confirming updates both records without merging, changing hours or losing notes',
    (t) async {
      final container = await _open(t);
      await _tap(t, find.byType(Checkbox));
      await _tap(t, find.text('Update selected (1)'));
      await _tap(t, find.text('Update details'));
      final saved = await container.read(scheduleRepositoryProvider).getItems();
      expect(saved, hasLength(2));
      for (final original in _pair) {
        final row = saved.singleWhere((s) => s.id == original.id);
        expect(row.title, original.title.replaceFirst(' block', ' shift'));
        expect(row.codeMeaning, 'Split shift: 07:30-10:30 and 13:10-16:40');
        expect(row.startDate, original.startDate);
        expect(
          row.intervals.single.startMinute,
          original.intervals.single.startMinute,
        );
        expect(
          row.intervals.single.endMinute,
          original.intervals.single.endMinute,
        );
        expect(row.notes, original.notes);
      }
      expect(find.text('Review older split shifts'), findsNothing);
      expect(find.text('Shift details updated.'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
}
