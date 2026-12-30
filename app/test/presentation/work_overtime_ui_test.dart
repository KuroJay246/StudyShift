import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/application/dependencies.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/data/preferences_repository.dart';
import 'package:shift_study/data/schedule_repository.dart';
import 'package:shift_study/data/work_overtime_repository.dart';
import 'package:shift_study/data/work_session_repository.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/domain/work_overtime.dart';
import 'package:shift_study/presentation/app_theme.dart';
import 'package:shift_study/presentation/screens/schedule_pages.dart';
import 'package:shift_study/presentation/widgets/schedule_details_sheet.dart';

void main() {
  late ScheduleDatabase database;
  late ScheduleRepository scheduleRepository;
  late WorkOvertimeRepository overtimeRepository;

  setUp(() {
    database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    scheduleRepository = ScheduleRepository(database);
    overtimeRepository = WorkOvertimeRepository(database);
  });

  tearDown(() async => database.close());

  ProviderContainer createContainer() {
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  testWidgets('Work follows month rollover on resume unless browsing history', (
    tester,
  ) async {
    var now = DateTime(2026, 12, 31, 23, 59);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: createContainer(),
        child: MaterialApp(
          home: Scaffold(body: WorkPage(clock: () => now)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('December 2026'), findsOneWidget);
    Future<void> resumeIn(int month) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      now = DateTime(2027, month, 1);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
    }

    await resumeIn(1);
    expect(find.text('January 2027'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('work-overview-previous-month')),
    );
    await tester.pumpAndSettle();
    await resumeIn(2);
    expect(find.text('December 2026'), findsOneWidget);
  });

  testWidgets('logs extra duration without changing split shift intervals', (
    tester,
  ) async {
    final shift = ScheduleItem(
      id: 'synthetic-overtime-ui',
      kind: ScheduleKind.work,
      title: 'Synthetic split shift',
      startDate: CivilDate(2026, 11, 22),
      intervals: [
        EventInterval.sameDay(startMinute: 360, endMinute: 540),
        EventInterval.sameDay(startMinute: 780, endMinute: 960),
      ],
    );
    await scheduleRepository.save(shift);
    final container = createContainer();

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: TextButton(
                onPressed: () => showScheduleDetails(context, ref, shift),
                child: const Text('Open shift'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open shift'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('schedule-details-more-actions')),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Add overtime hours'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add overtime hours'));
    await tester.pumpAndSettle();
    expect(find.text('Extra time worked'), findsOneWidget);
    expect(find.textContaining('Extra time stays pending'), findsOneWidget);
    expect(find.text('Hours'), findsWidgets);
    expect(find.text('Minutes'), findsWidgets);
    expect(find.text('Hours breakdown'), findsOneWidget);
    expect(find.text('Times worked'), findsNothing);
    expect(find.text('Work assignment'), findsNothing);
    expect(find.text('Mark as submitted'), findsNothing);
    expect(
      find.text(
        'Enter the extra hours below. Time ranges are saved for your records and do not change the total.',
      ),
      findsNothing,
    );
    await tester.enterText(find.byType(TextField).at(0), '2');
    await tester.enterText(find.byType(TextField).at(1), '0');
    await tester.ensureVisible(find.text('Optional details'));
    await tester.tap(find.text('Optional details'));
    await tester.pumpAndSettle();
    expect(find.text('Supervisor'), findsOneWidget);
    expect(find.text('Note (optional)'), findsNothing);
    expect(find.text('Times worked'), findsNothing);
    expect(find.text('Work assignment'), findsNothing);
    expect(find.text('Mark as submitted'), findsNothing);
    expect(
      find.text('Saved on this device. StudyShift does not send the form.'),
      findsNothing,
    );
    await tester.enterText(
      find.byType(TextField).at(2),
      'Synthetic supervisor',
    );
    await tester.ensureVisible(find.text('Save overtime'));
    await tester.tap(find.text('Save overtime'));
    await tester.pumpAndSettle();

    final overtime = await overtimeRepository.getForOccurrence(
      shift.id,
      shift.startDate,
    );
    expect(overtime?.minutes, 120);
    expect(overtime?.actualWorkingTimes, isNull);
    expect(overtime?.flightAssignment, isNull);
    expect(overtime?.supervisorName, 'Synthetic supervisor');
    expect(overtime?.submissionStatus, WorkOvertimeSubmissionStatus.draft);
    expect(overtime?.notes, isNull);
    final savedShift = (await scheduleRepository.getItems()).single;
    expect(savedShift.intervals, shift.intervals);
    expect(find.text('Rostered'), findsOneWidget);
    expect(find.text('Pending extra'), findsOneWidget);
    expect(find.text('Pending'), findsOneWidget);
    expect(find.text('6h'), findsOneWidget);
    expect(find.text('2h'), findsOneWidget);
    expect(find.text('8h'), findsNothing);
    await Scrollable.ensureVisible(
      tester.element(find.text('Overtime details')),
      alignment: 0,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Overtime details'));
    await tester.pumpAndSettle();
    expect(find.text('2h extra'), findsOneWidget);
    expect(find.text('Overtime submission'), findsNothing);
    expect(find.text('Actual working times'), findsNothing);
    expect(find.text('Work assignment'), findsNothing);
    expect(find.text('Synthetic supervisor'), findsOneWidget);
    expect(find.text('Synthetic note'), findsNothing);
    await tester.ensureVisible(find.byKey(const ValueKey('open-work-hours')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('open-work-hours')));
    await tester.pumpAndSettle();
    expect(find.text('Work hours'), findsOneWidget);
    expect(find.text('Actual hours pending confirmation'), findsOneWidget);
    expect(
      find.text(
        'Add an employer rule to split credited additional hours by the standard threshold.',
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('Double day saves without fake overtime and can be removed', (
    tester,
  ) async {
    final shift = ScheduleItem(
      id: 'synthetic-double',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.shift,
      title: 'Synthetic shift',
      startDate: CivilDate(2026, 11, 23),
      intervals: [EventInterval.sameDay(startMinute: 360, endMinute: 720)],
    );
    await scheduleRepository.save(shift);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: createContainer(),
        child: MaterialApp(
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: TextButton(
                onPressed: () => showScheduleDetails(context, ref, shift),
                child: const Text('Open shift'),
              ),
            ),
          ),
        ),
      ),
    );

    Future<void> tapVisible(Finder target) async {
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tapVisible(find.text('Open shift'));
    for (final enable in [true, false]) {
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -1200));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('schedule-details-more-actions')),
      );
      await tester.pumpAndSettle();
      await tapVisible(
        find.text(enable ? 'Add overtime hours' : 'Edit overtime hours'),
      );
      await tapVisible(find.text('Optional details'));
      final box = find.widgetWithText(CheckboxListTile, 'Double day');
      expect(tester.widget<CheckboxListTile>(box).value, !enable);
      await tapVisible(box);
      if (enable) {
        expect(find.textContaining('6h at 2\u00d7 pay'), findsOneWidget);
      }
      await tapVisible(find.text('Save overtime'));
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      final saved = await overtimeRepository.getForOccurrence(
        shift.id,
        shift.startDate,
      );
      if (enable) {
        expect(saved?.minutes, 0);
        expect(saved?.doubleDay, isTrue);
        expect(saved?.isCompleted, isFalse);
        expect(find.text('Double day \u00b7 6h at 2\u00d7'), findsOneWidget);
        await tapVisible(find.text('Overtime details'));
        expect(find.text('12h'), findsOneWidget);
      } else {
        expect(saved, isNull);
        expect(find.text('Overtime details'), findsNothing);
      }
    }
  });

  test('Double day separates base pay from longer and shorter sessions', () {
    expect(
      doubleDayPayMinutes(doubleDayBaseMinutes(scheduledMinutes: 540)),
      1080,
    );
    expect(
      doubleDayPayMinutes(
        doubleDayBaseMinutes(scheduledMinutes: 240, actualMinutes: 266),
      ),
      480,
    );
    expect(
      doubleDayPayMinutes(
        doubleDayBaseMinutes(scheduledMinutes: 240, actualMinutes: 210),
      ),
      420,
    );
  });

  testWidgets('meal allowance toggles without changing overtime minutes', (
    tester,
  ) async {
    final shift = ScheduleItem(
      id: 'synthetic-meal',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.shift,
      title: 'Synthetic shift',
      startDate: CivilDate(2026, 11, 23),
      intervals: [EventInterval.sameDay(startMinute: 360, endMinute: 720)],
    );
    await scheduleRepository.save(shift);
    await overtimeRepository.setForOccurrence(shift, shift.startDate, 60);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: createContainer(),
        child: MaterialApp(
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: TextButton(
                onPressed: () => showScheduleDetails(context, ref, shift),
                child: const Text('Open shift'),
              ),
            ),
          ),
        ),
      ),
    );

    Future<void> tapVisible(Finder target) async {
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tapVisible(find.text('Open shift'));
    for (final received in [true, false]) {
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -1200));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('schedule-details-more-actions')),
      );
      await tester.pumpAndSettle();
      await tapVisible(find.text('Edit overtime hours'));
      await tapVisible(find.text('Optional details'));
      final meal = find.widgetWithText(
        CheckboxListTile,
        'Meal allowance received',
      );
      expect(tester.widget<CheckboxListTile>(meal).value, !received);
      await tapVisible(meal);
      await tapVisible(find.text('Save overtime'));
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      final saved = await overtimeRepository.getForOccurrence(
        shift.id,
        shift.startDate,
      );
      expect(saved?.mealAllowanceReceived, received);
      expect(saved?.minutes, 60);
      await tapVisible(find.text('Overtime details'));
      expect(
        find.text('Meal allowance'),
        received ? findsOneWidget : findsNothing,
      );
      await tapVisible(find.text('Overtime details'));
    }
  });

  testWidgets('hides legacy overtime submission fields from current UI', (
    tester,
  ) async {
    final shift = ScheduleItem(
      id: 'synthetic-legacy-overtime-ui',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.shift,
      title: 'Synthetic legacy shift',
      startDate: CivilDate(2026, 11, 23),
      intervals: [EventInterval.sameDay(startMinute: 360, endMinute: 720)],
    );
    await scheduleRepository.save(shift);
    await overtimeRepository.saveSubmissionForOccurrence(
      shift,
      shift.startDate,
      minutes: 60,
      actualWorkingTimes: 'Legacy time range',
      flightAssignment: 'Legacy assignment',
      supervisorName: 'Old supervisor',
      submissionStatus: WorkOvertimeSubmissionStatus.submitted,
      notes: 'Legacy note',
    );
    final container = createContainer();

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: TextButton(
                onPressed: () => showScheduleDetails(context, ref, shift),
                child: const Text('Open legacy shift'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open legacy shift'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Overtime details'));
    await tester.tap(find.text('Overtime details'));
    await tester.pumpAndSettle();
    expect(find.text('Legacy time range'), findsNothing);
    expect(find.text('Legacy assignment'), findsNothing);
    expect(find.text('Submitted'), findsNothing);
    expect(find.text('Old supervisor'), findsOneWidget);
    expect(find.text('Legacy note'), findsOneWidget);
    final unchanged = await overtimeRepository.getForOccurrence(
      shift.id,
      shift.startDate,
    );
    expect(unchanged?.actualWorkingTimes, 'Legacy time range');
    expect(unchanged?.flightAssignment, 'Legacy assignment');
    expect(unchanged?.submissionStatus, WorkOvertimeSubmissionStatus.submitted);
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -1200));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('schedule-details-more-actions')),
    );
    await tester.pumpAndSettle();
    final editOvertime = find.text('Edit overtime hours');
    final addOvertime = find.text('Add overtime hours');
    final overtimeAction = editOvertime.evaluate().isNotEmpty
        ? editOvertime
        : addOvertime;
    expect(overtimeAction, findsOneWidget);
    await tester.tap(overtimeAction);
    await tester.pumpAndSettle();
    expect(find.text('Legacy time range'), findsNothing);
    expect(find.text('Legacy assignment'), findsNothing);
    expect(find.text('Mark as submitted'), findsNothing);
    await tester.enterText(find.byType(TextField).first, '2');
    await tester.tap(find.text('Save overtime'));
    await tester.pumpAndSettle();
    final edited = await overtimeRepository.getForOccurrence(
      shift.id,
      shift.startDate,
    );
    expect(edited?.minutes, 120);
    expect(edited?.actualWorkingTimes, 'Legacy time range');
    expect(edited?.flightAssignment, 'Legacy assignment');
    expect(edited?.submissionStatus, WorkOvertimeSubmissionStatus.submitted);
    expect(edited?.supervisorName, 'Old supervisor');
    expect(edited?.notes, 'Legacy note');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Overtime filter hides logged hours for a future shift', (
    tester,
  ) async {
    final shift = ScheduleItem(
      id: 'synthetic-overtime-filter',
      kind: ScheduleKind.work,
      title: 'Synthetic early shift',
      startDate: CivilDate(2026, 11, 22),
      intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 900)],
    );
    await scheduleRepository.save(shift);
    await overtimeRepository.setForOccurrence(shift, shift.startDate, 120);
    final container = createContainer();

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: WorkPage(clock: () => DateTime(2026, 11, 22, 8)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Overtime'));
    await tester.pumpAndSettle();

    expect(find.text('Synthetic early shift'), findsNothing);
    expect(find.text('No overtime entries yet'), findsOneWidget);
    expect(
      find.textContaining('Past roster dates through yesterday'),
      findsNothing,
    );
    expect(find.textContaining('Over 8h per shift'), findsNothing);
    expect(
      find.textContaining('Rostered: 6h · Extra logged: 2h · Total: 8h'),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'overtime filter groups split-shift blocks into the rostered day total',
    (tester) async {
      final date = CivilDate(2026, 11, 21);
      final morning = ScheduleItem(
        id: 'synthetic-as-morning',
        kind: ScheduleKind.work,
        title: 'Example Employer AS - Morning block',
        employerName: 'Example Employer',
        startDate: date,
        intervals: [EventInterval.sameDay(startMinute: 360, endMinute: 600)],
      );
      final afternoon = ScheduleItem(
        id: 'synthetic-as-afternoon',
        kind: ScheduleKind.work,
        title: 'Example Employer AS - Afternoon block',
        startDate: date,
        intervals: [EventInterval.sameDay(startMinute: 780, endMinute: 960)],
      );
      await scheduleRepository.save(morning);
      await scheduleRepository.save(afternoon);
      await overtimeRepository.setForOccurrence(afternoon, date, 180);
      await PreferencesRepository(database)
          .setOvertimeThreshold('Example Employer', 8 * 60);
      final container = createContainer();

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(
              body: WorkPage(clock: () => DateTime(2026, 11, 25, 9)),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Overtime'));
      await tester.pumpAndSettle();

      expect(
        find.textContaining(
          'Rostered: 7h · Extra recorded: 3h · Estimated total: 10h',
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'work overview keeps a compact summary and opens training details',
    (tester) async {
      await scheduleRepository.save(
        ScheduleItem(
          id: 'synthetic-month-past-shift',
          kind: ScheduleKind.work,
          title: 'Synthetic completed Sunday shift',
          startDate: CivilDate(2026, 11, 22),
          isCompleted: true,
          intervals: [EventInterval.sameDay(startMinute: 300, endMinute: 540)],
        ),
      );
      await overtimeRepository.completeOccurrence(
        (await scheduleRepository.getItems()).single,
        CivilDate(2026, 11, 22),
        overtimeMinutes: 120,
      );
      await scheduleRepository.save(
        ScheduleItem(
          id: 'synthetic-month-future-shift',
          kind: ScheduleKind.work,
          title: 'Synthetic future Tuesday shift',
          startDate: CivilDate(2026, 11, 24),
          intervals: [EventInterval.sameDay(startMinute: 600, endMinute: 840)],
        ),
      );
      await scheduleRepository.save(
        ScheduleItem(
          id: 'synthetic-month-training',
          kind: ScheduleKind.work,
          title: 'Synthetic training',
          workCategory: WorkCategory.training,
          startDate: CivilDate(2026, 11, 20),
          isCompleted: true,
          intervals: [EventInterval.sameDay(startMinute: 600, endMinute: 1020)],
        ),
      );
      await scheduleRepository.save(
        ScheduleItem(
          id: 'synthetic-month-day-off',
          kind: ScheduleKind.work,
          title: 'Synthetic day off',
          workCategory: WorkCategory.dayOff,
          startDate: CivilDate(2026, 11, 21),
          intervals: const [],
        ),
      );
      final container = createContainer();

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

      expect(find.text('Work overview'), findsNothing);
      expect(find.text('Hours worked'), findsOneWidget);
      expect(find.text('7h'), findsOneWidget);
      final overviewSummary = find.byKey(
        const ValueKey('work-overview-summary'),
      );
      expect(
        tester.getSize(overviewSummary).height,
        lessThan(64),
        reason: 'The three totals should share the compact overview card.',
      );
      expect(
        tester.widgetList<Text>(find.byType(Text)).map((text) => text.data),
        contains('6h'),
        reason: 'Rendered summary values should include scheduled plus extra hours.',
      );
      expect(find.text('Shifts & call-outs'), findsOneWidget);
      expect(find.text('Shifts'), findsOneWidget);
      expect(find.text('Training'), findsNWidgets(2));
      await tester.tap(find.text('Training').first);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('1 session'),
        findsNWidgets(2),
        reason: 'Scheduled and completed training counts are shown separately.',
      );
      await tester.tapAt(const Offset(1, 1));
      await tester.pumpAndSettle();
      expect(find.textContaining('Training: 1 session · 7h'), findsNothing);
      expect(find.textContaining('Days off: 1'), findsNothing);
      expect(find.textContaining('Overtime shifts: 1'), findsNothing);
      expect(find.textContaining('Extra hours logged: 2h'), findsNothing);
      expect(
        find.textContaining('Past roster dates through yesterday'),
        findsNothing,
      );
      expect(find.text('Synthetic future Tuesday shift'), findsOneWidget);
      expect(find.byKey(const ValueKey('work-overview-month-label')), findsOneWidget);
      expect(find.textContaining('This week'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('month summary includes elapsed time for an active shift', (
    tester,
  ) async {
    const today = CivilDate(2026, 11, 23);
    final activeShift = ScheduleItem(
      id: 'synthetic-active-month-shift',
      kind: ScheduleKind.work,
      title: 'Synthetic active shift',
      workCategory: WorkCategory.shift,
      startDate: today,
      timeZoneId: 'America/Barbados',
      intervals: [
        EventInterval.sameDay(startMinute: 9 * 60, endMinute: 17 * 60),
      ],
    );
    final futureShift = ScheduleItem(
      id: 'synthetic-future-month-shift',
      kind: ScheduleKind.work,
      title: 'Synthetic later shift',
      workCategory: WorkCategory.shift,
      startDate: today.addDays(1),
      timeZoneId: 'America/Barbados',
      intervals: [
        EventInterval.sameDay(startMinute: 9 * 60, endMinute: 17 * 60),
      ],
    );
    await scheduleRepository.save(activeShift);
    await scheduleRepository.save(futureShift);
    await WorkSessionRepository(database).startScheduled(
      activeShift,
      today,
      startedAt: DateTime.utc(2026, 11, 23, 13),
    );
    final container = createContainer();

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: WorkPage(clock: () => DateTime.utc(2026, 11, 23, 16)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final hoursCard = find
        .ancestor(of: find.text('Hours worked'), matching: find.byType(Card))
        .first;
    final summaryCard = find.byKey(const ValueKey('work-overview-summary'));
    expect(
      find.descendant(of: hoursCard, matching: find.text('3h')),
      findsOneWidget,
      reason: 'Only three hours from the started shift are counted.',
    );
    expect(
      find.descendant(of: summaryCard, matching: find.text('2')),
      findsOneWidget,
      reason: 'The monthly roster count includes today and tomorrow once each.',
    );
    expect(find.text('Happening now'), findsOneWidget);
    expect(find.text('Synthetic later shift'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('hours worked excludes past shifts not confirmed complete', (
    tester,
  ) async {
    final completedShift = ScheduleItem(
      id: 'synthetic-confirmed-shift',
      kind: ScheduleKind.work,
      title: 'Synthetic confirmed shift',
      startDate: CivilDate(2026, 11, 22),
      isCompleted: true,
      intervals: [EventInterval.sameDay(startMinute: 600, endMinute: 1020)],
    );
    await scheduleRepository.save(completedShift);
    await overtimeRepository.setForOccurrence(
      completedShift,
      completedShift.startDate,
      60,
    );
    await scheduleRepository.save(
      ScheduleItem(
        id: 'synthetic-unconfirmed-past-shift',
        kind: ScheduleKind.work,
        title: 'Synthetic unconfirmed past shift',
        startDate: CivilDate(2026, 11, 23),
        intervals: [EventInterval.sameDay(startMinute: 750, endMinute: 1230)],
      ),
    );
    await scheduleRepository.save(
      ScheduleItem(
        id: 'synthetic-future-shift-after-past',
        kind: ScheduleKind.work,
        title: 'Synthetic future shift after past',
        startDate: CivilDate(2026, 11, 25),
        intervals: [EventInterval.sameDay(startMinute: 720, endMinute: 1140)],
      ),
    );
    final container = createContainer();

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: WorkPage(clock: () => DateTime(2026, 11, 24, 12)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final hoursCard = find
        .ancestor(of: find.text('Hours worked'), matching: find.byType(Card))
        .first;
    expect(
      find.descendant(of: hoursCard, matching: find.text('8h')),
      findsOneWidget,
      reason:
          'Only the confirmed 7h shift plus 1 logged hour counts as worked.',
    );
    expect(find.text('Includes estimates'), findsOneWidget);
    await tester.tap(find.text('Hours worked'));
    await tester.pumpAndSettle();
    expect(
      find.text('Includes estimated time without tracking'),
      findsOneWidget,
    );
    expect(find.text('Shifts without a saved employer'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Past unconfirmed rostered hours'),
      240,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    expect(find.text('Rostered total'), findsOneWidget);
    expect(find.text('Upcoming rostered hours'), findsOneWidget);
    expect(find.text('Past unconfirmed rostered hours'), findsOneWidget);
    expect(find.text('22h'), findsOneWidget);
    expect(find.text('7h'), findsWidgets);
    expect(find.text('8h'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('month hours detail keeps logged overtime separate', (
    tester,
  ) async {
    const day = CivilDate(2026, 11, 23);
    final shift = ScheduleItem(
      id: 'synthetic-tracked-summary',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.shift,
      title: 'Synthetic tracked shift',
      startDate: day,
      timeZoneId: 'America/Barbados',
      intervals: [
        EventInterval.sameDay(startMinute: 8 * 60, endMinute: 16 * 60),
      ],
    );
    await scheduleRepository.save(shift);
    await overtimeRepository.setForOccurrence(shift, day, 30);
    final sessions = WorkSessionRepository(database);
    final started = await sessions.startScheduled(
      shift,
      day,
      startedAt: DateTime.utc(2026, 11, 23, 12),
    );
    await sessions.finishScheduledOccurrence(
      shift,
      day,
      finishedAt: DateTime.utc(2026, 11, 23, 21),
    );
    expect(started.scheduleItemId, shift.id);
    final container = createContainer();

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: WorkPage(clock: () => DateTime.utc(2026, 11, 24, 12)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final summaryCard = find.byKey(const ValueKey('work-overview-summary'));
    expect(
      find.descendant(of: summaryCard, matching: find.text('9h')),
      findsOneWidget,
      reason:
          'Tracked nine-hour work must not gain the logged 30 minutes again.',
    );
    await tester.tap(find.text('Hours worked'));
    await tester.pumpAndSettle();

    expect(find.text('Shift hours counted'), findsOneWidget);
    expect(find.text('Tracked shift hours included'), findsNothing);
    expect(find.text('9h'), findsWidgets);
    expect(find.text('Extra time counted'), findsNothing);
    expect(find.text('30m'), findsNothing);
    expect(
      find.text('Logged extra time already in tracked hours'),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('ordinary completed shift summary omits repeated totals', (
    tester,
  ) async {
    const day = CivilDate(2026, 11, 23);
    await scheduleRepository.save(
      ScheduleItem(
        id: 'synthetic-simple-summary',
        kind: ScheduleKind.work,
        title: 'Synthetic ordinary shift',
        workCategory: WorkCategory.shift,
        startDate: day,
        isCompleted: true,
        intervals: [
          EventInterval.sameDay(startMinute: 9 * 60, endMinute: 17 * 60),
        ],
      ),
    );
    final container = createContainer();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: WorkPage(clock: () => DateTime.utc(2026, 11, 24, 12)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hours worked'));
    await tester.pumpAndSettle();
    expect(find.text('Hours worked'), findsWidgets);
    expect(find.text('Shift hours counted'), findsNothing);
    expect(find.text('Rostered total'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('unrostered sessions count once in monthly work hours', (
    tester,
  ) async {
    const day = CivilDate(2026, 11, 23);
    final sessions = WorkSessionRepository(database);
    final shift = await sessions.startUnscheduled(
      title: 'Synthetic unrostered shift',
      category: WorkCategory.shift,
      occurrenceDate: day,
      startedAt: DateTime.utc(2026, 11, 23, 12),
    );
    await sessions.finish(shift.id, finishedAt: DateTime.utc(2026, 11, 23, 14));
    final callOut = await sessions.startUnscheduled(
      title: 'Synthetic unrostered call-out',
      category: WorkCategory.callOut,
      occurrenceDate: day,
      startedAt: DateTime.utc(2026, 11, 23, 15),
    );
    await sessions.finish(
      callOut.id,
      finishedAt: DateTime.utc(2026, 11, 23, 19),
    );
    final container = createContainer();

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: WorkPage(clock: () => DateTime.utc(2026, 11, 24, 12)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final summaryCard = find.byKey(const ValueKey('work-overview-summary'));
    expect(
      find.descendant(of: summaryCard, matching: find.text('6h')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: summaryCard, matching: find.text('2')),
      findsOneWidget,
    );
    await tester.tap(find.text('Hours worked'));
    await tester.pumpAndSettle();
    expect(find.text('Unscheduled shift hours tracked'), findsOneWidget);
    expect(find.text('Call-out hours worked'), findsOneWidget);
    expect(find.textContaining('Call-out pay equivalent'), findsNothing);
    expect(find.text('Rostered total'), findsOneWidget);
    await tester.tap(find.byType(CloseButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Shifts & call-outs').first);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.textContaining('Synthetic unrostered shift'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('Unscheduled work'), findsOneWidget);
    expect(find.textContaining('Synthetic unrostered shift'), findsOneWidget);
    expect(find.textContaining('Synthetic unrostered call-out'), findsOneWidget);
    expect(find.textContaining('2h worked'), findsOneWidget);
    expect(find.textContaining('4h worked'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('rostered and unrostered work on one day remain separate', (
    tester,
  ) async {
    const day = CivilDate(2026, 11, 23);
    await scheduleRepository.save(
      ScheduleItem(
        id: 'synthetic-rostered-same-day',
        kind: ScheduleKind.work,
        title: 'Synthetic rostered shift',
        workCategory: WorkCategory.shift,
        startDate: day,
        isCompleted: true,
        intervals: [
          EventInterval.sameDay(startMinute: 9 * 60, endMinute: 12 * 60),
        ],
      ),
    );
    final sessions = WorkSessionRepository(database);
    final extra = await sessions.startUnscheduled(
      title: 'Synthetic extra shift',
      category: WorkCategory.shift,
      occurrenceDate: day,
      startedAt: DateTime.utc(2026, 11, 23, 14),
    );
    await sessions.finish(extra.id, finishedAt: DateTime.utc(2026, 11, 23, 16));
    final container = createContainer();

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: WorkPage(clock: () => DateTime.utc(2026, 11, 24, 12)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final summaryCard = find.byKey(const ValueKey('work-overview-summary'));
    expect(
      find.descendant(of: summaryCard, matching: find.text('5h')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: summaryCard, matching: find.text('2')),
      findsOneWidget,
    );
    await tester.tap(find.text('Hours worked'));
    await tester.pumpAndSettle();
    expect(find.text('Unscheduled shift hours tracked'), findsOneWidget);
    expect(find.text('Rostered total'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('one split occurrence keeps both time blocks and excludes its break', (
    tester,
  ) async {
    const date = CivilDate(2026, 11, 22);
    for (final item in [
      ScheduleItem(
        id: 'synthetic-split-morning',
        kind: ScheduleKind.work,
        title: 'Synthetic split morning',
        startDate: date,
        code: 'A1',
        employerName: 'Synthetic employer',
        isCompleted: true,
        intervals: [
          EventInterval.sameDay(startMinute: 360, endMinute: 540),
          EventInterval.sameDay(startMinute: 780, endMinute: 960),
        ],
      ),
    ]) {
      await scheduleRepository.save(item);
    }
    final container = createContainer();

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

    final summaryCard = find
        .ancestor(of: find.text('Shifts & call-outs').first, matching: find.byType(Card))
        .first;
    expect(
      find.descendant(of: summaryCard, matching: find.text('1')),
      findsOneWidget,
    );
    expect(find.descendant(of: summaryCard, matching: find.text('6h')), findsOneWidget);
    await tester.tap(find.text('Shifts & call-outs').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('6h rostered'), findsOneWidget);
    expect(find.textContaining(RegExp(r'0?6:00.*0?9:00|6:00 AM.*9:00 AM')), findsWidgets);
    expect(find.textContaining(RegExp(r'13:00.*16:00|1:00 PM.*4:00 PM')), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('independent same-code assignments each count once', (
    tester,
  ) async {
    const date = CivilDate(2026, 11, 22);
    for (final item in [
      ScheduleItem(
        id: 'synthetic-split-morning',
        kind: ScheduleKind.work,
        title: 'Synthetic split morning',
        startDate: date,
        code: 'A1',
        employerName: 'Synthetic employer',
        isCompleted: true,
        intervals: [EventInterval.sameDay(startMinute: 360, endMinute: 540)],
      ),
      ScheduleItem(
        id: 'synthetic-split-afternoon',
        kind: ScheduleKind.work,
        title: 'Synthetic split afternoon',
        startDate: date,
        code: 'A1',
        employerName: 'Synthetic employer',
        isCompleted: true,
        intervals: [EventInterval.sameDay(startMinute: 780, endMinute: 960)],
      ),
    ]) {
      await scheduleRepository.save(item);
    }
    final container = createContainer();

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

    final summaryCard = find
        .ancestor(of: find.text('Shifts & call-outs').first, matching: find.byType(Card))
        .first;
    expect(
      find.descendant(of: summaryCard, matching: find.text('2')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'matches a configured employer across split rows with a missing employer field',
    (tester) async {
      const date = CivilDate(2026, 11, 22);
      final morning = ScheduleItem(
        id: 'synthetic-Example Employer-split-morning',
        kind: ScheduleKind.work,
        title: 'Example Employer A1 - Morning block',
        startDate: date,
        code: 'A1',
        intervals: [EventInterval.sameDay(startMinute: 360, endMinute: 540)],
      );
      final afternoon = ScheduleItem(
        id: 'synthetic-Example Employer-split-afternoon',
        kind: ScheduleKind.work,
        title: 'Example Employer A1 - Afternoon block',
        startDate: date,
        code: 'A1',
        employerName: 'Example Employer',
        intervals: [EventInterval.sameDay(startMinute: 720, endMinute: 960)],
      );
      await scheduleRepository.save(morning);
      await scheduleRepository.save(afternoon);
      await overtimeRepository.completeOccurrence(
        afternoon,
        date,
        overtimeMinutes: 180,
      );
      await PreferencesRepository(database)
          .setOvertimeThreshold('Example Employer', 8 * 60);
      final container = createContainer();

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

      final shiftCard = find
          .ancestor(of: find.text('Shifts & call-outs').first, matching: find.byType(Card))
          .first;
      expect(
        find.descendant(of: shiftCard, matching: find.text('2')),
        findsOneWidget,
      );
      expect(
        find.textContaining(
          'Additional credited: 3h · Standard-rate top-up: 1h · Time-and-a-half: 2h',
        ),
        findsNothing,
      );
      await tester.tap(find.text('Overtime'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Top-up to standard: 1h · Above threshold: 2h'),
        findsNothing,
      );
      expect(
        find.textContaining(
          'Rostered: 7h · Extra recorded: 3h · Estimated total: 10h',
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'overtime adjustment replaces actual-time extension for its occurrence',
    (tester) async {
      const date = CivilDate(2026, 11, 22);
      final morning = ScheduleItem(
        id: 'synthetic-daily-overtime-morning',
        kind: ScheduleKind.work,
        title: 'Synthetic morning block',
        startDate: date,
        code: 'A1',
        employerName: 'Synthetic employer',
        intervals: [EventInterval.sameDay(startMinute: 360, endMinute: 540)],
      );
      final afternoon = ScheduleItem(
        id: 'synthetic-daily-overtime-afternoon',
        kind: ScheduleKind.work,
        title: 'Synthetic afternoon block',
        startDate: date,
        code: 'A1',
        employerName: 'Synthetic employer',
        intervals: [EventInterval.sameDay(startMinute: 720, endMinute: 960)],
        actualIntervals: [
          EventInterval.sameDay(startMinute: 720, endMinute: 1020),
        ],
        isCompleted: true,
      );
      await scheduleRepository.save(morning);
      await scheduleRepository.save(afternoon);
      await overtimeRepository.completeOccurrence(
        afternoon,
        date,
        overtimeMinutes: 60,
      );
      await PreferencesRepository(database)
          .setOvertimeThreshold('Synthetic employer', 8 * 60);
      final container = createContainer();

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

      expect(
        find.textContaining(
          'Additional credited: 1h · Standard-rate top-up: 1h · Time-and-a-half: 0h',
        ),
        findsNothing,
      );
      await tester.tap(find.text('Overtime'));
      await tester.pumpAndSettle();
      final hoursCard = find
          .ancestor(
            of: find.text('Hours worked').first,
            matching: find.byType(Card),
          )
          .first;
      expect(
        find.descendant(of: hoursCard, matching: find.text('5h')),
        findsWidgets,
      );
      expect(
        find.textContaining(
          'Additional credited: 1h · Standard-rate top-up: 1h · Time-and-a-half: 0h',
        ),
        findsWidgets,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Overtime filter hides a future recurring occurrence', (
    tester,
  ) async {
    final shift = ScheduleItem(
      id: 'synthetic-recurring-overtime-filter',
      kind: ScheduleKind.work,
      title: 'Synthetic recurring overtime shift',
      startDate: CivilDate(2026, 11, 23),
      intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 1020)],
      recurrence: WeeklyRecurrence(weekdays: {DateTime.monday}, until: null),
    );
    await scheduleRepository.save(shift);
    await overtimeRepository.setForOccurrence(
      shift,
      CivilDate(2026, 11, 30),
      120,
    );
    final container = createContainer();

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: WorkPage(clock: () => DateTime(2026, 11, 30, 8)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Overtime'));
    await tester.pumpAndSettle();

    expect(find.text('Synthetic recurring overtime shift'), findsNothing);
    expect(find.text('No overtime entries yet'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  Future<void> showTrackedOvertime(WidgetTester tester) async {
    final shift = ScheduleItem(
      id: 'tracked-overtime-card',
      workCategory: WorkCategory.shift,
      kind: ScheduleKind.work,
      title: 'Synthetic completed overtime shift',
      employerName: 'Synthetic employer',
      startDate: CivilDate(2026, 11, 21),
      intervals: [EventInterval.sameDay(startMinute: 360, endMinute: 780)],
    );
    await scheduleRepository.save(shift);
    await overtimeRepository.setForOccurrence(shift, shift.startDate, 180);
    final sessions = WorkSessionRepository(database);
    await sessions.startScheduled(
      shift,
      shift.startDate,
      startedAt: DateTime.utc(2026, 11, 21, 6),
    );
    await sessions.finishScheduledOccurrence(
      shift,
      shift.startDate,
      finishedAt: DateTime.utc(2026, 11, 21, 15, 30),
    );
    final container = createContainer();

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: WorkPage(clock: () => DateTime(2026, 11, 23, 8)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Overtime'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView).last, const Offset(0, -1200));
    await tester.pumpAndSettle();

    expect(find.text('Past overtime'), findsOneWidget);
    expect(find.text('Synthetic completed overtime shift'), findsOneWidget);
    expect(find.textContaining('Extra recorded: 3h'), findsOneWidget);
  }

  testWidgets('Overtime card uses tracked time instead of roster plus adjustment', (
    tester,
  ) async {
    await showTrackedOvertime(tester);
    expect(find.textContaining('Actual total: 9h 30m'), findsOneWidget);
    expect(find.textContaining('Actual total: 10h'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Overtime card separates partial clock records from daily totals', (
    tester,
  ) async {
    await scheduleRepository.save(
      ScheduleItem(
        id: 'untracked-evening-block',
        workCategory: WorkCategory.shift,
        kind: ScheduleKind.work,
        title: 'Synthetic evening shift',
        employerName: 'Synthetic employer',
        startDate: CivilDate(2026, 11, 21),
        intervals: [EventInterval.sameDay(startMinute: 1080, endMinute: 1200)],
      ),
    );
    await showTrackedOvertime(tester);
    // Both shifts are rostered, but only the first has clock records.
    expect(find.textContaining('Rostered: 9h'), findsOneWidget);
    expect(find.textContaining('Time tracked: 9h 30m'), findsOneWidget);
    expect(find.textContaining('Actual total:'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Overtime filter clearly shows logged past overtime', (
    tester,
  ) async {
    final shift = ScheduleItem(
      id: 'synthetic-past-overtime-history',
      kind: ScheduleKind.work,
      title: 'Synthetic completed overtime shift',
      employerName: 'Synthetic employer',
      startDate: CivilDate(2026, 11, 21),
      intervals: [EventInterval.sameDay(startMinute: 360, endMinute: 780)],
    );
    await scheduleRepository.save(shift);
    await overtimeRepository.setForOccurrence(shift, shift.startDate, 180);
    expect(
      (await overtimeRepository.getForOccurrence(
        shift.id,
        shift.startDate,
      ))?.minutes,
      180,
    );
    final container = createContainer();

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: WorkPage(clock: () => DateTime(2026, 11, 23, 8)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Overtime'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView).last, const Offset(0, -1200));
    await tester.pumpAndSettle();

    expect(find.text('Past overtime'), findsOneWidget);
    expect(find.text('Synthetic completed overtime shift'), findsOneWidget);
    expect(find.textContaining('Extra recorded: 3h'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Overtime filter keeps a shift that ended earlier today', (
    tester,
  ) async {
    final shift = ScheduleItem(
      id: 'synthetic-same-day-ended-overtime',
      kind: ScheduleKind.work,
      title: 'Synthetic shift ended today',
      employerName: 'Synthetic employer',
      startDate: CivilDate(2026, 11, 22),
      timeZoneId: 'America/Halifax',
      intervals: [EventInterval.sameDay(startMinute: 600, endMinute: 1020)],
    );
    await scheduleRepository.save(shift);
    await overtimeRepository.completeOccurrence(
      shift,
      shift.startDate,
      overtimeMinutes: 60,
    );
    final container = createContainer();

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: WorkPage(clock: () => DateTime(2026, 11, 22, 17, 5)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Overtime'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView).last, const Offset(0, -1200));
    await tester.pumpAndSettle();

    expect(find.text('Past overtime'), findsOneWidget);
    expect(find.text('Synthetic shift ended today'), findsOneWidget);
    expect(find.textContaining('Extra recorded: 1h'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Overtime filter shows past entries and hides future shifts', (
    tester,
  ) async {
    final pastShift = ScheduleItem(
      id: 'synthetic-past-overtime-with-upcoming',
      kind: ScheduleKind.work,
      title: 'Synthetic past overtime',
      startDate: CivilDate(2026, 11, 21),
      intervals: [EventInterval.sameDay(startMinute: 600, endMinute: 1020)],
    );
    final upcomingShift = ScheduleItem(
      id: 'synthetic-upcoming-overtime-with-past',
      kind: ScheduleKind.work,
      title: 'Synthetic upcoming overtime',
      startDate: CivilDate(2026, 11, 23),
      intervals: [EventInterval.sameDay(startMinute: 600, endMinute: 1020)],
    );
    await scheduleRepository.save(pastShift);
    await scheduleRepository.save(upcomingShift);
    await overtimeRepository.setForOccurrence(
      pastShift,
      pastShift.startDate,
      60,
    );
    await overtimeRepository.setForOccurrence(
      upcomingShift,
      upcomingShift.startDate,
      60,
    );
    final container = createContainer();

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: WorkPage(clock: () => DateTime(2026, 11, 22, 8)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Overtime'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView).last, const Offset(0, -1200));
    await tester.pumpAndSettle();

    expect(find.text('Synthetic upcoming overtime'), findsNothing);
    expect(find.text('Past overtime'), findsOneWidget);
    expect(find.text('Synthetic past overtime'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Overtime shows split-shift hours under its employer daily rule',
    (tester) async {
      final shift = ScheduleItem(
        id: 'synthetic-split-overtime-threshold',
        kind: ScheduleKind.work,
        title: 'Synthetic split shift',
        employerName: 'Synthetic Ramp Co',
        startDate: CivilDate(2026, 11, 22),
        intervals: [
          EventInterval.sameDay(startMinute: 360, endMinute: 540),
          EventInterval.sameDay(startMinute: 720, endMinute: 960),
        ],
      );
      await scheduleRepository.save(shift);
      await overtimeRepository.completeOccurrence(
        shift,
        shift.startDate,
        overtimeMinutes: 180,
      );
      await PreferencesRepository(database)
          .setOvertimeThreshold('Synthetic Ramp Co', 8 * 60);
      final container = createContainer();

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(
              body: WorkPage(clock: () => DateTime(2026, 11, 22, 4)),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Overtime'));
      await tester.pumpAndSettle();

      expect(
        find.textContaining(
          'Additional credited: 3h · Standard-rate top-up: 1h · Time-and-a-half: 2h',
        ),
        findsWidgets,
      );
      expect(
        find.textContaining(
          'Rostered: 7h · Extra recorded: 3h · Estimated total: 10h',
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Overtime breakdown totals split segments saved as separate rows',
    (tester) async {
      final morning = ScheduleItem(
        id: 'synthetic-split-morning-row',
        kind: ScheduleKind.work,
        title: 'Synthetic split shift morning',
        employerName: 'Synthetic Ramp Co',
        startDate: CivilDate(2026, 11, 21),
        intervals: [EventInterval.sameDay(startMinute: 360, endMinute: 600)],
      );
      final afternoon = ScheduleItem(
        id: 'synthetic-split-afternoon-row',
        kind: ScheduleKind.work,
        title: 'Synthetic split shift afternoon',
        employerName: 'Synthetic Ramp Co',
        startDate: CivilDate(2026, 11, 21),
        intervals: [EventInterval.sameDay(startMinute: 780, endMinute: 960)],
      );
      await scheduleRepository.save(morning);
      await scheduleRepository.save(afternoon);
      await overtimeRepository.setForOccurrence(
        afternoon,
        afternoon.startDate,
        180,
      );
      await PreferencesRepository(database)
          .setOvertimeThreshold('Synthetic Ramp Co', 8 * 60);
      final container = createContainer();

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(
              body: WorkPage(clock: () => DateTime(2026, 11, 23, 8)),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Overtime'));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListView).last, const Offset(0, -1200));
      await tester.pumpAndSettle();

      expect(
        find.textContaining(
          'Rostered: 7h · Extra recorded: 3h · Estimated total: 10h',
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
