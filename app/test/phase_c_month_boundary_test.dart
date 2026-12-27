import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/application/dependencies.dart';
import 'package:shift_study/application/schedule_queries.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/data/schedule_repository.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/domain/schedule_engine.dart';
import 'package:shift_study/presentation/app_theme.dart';
import 'package:shift_study/presentation/screens/schedule_pages.dart';

void main() {
  final january31 = CivilDate(2027, 1, 31);
  final february1 = january31.addDays(1);

  ScheduleItem overnight(int endMinute) => ScheduleItem(
    id: 'synthetic-night-$endMinute',
    kind: ScheduleKind.work,
    workCategory: WorkCategory.shift,
    title: 'Synthetic night',
    startDate: january31,
    intervals: [
      EventInterval.overnight(startMinute: 22 * 60, endMinute: endMinute),
    ],
    isCompleted: true,
  );

  test('Calendar week includes carryover only past midnight on February 1', () {
    const queries = ScheduleQueries(ScheduleEngine());
    final items = [overnight(0), overnight(1), overnight(6 * 60)];
    final week = queries.forWeek(items, february1);
    expect(
      week.map((entry) => entry.item.id),
      unorderedEquals([items[1].id, items[2].id]),
    );
    expect(week.map((entry) => entry.date), everyElement(january31));
    expect(queries.forDay(items, january31), hasLength(3));
  });

  testWidgets('Work counts the entire overnight only in January', (
    tester,
  ) async {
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
    await ScheduleRepository(db).save(overnight(6 * 60));
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(body: WorkPage(clock: () => DateTime(2027, 2, 1, 12))),
        ),
      ),
    );
    await tester.pumpAndSettle();

    Future<void> checkSummary(String label, String row, String value) async {
      await tester.tap(find.text(label).first);
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byKey(ValueKey('work-summary-row-$row')),
          matching: find.text(value),
        ),
        findsOneWidget,
      );
      await tester.tap(find.byType(CloseButton));
      await tester.pumpAndSettle();
    }

    expect(find.text('February 2027'), findsOneWidget);
    await checkSummary('Shifts & call-outs', 'Shifts & call-outs', '0');
    await checkSummary('Hours worked', 'Hours worked', '0h');
    await tester.tap(
      find.byKey(const ValueKey('work-overview-previous-month')),
    );
    await tester.pumpAndSettle();
    expect(find.text('January 2027'), findsOneWidget);
    await checkSummary('Shifts & call-outs', 'Shifts & call-outs', '1');
    await checkSummary('Hours worked', 'Hours worked', '8h');
  });
}
