import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/application/dependencies.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/data/schedule_repository.dart';
import 'package:shift_study/data/work_overtime_repository.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/presentation/app_theme.dart';
import 'package:shift_study/presentation/screens/schedule_pages.dart';

void main() {
  testWidgets(
    'Work history keeps short employers distinct in matching titles',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 1800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      final roster = ScheduleRepository(database);
      for (final (day, employer, code) in [
        (8, 'ST', null),
        (9, 'CO', null),
        (10, 'Studio', 'OP'),
      ]) {
        await roster.save(
          ScheduleItem(
            id: 'stock-$day',
            kind: ScheduleKind.work,
            workCategory: WorkCategory.shift,
            title: code ?? 'Stock count',
            employerName: employer,
            code: code,
            startDate: CivilDate(2032, 9, day),
            timeZoneId: 'UTC',
            intervals: [
              EventInterval.sameDay(startMinute: 540, endMinute: 900),
            ],
            isCompleted: true,
          ),
        );
      }
      await tester.pumpWidget(
        ProviderScope(
          overrides: [scheduleDatabaseProvider.overrideWith((ref) => database)],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(
              body: WorkPage(clock: () => DateTime(2032, 9, 11, 12)),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Stock count'), findsNWidgets(2));
      for (final employer in ['ST', 'CO']) {
        expect(find.text(employer), findsOneWidget);
        expect(find.bySemanticsLabel(RegExp(', $employer,')), findsOneWidget);
      }
      expect(find.text('Studio OP'), findsOneWidget);
      expect(find.text('Studio'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(Duration.zero);
    },
  );

  for (final unavailable in ['tracking', 'overtime']) {
    testWidgets('Work keeps the roster and retries missing $unavailable', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(320, 1500));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      final shift = ScheduleItem(
        id: 'stock',
        kind: ScheduleKind.work,
        title: 'Stock count',
        employerName: 'North warehouse',
        startDate: CivilDate(2032, 9, 10),
        timeZoneId: 'UTC',
        intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 900)],
        isCompleted: true,
      );
      await ScheduleRepository(database).save(shift);
      await WorkOvertimeRepository(database)
          .setForOccurrence(shift, shift.startDate, 60);
      var attempts = 0;
      await tester.pumpWidget(
        ProviderScope(
          retry: (_, _) => null,
          overrides: [
            scheduleDatabaseProvider.overrideWith((ref) => database),
            if (unavailable == 'tracking')
              workSessionsProvider.overrideWith(
                (ref) => attempts++ == 0
                    ? Stream.error(StateError('synthetic'))
                    : Stream.value(const []),
              )
            else
              workOvertimeAdjustmentsProvider.overrideWith(
                (ref) => attempts++ == 0
                    ? Stream.error(StateError('synthetic'))
                    : ref.watch(workOvertimeRepositoryProvider).watchAll(),
              ),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(
              body: WorkPage(clock: () => DateTime(2032, 9, 11, 12)),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(shift.title), findsOneWidget);
      expect(find.text('Completed · 6h rostered'), findsNothing);
      expect(find.text('Work hours unavailable'), findsOneWidget);
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(attempts, 2);
      expect(find.text('Work hours unavailable'), findsNothing);
      expect(find.text('North warehouse'), findsOneWidget);
      expect(find.text('Completed · 6h rostered'), findsOneWidget);
      expect(find.text('1h logged extra'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(Duration.zero);
    });
  }

  testWidgets('call-out history separates tracking from roster estimates', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final roster = ScheduleRepository(database);
    final overtime = WorkOvertimeRepository(database);
    for (final tracked in [true, false]) {
      final shift = ScheduleItem(
        id: 'cover-$tracked',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.callOut,
        title: 'Cover',
        employerName: tracked ? 'South warehouse' : 'West warehouse',
        startDate: CivilDate(2032, 9, tracked ? 9 : 10),
        timeZoneId: 'UTC',
        intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 720)],
        isCompleted: true,
        actualIntervals: tracked
            ? [EventInterval.sameDay(startMinute: 540, endMinute: 765)]
            : null,
      );
      await roster.save(shift);
      await overtime.setForOccurrence(shift, shift.startDate, 45);
    }
    await tester.pumpWidget(
      ProviderScope(
        overrides: [scheduleDatabaseProvider.overrideWith((ref) => database)],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: WorkPage(clock: () => DateTime(2032, 9, 11, 12)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, 'Call-outs'));
    await tester.pumpAndSettle();
    expect(find.text('South warehouse'), findsOneWidget);
    expect(find.text('West warehouse'), findsOneWidget);
    expect(find.text('Completed · 3h 45m tracked'), findsOneWidget);
    expect(find.text('Completed · 3h 45m estimated'), findsOneWidget);
    expect(find.text('45m logged extra'), findsNWidgets(2));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
  });

  testWidgets('older work stays reachable by category across empty months', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 1800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final repository = ScheduleRepository(database);
    for (final (title, category, month, start) in [
      ('Morning stock', WorkCategory.shift, 8, 540),
      ('Evening stock', WorkCategory.shift, 8, 1020),
      ('July cover', WorkCategory.callOut, 7, 510),
      ('August break', WorkCategory.dayOff, 8, 0),
      ('July inventory', WorkCategory.overtime, 7, 840),
    ]) {
      await repository.save(
        ScheduleItem(
          id: 'archive-$month-$start',
          title: title,
          kind: ScheduleKind.work,
          workCategory: category,
          startDate: CivilDate(2032, month, 10),
          timeZoneId: 'UTC',
          intervals: category == WorkCategory.dayOff
              ? const []
              : [
                  EventInterval.sameDay(
                    startMinute: start,
                    endMinute: start + 90,
                  ),
                ],
        ),
      );
    }
    await tester.pumpWidget(
      ProviderScope(
        overrides: [scheduleDatabaseProvider.overrideWith((ref) => database)],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(320, 1800),
              textScaler: TextScaler.linear(1.3),
            ),
            child: Scaffold(
              body: WorkPage(clock: () => DateTime(2032, 10, 5, 12)),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final (filter, title) in [
      ('Shifts', 'Evening stock'),
      ('Call-outs', 'July cover'),
      ('Days Off', 'August break'),
      ('Overtime', 'July inventory'),
    ]) {
      if (filter != 'Shifts') {
        final chip = find.widgetWithText(ChoiceChip, filter);
        await tester.ensureVisible(chip);
        await tester.pumpAndSettle();
        await tester.tap(chip);
        await tester.pumpAndSettle();
      }
      expect(find.text(title), findsNothing);
      await tester.tap(find.text('Show all past'));
      await tester.pumpAndSettle();
      expect(find.text(title), findsOneWidget);
      expect(find.text('Past ${filter.toLowerCase()}'), findsOneWidget);
      if (filter == 'Shifts') {
        Rect card(String label) => tester.getRect(
          find
              .ancestor(of: find.text(label), matching: find.byType(InkWell))
              .first,
        );
        expect(find.text('August 2032'), findsOneWidget);
        expect(find.text('July 2032'), findsOneWidget);
        expect(
          card('Morning stock').top - card('Evening stock').bottom,
          greaterThanOrEqualTo(12),
        );
        expect(
          card('July cover').top,
          greaterThan(card('Morning stock').bottom),
        );
      }
      expect(tester.takeException(), isNull);
    }
    expect(await repository.getItems(), hasLength(5));
    // Let Drift finish closing the cancelled query streams in fake time.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
  });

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

  testWidgets('overnight split moves to history only after the last block', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 1700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final shift = ScheduleItem(
      id: 'crossing',
      kind: ScheduleKind.work,
      title: 'Night inventory',
      startDate: CivilDate(2032, 8, 31),
      timeZoneId: 'UTC',
      intervals: [
        EventInterval.sameDay(startMinute: 1320, endMinute: 1380),
        const EventInterval(
          startDayOffset: 1,
          endDayOffset: 1,
          startMinute: 60,
          endMinute: 120,
        ),
      ],
    );
    await ScheduleRepository(database).save(shift);
    final container = ProviderContainer(
      overrides: [scheduleDatabaseProvider.overrideWith((ref) => database)],
    );
    addTearDown(container.dispose);
    Future<void> openAt(DateTime now) async {
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: Scaffold(body: WorkPage(clock: () => now)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(shift.title), findsOneWidget);
    }

    await openAt(DateTime.utc(2032, 9, 1, 0, 30));
    expect(find.text('Upcoming shifts'), findsOneWidget);
    expect(find.text('Past shifts'), findsNothing);
    await openAt(DateTime.utc(2032, 9, 1, 2));
    expect(find.text('Past shifts'), findsOneWidget);
    expect(find.text('Upcoming shifts'), findsNothing);
    expect(find.textContaining('2h rostered'), findsOneWidget);
    const nextDay = '1:00 AM +1d – 2:00 AM +1d';
    expect(find.textContaining(nextDay), findsOneWidget);
    expect(
      find.bySemanticsLabel(RegExp(RegExp.escape(nextDay))),
      findsOneWidget,
    );
    await tester.tap(find.text(shift.title));
    await tester.pumpAndSettle();
    expect(find.textContaining(' / $nextDay'), findsOneWidget);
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
