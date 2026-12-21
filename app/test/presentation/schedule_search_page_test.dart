import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/application/dependencies.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/data/preferences_repository.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/domain/work_occurrence_coworkers.dart';
import 'package:shift_study/presentation/app_theme.dart';
import 'package:shift_study/presentation/screens/schedule_search_page.dart';
import 'package:shift_study/presentation/screens/settings_page.dart';

void main() {
  testWidgets('search matches event details and category filters', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
      ],
    );
    addTearDown(container.dispose);
    final repository = container.read(scheduleRepositoryProvider);
    await repository.save(
      ScheduleItem(
        id: 'synthetic-search-class',
        kind: ScheduleKind.classSession,
        title: 'Chemistry lab',
        startDate: CivilDate(2026, 11, 9),
        intervals: [EventInterval.sameDay(startMinute: 600, endMinute: 660)],
        code: 'CHEM1200',
        location: 'Science building',
        notes: 'Bring calculator',
      ),
    );
    await repository.save(
      ScheduleItem(
        id: 'synthetic-search-shift',
        kind: ScheduleKind.work,
        title: 'Ramp training',
        startDate: CivilDate(2026, 11, 10),
        intervals: [EventInterval.sameDay(startMinute: 480, endMinute: 720)],
        workCategory: WorkCategory.training,
      ),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const ScheduleSearchPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('2 events'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'chemistry');
    await tester.pumpAndSettle();
    expect(find.text('Chemistry lab'), findsOneWidget);
    expect(find.text('Ramp training'), findsNothing);

    await tester.tap(find.byTooltip('Clear search'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Work'));
    await tester.pumpAndSettle();
    expect(find.text('Ramp training'), findsOneWidget);
    expect(find.text('Chemistry lab'), findsNothing);

    await tester.enterText(find.byType(TextField), 'not on the schedule');
    await tester.pumpAndSettle();
    expect(find.text('No matching events'), findsOneWidget);
  });

  testWidgets('search finds work codes and linked staff', (tester) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
      ],
    );
    addTearDown(container.dispose);
    final repository = container.read(scheduleRepositoryProvider);
    await repository.save(
      ScheduleItem(
        id: 'synthetic-search-pm',
        kind: ScheduleKind.work,
        title: 'Evening shift',
        startDate: CivilDate(2026, 11, 10),
        intervals: [EventInterval.sameDay(startMinute: 900, endMinute: 1320)],
        code: 'PM',
        codeMeaning: 'Night block',
        supervisorName: 'Milo Knox',
      ),
    );
    await container.read(workOccurrenceCoworkerRepositoryProvider).restoreItems(
      [
        WorkOccurrenceCoworkers(
          shiftItemId: 'synthetic-search-pm',
          occurrenceDate: CivilDate(2026, 11, 10),
          rosterCode: 'PM',
          coworkers: const ['Chris Jones'],
        ),
      ],
      replaceExisting: false,
    );
    await repository.save(
      ScheduleItem(
        id: 'synthetic-search-pm2',
        kind: ScheduleKind.work,
        title: 'Night support',
        startDate: CivilDate(2026, 11, 12),
        intervals: [EventInterval.sameDay(startMinute: 960, endMinute: 1320)],
        code: 'PM2',
        codeMeaning: 'Late block',
      ),
    );
    await repository.save(
      ScheduleItem(
        id: 'synthetic-search-a',
        kind: ScheduleKind.work,
        title: 'First shift',
        startDate: CivilDate(2026, 11, 11),
        intervals: [EventInterval.sameDay(startMinute: 420, endMinute: 780)],
        code: 'A',
        codeMeaning: 'Morning block',
      ),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const ScheduleSearchPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'PM');
    await tester.pumpAndSettle();
    expect(find.text('Evening shift'), findsOneWidget);
    expect(find.text('Night support'), findsOneWidget);
    expect(find.text('First shift'), findsNothing);

    await tester.tap(find.byTooltip('Clear search'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Chris Jones');
    await tester.pumpAndSettle();
    expect(find.text('Evening shift'), findsOneWidget);
    expect(find.text('Night support'), findsNothing);
    expect(find.text('First shift'), findsNothing);

    await tester.tap(find.byTooltip('Clear search'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'milo knox');
    await tester.pumpAndSettle();
    expect(find.text('Evening shift'), findsOneWidget);
    expect(find.text('First shift'), findsNothing);

    await tester.tap(find.byTooltip('Clear search'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'A');
    await tester.pumpAndSettle();
    expect(find.text('No matching events'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('find-code-filter-suggestion')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('find-code-filter-suggestion')));
    await tester.pumpAndSettle();
    expect(find.text('First shift'), findsOneWidget);
    expect(find.text('Evening shift'), findsNothing);
    expect(find.text('Night support'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('workCodeFilter')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('PM').last);
    await tester.pumpAndSettle();
    expect(find.text('Evening shift'), findsOneWidget);
    expect(find.text('First shift'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('workCodeFilter')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('All shift codes'));
    await tester.pumpAndSettle();
    expect(find.text('Evening shift'), findsOneWidget);
    expect(find.text('First shift'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('workCodeFilter')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('PM').last);
    await tester.pumpAndSettle();
    expect(find.text('Evening shift'), findsOneWidget);
    expect(find.text('First shift'), findsNothing);
  });

  testWidgets('search is reachable from More settings', (tester) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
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
          home: const SettingsPage(mode: ScheduleMode.workAndSchool),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Find an event'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Find an event'));
    await tester.pumpAndSettle();
    expect(find.text('Find an event'), findsOneWidget);
    expect(find.text('Search your schedule'), findsOneWidget);
  });
}
