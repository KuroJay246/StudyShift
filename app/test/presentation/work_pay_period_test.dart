import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/application/dependencies.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/data/schedule_repository.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/presentation/app_theme.dart';
import 'package:shift_study/presentation/screens/schedule_pages.dart';

void main() {
  testWidgets('Work splits hours at the 16th and remembers the pay period', (
    tester,
  ) async {
    final db = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final repository = ScheduleRepository(db);
    for (final (day, hours) in [(15, 2), (16, 5)]) {
      await repository.save(
        ScheduleItem(
          id: 'synthetic-pay-period-$day',
          timeZoneId: 'America/Barbados',
          kind: ScheduleKind.work,
          workCategory: WorkCategory.shift,
          title: 'Synthetic shift $day',
          startDate: CivilDate(2027, 2, day),
          intervals: [
            EventInterval.sameDay(
              startMinute: 8 * 60,
              endMinute: (8 + hours) * 60,
            ),
          ],
          isCompleted: true,
        ),
      );
    }

    Future<void> mountWork() async {
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [scheduleDatabaseProvider.overrideWithValue(db)],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(
              body: WorkPage(clock: () => DateTime(2027, 2, 16, 18)),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> tap(Finder target) async {
      if (target.evaluate().isEmpty) {
        await tester.scrollUntilVisible(
          target, -180, scrollable: find.byType(Scrollable).first,
        );
      }
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    Future<void> checkHours(String hours) async {
      await tap(find.text('Hours worked').first);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('work-summary-row-Hours worked')),
          matching: find.text(hours),
        ),
        findsOneWidget,
      );
      await tap(find.byType(CloseButton));
    }

    await mountWork();
    await checkHours('7h');
    await tap(find.byKey(const ValueKey('work-pay-period')));
    await tap(find.text('Twice a month'));
    await checkHours('5h');
    await tap(find.byKey(const ValueKey('work-overview-previous-month')));
    await checkHours('2h');
    await tap(find.byKey(const ValueKey('work-overview-next-month')));
    await checkHours('5h');

    // Recreate all providers so only the database can retain the selection.
    await mountWork();
    await checkHours('5h');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });
}
