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
  testWidgets('past shifts stay visible and older history expands on request', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final repository = ScheduleRepository(database);
    final recentPast = ScheduleItem(
      id: 'past-recent',
      kind: ScheduleKind.work,
      title: 'Recent past roster shift',
      startDate: CivilDate(2026, 11, 20),
      timeZoneId: 'America/Barbados',
      intervals: [EventInterval.sameDay(startMinute: 600, endMinute: 1020)],
    );
    final olderPast = ScheduleItem(
      id: 'past-old',
      kind: ScheduleKind.work,
      title: 'Older roster shift',
      startDate: CivilDate(2026, 9, 14),
      intervals: [EventInterval.sameDay(startMinute: 600, endMinute: 1020)],
    );
    final nextShift = ScheduleItem(
      id: 'upcoming-next',
      kind: ScheduleKind.work,
      title: 'Next roster shift',
      startDate: CivilDate(2026, 11, 24),
      timeZoneId: 'America/Barbados',
      intervals: [EventInterval.sameDay(startMinute: 600, endMinute: 1020)],
    );
    await repository.save(recentPast);
    await repository.save(olderPast);
    await repository.save(nextShift);
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: WorkPage(clock: () => DateTime(2026, 11, 23, 9)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Past shifts'), findsOneWidget);
    expect(find.text('Recent past roster shift'), findsOneWidget);
    expect(find.text('Next roster shift'), findsOneWidget);
    expect(find.text('Older roster shift'), findsNothing);
    expect(find.text('Not marked complete · 7h rostered'), findsOneWidget);
    expect(find.text('Fri, Nov 20'), findsOneWidget);
    expect(
      (await repository.getItems())
          .firstWhere((item) => item.id == recentPast.id)
          .isCompleted,
      isFalse,
    );

    await tester.ensureVisible(find.text('Show all past'));
    await tester.tap(find.text('Show all past'));
    await tester.pumpAndSettle();

    expect(find.text('Older roster shift'), findsOneWidget);
    // The older record has no saved zone. Keep it visible for review.
    expect(find.text('Time needs review'), findsOneWidget);
    expect(find.text('Show recent'), findsOneWidget);
    await tester.ensureVisible(find.text('Show recent'));
    await tester.tap(find.text('Show recent'));
    await tester.pumpAndSettle();
    expect(find.text('Older roster shift'), findsNothing);
    await tester.ensureVisible(find.text(recentPast.title));
    await tester.tap(find.text(recentPast.title));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('schedule-details-overview')),
      findsOneWidget,
    );
    expect(find.text('Edit Work'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('hides the upcoming heading when only past shifts exist', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    await ScheduleRepository(database).save(
      ScheduleItem(
        id: 'past-only',
        kind: ScheduleKind.work,
        title: 'Past roster shift',
        code: 'shift',
        startDate: CivilDate(2026, 11, 20),
        timeZoneId: 'America/Barbados',
        intervals: [
          EventInterval.sameDay(startMinute: 600, endMinute: 720),
          EventInterval.sameDay(startMinute: 780, endMinute: 1020),
        ],
        isCompleted: true,
        actualIntervals: [
          EventInterval.sameDay(startMinute: 600, endMinute: 720),
          EventInterval.sameDay(startMinute: 780, endMinute: 1050),
        ],
      ),
    );
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: WorkPage(clock: () => DateTime(2026, 11, 23, 9)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Upcoming shifts'), findsNothing);
    expect(find.text('Past shifts'), findsOneWidget);
    expect(find.text('Past roster shift'), findsOneWidget);
    expect(find.text('Completed · 6h 30m tracked'), findsOneWidget);
    expect(
      find.textContaining(RegExp(r'12:00(?: PM)?\n(?:1:00 PM|13:00)')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
}
