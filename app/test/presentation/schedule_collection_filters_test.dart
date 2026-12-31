import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/application/dependencies.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/data/preferences_repository.dart';
import 'package:shift_study/data/schedule_repository.dart';
import 'package:shift_study/data/work_overtime_repository.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/domain/planner_personalization.dart';
import 'package:shift_study/platform/device_time_zone.dart';
import 'package:shift_study/presentation/app_theme.dart';
import 'package:shift_study/presentation/screens/schedule_pages.dart';
import 'package:shift_study/presentation/widgets/schedule_event_tile.dart';

class _BarbadosTimeZone implements DeviceTimeZone {
  @override
  Future<String> getLocalIanaId() async => 'America/Barbados';
}

void main() {
  for (final (page, kind, title) in [
    (const StudyPage(), ScheduleKind.classSession, 'Archived seminar'),
    (const PlansPage(), ScheduleKind.personal, 'Archived appointment'),
  ]) {
    testWidgets('$kind history remains reachable after an empty month', (
      tester,
    ) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      final repository = ScheduleRepository(database);
      final date = CivilDate.fromDateTime(DateTime.now()).addDays(-60);
      await repository.save(
        ScheduleItem(
          id: 'archive-${kind.name}',
          kind: kind,
          title: title,
          startDate: date,
          timeZoneId: 'UTC',
          intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 610)],
        ),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [scheduleDatabaseProvider.overrideWith((ref) => database)],
          child: MaterialApp(home: Scaffold(body: page)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(title), findsNothing);
      await tester.ensureVisible(find.text('Show all past'));
      await tester.tap(find.text('Show all past'));
      await tester.pumpAndSettle();
      expect(find.text(title), findsOneWidget);
      expect((await repository.getItems()).single.startDate, date);
      // Let Drift finish closing the cancelled query streams in fake time.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(Duration.zero);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('an unstarted shift with logged extra is not counted as worked', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final repository = ScheduleRepository(database);
    const date = CivilDate(2026, 12, 16);
    final shift = ScheduleItem(
      id: 'synthetic-unstarted-shift',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.shift,
      title: 'Synthetic unstarted shift',
      startDate: date,
      intervals: [
        EventInterval.sameDay(startMinute: 9 * 60, endMinute: 17 * 60),
      ],
    );
    await repository.save(shift);
    await WorkOvertimeRepository(database).setForOccurrence(shift, date, 60);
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
            body: WorkPage(clock: () => DateTime(2026, 12, 16, 10)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Hours worked').first);
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('work-summary-row-Hours worked')),
        matching: find.text('0h'),
      ),
      findsOneWidget,
    );
    expect(find.text('Rostered total'), findsOneWidget);
    expect(find.text('Unconfirmed extra hours'), findsOneWidget);
    Navigator.of(tester.element(find.byType(BottomSheet))).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.text('1h extra awaiting confirmation'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('Synthetic unstarted shift'),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'study profile terminology adapts study filters and empty state',
    (tester) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      final personalization = PlannerPersonalizationPreferences(
        study: StudyProfilePreferences(
          courseTerm: StudyCourseTerm.module,
          classTerm: StudyClassTerm.lecture,
        ),
      );
      final container = ProviderContainer(
        overrides: [
          scheduleDatabaseProvider.overrideWith((ref) {
            ref.onDispose(database.close);
            return database;
          }),
          appPreferencesProvider.overrideWith(
            (ref) async =>
                AppPreferences(personalizationJson: personalization.encode()),
          ),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: Scaffold(body: StudyPage())),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.widgetWithText(ChoiceChip, 'Lectures'), findsOneWidget);
      expect(find.text('No lectures saved'), findsOneWidget);
      expect(find.text('Add lecture'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'work filters stay in one sideways-scrollable row on compact displays',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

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
            home: const Scaffold(body: WorkPage()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final filterStrip = tester.widget<SingleChildScrollView>(
        find.byKey(const ValueKey('schedule-filter-scroll')),
      );
      expect(filterStrip.scrollDirection, Axis.horizontal);
      expect(
        find.byKey(const ValueKey('work-filter-scroll-cue')),
        findsNothing,
      );
      final chipTopPositions = <double>{};
      for (final label in [
        'Shifts',
        'Call-outs',
        'Days Off',
        'Overtime',
        'Leave',
        'Training',
      ]) {
        final chip = find.widgetWithText(ChoiceChip, label);
        expect(chip, findsOneWidget);
        final rect = tester.getRect(chip);
        chipTopPositions.add(rect.top);
      }
      expect(
        chipTopPositions.length,
        1,
        reason: 'all filters should stay on one continuous horizontal line',
      );
      expect(
        tester
            .getRect(find.byKey(const ValueKey('schedule-filter-scroll')))
            .left,
        greaterThanOrEqualTo(8),
      );
      expect(
        tester
            .getRect(find.byKey(const ValueKey('schedule-filter-scroll')))
            .right,
        lessThanOrEqualTo(352),
      );
      await tester.tap(find.widgetWithText(ChoiceChip, 'Call-outs'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Call-outs'))
            .selected,
        isTrue,
      );
      await tester.ensureVisible(find.widgetWithText(ChoiceChip, 'Training'));
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.widgetWithText(ChoiceChip, 'Training')).dy,
        chipTopPositions.single,
      );
      expect(
        tester.getRect(find.widgetWithText(ChoiceChip, 'Training')).right,
        lessThanOrEqualTo(352),
        reason: 'later filters should be reachable by swiping horizontally',
      );
    },
  );

  testWidgets('Call-outs filter shows only call-out work records', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final repository = ScheduleRepository(database);
    final today = CivilDate.fromDateTime(DateTime.now());
    final workDate = today.addDays(1);
    await repository.save(
      ScheduleItem(
        id: 'synthetic-filter-callout',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.callOut,
        title: 'Evening cover',
        code: 'CALL OUT',
        startDate: workDate,
        timeZoneId: 'America/Barbados',
        intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 720)],
      ),
    );
    await repository.save(
      ScheduleItem(
        id: 'synthetic-filter-shift',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.shift,
        title: 'Synthetic rostered shift',
        startDate: workDate,
        timeZoneId: 'America/Barbados',
        intervals: [EventInterval.sameDay(startMinute: 780, endMinute: 960)],
      ),
    );
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _BarbadosTimeZone()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: WorkPage(
              clock: () => DateTime(today.year, today.month, today.day, 8),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final calloutsChip = find.widgetWithText(ChoiceChip, 'Call-outs');
    final filterLabels = tester
        .widgetList<ChoiceChip>(find.byType(ChoiceChip))
        .map((chip) => (chip.label as Text).data)
        .toList();
    expect(filterLabels.take(2), ['Shifts', 'Call-outs']);
    // Work widgets open the default Shifts view, including off-day work.
    expect(find.text('Evening cover'), findsOneWidget);
    expect(find.text('Synthetic rostered shift'), findsOneWidget);
    expect(find.textContaining('Call-out · '), findsOneWidget);
    await tester.ensureVisible(calloutsChip);
    await tester.tap(calloutsChip);
    await tester.pumpAndSettle();

    expect(find.text('Evening cover'), findsOneWidget);
    expect(find.text('Synthetic rostered shift'), findsNothing);
    expect(find.textContaining('CALL OUT · '), findsNothing);
    expect(find.textContaining('Call-out · '), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('work summary and legend lead filters without empty heading', (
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

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const Scaffold(body: WorkPage()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final overviewSummary = find.byKey(const ValueKey('work-overview-summary'));
    expect(overviewSummary, findsOneWidget);
    expect(
      tester.getSize(overviewSummary).height,
      lessThan(64),
      reason:
          'Work totals should fit the compact overview strip in the concept.',
    );

    expect(find.text('Work overview'), findsNothing);
    expect(
      tester.getTopLeft(overviewSummary).dy,
      lessThan(tester.getTopLeft(find.text('Work directory')).dy),
    );
    expect(
      tester.getTopLeft(find.text('Work directory')).dy,
      lessThan(tester.getTopLeft(find.widgetWithText(ChoiceChip, 'Shifts')).dy),
    );
    expect(find.text('Upcoming shifts'), findsNothing);

    await tester.tap(find.text('Hours worked'));
    await tester.pumpAndSettle();
    expect(find.text('Hours worked'), findsWidgets);
    expect(find.text('Premium-eligible hours'), findsNothing);
    expect(find.text('Training hours'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('hours summary includes future rostered shift hours', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final tomorrow = CivilDate.fromDateTime(DateTime.now()).addDays(1);
    await ScheduleRepository(database).save(
      ScheduleItem(
        id: 'future-rostered-hours',
        kind: ScheduleKind.work,
        title: 'Future ramp shift',
        startDate: tomorrow,
        intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 1020)],
        timeZoneId: 'America/Barbados',
        workCategory: WorkCategory.shift,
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
          home: const Scaffold(body: WorkPage()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final today = DateTime.now();
    if (tomorrow.year != today.year || tomorrow.month != today.month) {
      await tester.tap(find.byKey(const ValueKey('work-overview-next-month')));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.text('Hours worked'));
    await tester.pumpAndSettle();

    expect(find.text('Rostered total'), findsOneWidget);
    expect(find.text('Upcoming rostered hours'), findsOneWidget);
    expect(find.text('8h'), findsNWidgets(2));
  });

  testWidgets(
    'hours worked excludes future and unconfirmed shifts and extra time',
    (tester) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      final repository = ScheduleRepository(database);
      final completed = ScheduleItem(
        id: 'confirmed-monthly-hours',
        kind: ScheduleKind.work,
        title: 'Confirmed shift',
        employerName: 'Synthetic employer',
        startDate: const CivilDate(2026, 11, 28),
        intervals: [EventInterval.sameDay(startMinute: 360, endMinute: 780)],
        timeZoneId: 'America/Barbados',
        workCategory: WorkCategory.shift,
        isCompleted: true,
      );
      final completedSiblingWithActualTime = ScheduleItem(
        id: 'confirmed-sibling-with-actual-time',
        kind: ScheduleKind.work,
        title: 'Confirmed sibling shift',
        employerName: 'Synthetic employer',
        startDate: const CivilDate(2026, 11, 28),
        intervals: [EventInterval.sameDay(startMinute: 840, endMinute: 1080)],
        actualIntervals: [
          EventInterval.sameDay(startMinute: 840, endMinute: 1140),
        ],
        timeZoneId: 'America/Barbados',
        workCategory: WorkCategory.shift,
        isCompleted: true,
      );
      final unconfirmed = ScheduleItem(
        id: 'unconfirmed-monthly-hours',
        kind: ScheduleKind.work,
        title: 'Unconfirmed shift',
        startDate: const CivilDate(2026, 11, 27),
        intervals: [EventInterval.sameDay(startMinute: 360, endMinute: 720)],
        timeZoneId: 'America/Barbados',
        workCategory: WorkCategory.shift,
      );
      final future = ScheduleItem(
        id: 'future-monthly-hours',
        kind: ScheduleKind.work,
        title: 'Future shift',
        startDate: const CivilDate(2026, 11, 30),
        intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 1020)],
        timeZoneId: 'America/Barbados',
        workCategory: WorkCategory.shift,
      );
      final completedCallOut = ScheduleItem(
        id: 'completed-monthly-call-out',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.callOut,
        title: 'Synthetic completed call-out',
        employerName: 'Synthetic employer',
        code: 'CALL',
        startDate: const CivilDate(2026, 11, 28),
        intervals: [EventInterval.sameDay(startMinute: 360, endMinute: 720)],
        timeZoneId: 'America/Barbados',
        isCompleted: true,
      );
      final futureCallOut = ScheduleItem(
        id: 'future-monthly-call-out',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.callOut,
        title: 'Synthetic future call-out',
        employerName: 'Synthetic employer',
        code: 'CALL2',
        startDate: const CivilDate(2026, 11, 30),
        intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 1020)],
        timeZoneId: 'America/Barbados',
      );
      for (final shift in [
        completed,
        completedSiblingWithActualTime,
        unconfirmed,
        future,
        completedCallOut,
        futureCallOut,
      ]) {
        await repository.save(shift);
      }
      final overtimeRepository = WorkOvertimeRepository(database);
      await overtimeRepository.setForOccurrence(
        completed,
        completed.startDate,
        180,
      );
      await overtimeRepository.setForOccurrence(
        unconfirmed,
        unconfirmed.startDate,
        120,
      );
      await overtimeRepository.setForOccurrence(
        completedCallOut,
        completedCallOut.startDate,
        60,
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
              body: WorkPage(clock: () => DateTime(2026, 11, 29, 10)),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('6h rostered awaiting confirmation'),
        findsOneWidget,
      );
      final hoursWorked = find.text('Hours worked').first;
      expect(hoursWorked, findsOneWidget);
      await tester.ensureVisible(hoursWorked);
      await tester.tap(hoursWorked);
      await tester.pumpAndSettle();

      Finder valueInRow(String label, String value) => find.descendant(
        of: find.ancestor(
          of: find.text(label),
          matching: find.byType(ListTile),
        ),
        matching: find.text(value),
      );
      expect(valueInRow('Shift hours counted', '12h'), findsOneWidget);
      expect(valueInRow('Call-out hours worked', '7h'), findsOneWidget);
      expect(
        valueInRow('Includes estimated time without tracking', '17h'),
        findsOneWidget,
      );
      expect(find.text('Pay equivalent'), findsNothing);
      expect(find.textContaining('Call-out pay equivalent'), findsNothing);
      expect(find.text('Call-out extra time included'), findsNothing);
      expect(find.text('Extra hours logged'), findsNothing);
      expect(valueInRow('Extra time counted', '3h'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('22h').last).dy,
        lessThan(tester.getTopLeft(find.text('Shift hours counted')).dy),
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('work-summary-row-Hours worked')),
          matching: find.text('22h'),
        ),
        findsOneWidget,
      );
      await tester.scrollUntilVisible(
        find.text('Rostered total'),
        150,
        scrollable: find.byType(Scrollable).last,
      );
      expect(valueInRow('Rostered total', '39h'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Upcoming rostered hours'),
        220,
        scrollable: find.byType(Scrollable).last,
      );
      expect(valueInRow('Upcoming rostered hours', '16h'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Past unconfirmed rostered hours'),
        220,
        scrollable: find.byType(Scrollable).last,
      );
      expect(
        valueInRow('Past unconfirmed rostered hours', '6h'),
        findsOneWidget,
      );
      await tester.scrollUntilVisible(
        find.text('Unconfirmed extra hours'),
        220,
        scrollable: find.byType(Scrollable).last,
      );
      expect(valueInRow('Unconfirmed extra hours', '2h'), findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('work-overview-summary')),
          matching: find.text('Shifts & call-outs'),
        ),
      );
      await tester.pumpAndSettle();
      expect(valueInRow('Shifts & call-outs', '6'), findsOneWidget);
    },
  );

  testWidgets('split shifts count tracked extra once toward premium hours', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final today = CivilDate.fromDateTime(DateTime.now());
    final repository = ScheduleRepository(database);
    for (final start in [360, 840]) {
      final shift = ScheduleItem(
        id: 'split-$start',
        kind: ScheduleKind.work,
        title: 'Split shift $start',
        employerName: 'Synthetic Employer',
        startDate: today,
        intervals: [
          EventInterval.sameDay(startMinute: start, endMinute: start + 240),
        ],
        actualIntervals: start == 840
            ? [EventInterval.sameDay(startMinute: start, endMinute: 1140)]
            : null,
        timeZoneId: 'America/Barbados',
        workCategory: WorkCategory.shift,
        isCompleted: true,
      );
      await repository.save(shift);
      if (start == 840) {
        await WorkOvertimeRepository(database).setForOccurrence(shift, today, 60);
      }
    }
    await PreferencesRepository(database)
        .setOvertimeThreshold('Synthetic Employer', 8 * 60);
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
          home: const Scaffold(body: WorkPage()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hours worked'));
    await tester.pumpAndSettle();
    expect(find.text('9h'), findsWidgets);
    Navigator.of(tester.element(find.text('Hours worked').last)).pop();
    await tester.pumpAndSettle();
    final chip = find.widgetWithText(ChoiceChip, 'Overtime');
    await tester.ensureVisible(chip);
    await tester.tap(chip);
    await tester.pumpAndSettle();
    expect(find.textContaining('Premium-eligible: 1h'), findsOneWidget);
  });

  testWidgets('hours summary keeps actual overtime minutes exact', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final today = CivilDate.fromDateTime(DateTime.now());
    final shift = ScheduleItem(
      id: 'minute-precise-completed-shift',
      kind: ScheduleKind.work,
      title: 'Minute-precise shift',
      employerName: 'Synthetic Employer',
      startDate: today,
      intervals: [EventInterval.sameDay(startMinute: 360, endMinute: 780)],
      timeZoneId: 'America/Barbados',
      workCategory: WorkCategory.shift,
      isCompleted: true,
    );
    final repository = ScheduleRepository(database);
    await repository.save(shift);
    await WorkOvertimeRepository(database).setForOccurrence(shift, today, 20);
    await PreferencesRepository(database)
        .setOvertimeThreshold('Synthetic Employer', 8 * 60);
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
          home: const Scaffold(body: WorkPage()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hours worked'));
    await tester.pumpAndSettle();

    expect(find.text('Extra time counted'), findsOneWidget);
    expect(find.text('20m'), findsOneWidget);
    expect(find.text('7h 20m'), findsNWidgets(2));
    expect(
      find.descendant(
        of: find.byKey(
          const ValueKey(
            'work-summary-row-Includes estimated time without tracking',
          ),
        ),
        matching: find.text('All hours'),
      ),
      findsOneWidget,
    );
    expect(find.text('0.3h'), findsNothing);
    expect(find.text('7.3h'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'standalone extra work shares the same daily overtime classification',
    (tester) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      const workDate = CivilDate(2026, 12, 4);
      final repository = ScheduleRepository(database);
      await repository.save(
        ScheduleItem(
          id: 'standalone-overtime-base-shift',
          kind: ScheduleKind.work,
          title: 'Synthetic seven-hour shift',
          employerName: 'Synthetic Employer',
          startDate: workDate,
          intervals: [
            EventInterval.sameDay(startMinute: 8 * 60, endMinute: 15 * 60),
          ],
          timeZoneId: 'America/Barbados',
          workCategory: WorkCategory.shift,
          isCompleted: true,
        ),
      );
      await repository.save(
        ScheduleItem(
          id: 'standalone-overtime-entry',
          kind: ScheduleKind.work,
          title: 'Synthetic call-out',
          employerName: 'Synthetic Employer',
          startDate: workDate,
          intervals: [
            EventInterval.sameDay(startMinute: 15 * 60, endMinute: 17 * 60),
          ],
          timeZoneId: 'America/Barbados',
          workCategory: WorkCategory.overtime,
          isCompleted: true,
        ),
      );
      await PreferencesRepository(database)
          .setOvertimeThreshold('Synthetic Employer', 8 * 60);
      final container = ProviderContainer(
        overrides: [
          scheduleDatabaseProvider.overrideWith((ref) {
            ref.onDispose(database.close);
            return database;
          }),
          deviceTimeZoneProvider.overrideWith((ref) => _BarbadosTimeZone()),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(
              body: WorkPage(clock: () => DateTime(2026, 12, 4, 20)),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Hours worked').first);
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: find.byKey(const ValueKey('work-summary-row-Hours worked')),
          matching: find.text('9h'),
        ),
        findsOneWidget,
      );
      expect(find.text('Extra time counted'), findsOneWidget);
      expect(find.text('Additional time at regular rate'), findsNothing);
      expect(find.text('Time-and-a-half hours'), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Overtime').first);
      await tester.pumpAndSettle();
      expect(
        find.textContaining(
          'Additional credited: 2h · Standard-rate top-up: 1h · Premium-eligible: 1h',
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('hours summary counts a later today shift as future hours', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final now = DateTime(2026, 11, 29, 10);
    await ScheduleRepository(database).save(
      ScheduleItem(
        id: 'today-upcoming-rostered-hours',
        kind: ScheduleKind.work,
        title: 'Today later shift',
        startDate: CivilDate(2026, 11, 29),
        intervals: [EventInterval.sameDay(startMinute: 720, endMinute: 1200)],
        timeZoneId: 'America/Barbados',
        workCategory: WorkCategory.shift,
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
          home: Scaffold(body: WorkPage(clock: () => now)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hours worked'));
    await tester.pumpAndSettle();

    expect(find.text('Upcoming rostered hours'), findsOneWidget);
    expect(find.text('8h'), findsNWidgets(2));
  });

  testWidgets('work summary navigates months and labels future training', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final repository = ScheduleRepository(database);
    final october = CivilDate(2026, 10, 12);
    final november = CivilDate(2026, 11, 12);
    final december = CivilDate(2026, 12, 12);
    for (final item in [
      ScheduleItem(
        id: 'october-completed-shift',
        kind: ScheduleKind.work,
        title: 'October completed shift',
        startDate: october,
        intervals: [EventInterval.sameDay(startMinute: 360, endMinute: 720)],
        timeZoneId: 'America/Barbados',
        isCompleted: true,
      ),
      ScheduleItem(
        id: 'november-completed-shift',
        kind: ScheduleKind.work,
        title: 'November completed shift',
        startDate: november,
        intervals: [EventInterval.sameDay(startMinute: 360, endMinute: 780)],
        timeZoneId: 'America/Barbados',
        isCompleted: true,
      ),
      ScheduleItem(
        id: 'december-future-training',
        kind: ScheduleKind.work,
        title: 'December future training',
        startDate: december,
        intervals: [EventInterval.sameDay(startMinute: 600, endMinute: 1020)],
        timeZoneId: 'America/Barbados',
        workCategory: WorkCategory.training,
      ),
    ]) {
      await repository.save(item);
    }

    final now = DateTime(2026, 11, 25, 12);
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _BarbadosTimeZone()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(body: WorkPage(clock: () => now)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('November 2026'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('work-overview-previous-month')),
    );
    await tester.pumpAndSettle();
    expect(find.text('October 2026'), findsOneWidget);
    await tester.tap(find.text('Hours worked').first);
    await tester.pumpAndSettle();
    expect(find.text('Hours worked · October 2026'), findsOneWidget);
    expect(find.text('Shift hours counted'), findsNothing);
    expect(find.text('6h'), findsWidgets);
    Navigator.of(tester.element(find.text('Hours worked · October 2026')))
        .pop();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Shifts & call-outs').first);
    await tester.pumpAndSettle();
    expect(find.text('Shifts & call-outs · October 2026'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.textContaining('October completed shift'),
      220,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.textContaining('October completed shift'), findsOneWidget);
    await tester.tap(find.byType(CloseButton));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('work-overview-next-month')));
    await tester.pumpAndSettle();
    expect(find.text('November 2026'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('work-overview-next-month')));
    await tester.pumpAndSettle();
    expect(find.text('December 2026'), findsOneWidget);
    await tester.tap(find.text('Training').first);
    await tester.pumpAndSettle();
    expect(find.text('Training · December 2026'), findsOneWidget);
    expect(find.text('Scheduled sessions'), findsOneWidget);
    expect(find.text('1 session'), findsOneWidget);
    expect(find.text('Completed training hours'), findsOneWidget);
    expect(find.text('0h'), findsWidgets);
    await tester.scrollUntilVisible(
      find.textContaining('December future training'),
      220,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.textContaining('December future training'), findsOneWidget);
    expect(find.textContaining('Scheduled'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'empty overtime filter explains where overtime entries come from',
    (tester) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      final tomorrow = CivilDate.fromDateTime(DateTime.now()).addDays(1);
      await ScheduleRepository(database).save(
        ScheduleItem(
          id: 'ordinary-shift-without-overtime',
          kind: ScheduleKind.work,
          title: 'Ordinary shift',
          startDate: tomorrow,
          intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 1020)],
          timeZoneId: 'America/Barbados',
          workCategory: WorkCategory.shift,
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
            home: const Scaffold(body: WorkPage()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.widgetWithText(ChoiceChip, 'Overtime'));
      await tester.tap(find.widgetWithText(ChoiceChip, 'Overtime'));
      await tester.pumpAndSettle();

      expect(find.text('No overtime entries yet'), findsOneWidget);
      expect(
        find.text('Record extra hours, Double days or meal allowances on a shift to see them here.'),
        findsOneWidget,
      );
      expect(find.text('Your work roster starts here'), findsNothing);
      expect(
        find.text('Add a shift, training, rest day, leave or day off.'),
        findsNothing,
      );
      expect(find.text('Ordinary shift'), findsNothing);

      for (final state in [
        ('Days Off', 'No days off scheduled'),
        ('Leave', 'No leave scheduled'),
        ('Training', 'No training scheduled'),
      ]) {
        final chip = find.widgetWithText(ChoiceChip, state.$1);
        await tester.ensureVisible(chip);
        await tester.tap(chip);
        await tester.pumpAndSettle();
        expect(find.text(state.$2), findsOneWidget);
        expect(find.text('Your work roster starts here'), findsNothing);
      }
    },
  );

  testWidgets('an upcoming shift changes to happening now without restart', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final today = CivilDate.fromDateTime(DateTime.now());
    await ScheduleRepository(database).save(
      ScheduleItem(
        id: 'clock-transition-shift',
        kind: ScheduleKind.work,
        title: 'Synthetic 10 to 5 shift',
        startDate: today,
        intervals: [
          EventInterval.sameDay(startMinute: 10 * 60, endMinute: 17 * 60),
        ],
        timeZoneId: 'America/Barbados',
      ),
    );
    var now = DateTime(today.year, today.month, today.day, 9, 59);
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _BarbadosTimeZone()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(body: WorkPage(clock: () => now)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Synthetic 10 to 5 shift'), findsOneWidget);
    expect(find.text('Happening now'), findsNothing);

    now = DateTime(today.year, today.month, today.day, 10, 1);
    await tester.pump(const Duration(minutes: 1));
    await tester.pumpAndSettle();

    expect(find.text('Happening now'), findsOneWidget);
    expect(find.text('Scheduled now'), findsOneWidget);
    expect(find.text('Synthetic 10 to 5 shift'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'a 10:00 shift is active at 10:11 while tomorrow remains upcoming',
    (tester) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      final today = CivilDate.fromDateTime(DateTime.now());
      final tomorrow = today.addDays(1);
      final repository = ScheduleRepository(database);
      await repository.save(
        ScheduleItem(
          id: 'galaxy-time-window-current-shift',
          kind: ScheduleKind.work,
          title: 'Synthetic current 10 to 5 shift',
          startDate: today,
          intervals: [
            EventInterval.sameDay(startMinute: 10 * 60, endMinute: 17 * 60),
          ],
          timeZoneId: 'America/Barbados',
        ),
      );
      await repository.save(
        ScheduleItem(
          id: 'galaxy-time-window-tomorrow-shift',
          kind: ScheduleKind.work,
          title: 'Synthetic tomorrow morning shift',
          startDate: tomorrow,
          intervals: [
            EventInterval.sameDay(
              startMinute: 6 * 60 + 30,
              endMinute: 9 * 60 + 30,
            ),
          ],
          timeZoneId: 'America/Barbados',
        ),
      );
      final container = ProviderContainer(
        overrides: [
          scheduleDatabaseProvider.overrideWith((ref) {
            ref.onDispose(database.close);
            return database;
          }),
          deviceTimeZoneProvider.overrideWith((ref) => _BarbadosTimeZone()),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(
              body: WorkPage(
                clock: () =>
                    DateTime(today.year, today.month, today.day, 10, 11),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final currentShiftTile = find.byWidgetPredicate(
        (widget) =>
            widget is ScheduleEventTile &&
            widget.item.id == 'galaxy-time-window-current-shift',
      );
      final tomorrowShiftTile = find.ancestor(
        of: find.text('Synthetic tomorrow morning shift'),
        matching: find.byType(InkWell),
      );
      expect(find.text('Scheduled now'), findsOneWidget);
      expect(currentShiftTile, findsOneWidget);
      expect(tomorrowShiftTile, findsOneWidget);
      expect(find.text('Upcoming shifts'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'elapsed shifts move to history while the next recurrence stays upcoming',
    (tester) async {
      // This assertion compares positions across two lazily built sections.
      // Mount both dated rows at once while retaining the same layout width.
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      final today = CivilDate(2026, 11, 16);
      final repository = ScheduleRepository(database);
      for (final (id, title) in [
        ('expired-today', 'Expired shift today'),
        ('weekly-next', 'Weekly next shift'),
      ]) {
        await repository.save(
          ScheduleItem(
            id: id,
            kind: ScheduleKind.work,
            title: title,
            startDate: today,
            intervals: [
              EventInterval.sameDay(startMinute: 12 * 60, endMinute: 20 * 60),
            ],
            timeZoneId: 'America/Barbados',
            recurrence: id == 'weekly-next'
                ? WeeklyRecurrence(
                    weekdays: {DateTime.monday},
                    until: today.addDays(14),
                  )
                : null,
          ),
        );
      }
      final now = DateTime(2026, 11, 16, 21);
      final container = ProviderContainer(
        overrides: [
          scheduleDatabaseProvider.overrideWith((ref) {
            ref.onDispose(database.close);
            return database;
          }),
          deviceTimeZoneProvider.overrideWith((ref) => _BarbadosTimeZone()),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(body: WorkPage(clock: () => now)),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final historyY = tester.getTopLeft(find.text('Past shifts')).dy;
      expect(find.text('Expired shift today'), findsOneWidget);
      expect(tester.getTopLeft(find.text('Expired shift today')).dy,
          greaterThan(historyY));
      expect(find.textContaining('Nov 23'), findsOneWidget);
      expect(tester.getTopLeft(find.textContaining('Nov 23')).dy,
          lessThan(historyY));
      expect(find.text('Weekly next shift'), findsNWidgets(2));
      final historyDate = MaterialLocalizations.of(
        tester.element(find.text('Past shifts')),
      ).formatMediumDate(today.toDateTime());
      final header = find.text(historyDate);
      expect(header, findsNWidgets(2));
      final headerY = tester.getTopLeft(header.first).dy;
      expect(headerY, greaterThan(historyY));
      expect(tester.getTopLeft(find.text('Expired shift today')).dy,
          greaterThan(headerY));
      final weeklyPositions = find.text('Weekly next shift').evaluate().map(
        (element) => tester.getTopLeft(find.byWidget(element.widget)).dy,
      );
      expect(weeklyPositions.where((y) => y < historyY), hasLength(1));
      expect(weeklyPositions.where((y) => y > headerY), hasLength(1));
      // Today's two shifts overlap. The next recurrence has no conflict.
      final warnings = find.text('Schedule conflict');
      expect(warnings, findsNWidgets(2));
      expect(tester.getTopLeft(warnings.first).dy, greaterThan(historyY));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('work cards keep extended assignment text in event details', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final tomorrow = CivilDate.fromDateTime(DateTime.now()).addDays(1);
    await ScheduleRepository(database).save(
      ScheduleItem(
        id: 'compact-work-card',
        kind: ScheduleKind.work,
        title: 'Synthetic ramp shift',
        startDate: tomorrow,
        intervals: [EventInterval.sameDay(startMinute: 600, endMinute: 1020)],
        timeZoneId: 'America/Barbados',
        code: 'AC',
        codeMeaning: 'Synthetic arriving and departing flights',
        reportingInstruction: 'Report to synthetic north gate',
      ),
    );
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _BarbadosTimeZone()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const Scaffold(body: WorkPage()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Synthetic ramp shift'), findsOneWidget);
    expect(
      find.text('Code assignment: Synthetic arriving and departing flights'),
      findsNothing,
    );
    expect(find.text('Report: Report to synthetic north gate'), findsNothing);

    await tester.tap(find.text('Synthetic ramp shift'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Synthetic arriving and departing flights'),
      findsWidgets,
    );
    expect(find.textContaining('Report to synthetic north gate'), findsWidgets);
  });

  testWidgets('overlapping active shifts are not listed as upcoming', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final today = CivilDate.fromDateTime(DateTime.now());
    final repository = ScheduleRepository(database);
    for (final (id, title, startMinute) in [
      ('active-shift-one', 'Synthetic active shift one', 9 * 60),
      ('active-shift-two', 'Synthetic active shift two', 10 * 60),
    ]) {
      await repository.save(
        ScheduleItem(
          id: id,
          kind: ScheduleKind.work,
          title: title,
          startDate: today,
          intervals: [
            EventInterval.sameDay(startMinute: startMinute, endMinute: 17 * 60),
          ],
          timeZoneId: 'America/Barbados',
        ),
      );
    }
    final now = DateTime(today.year, today.month, today.day, 11, 0);
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _BarbadosTimeZone()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(body: WorkPage(clock: () => now)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Scheduled now'), findsNWidgets(2));
    expect(find.text('Synthetic active shift one'), findsOneWidget);
    expect(find.text('Synthetic active shift two'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('work shifts show a three-item preview with a See all toggle', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final repository = ScheduleRepository(database);
    final tomorrow = CivilDate.fromDateTime(DateTime.now()).addDays(1);
    for (var day = 0; day < 4; day++) {
      await repository.save(
        ScheduleItem(
          id: 'preview-shift-$day',
          kind: ScheduleKind.work,
          title: 'Preview shift ${day + 1}',
          startDate: tomorrow.addDays(day),
          intervals: [EventInterval.sameDay(startMinute: 360, endMinute: 840)],
          timeZoneId: 'America/Barbados',
        ),
      );
    }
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
          home: const Scaffold(body: WorkPage()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Preview shift 1'));
    await tester.pumpAndSettle();
    expect(find.text('Preview shift 1'), findsOneWidget);
    expect(find.text('Preview shift 2'), findsOneWidget);
    expect(find.text('Preview shift 3'), findsOneWidget);
    expect(find.text('Preview shift 4'), findsNothing);
    await tester.drag(find.byType(ListView).first, const Offset(0, 1000));
    await tester.pumpAndSettle();
    expect(find.text('See all'), findsOneWidget);

    await tester.ensureVisible(find.text('See all'));
    expect(
      tester.getRect(find.text('See all')).right,
      lessThanOrEqualTo(344),
      reason: 'The See all action must keep the page margin on narrow screens.',
    );
    await tester.tap(find.text('See all'));
    await tester.pumpAndSettle();
    expect(find.text('Preview shift 4'), findsOneWidget);
    expect(find.text('Show less'), findsOneWidget);
  });

  testWidgets('work filters keep days off separate from timed duties', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final repository = ScheduleRepository(database);
    final tomorrow = CivilDate.fromDateTime(DateTime.now()).addDays(1);
    for (final item in [
      ScheduleItem(
        id: 'filter-shift',
        kind: ScheduleKind.work,
        title: 'Filter QA shift',
        startDate: tomorrow,
        intervals: [EventInterval.sameDay(startMinute: 360, endMinute: 840)],
        timeZoneId: 'America/Barbados',
      ),
      ScheduleItem(
        id: 'filter-training',
        kind: ScheduleKind.work,
        title: 'Filter QA training',
        startDate: tomorrow,
        intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 660)],
        timeZoneId: 'America/Barbados',
        workCategory: WorkCategory.training,
      ),
      ScheduleItem(
        id: 'filter-overtime',
        kind: ScheduleKind.work,
        title: 'Filter QA overtime',
        startDate: tomorrow,
        intervals: [EventInterval.sameDay(startMinute: 1020, endMinute: 1260)],
        timeZoneId: 'America/Barbados',
        workCategory: WorkCategory.overtime,
        isCompleted: true,
        actualIntervals: [
          EventInterval.sameDay(startMinute: 1020, endMinute: 1380),
        ],
      ),
      ScheduleItem(
        id: 'filter-leave',
        kind: ScheduleKind.work,
        title: 'Filter QA leave',
        startDate: tomorrow.addDays(1),
        intervals: const [],
        timeZoneId: 'America/Barbados',
        workCategory: WorkCategory.leave,
      ),
      ScheduleItem(
        id: 'filter-rest-day',
        kind: ScheduleKind.work,
        title: 'Filter QA rest day',
        startDate: tomorrow.addDays(2),
        intervals: const [],
        timeZoneId: 'America/Barbados',
        workCategory: WorkCategory.restDay,
      ),
      ScheduleItem(
        id: 'filter-day-off',
        kind: ScheduleKind.work,
        title: 'Filter QA day off',
        startDate: tomorrow.addDays(3),
        intervals: const [],
        timeZoneId: 'America/Barbados',
        workCategory: WorkCategory.dayOff,
      ),
    ]) {
      await repository.save(item);
    }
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
          home: const Scaffold(body: WorkPage()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Filter QA shift'), findsOneWidget);
    expect(find.text('Filter QA training'), findsNothing);
    expect(find.text('Filter QA overtime'), findsNothing);
    await tester.ensureVisible(find.text('Hours worked'));
    final hoursLabel = tester.widget<Text>(find.text('Hours worked'));
    expect(hoursLabel.maxLines, isNull);
    expect(hoursLabel.overflow, isNot(TextOverflow.ellipsis));
    expect(find.text('Hours worked').hitTestable(), findsOneWidget);
    await tester.ensureVisible(find.text('Shifts').last);
    expect(find.text('Shifts and overtime are timed duties.'), findsNothing);
    expect(find.text('View full roster'), findsNothing);
    await tester.ensureVisible(find.widgetWithText(ChoiceChip, 'Overtime'));
    await tester.tap(find.widgetWithText(ChoiceChip, 'Overtime'));
    await tester.pumpAndSettle();
    expect(find.text('Overtime records'), findsOneWidget);
    expect(find.text('No overtime entries yet'), findsOneWidget);
    expect(find.text('Upcoming overtime'), findsNothing);
    expect(find.text('Filter QA overtime'), findsNothing);
    expect(find.text('Filter QA shift'), findsNothing);

    await tester.tap(find.widgetWithText(ChoiceChip, 'Days Off'));
    await tester.pumpAndSettle();
    expect(find.text('Upcoming days off'), findsOneWidget);
    expect(find.text('Filter QA shift'), findsNothing);
    expect(find.text('Filter QA training'), findsNothing);
    expect(find.text('Filter QA overtime'), findsNothing);
    expect(find.text('Filter QA leave'), findsNothing);
    expect(find.text('Filter QA rest day'), findsOneWidget);
    expect(find.text('Filter QA day off'), findsOneWidget);

    await tester.drag(find.byType(ListView).first, const Offset(0, 1500));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, 'Leave'));
    await tester.pumpAndSettle();
    expect(find.text('Filter QA leave'), findsOneWidget);
    expect(find.text('Filter QA shift'), findsNothing);
    expect(find.text('Filter QA rest day'), findsNothing);
  });

  testWidgets('work category filters keep matching past history', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final repository = ScheduleRepository(database);
    final yesterday = CivilDate.fromDateTime(DateTime.now()).addDays(-1);
    for (final (category, title) in [
      (WorkCategory.shift, 'Past category shift'),
      (WorkCategory.training, 'Past category training'),
      (WorkCategory.leave, 'Past category leave'),
      (WorkCategory.dayOff, 'Past category day off'),
      (WorkCategory.restDay, 'Past category rest day'),
    ]) {
      await repository.save(
        ScheduleItem(
          id: 'past-${category.name}',
          kind: ScheduleKind.work,
          code: category == WorkCategory.dayOff ? 'OFF' : null,
          title: title,
          startDate: yesterday,
          intervals:
              category == WorkCategory.shift ||
                  category == WorkCategory.training
              ? [EventInterval.sameDay(startMinute: 600, endMinute: 660)]
              : const [],
          timeZoneId: 'America/Barbados',
          workCategory: category,
        ),
      );
    }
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
          home: const Scaffold(body: WorkPage()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Past shifts'), findsOneWidget);
    expect(find.text('Past category shift'), findsOneWidget);
    for (final (filter, heading, title) in [
      ('Training', 'Past training', 'Past category training'),
      ('Leave', 'Past leave', 'Past category leave'),
      ('Days Off', 'Past days off', 'Past category day off'),
    ]) {
      final chip = find.widgetWithText(ChoiceChip, filter);
      await tester.ensureVisible(chip);
      await tester.tap(chip);
      await tester.pumpAndSettle();
      expect(find.text(heading), findsOneWidget);
      expect(find.text(title), findsOneWidget);
      if (filter == 'Days Off') {
        expect(find.text('All day · Code OFF'), findsOneWidget);
        expect(find.byIcon(Icons.weekend_outlined), findsNWidgets(2));
        final labels = MaterialLocalizations.of(tester.element(find.text(title)));
        final date = yesterday.year == DateTime.now().year
            ? labels.formatMediumDate(yesterday.toDateTime())
            : labels.formatFullDate(yesterday.toDateTime());
        final row = find.ancestor(
          of: find.text('All day · Code OFF'),
          matching: find.byType(InkWell),
        ).first;
        expect(find.descendant(of: row, matching: find.text(date)), findsOneWidget);
        expect(find.descendant(of: row, matching: find.text(title)), findsOneWidget);
        expect(tester.getSize(row).height, greaterThanOrEqualTo(48));
        await tester.ensureVisible(row);
        await tester.pumpAndSettle();
        await tester.tap(find.descendant(of: row, matching: find.text(date)));
        await tester.pumpAndSettle();
        expect(find.text('Edit'), findsOneWidget);
      }
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('study filters expose past classes, assignments, and exams', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final repository = ScheduleRepository(database);
    final yesterday = CivilDate.fromDateTime(DateTime.now()).addDays(-1);
    for (final item in [
      ScheduleItem(
        id: 'past-study-class',
        kind: ScheduleKind.classSession,
        title: 'Past study class',
        startDate: yesterday,
        intervals: [EventInterval.sameDay(startMinute: 600, endMinute: 690)],
        timeZoneId: 'America/Barbados',
      ),
      ScheduleItem(
        id: 'past-study-assignment',
        kind: ScheduleKind.deadline,
        title: 'Past study assignment',
        isCompleted: true,
        startDate: yesterday,
        intervals: const [],
        deadlineType: DeadlineType.assignment,
      ),
      ScheduleItem(
        id: 'past-study-exam',
        kind: ScheduleKind.deadline,
        title: 'Past study exam',
        startDate: yesterday,
        intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 630)],
        deadlineType: DeadlineType.examination,
        timeZoneId: 'America/Barbados',
      ),
    ]) {
      await repository.save(item);
    }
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
          home: const Scaffold(body: StudyPage()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Past classes'), findsOneWidget);
    expect(find.text('Past study class'), findsOneWidget);
    expect(find.text('No classes this week'), findsOneWidget);
    expect(find.text('Add class'), findsOneWidget);
    for (final (filter, heading, title) in [
      ('Assignments', 'Past assignments', 'Past study assignment'),
      ('Exams', 'Past exams', 'Past study exam'),
    ]) {
      await tester.tap(find.text(filter));
      await tester.pumpAndSettle();
      expect(find.text(heading), findsOneWidget);
      expect(find.text(title), findsOneWidget);
      if (filter == 'Assignments') {
        expect(find.text('All assignments completed'), findsOneWidget);
        expect(find.text('Add assignment'), findsOneWidget);
      } else {
        expect(find.text('No upcoming exams'), findsOneWidget);
        expect(find.text('Add exam'), findsOneWidget);
      }
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('a shift finished early leaves happening now immediately', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final today = CivilDate.fromDateTime(DateTime.now());
    final completedShift = ScheduleItem(
      id: 'completed-early-active-shift',
      kind: ScheduleKind.work,
      title: 'Finished early shift',
      employerName: 'Synthetic Employer',
      startDate: today,
      intervals: [
        EventInterval.sameDay(startMinute: 10 * 60, endMinute: 18 * 60),
      ],
      timeZoneId: 'America/Barbados',
    );
    await WorkOvertimeRepository(database)
        .completeOccurrence(completedShift, today);
    await ScheduleRepository(database).save(
      ScheduleItem(
        id: 'elapsed-unconfirmed',
        kind: ScheduleKind.work,
        startDate: today,
        timeZoneId: 'America/Barbados',
        title: 'Earlier unconfirmed',
        intervals: [
          EventInterval.sameDay(startMinute: 8 * 60, endMinute: 10 * 60),
        ],
      ),
    );
    final now = DateTime(today.year, today.month, today.day, 11);
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _BarbadosTimeZone()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(body: WorkPage(clock: () => now)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Happening now'), findsNothing);
    expect(find.text('HAPPENING NOW'), findsNothing);
    expect(find.text('Upcoming shifts'), findsNothing);
    expect(find.text('Finished early shift'), findsOneWidget);
    expect(find.text('Earlier unconfirmed'), findsOneWidget);
    expect(find.text('Past shifts'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a completed shift from today appears in past history', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final today = CivilDate.fromDateTime(DateTime.now());
    final completedShift = ScheduleItem(
      id: 'completed-today-history',
      kind: ScheduleKind.work,
      title: 'Completed today shift',
      employerName: 'Synthetic Employer',
      startDate: today,
      intervals: [
        EventInterval.sameDay(startMinute: 2 * 60, endMinute: 9 * 60),
      ],
      timeZoneId: 'America/Barbados',
    );
    await PreferencesRepository(database)
        .setOvertimeThreshold('Synthetic Employer', 8 * 60);
    await WorkOvertimeRepository(database)
        .completeOccurrence(completedShift, today, overtimeMinutes: 60);
    final now = DateTime(today.year, today.month, today.day, 11);
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _BarbadosTimeZone()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(body: WorkPage(clock: () => now)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Past shifts'), findsOneWidget);
    expect(find.text('Completed today shift'), findsOneWidget);
    await tester.tap(find.text('Hours worked'));
    await tester.pumpAndSettle();
    expect(find.text('Time-and-a-half hours'), findsNothing);
    expect(find.text('Synthetic Employer rate after threshold'), findsNothing);
    Navigator.of(tester.element(find.text('Hours worked').last)).pop();
    await tester.pumpAndSettle();
    final overtimeChip = find.widgetWithText(ChoiceChip, 'Overtime');
    await tester.ensureVisible(overtimeChip);
    await tester.tap(overtimeChip);
    await tester.pumpAndSettle();
    expect(find.text('Past overtime'), findsOneWidget);
    expect(find.text('Completed today shift'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('work summary history lists newest shifts before older ones', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final repository = ScheduleRepository(database);
    for (final (day, title) in [
      (9, 'Older November shift'),
      (25, 'Newer November shift'),
    ]) {
      await repository.save(
        ScheduleItem(
          id: 'history-shift-$day',
          kind: ScheduleKind.work,
          title: title,
          startDate: CivilDate(2026, 11, day),
          intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 1020)],
          timeZoneId: 'America/Barbados',
          workCategory: WorkCategory.shift,
        ),
      );
    }
    for (final (day, title) in [
      (6, 'Older November training'),
      (14, 'Newer November training'),
    ]) {
      await repository.save(
        ScheduleItem(
          id: 'history-training-$day',
          kind: ScheduleKind.work,
          title: title,
          startDate: CivilDate(2026, 11, day),
          intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 1020)],
          timeZoneId: 'America/Barbados',
          workCategory: WorkCategory.training,
        ),
      );
    }
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _BarbadosTimeZone()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: WorkPage(clock: () => DateTime(2026, 11, 29, 12)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Shifts & call-outs').first);
    await tester.pumpAndSettle();

    final newerRow = find.textContaining('Newer November shift').last;
    final olderRow = find.textContaining('Older November shift').last;
    expect(
      tester.getTopLeft(newerRow).dy,
      lessThan(tester.getTopLeft(olderRow).dy),
    );
    Navigator.of(tester.element(newerRow)).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Training').first);
    await tester.pumpAndSettle();
    final newerTraining = find.textContaining('Newer November training').last;
    final olderTraining = find.textContaining('Older November training').last;
    await tester.drag(find.byType(ListView).last, const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(newerTraining).dy,
      lessThan(tester.getTopLeft(olderTraining).dy),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('a shift that ended today counts as past unconfirmed hours', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final repository = ScheduleRepository(database);
    await repository.save(
      ScheduleItem(
        id: 'same-day-past-unconfirmed',
        kind: ScheduleKind.work,
        title: 'Synthetic shift ended today',
        startDate: const CivilDate(2026, 11, 29),
        intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 720)],
        timeZoneId: 'America/Barbados',
        workCategory: WorkCategory.shift,
      ),
    );
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _BarbadosTimeZone()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: WorkPage(clock: () => DateTime(2026, 11, 29, 13)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hours worked').first);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Past unconfirmed rostered hours'),
      220,
      scrollable: find.byType(Scrollable).last,
    );

    final pastUnconfirmedRow = find.ancestor(
      of: find.text('Past unconfirmed rostered hours'),
      matching: find.byType(ListTile),
    );
    expect(pastUnconfirmedRow, findsOneWidget);
    final value = tester.widget<Text>(
      find.descendant(of: pastUnconfirmedRow, matching: find.byType(Text)).last,
    );
    expect(value.data, '3h');
    Navigator.of(tester.element(find.byType(BottomSheet))).pop();
    await tester.pumpAndSettle();
    expect(find.text('Not marked complete · 3h rostered'), findsOneWidget);
    await tester.tap(find.text('3h rostered awaiting confirmation'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('Synthetic shift ended today'),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('study filters distinguish classes, assignments, and exams', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final repository = ScheduleRepository(database);
    final tomorrow = CivilDate.fromDateTime(DateTime.now()).addDays(1);
    for (final item in [
      ScheduleItem(
        id: 'filter-class',
        kind: ScheduleKind.classSession,
        title: 'Filter QA class',
        startDate: tomorrow,
        intervals: [EventInterval.sameDay(startMinute: 600, endMinute: 690)],
        timeZoneId: 'America/Barbados',
      ),
      ScheduleItem(
        id: 'filter-assignment',
        kind: ScheduleKind.deadline,
        title: 'Filter QA assignment',
        startDate: tomorrow,
        intervals: const [],
        deadlineType: DeadlineType.assignment,
      ),
      ScheduleItem(
        id: 'filter-exam',
        kind: ScheduleKind.deadline,
        title: 'Filter QA exam',
        startDate: tomorrow,
        intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 630)],
        deadlineType: DeadlineType.examination,
        timeZoneId: 'America/Barbados',
      ),
    ]) {
      await repository.save(item);
    }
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
          home: const Scaffold(body: StudyPage()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final today = CivilDate.fromDateTime(DateTime.now());
    final weekThrough = today.addDays(1 - today.weekday).addDays(6);
    if (tomorrow.compareTo(weekThrough) > 0) {
      expect(find.text('Filter QA class'), findsNothing);
      expect(find.text('This week’s classes'), findsOneWidget);
      await tester.tap(find.text('See all'));
      await tester.pumpAndSettle();
      expect(find.text('Upcoming classes'), findsOneWidget);
    } else {
      expect(find.text('This week’s classes'), findsOneWidget);
    }
    expect(find.text('Filter QA class'), findsOneWidget);
    expect(find.text('Deadlines'), findsNothing);
    expect(find.text('Filter QA assignment'), findsNothing);
    expect(find.text('Filter QA exam'), findsNothing);

    await tester.tap(find.text('Assignments'));
    await tester.pumpAndSettle();
    expect(find.text('Filter QA assignment'), findsOneWidget);
    expect(find.text('Filter QA class'), findsNothing);
    expect(find.text('Filter QA exam'), findsNothing);
    expect(find.text('Deadlines'), findsNothing);

    await tester.tap(find.text('Exams'));
    await tester.pumpAndSettle();
    expect(find.text('Filter QA exam'), findsOneWidget);
    expect(find.text('Filter QA assignment'), findsNothing);
    expect(find.text('Filter QA class'), findsNothing);
  });

  testWidgets('study empty states provide a relevant add action', (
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

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const Scaffold(body: StudyPage()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('No term set. Terms are optional.'), findsOneWidget);
    expect(find.text('No classes saved'), findsOneWidget);
    expect(find.text('Add class'), findsOneWidget);
    await tester.tap(find.text('Assignments'));
    await tester.pumpAndSettle();
    expect(find.text('No upcoming assignments'), findsOneWidget);
    expect(
      find.text('Add an assignment to track its due date.'),
      findsOneWidget,
    );
    expect(find.text('Add assignment'), findsOneWidget);
    await tester.tap(find.text('Exams'));
    await tester.pumpAndSettle();
    expect(find.text('No upcoming exams'), findsOneWidget);
    expect(find.text('Add exam'), findsOneWidget);
  });

  testWidgets(
    'study empty state stays specific when other categories have events',
    (tester) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      await ScheduleRepository(database).save(
        ScheduleItem(
          id: 'unrelated-class',
          kind: ScheduleKind.classSession,
          title: 'Existing class',
          startDate: CivilDate.fromDateTime(DateTime.now()).addDays(1),
          intervals: [EventInterval.sameDay(startMinute: 600, endMinute: 690)],
          timeZoneId: 'America/Barbados',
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
            home: const Scaffold(body: StudyPage()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Assignments'));
      await tester.pumpAndSettle();
      expect(find.text('No upcoming assignments'), findsOneWidget);
      expect(find.text('Add assignment'), findsOneWidget);
      expect(find.text('Nothing in this filter'), findsNothing);

      await tester.tap(find.text('Exams'));
      await tester.pumpAndSettle();
      expect(find.text('No upcoming exams'), findsOneWidget);
      expect(find.text('Add exam'), findsOneWidget);
      expect(find.text('Nothing in this filter'), findsNothing);
    },
  );
}
