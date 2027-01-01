import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/application/dependencies.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/data/academic_term_repository.dart';
import 'package:shift_study/data/work_occurrence_coworker_repository.dart';
import 'package:shift_study/data/supervisor_repository.dart';
import 'package:shift_study/data/schedule_repository.dart';
import 'package:shift_study/data/preferences_repository.dart';
import 'package:shift_study/data/work_overtime_repository.dart';
import 'package:shift_study/data/work_session_repository.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/domain/academic_term.dart';
import 'package:shift_study/domain/supervisor_profile.dart';
import 'package:shift_study/domain/work_code_legend.dart';
import 'package:shift_study/domain/work_overtime.dart';
import 'package:shift_study/domain/work_occurrence_coworkers.dart';
import 'package:shift_study/domain/work_session.dart';
import 'package:shift_study/presentation/app_theme.dart';
import 'package:shift_study/presentation/widgets/schedule_details_sheet.dart';

void main() {
  const widgetSnapshotChannel = MethodChannel('app.shiftstudy/widget_snapshot');
  const zoneChannel = MethodChannel('app.shiftstudy/time_zone');

  setUp(() {
    // The committed widget refresh reads the native civil zone before
    // fetching the snapshot. Keep both Android channels deterministic.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(zoneChannel, (call) async {
          expect(call.method, 'localIanaTimeZone');
          return 'UTC';
        });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(widgetSnapshotChannel, (call) async {
          expect(call.method, 'saveSnapshot');
          return true;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(zoneChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(widgetSnapshotChannel, null);
  });

  for (final category in [WorkCategory.shift, WorkCategory.callOut]) {
    testWidgets('previous year work detail and overtime keep ${category.name}', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(360, 1300));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final db = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      await PreferencesRepository(db).set24HourTime(true);
      final shift = ScheduleItem(
        id: 'night-cover',
        kind: ScheduleKind.work,
        workCategory: category,
        title: 'Night cover',
        startDate: const CivilDate(2031, 12, 31),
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
      await ScheduleRepository(db).save(shift);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [scheduleDatabaseProvider.overrideWithValue(db)],
          child: MaterialApp(
            home: Consumer(
              builder: (context, ref, _) => TextButton(
                onPressed: () => showScheduleDetails(
                  context,
                  ref,
                  shift,
                  clock: () => DateTime(2032, 1, 3),
                ),
                child: const Text('Open previous shift'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open previous shift'));
      await tester.pumpAndSettle();
      final overview = find.byKey(const ValueKey('schedule-details-overview'));
      final date = MaterialLocalizations.of(tester.element(overview))
          .formatFullDate(shift.startDate.toDateTime());
      expect(
        find.descendant(of: overview, matching: find.text(date)),
        findsOneWidget,
      );
      await _tapDetailAction(tester, 'Add overtime hours');
      final dialog = find.byType(AlertDialog);
      for (final label in ['22:00', '01:00 +1d', date]) {
        expect(
          find.descendant(of: dialog, matching: find.textContaining(label)),
          findsOneWidget,
        );
      }
      // Opening the numeric keyboard can cross the compact-height boundary.
      await tester.binding.setSurfaceSize(null);
      tester.view.physicalSize = const Size(360, 740) * tester.view.devicePixelRatio;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      final fields = find.descendant(of: dialog, matching: find.byType(TextField));
      for (final (index, value) in ['1', '25'].indexed) {
        final field = fields.at(index);
        await tester.ensureVisible(field);
        await tester.pumpAndSettle();
        await tester.tap(field);
        await tester.pump();
        expect(tester.testTextInput.isVisible, isTrue);
        for (final inset in [210.0, 370.0, 395.0]) {
          tester.view.viewInsets = FakeViewPadding(bottom: inset * tester.view.devicePixelRatio);
          await tester.pumpAndSettle();
          final media = MediaQuery.of(tester.element(dialog));
          expect(media.size.height - media.viewInsets.bottom, 740 - inset);
          expect(tester.testTextInput.isVisible, isTrue, reason: 'Field $index at $inset');
          expect(tester.widget<EditableText>(find.descendant(
            of: field, matching: find.byType(EditableText),
          )).focusNode.hasFocus, isTrue);
        }
        tester.testTextInput.enterText(value);
        await tester.pumpAndSettle();
        tester.view.resetViewInsets();
        await tester.pumpAndSettle();
      }
      expect(tester.widget<TextField>(fields.first).controller!.text, '1');
      expect(tester.widget<TextField>(fields.last).controller!.text, '25');
      await tester.tap(find.text('Save overtime'));
      await tester.pumpAndSettle();
      final saved = await WorkOvertimeRepository(db).getForOccurrence(shift.id, shift.startDate);
      expect(saved?.minutes, 85);

      await tester.binding.setSurfaceSize(const Size(360, 1300));
      await tester.pumpAndSettle();
      await _tapDetailAction(tester, 'Edit overtime hours');
      expect(tester.widget<TextField>(fields.first).controller!.text, '1');
      expect(tester.widget<TextField>(fields.last).controller!.text, '25');
      await tester.binding.setSurfaceSize(null);
      await tester.pumpAndSettle();
      await tester.ensureVisible(fields.last);
      await tester.pumpAndSettle();
      await tester.tap(fields.last);
      await tester.pump();
      tester.view.viewInsets = FakeViewPadding(
        bottom: 380 * tester.view.devicePixelRatio,
      );
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isTrue);
      tester.testTextInput.enterText('30');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save overtime'));
      await tester.pumpAndSettle();
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      final edited = await WorkOvertimeRepository(db).getForOccurrence(
        shift.id, shift.startDate,
      );
      expect(edited?.minutes, 90);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(Duration.zero);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('call-out waits for tracking before showing a roster estimate', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 780));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final db = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final shift = ScheduleItem(
      id: 'call-review',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.callOut,
      title: 'Inventory cover',
      startDate: const CivilDate(2031, 3, 4),
      timeZoneId: 'UTC',
      isCompleted: true,
      intervals: [EventInterval.sameDay(startMinute: 600, endMinute: 795)],
    );
    await ScheduleRepository(db).save(shift);
    var reads = 0;
    final container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        scheduleDatabaseProvider.overrideWithValue(db),
        workSessionsProvider.overrideWith(
          (_) => ++reads == 1
              ? Stream.error(StateError('synthetic-session-read'))
              : Stream.value(const <WorkSession>[]),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.dark(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: TextButton(
                onPressed: () => showScheduleDetails(context, ref, shift),
                child: const Text('Open cover'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open cover'));
    await tester.pumpAndSettle();
    expect(find.text('Retry shift status'), findsOneWidget);
    expect(find.text('Estimated from roster'), findsNothing);
    expect(find.text('Time worked'), findsNothing);
    await tester.tap(find.text('Retry shift status'));
    await tester.pumpAndSettle();
    expect(reads, 2);
    final source = find.text('Estimated from roster');
    expect(source, findsOneWidget);
    expect(
      tester.getTopLeft(source).dy,
      lessThan(tester.getTopLeft(find.text('3h 15m')).dy),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('started call-out stays hidden as session status loads', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final now = DateTime.now().toUtc();
    final date = CivilDate.fromDateTime(now);
    final shift = ScheduleItem(
      id: 'synthetic-loading-active-session',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.callOut,
      title: 'Synthetic active shift',
      startDate: date,
      intervals: [EventInterval.sameDay(startMinute: 0, endMinute: 1439)],
    );
    await ScheduleRepository(database).save(shift);
    final sessions = StreamController<List<WorkSession>>();
    addTearDown(sessions.close);
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        workSessionsProvider.overrideWith((ref) => sessions.stream),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: TextButton(
                onPressed: () => showScheduleDetails(
                  context,
                  ref,
                  shift,
                  clock: () => now,
                ),
                child: const Text('Open loading session'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open loading session'));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Start shift'), findsNothing);
    expect(find.text('Mark complete'), findsNothing);

    sessions.add([
      WorkSession(
        id: 'synthetic-active-session',
        scheduleItemId: shift.id,
        occurrenceDate: date,
        title: shift.title,
        category: WorkCategory.shift,
        intervals: [WorkSessionInterval(startedAt: now)],
      ),
    ]);
    await tester.pumpAndSettle();

    expect(find.text('Start shift'), findsNothing);
    expect(find.text('Pause shift'), findsOneWidget);
    expect(find.text('Time worked'), findsOneWidget);
    expect(find.text('0m'), findsOneWidget);
    expect(find.text('Estimated from roster'), findsNothing);
    await _scrollToDetailActions(tester);
    expect(
      find.byKey(const ValueKey('schedule-details-more-actions')),
      findsOneWidget,
    );
    expect(find.text('Finish call-out'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('undo start requires confirmation and restores start action', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final now = DateTime.now().toUtc();
    final date = CivilDate.fromDateTime(now);
    final shift = ScheduleItem(
      id: 'synthetic-undo-start',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.callOut,
      title: 'Synthetic call-out',
      codeMeaning: '—',
      startDate: date,
      intervals: [EventInterval.sameDay(startMinute: 0, endMinute: 1439)],
    );
    await ScheduleRepository(database).save(shift);
    final repository = WorkSessionRepository(database);
    final session = await repository.startScheduled(
      shift,
      date,
      startedAt: now,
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
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: TextButton(
                onPressed: () => showScheduleDetails(context, ref, shift),
                child: const Text('Open undo fixture'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open undo fixture'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('schedule-details-work-info')), findsNothing);
    await _scrollToDetailActions(tester);
    await _openDetailMoreActions(tester);
    await tester.tap(find.text('Undo start'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(await repository.getById(session.id), session);
    await _openDetailMoreActions(tester);
    await tester.tap(find.text('Undo start'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Undo start'));
    await tester.pumpAndSettle();
    expect(await repository.getById(session.id), isNull);
    expect(find.byKey(const ValueKey('work-session-start')), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey('work-session-start')),
          )
          .onPressed,
      isNotNull,
    );
    expect(find.textContaining('Actual start ·'), findsNothing);
    expect(
      (await ScheduleRepository(database).getItems()).single.intervals,
      shift.intervals,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('shift detail starts and finishes a separate actual session', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final now = DateTime.now();
    final date = CivilDate.fromDateTime(now);
    final shift = ScheduleItem(
      id: 'synthetic-actual-session-detail',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.shift,
      title: 'Synthetic example PM',
      startDate: date,
      intervals: [EventInterval.sameDay(startMinute: 0, endMinute: 1439)],
    );
    await ScheduleRepository(database).save(shift);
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
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: TextButton(
                onPressed: () => showScheduleDetails(context, ref, shift),
                child: const Text('Open synthetic shift'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open synthetic shift'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('work-session-start')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('work-session-start')));
    await tester.pumpAndSettle();
    // Let the start confirmation clear before tapping the content action.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text('Finish shift'), findsOneWidget);
    expect(find.text('Start shift'), findsNothing);
    expect(find.text('Mark complete'), findsNothing);
    expect(find.byKey(const ValueKey('work-session-start')), findsNothing);
    await _scrollToDetailActions(tester);
    expect(find.text('Edit'), findsNothing);
    await _openDetailMoreActions(tester);
    expect(find.text('Edit shift'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(
      tester.widget(
        find.byKey(const ValueKey('schedule-details-fixed-finish')),
      ),
      isA<ButtonStyleButton>(),
      reason: 'Finish stays available beside Pause while working.',
    );
    expect(
      find.byKey(const ValueKey('schedule-details-more-actions')),
      findsOneWidget,
    );
    final active = (await WorkSessionRepository(database).getAll()).single;
    expect(active.isActive, isTrue);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open synthetic shift'));
    await tester.pumpAndSettle();
    expect(find.text('Start shift'), findsNothing);
    expect(find.text('Pause shift'), findsOneWidget);
    expect(find.byKey(const ValueKey('work-session-start')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('work-session-pause')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('work-session-resume')), findsOneWidget);
    expect(find.byKey(const ValueKey('work-session-start')), findsNothing);
    expect(find.text('Finish shift'), findsOneWidget);
    expect(
      tester.widget(
        find.byKey(const ValueKey('schedule-details-fixed-finish')),
      ),
      isA<ButtonStyleButton>(),
      reason: 'Finish remains available beside Resume while paused.',
    );
    final paused = (await WorkSessionRepository(database).getAll()).single;
    expect(paused.isPaused, isTrue);
    expect(find.text('Shift paused'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('work-session-resume')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('work-session-pause')), findsOneWidget);
    expect(find.text('Resume shift'), findsNothing);
    expect(find.text('Start shift'), findsNothing);
    expect(
      (await WorkSessionRepository(database).getAll()).single.isActive,
      isTrue,
    );

    await tester.tap(
      find.byKey(const ValueKey('schedule-details-fixed-finish')),
    );
    await tester.pumpAndSettle();
    final completed = (await WorkSessionRepository(database).getAll()).single;
    expect(completed.isCompleted, isTrue);
    expect(
      (await ScheduleRepository(database).getItems()).single.intervals,
      shift.intervals,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('historical study details show their saved academic term link', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    const date = CivilDate(2026, 11, 24);
    const termId = 'synthetic-historical-term';
    await AcademicTermRepository(database).save(
      AcademicTerm(
        id: termId,
        institution: 'Synthetic University',
        name: 'Autumn 2026',
        startDate: const CivilDate(2026, 9, 1),
        endDate: const CivilDate(2026, 12, 20),
      ),
    );
    final classEvent = ScheduleItem(
      id: 'synthetic-historical-class',
      kind: ScheduleKind.classSession,
      title: 'Synthetic history class',
      startDate: date,
      intervals: [EventInterval.sameDay(startMinute: 600, endMinute: 660)],
      academicTermId: termId,
    );
    await ScheduleRepository(database).save(classEvent);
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
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: TextButton(
                onPressed: () => showScheduleDetails(context, ref, classEvent),
                child: const Text('Open historical class'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open historical class'));
    await tester.pumpAndSettle();

    expect(find.text('Academic term · Autumn 2026'), findsOneWidget);
    expect(find.text('Synthetic University'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'shift details group key facts, hour breakdown, roster info, and actions',
    (tester) async {
      tester.view.physicalSize = const Size(393, 852);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      final repository = ScheduleRepository(database);
      final preferences = PreferencesRepository(database);
      await preferences.setOvertimeThreshold('Synthetic airport', 8 * 60);
      final date = CivilDate.fromDateTime(
        DateTime.now().subtract(const Duration(days: 1)),
      );
      final shift = ScheduleItem(
        id: 'synthetic-detail-hierarchy',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.shift,
        title: 'Synthetic ramp shift',
        startDate: date,
        intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 960)],
        employerName: 'Synthetic airport',
        code: 'A1',
        codeMeaning: 'Ramp assignment · Flight QQ100',
        supervisorName: 'Synthetic supervisor',
        supervisorPhone: '555-0101',
        coworkers: const ['Synthetic teammate'],
        location: 'Synthetic terminal',
        notes: 'Potential flight duties: SX shared arrival and SX1234. Assignment subject to confirmation.',
      );
      await repository.save(shift);
      await WorkOvertimeRepository(database).saveSubmissionForOccurrence(
        shift,
        date,
        minutes: 3 * 60,
        supervisorName: 'Synthetic extra-hours supervisor',
        submissionStatus: WorkOvertimeSubmissionStatus.draft,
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
            home: Consumer(
              builder: (context, ref, _) => Scaffold(
                body: TextButton(
                  onPressed: () => showScheduleDetails(context, ref, shift),
                  child: const Text('Open hierarchy shift'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open hierarchy shift'));
      await tester.pumpAndSettle();

      expect(find.byType(AppBar), findsOneWidget);
      expect(find.text('Shift detail'), findsOneWidget);
      expect(find.byType(BottomSheet), findsNothing);
      expect(
        find.byKey(const ValueKey('schedule-details-overview')),
        findsOneWidget,
      );
      final overview = find.byKey(const ValueKey('schedule-details-overview'));
      expect(
        find.descendant(
          of: overview,
          matching: find.text('Synthetic ramp shift'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: overview, matching: find.text('Roster code: A1')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('schedule-details-hours')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('schedule-details-work-info')),
        findsOneWidget,
      );
      expect(find.text('Rostered'), findsOneWidget);
      expect(find.text('Reported hours'), findsNothing);
      expect(find.text('Pending extra'), findsOneWidget);
      expect(find.text('Pending'), findsOneWidget);
      expect(find.text('Standard-rate hours'), findsNothing);
      expect(find.text('Time-and-a-half hours'), findsNothing);
      expect(find.text('7h'), findsOneWidget);
      expect(find.text('3h'), findsOneWidget);
      expect(find.text('10h'), findsNothing);
      expect(find.textContaining('Synthetic supervisor'), findsOneWidget);
      final locationRow = find.textContaining('Synthetic terminal');
      await tester.ensureVisible(locationRow);
      expect(locationRow, findsOneWidget);
      expect(find.text('Shift detail'), findsOneWidget);
      expect(find.text('Edit shift'), findsNothing);
      await tester.tap(find.text('Overtime details'));
      await tester.pumpAndSettle();
      expect(find.text('Supervisor'), findsOneWidget);
      expect(find.text('Synthetic extra-hours supervisor'), findsOneWidget);
      expect(find.text('1 coworker'), findsOneWidget);
      expect(
        find.textContaining('Ramp assignment · Flight QQ100 · SX1234'),
        findsOneWidget,
      );
      expect(find.textContaining('Potential flight duties:'), findsNothing);
      expect(
        find.textContaining('Assignment subject to confirmation.'),
        findsOneWidget,
      );
      expect(find.text('Past'), findsOneWidget);
      final actionsFinder = find.byKey(
        const ValueKey('schedule-details-actions'),
      );
      await _scrollToDetailActions(tester);
      expect(actionsFinder, findsOneWidget);
      expect(find.text('Finish shift'), findsNothing);
      expect(find.text('Start shift'), findsNothing);
      expect(find.byKey(const ValueKey('work-session-start')), findsNothing);
      expect(find.text('Edit'), findsOneWidget);
      expect(find.text('More actions'), findsOneWidget);
      expect(
        find.ancestor(of: actionsFinder, matching: find.byType(Scrollable)),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('schedule-details-fixed-finish')),
        findsNothing,
      );
      await tester.ensureVisible(find.text('Work details'));
      await tester.tap(find.text('Work details'));
      await tester.pumpAndSettle();
      expect(
        find.text('Shift detail'),
        findsOneWidget,
        reason: 'Reading the roster reference must stay in read-only details.',
      );
      await tester.tap(
        find.byKey(const ValueKey('schedule-details-more-actions')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Delete shift'), findsOneWidget);
      expect(find.text('Undo completion'), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Edit'));
      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();
      expect(find.text('Edit shift'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('detail app bar title matches the event kind', (tester) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final classItem = ScheduleItem(
      id: 'synthetic-class-detail-title',
      kind: ScheduleKind.classSession,
      title: 'Synthetic biology class',
      startDate: CivilDate(2026, 11, 25),
      timeZoneId: 'America/Halifax',
      intervals: [EventInterval.sameDay(startMinute: 600, endMinute: 660)],
    );
    final shiftItem = ScheduleItem(
      id: 'synthetic-shift-detail-title',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.shift,
      title: 'Synthetic ramp shift',
      startDate: CivilDate(2026, 11, 25),
      timeZoneId: 'America/Halifax',
      intervals: [EventInterval.sameDay(startMinute: 600, endMinute: 660)],
    );
    final repository = ScheduleRepository(database);
    await repository.save(classItem);
    await repository.save(shiftItem);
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
          theme: AppTheme.dark().copyWith(platform: TargetPlatform.android),
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: Column(
                children: [
                  TextButton(
                    onPressed: () =>
                        showScheduleDetails(context, ref, classItem),
                    child: const Text('Open synthetic class'),
                  ),
                  TextButton(
                    onPressed: () =>
                        showScheduleDetails(context, ref, shiftItem),
                    child: const Text('Open synthetic shift'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open synthetic class'));
    await tester.pumpAndSettle();

    expect(find.text('Class detail'), findsOneWidget);
    expect(find.text('Shift detail'), findsNothing);
    expect(
      find.ancestor(
        of: find.byKey(const ValueKey('schedule-details-actions')),
        matching: find.byKey(const ValueKey('schedule-details-action-footer')),
      ),
      findsOneWidget,
      reason: 'Class actions should stay grouped at the screen bottom.',
    );
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    await tester.tap(find.text('Open synthetic shift'));
    await tester.pumpAndSettle();

    expect(find.text('Shift detail'), findsOneWidget);
    expect(find.text('Class detail'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('delete wording follows the selected study item type', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final items = <ScheduleItem>[
      ScheduleItem(
        id: 'synthetic-delete-class',
        kind: ScheduleKind.classSession,
        title: 'Synthetic lecture',
        startDate: CivilDate(2026, 11, 25),
        allDay: false,
        intervals: [EventInterval.sameDay(startMinute: 600, endMinute: 660)],
      ),
      ScheduleItem(
        id: 'synthetic-delete-assignment',
        kind: ScheduleKind.deadline,
        deadlineType: DeadlineType.assignment,
        title: 'Synthetic assignment',
        startDate: CivilDate(2026, 11, 26),
        intervals: const [],
      ),
      ScheduleItem(
        id: 'synthetic-delete-exam',
        kind: ScheduleKind.deadline,
        deadlineType: DeadlineType.examination,
        title: 'Synthetic exam',
        startDate: CivilDate(2026, 11, 27),
        allDay: false,
        intervals: [EventInterval.sameDay(startMinute: 0, endMinute: 60)],
      ),
    ];
    final repository = ScheduleRepository(database);
    for (final item in items) {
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
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: Column(
                children: [
                  for (var index = 0; index < items.length; index++)
                    TextButton(
                      onPressed: () =>
                          showScheduleDetails(context, ref, items[index]),
                      child: Text('Open study item $index'),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    for (final (index, expectedLabel, expectedConfirmation, keepLabel) in [
      (0, 'Delete class', 'Delete this class?', 'Keep class'),
      (1, 'Delete assignment', 'Delete this assignment?', 'Keep assignment'),
      (2, 'Delete exam', 'Delete this exam?', 'Keep exam'),
    ]) {
      await tester.tap(find.text('Open study item $index'));
      await tester.pumpAndSettle();
      await _scrollToDetailActions(tester);
      await tester.tap(
        find.byKey(const ValueKey('schedule-details-more-actions')),
      );
      await tester.pumpAndSettle();
      expect(find.text(expectedLabel), findsOneWidget);
      expect(find.text('Delete shift'), findsNothing);
      await tester.tap(find.text(expectedLabel));
      await tester.pumpAndSettle();
      expect(find.text(expectedConfirmation), findsOneWidget);
      await tester.tap(find.text(keepLabel));
      await tester.pumpAndSettle();
      expect(
        (await repository.getItems()).any(
          (saved) => saved.id == items[index].id,
        ),
        isTrue,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('past training can be confirmed from event details', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final repository = ScheduleRepository(database);
    final date = CivilDate.fromDateTime(
      DateTime.now().subtract(const Duration(days: 1)),
    );
    final training = ScheduleItem(
      id: 'synthetic-training-attendance',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.training,
      title: 'Synthetic ramp training',
      startDate: date,
      timeZoneId: 'America/Halifax',
      intervals: [EventInterval.sameDay(startMinute: 600, endMinute: 1020)],
    );
    await repository.save(training);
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
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: TextButton(
                onPressed: () => showScheduleDetails(context, ref, training),
                child: const Text('Open synthetic training'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open synthetic training'));
    await tester.pumpAndSettle();

    expect(find.text('Complete training'), findsOneWidget);
    await _tapDetailAction(tester, 'Complete training');
    expect((await repository.getItems()).single.isCompleted, isTrue);
    expect(find.text('Training completed'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('another active shift does not offer a second start action', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final displayNow = DateTime(2026, 12, 16, 12);
    final now = displayNow.toUtc();
    final date = CivilDate.fromDateTime(displayNow);
    final activeShift = ScheduleItem(
      id: 'synthetic-active-work-session',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.shift,
      title: 'Synthetic active PM',
      startDate: date,
      intervals: [EventInterval.sameDay(startMinute: 0, endMinute: 1439)],
    );
    final selectedShift = ScheduleItem(
      id: 'synthetic-next-work-session',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.shift,
      title: 'Synthetic next shift',
      startDate: date,
      intervals: [EventInterval.sameDay(startMinute: 0, endMinute: 1439)],
    );
    final scheduleRepository = ScheduleRepository(database);
    await scheduleRepository.save(activeShift);
    await scheduleRepository.save(selectedShift);
    await WorkSessionRepository(database)
        .startScheduled(activeShift, date, startedAt: now);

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
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: TextButton(
                onPressed: () => showScheduleDetails(
                  context,
                  ref,
                  selectedShift,
                  clock: () => displayNow,
                ),
                child: const Text('Open next synthetic shift'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open next synthetic shift'));
    await tester.pumpAndSettle();

    expect(find.text('Start shift'), findsNothing);
    expect(find.text('Scheduled now'), findsWidgets);
    final blockedStart = tester.widget<FilledButton>(
      find.byKey(const ValueKey('schedule-details-other-shift-active')),
    );
    expect(blockedStart.onPressed, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('active actual work remains visible after rostered time ends', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final now = DateTime.now();
    final date = CivilDate.fromDateTime(now.subtract(const Duration(days: 1)));
    final shift = ScheduleItem(
      id: 'synthetic-late-actual-session',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.shift,
      title: 'Synthetic late work',
      startDate: date,
      intervals: [EventInterval.sameDay(startMinute: 60, endMinute: 120)],
    );
    await ScheduleRepository(database).save(shift);
    await WorkSessionRepository(database).startScheduled(
      shift,
      date,
      startedAt: now.toUtc().subtract(const Duration(minutes: 5, seconds: 10)),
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
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: TextButton(
                onPressed: () => showScheduleDetails(
                  context,
                  ref,
                  shift,
                  occurrenceDate: date,
                ),
                child: const Text('Open late shift'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open late shift'));
    await tester.pumpAndSettle();

    expect(find.text('Working'), findsWidgets);
    expect(
      find.byKey(const ValueKey('schedule-details-progress')),
      findsOneWidget,
    );
    expect(find.text('5m worked · 1h rostered'), findsOneWidget);
    expect(find.text('Scheduled now'), findsNothing);
    expect(find.text('Start shift'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an early actual start is shown before rostered time begins', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final now = DateTime.now();
    final date = CivilDate.fromDateTime(now.add(const Duration(days: 1)));
    final shift = ScheduleItem(
      id: 'synthetic-early-actual-session',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.shift,
      title: 'Synthetic early work',
      startDate: date,
      intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 600)],
    );
    await ScheduleRepository(database).save(shift);
    await WorkSessionRepository(database).startScheduled(
      shift,
      date,
      startedAt: now.toUtc().subtract(const Duration(minutes: 5, seconds: 10)),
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
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: TextButton(
                onPressed: () => showScheduleDetails(
                  context,
                  ref,
                  shift,
                  occurrenceDate: date,
                ),
                child: const Text('Open early shift'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open early shift'));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('schedule-details-progress')),
      findsOneWidget,
    );
    expect(find.text('5m worked · 1h rostered'), findsOneWidget);
    expect(find.text('Scheduled now'), findsNothing);
    expect(find.text('Start shift'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('call-out details support finishing and undoing work', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final callOut = ScheduleItem(
      id: 'synthetic-call-out-details',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.callOut,
      title: 'Extra coverage',
      startDate: CivilDate.fromDateTime(DateTime.now()),
      timeZoneId: 'America/Barbados',
      intervals: [EventInterval.sameDay(startMinute: 1, endMinute: 241)],
      employerName: 'Synthetic workplace',
    );
    await ScheduleRepository(database).save(callOut);
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        appPreferencesProvider.overrideWith(
          (ref) async => const AppPreferences(
            overtimeMultipliersByEmployer: {'synthetic workplace': 2.0},
          ),
        ),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: TextButton(
                onPressed: () => showScheduleDetails(context, ref, callOut),
                child: const Text('Open synthetic call-out'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open synthetic call-out'));
    await tester.pumpAndSettle();

    expect(find.text('Shift detail'), findsOneWidget);
    expect(find.text('Call-out'), findsOneWidget);
    expect(find.text('Call-out rate'), findsNothing);
    expect(find.text('1.5×'), findsNothing);
    expect(find.text('Scheduled time'), findsOneWidget);
    expect(find.text('4h'), findsOneWidget);
    expect(find.textContaining('Actual time worked'), findsNothing);
    expect(find.text('Finish call-out'), findsNothing);
    expect(find.text('Mark complete').hitTestable(), findsOneWidget);
    expect(find.text('Finish shift'), findsNothing);
    expect(find.text('Add overtime hours'), findsNothing);
    await _openDetailMoreActions(tester);
    expect(find.text('Add overtime hours'), findsOneWidget);
    await tester.tap(find.text('Cancel').last);
    await tester.pumpAndSettle();
    await _tapDetailAction(tester, 'Finish call-out');
    expect(
      (await ScheduleRepository(database).getItems()).single.isCompleted,
      isTrue,
    );
    expect(find.text('Shift completed'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Open synthetic call-out'));
    await tester.pumpAndSettle();
    expect(find.text('4h'), findsOneWidget);
    expect(
      find.textContaining('Actual time worked'),
      findsNothing,
      reason: 'Tracked work time is shown once in the call-out details.',
    );
    final overtime = WorkOvertimeRepository(database);
    final completedRecord = await overtime.getForOccurrence(
      callOut.id,
      callOut.startDate,
    );
    expect(completedRecord?.isCompleted, isTrue);
    expect(completedRecord?.minutes, 0);
    expect(completedRecord?.completedAt, isNotNull);
    expect(find.textContaining('Finished at '), findsOneWidget);
    expect(find.text('Estimated from roster'), findsOneWidget);
    expect(find.byKey(const ValueKey('schedule-details-edit')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('schedule-details-edit')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit finish time'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '8');
    await tester.enterText(find.byType(TextField).last, '15');
    if (find.text('AM').evaluate().isNotEmpty) {
      await tester.tap(find.text('AM'));
    }
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    final corrected = await overtime.getForOccurrence(
      callOut.id,
      callOut.startDate,
    );
    expect(corrected?.completedAt?.toLocal().hour, 8);
    expect(corrected?.completedAt?.toLocal().minute, 15);
    expect(corrected?.minutes, 0);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    await _tapDetailAction(tester, 'Add overtime hours');
    await tester.pumpAndSettle();
    expect(find.text('Call-out this extra time is for'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, '5');
    await tester.pumpAndSettle();
    expect(find.text('9h'), findsOneWidget);
    expect(find.textContaining('No top-up applies'), findsOneWidget);
    final originalSize = tester.view.physicalSize;
    tester.view.physicalSize = Size(originalSize.width, 300 * tester.view.devicePixelRatio);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    tester.view.physicalSize = originalSize;
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '25');
    await tester.pumpAndSettle();
    expect(find.textContaining('up to 24 hours'), findsOneWidget);
    expect(find.text('Total hours'), findsNothing);
    await tester.enterText(find.byType(TextField).first, '1');
    await tester.pumpAndSettle();
    expect(find.text('Scheduled call-out hours'), findsOneWidget);
    expect(find.text('Extra time logged'), findsOneWidget);
    expect(find.textContaining('credited'), findsNothing);
    expect(find.textContaining('Call-out at 1.5\u00d7'), findsOneWidget);
    expect(find.text('Total hours'), findsOneWidget);
    expect(find.text('Estimated from roster and logged extra'), findsOneWidget);
    expect(find.text('Estimated call-out credit'), findsNothing);
    await tester.tap(find.text('Save overtime'));
    await tester.pumpAndSettle();
    expect(
      (await overtime.getForOccurrence(callOut.id, callOut.startDate))?.minutes,
      60,
    );
    expect(find.text('Time worked'), findsOneWidget);
    expect(find.text('5h'), findsOneWidget);
    expect(find.text('Estimated from roster and logged extra'), findsOneWidget);
    expect(find.textContaining('Estimated: 5h at'), findsOneWidget);
    expect(find.textContaining('Total: 5h at'), findsNothing);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    await _scrollToDetailActions(tester);
    await _openDetailMoreActions(tester);
    expect(find.text('Undo completion'), findsOneWidget);
    await tester.tap(find.text('Undo completion'));
    await tester.pumpAndSettle();
    expect(
      (await ScheduleRepository(database).getItems()).single.isCompleted,
      isFalse,
    );
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Open synthetic call-out'));
    await tester.pumpAndSettle();
    await _scrollToDetailActions(tester);
    await _openDetailMoreActions(tester);
    expect(find.text('Delete shift'), findsOneWidget);
    await tester.tap(find.text('Delete shift'));
    await tester.pumpAndSettle();
    expect(find.text('Delete this shift?'), findsOneWidget);
    await tester.tap(find.text('Keep shift'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('older call-out names the saved actual intervals as its source', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    const day = CivilDate(2031, 2, 7);
    final shift = ScheduleItem(
      id: 'synthetic-old-callout',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.callOut,
      title: 'Extra cover',
      startDate: day,
      isCompleted: true,
      timeZoneId: 'UTC',
      intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 780)],
      actualIntervals: [EventInterval.sameDay(startMinute: 540, endMinute: 800)],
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
    await ScheduleRepository(database).save(shift);
    await WorkOvertimeRepository(database).setForOccurrence(shift, day, 20);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: TextButton(
                onPressed: () => showScheduleDetails(context, ref, shift),
                child: const Text('Open older call-out'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open older call-out'));
    await tester.pumpAndSettle();
    expect(find.text('4h 20m'), findsOneWidget);
    expect(find.text('Saved actual intervals'), findsOneWidget);
    expect(find.textContaining('Tracked: '), findsNothing);
    expect(find.textContaining('Recorded: 4h 20m at'), findsOneWidget);
    expect(find.textContaining('Estimated from roster'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('tracked call-out details show only time worked', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final now = DateTime.now().toUtc();
    final date = CivilDate.fromDateTime(now.toLocal());
    final callOut = ScheduleItem(
      id: 'synthetic-tracked-call-out-details',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.callOut,
      title: 'Extra cover',
      employerName: 'Synthetic Employer',
      startDate: date,
      timeZoneId: 'America/Barbados',
      intervals: [EventInterval.sameDay(startMinute: 0, endMinute: 240)],
    );
    await ScheduleRepository(database).save(callOut);
    await PreferencesRepository(database).setOvertimeThreshold(
      'Synthetic Employer',
      8 * 60,
      multiplier: 2.25,
      callOutMultiplier: 1.75,
    );
    // Logged extra time remains attached to the call-out, but its actual
    // tracked duration already includes it and must not be counted twice.
    await WorkOvertimeRepository(database).setForOccurrence(callOut, date, 60);
    final sessions = WorkSessionRepository(database);
    final session = await sessions.startScheduled(
      callOut,
      date,
      startedAt: now.subtract(const Duration(hours: 4)),
    );
    await sessions.pause(session.id, pausedAt: now);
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
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: TextButton(
                onPressed: () => showScheduleDetails(context, ref, callOut),
                child: const Text('Open tracked synthetic call-out'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open tracked synthetic call-out'));
    await tester.pumpAndSettle();

    expect(find.text('Time worked'), findsOneWidget);
    expect(find.text('4h'), findsOneWidget);
    expect(find.textContaining('Estimated from roster'), findsNothing);
    expect(find.textContaining('Actual start ·'), findsOneWidget);
    expect(find.textContaining('Actual time worked'), findsNothing);
    expect(find.text('Call-out rate · Time-and-a-half'), findsNothing);
    expect(find.text('Call-out rate'), findsNothing);
    expect(find.textContaining('Tracked: 4h at 1.75\u00d7'), findsOneWidget);
    expect(find.textContaining('5h at 1.75\u00d7'), findsNothing);
    expect(find.textContaining('credited'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('sparse shift details omit the empty details card', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final repository = ScheduleRepository(database);
    var now = DateTime.utc(2026, 12, 16, 15, 39); // 11:39 in Halifax.
    final date = CivilDate.fromDateTime(now);
    const minute = 12 * 60;
    final shift = ScheduleItem(
      id: 'synthetic-detail-spacing',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.shift,
      title: 'Synthetic current shift with a longer title',
      startDate: date,
      intervals: [
        EventInterval.sameDay(
          startMinute: (minute - 20).clamp(0, 1438),
          endMinute: (minute + 60).clamp(1, 1439),
        ),
      ],
      timeZoneId: 'America/Halifax',
    );
    await repository.save(shift);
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
          darkTheme: AppTheme.dark(),
          themeMode: ThemeMode.dark,
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: TextButton(
                onPressed: () =>
                    showScheduleDetails(context, ref, shift, clock: () => now),
                child: const Text('Open spacing shift'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open spacing shift'));
    await tester.pumpAndSettle();
    expect(find.text('Start shift'), findsOneWidget);
    now = now.add(const Duration(minutes: 1));
    await tester.pump(const Duration(minutes: 1));
    await tester.pumpAndSettle();
    final initialHours = tester.getRect(
      find.byKey(const ValueKey('schedule-details-hours')),
    );
    final initialActions = tester.getRect(
      find.byKey(const ValueKey('schedule-details-actions')),
    );
    expect(
      find.byKey(const ValueKey('schedule-details-work-info')),
      findsNothing,
    );
    expect(initialActions.top, greaterThan(initialHours.bottom));
    expect(
      find.ancestor(
        of: find.byKey(const ValueKey('schedule-details-actions')),
        matching: find.byType(Scrollable),
      ),
      findsOneWidget,
      reason: 'Secondary actions should scroll with the event details.',
    );
    expect(find.text('Start shift'), findsNothing);
    expect(find.text('Record start'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Mark complete').hitTestable(), findsOneWidget);
    expect(find.byKey(const ValueKey('work-session-start')), findsOneWidget);
    expect(await WorkSessionRepository(database).getAll(), isEmpty);
    expect(
      find.byKey(const ValueKey('schedule-details-fixed-finish')),
      findsNothing,
      reason:
          'Manual finish is available in More actions before tracking starts.',
    );
    final pinnedEdit = tester.getRect(
      find.byKey(const ValueKey('schedule-details-edit')),
    );
    expect(pinnedEdit.height, greaterThanOrEqualTo(48));
    expect(
      pinnedEdit.bottom,
      lessThanOrEqualTo(tester.view.physicalSize.height),
    );
    expect(find.text('Add overtime hours'), findsNothing);
    await tester.ensureVisible(
      find.byKey(const ValueKey('schedule-details-more-actions')),
    );
    await tester.tap(
      find.byKey(const ValueKey('schedule-details-more-actions')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Add overtime hours'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('finish-without-tracking')),
      findsOneWidget,
    );
    await tester.tap(find.text('Cancel').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('schedule-details-hours')),
    );
    await tester.pumpAndSettle();

    final overview = tester.getRect(
      find.byKey(const ValueKey('schedule-details-overview')),
    );
    final progress = tester.getRect(
      find.byKey(const ValueKey('schedule-details-progress')),
    );
    final hours = tester.getRect(
      find.byKey(const ValueKey('schedule-details-hours')),
    );
    final overviewCard = find.byKey(
      const ValueKey('schedule-details-overview'),
    );
    final title = tester.getRect(
      find.text('Synthetic current shift with a longer title'),
    );
    final category = tester.getRect(find.text('Work shift'));
    final status = tester.getRect(find.text('Current'));
    final formattedDate = MaterialLocalizations.of(tester.element(overviewCard))
        .formatMediumDate(date.toDateTime());
    final dateRect = tester.getRect(find.text(formattedDate));
    final timeZone = find.text('Time zone · America/Halifax');
    expect(progress.top - overview.bottom, greaterThanOrEqualTo(8));
    expect(hours.top - progress.bottom, greaterThanOrEqualTo(8));
    expect(
      find.byKey(const ValueKey('schedule-details-work-info')),
      findsNothing,
    );
    expect(find.text('Supervisor'), findsNothing);
    expect(find.text('Coworkers'), findsNothing);
    expect(find.text('Code / flights'), findsNothing);
    expect(find.text('Related assignments'), findsNothing);
    expect(find.text('Location / notes'), findsNothing);
    expect(find.text('Not set'), findsNothing);
    expect(find.text('None linked yet'), findsNothing);
    expect(
      find.text(
        'Add a roster code, supervisor, or coworker list to see it here.',
      ),
      findsNothing,
    );
    expect(
      find.descendant(of: overviewCard, matching: timeZone),
      findsOneWidget,
    );
    expect(
      tester.widget<Text>(timeZone).style?.color,
      AppTheme.dark().colorScheme.onSurfaceVariant,
    );
    expect(title.height, greaterThan(30));
    expect(category.left, title.left);
    expect(status.top, greaterThanOrEqualTo(category.bottom + 4));
    expect(status.left, greaterThan(dateRect.left));
    expect(status.right, lessThan(overview.right));
    expect(status.top, greaterThanOrEqualTo(dateRect.top - 4));
    expect(status.bottom, lessThanOrEqualTo(dateRect.bottom + 4));
    await tester.ensureVisible(
      find.byKey(const ValueKey('schedule-details-actions')),
    );
    await tester.pumpAndSettle();
    expect(find.text('More actions'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('schedule-details-more-actions')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Undo completion'), findsNothing);
    expect(find.text('Delete shift'), findsOneWidget);
    expect(find.byKey(const ValueKey('schedule-details-edit')), findsOneWidget);
    expect(tester.takeException(), isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('hours summary opens a dedicated work-hours breakdown', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final repository = ScheduleRepository(database);
    final date = CivilDate.fromDateTime(
      DateTime.now().subtract(const Duration(days: 1)),
    );
    final shift = ScheduleItem(
      id: 'synthetic-work-hours-drilldown',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.shift,
      title: 'Synthetic shift',
      startDate: date,
      intervals: [EventInterval.sameDay(startMinute: 480, endMinute: 960)],
      employerName: 'Synthetic airport',
    );
    await repository.save(shift);
    await PreferencesRepository(database)
        .setOvertimeThreshold('Synthetic airport', 8 * 60);
    await WorkOvertimeRepository(database)
        .setForOccurrence(shift, date, 3 * 60);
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
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: TextButton(
                onPressed: () => showScheduleDetails(context, ref, shift),
                child: const Text('Open synthetic shift'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open synthetic shift'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hours'));
    await tester.pumpAndSettle();

    expect(find.text('Work hours'), findsOneWidget);
    final workHoursPage = find.byType(Scaffold).last;
    expect(
      find.descendant(of: workHoursPage, matching: find.text('Rostered hours')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: workHoursPage,
        matching: find.text('Pending extra'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: workHoursPage,
        matching: find.text('Actual hours pending confirmation'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: workHoursPage, matching: find.text('Reported hours')),
      findsNothing,
    );
    expect(
      find.descendant(of: workHoursPage, matching: find.text('Regular hours')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: workHoursPage,
        matching: find.text('Additional hours credited'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: workHoursPage, matching: find.text('8h')),
      findsWidgets,
    );
    expect(
      find.descendant(of: workHoursPage, matching: find.text('3h')),
      findsWidgets,
    );
    expect(
      find.descendant(of: workHoursPage, matching: find.text('11h')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: workHoursPage,
        matching: find.textContaining('Informational only'),
      ),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('split shift details separate pending extra from daily credit', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final repository = ScheduleRepository(database);
    final preferences = PreferencesRepository(database);
    await preferences.setOvertimeThreshold('Synthetic airport', 8 * 60);
    final morning = ScheduleItem(
      id: 'synthetic-split-morning',
      kind: ScheduleKind.work,
      title: 'Synthetic morning block',
      startDate: const CivilDate(2026, 11, 22),
      intervals: [EventInterval.sameDay(startMinute: 360, endMinute: 540)],
      workCategory: WorkCategory.shift,
      employerName: 'Synthetic airport',
    );
    final afternoon = ScheduleItem(
      id: 'synthetic-split-afternoon',
      kind: ScheduleKind.work,
      title: 'Synthetic afternoon block',
      startDate: morning.startDate,
      intervals: [EventInterval.sameDay(startMinute: 720, endMinute: 960)],
      workCategory: WorkCategory.shift,
      employerName: 'Synthetic airport',
    );
    await repository.save(morning);
    await repository.save(afternoon);
    await WorkOvertimeRepository(database)
        .setForOccurrence(afternoon, afternoon.startDate, 4 * 60);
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
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: TextButton(
                onPressed: () => showScheduleDetails(context, ref, afternoon),
                child: const Text('Open split shift'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open split shift'));
    await tester.pumpAndSettle();

    expect(find.text('Pending'), findsOneWidget);
    expect(find.text('11h'), findsNothing);
    expect(find.text('Time-and-a-half hours'), findsNothing);
    expect(find.text('4h'), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'overtime entry preview applies the daily threshold across split rows',
    (tester) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      final repository = ScheduleRepository(database);
      final preferences = PreferencesRepository(database);
      await preferences.setOvertimeThreshold('Synthetic airport', 8 * 60);
      const date = CivilDate(2026, 11, 22);
      final morning = ScheduleItem(
        id: 'synthetic-preview-morning',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.shift,
        title: 'Synthetic morning block',
        startDate: date,
        intervals: [EventInterval.sameDay(startMinute: 360, endMinute: 600)],
        employerName: 'Synthetic airport',
      );
      final afternoon = ScheduleItem(
        id: 'synthetic-preview-afternoon',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.shift,
        title: 'Synthetic afternoon block',
        startDate: date,
        intervals: [EventInterval.sameDay(startMinute: 780, endMinute: 960)],
        employerName: 'Synthetic airport',
      );
      await repository.save(morning);
      await repository.save(afternoon);
      await WorkOvertimeRepository(database).saveSubmissionForOccurrence(
        morning,
        date,
        minutes: 20,
        submissionStatus: WorkOvertimeSubmissionStatus.draft,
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
            home: Consumer(
              builder: (context, ref, _) => Scaffold(
                body: TextButton(
                  onPressed: () => showScheduleDetails(context, ref, afternoon),
                  child: const Text('Open split overtime preview'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open split overtime preview'));
      await tester.pumpAndSettle();
      await _tapDetailAction(tester, 'Add overtime hours');
      expect(find.textContaining('3h rostered'), findsOneWidget);
      expect(find.textContaining('7h rostered'), findsNothing);
      expect(find.text('Times worked'), findsNothing);
      expect(find.text('Work assignment'), findsNothing);
      expect(find.text('Mark as submitted'), findsNothing);
      await tester.ensureVisible(find.text('Optional details'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Optional details'));
      await tester.pumpAndSettle();
      expect(find.text('Supervisor'), findsOneWidget);
      expect(find.text('Note (optional)'), findsNothing);
      await tester.enterText(find.byType(TextField).first, '3');
      await tester.pumpAndSettle();

      expect(find.text('Daily extra including this entry'), findsOneWidget);
      expect(find.text('3h 20m'), findsOneWidget);
      expect(find.text('Daily extra credit preview'), findsOneWidget);
      expect(find.text('4h'), findsOneWidget);
      expect(find.text('Standard-rate top-up'), findsOneWidget);
      expect(find.text('1h'), findsWidgets);
      expect(find.text('Time-and-a-half overtime'), findsOneWidget);
      expect(find.descendant(of: find.byType(AlertDialog), matching: find.text('3h')), findsOneWidget);
      expect(find.text('11h'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('editing overtime keeps saved metadata without a notes field', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final date = CivilDate.fromDateTime(
      DateTime.now().subtract(const Duration(days: 1)),
    );
    final shift = ScheduleItem(
      id: 'synthetic-overtime-metadata-preservation',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.shift,
      title: 'Synthetic scheduled shift',
      startDate: date,
      intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 1020)],
      isCompleted: true,
      actualIntervals: [
        EventInterval.sameDay(startMinute: 540, endMinute: 1110),
      ],
    );
    await ScheduleRepository(database).save(shift);
    final overtime = WorkOvertimeRepository(database);
    await overtime.saveSubmissionForOccurrence(
      shift,
      date,
      minutes: 90,
      actualWorkingTimes: 'Synthetic 17:00–18:30',
      flightAssignment: 'Synthetic legacy assignment',
      supervisorName: 'Synthetic supervisor',
      submissionStatus: WorkOvertimeSubmissionStatus.submitted,
      notes: 'Preserve this legacy note.',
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
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: TextButton(
                onPressed: () => showScheduleDetails(context, ref, shift),
                child: const Text('Open overtime metadata shift'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open overtime metadata shift'));
    await tester.pumpAndSettle();
    expect(find.text('Actual'), findsOneWidget);
    expect(find.text('Estimated'), findsNothing);
    await _tapDetailAction(tester, 'Edit overtime hours');

    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    expect(find.text('Remove saved overtime?'), findsOneWidget);
    await tester.tap(find.text('Cancel').last);
    await tester.pumpAndSettle();
    expect((await overtime.getForOccurrence(shift.id, date))?.minutes, 90);
    expect(find.text('Mark as submitted'), findsNothing);
    expect(find.text('Note (optional)'), findsNothing);
    await tester.ensureVisible(find.text('Optional details'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Optional details'));
    await tester.pumpAndSettle();
    expect(find.text('Supervisor'), findsOneWidget);
    expect(find.text('Note (optional)'), findsNothing);
    await tester.tap(find.text('Save overtime'));
    await tester.pumpAndSettle();

    final saved = await overtime.getForOccurrence(shift.id, date);
    expect(saved?.minutes, 90);
    expect(saved?.actualWorkingTimes, 'Synthetic 17:00–18:30');
    expect(saved?.flightAssignment, 'Synthetic legacy assignment');
    expect(saved?.supervisorName, 'Synthetic supervisor');
    expect(saved?.submissionStatus, WorkOvertimeSubmissionStatus.submitted);
    expect(saved?.notes, 'Preserve this legacy note.');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'daily overtime summary does not count split-block actual hours twice',
    (tester) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      final repository = ScheduleRepository(database);
      final preferences = PreferencesRepository(database);
      await preferences.setOvertimeThreshold('Synthetic airport', 8 * 60);
      final date = const CivilDate(2026, 11, 18);
      final morning = ScheduleItem(
        id: 'synthetic-a1-morning',
        kind: ScheduleKind.work,
        title: 'Synthetic morning block',
        startDate: date,
        intervals: [EventInterval.sameDay(startMinute: 390, endMinute: 570)],
        workCategory: WorkCategory.shift,
        employerName: 'Synthetic airport',
      );
      final afternoon = ScheduleItem(
        id: 'synthetic-a1-afternoon',
        kind: ScheduleKind.work,
        title: 'Synthetic afternoon block',
        startDate: date,
        intervals: [EventInterval.sameDay(startMinute: 720, endMinute: 960)],
        workCategory: WorkCategory.shift,
        employerName: 'Synthetic airport',
        isCompleted: true,
        actualIntervals: [
          EventInterval.sameDay(startMinute: 720, endMinute: 1020),
        ],
      );
      await repository.save(morning);
      await repository.save(afternoon);
      await WorkOvertimeRepository(database)
          .setForOccurrence(morning, date, 60);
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
            home: Consumer(
              builder: (context, ref, _) => Scaffold(
                body: TextButton(
                  onPressed: () => showScheduleDetails(context, ref, morning),
                  child: const Text('Open synthetic A1'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open synthetic A1'));
      await tester.pumpAndSettle();

      expect(find.text('Rostered'), findsOneWidget);
      expect(find.text('Reported hours'), findsNothing);
      expect(find.text('Pending extra'), findsOneWidget);
      expect(find.text('Pending'), findsOneWidget);
      expect(find.text('Standard-rate hours'), findsNothing);
      expect(find.text('Time-and-a-half hours'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('open-work-hours')));
      await tester.pumpAndSettle();
      expect(find.text('Regular hours'), findsOneWidget);
      expect(find.text('Additional hours credited'), findsOneWidget);
      expect(find.text('Standard-rate top-up'), findsOneWidget);
      expect(find.text('Time-and-a-half hours'), findsOneWidget);
      final totalCreditedRow = find.ancestor(
        of: find.text('Total credited working hours'),
        matching: find.byType(Column),
      );
      expect(
        find.descendant(of: totalCreditedRow.first, matching: find.text('9h')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('roster refresh keeps each shift source and team in shared details', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final repository = ScheduleRepository(database);
    const employer = 'Example employer';
    const assignments = ['Gate duty', 'Ramp duty'];
    const teams = ['Synthetic Jordan', 'Synthetic Sam'];
    for (var i = 0; i < 2; i++) {
      final date = CivilDate(2026, 11 + i, 10);
      final start = 360 + i * 120;
      final shift = ScheduleItem(
        id: 'roster-ocr-test-$i',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.shift,
        title: 'VA',
        employerName: employer,
        code: 'VA',
        codeMeaning: assignments[i],
        startDate: date,
        intervals: [
          EventInterval.sameDay(startMinute: start, endMinute: start + 240),
        ],
        coworkers: [teams[i]],
        importProvenance: ScheduleImportProvenance(
          format: 'pdf-ocr',
          uid: 'roster-cell-test-$i',
          sourceName: 'example-$i.pdf',
          sourceText: 'Roster cell $i VA',
          importedAt: DateTime.utc(2026, 11 + i, 1),
        ),
      );
      await repository.applyRosterImport(
        eventItems: [shift],
        coworkerUpdates: const [],
        replaceExisting: false,
        codeDefinitions: [
          WorkCodeLegend(
            id: 'example-va-$i',
            code: 'VA',
            employer: employer,
            assignmentDetails: assignments[i],
            effectiveStartDate: CivilDate(2026, 11 + i, 1),
            effectiveEndDate: CivilDate(2026, 11 + i, 15),
            timeWindows: [
              WorkCodeTimeWindow(startMinute: start, endMinute: start + 240),
            ],
          ),
        ],
      );
    }

    final shifts = await repository.getItems();
    expect(shifts, hasLength(2));
    final links = await database.select(database.workOccurrenceCoworkerRows).get();
    expect(links, hasLength(2));
    final container = ProviderContainer(
      overrides: [scheduleDatabaseProvider.overrideWithValue(database)],
    );
    addTearDown(container.dispose);
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          navigatorKey: navigator,
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: Column(
                children: [
                  for (final shift in shifts)
                    TextButton(
                      onPressed: () => showScheduleDetails(context, ref, shift),
                      child: Text(shift.id),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    for (var i = 0; i < 2; i++) {
      final shift = shifts.singleWhere((item) => item.id == 'roster-ocr-test-$i');
      expect(shift.importProvenance?.sourceName, 'example-$i.pdf');
      expect(shift.importProvenance?.sourceText, 'Roster cell $i VA');
      expect(shift.intervals.single.startMinute, 360 + i * 120);
      expect(shift.intervals.single.endMinute, 600 + i * 120);
      final link = links.singleWhere((row) => row.shiftItemId == shift.id);
      expect(link.occurrenceDate, shift.startDate.toString());
      expect(link.coworkersJson, contains(teams[i]));
      await tester.tap(find.text(shift.id));
      await tester.pumpAndSettle();
      expect(find.textContaining(assignments[i]), findsWidgets);
      expect(find.textContaining(assignments[1 - i]), findsNothing);
      final team = find.text('1 coworker');
      await tester.ensureVisible(team);
      await tester.pumpAndSettle();
      await tester.tap(team);
      await tester.pumpAndSettle();
      expect(find.text(teams[i]), findsOneWidget);
      expect(find.text(teams[1 - i]), findsNothing);
      navigator.currentState!.pop();
      await tester.pumpAndSettle();
      navigator.currentState!.pop();
      await tester.pumpAndSettle();
    }
  });

  testWidgets('shift details show coworkers for the selected occurrence', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final shift = ScheduleItem(
      id: 'synthetic-weekly-shift',
      kind: ScheduleKind.work,
      title: 'Synthetic weekly shift',
      startDate: const CivilDate(2026, 11, 17),
      intervals: const [
        EventInterval(
          startDayOffset: 0,
          startMinute: 600,
          endDayOffset: 0,
          endMinute: 1020,
        ),
      ],
      workCategory: WorkCategory.shift,
      code: 'A1',
      employerName: 'Synthetic employer',
      coworkers: const ['Legacy teammate for Nov 17'],
      recurrence: WeeklyRecurrence(
        weekdays: {DateTime.tuesday},
        until: const CivilDate(2026, 12, 31),
      ),
    );
    final repository = ScheduleRepository(database);
    await repository.save(shift);
    await repository.updateCoworkersAtomically(
      const [],
      occurrenceUpdates: [
        WorkOccurrenceCoworkers(
          shiftItemId: shift.id,
          occurrenceDate: const CivilDate(2026, 11, 24),
          rosterCode: 'A1',
          employerName: 'Synthetic employer',
          coworkers: const ['Synthetic teammate for Nov 24'],
        ),
      ],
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
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: TextButton(
                onPressed: () => showScheduleDetails(
                  context,
                  ref,
                  shift,
                  occurrenceDate: const CivilDate(2026, 11, 24),
                ),
                child: const Text('Open occurrence details'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open occurrence details'));
    await tester.pumpAndSettle();

    final matchingCoworkers = find.text('1 coworker');
    expect(matchingCoworkers, findsOneWidget);
    await tester.ensureVisible(matchingCoworkers);
    await tester.pumpAndSettle();
    await tester.tap(matchingCoworkers);
    await tester.pumpAndSettle();
    expect(find.text('Synthetic teammate for Nov 24'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'historical shift shows a unique saved code meaning without rewriting it',
    (tester) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      const date = CivilDate(2026, 11, 24);
      final shift = ScheduleItem(
        id: 'synthetic-historical-code-meaning',
        kind: ScheduleKind.work,
        title: 'Synthetic shared assignment',
        startDate: date,
        intervals: [EventInterval.sameDay(startMinute: 600, endMinute: 960)],
        workCategory: WorkCategory.shift,
        code: 'VA',
        employerName: 'Synthetic employer',
      );
      await ScheduleRepository(database).save(shift);
      final container = ProviderContainer(
        overrides: [
          scheduleDatabaseProvider.overrideWith((ref) {
            ref.onDispose(database.close);
            return database;
          }),
          workCodeLegendsProvider.overrideWith(
            (ref) => Stream.value([
              const WorkCodeLegend(
                id: 'synthetic-effective-code-meaning',
                employer: 'Synthetic employer',
                code: 'VA',
                assignmentDetails: 'Synthetic shared assignment',
                effectiveStartDate: CivilDate(2026, 11, 1),
                effectiveEndDate: CivilDate(2026, 11, 30),
              ),
            ]),
          ),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Consumer(
              builder: (context, ref, _) => Scaffold(
                body: TextButton(
                  onPressed: () => showScheduleDetails(context, ref, shift),
                  child: const Text('Open historical code details'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open historical code details'));
      await tester.pumpAndSettle();

      final workInfo = find.byKey(const ValueKey('schedule-details-work-info'));
      await tester.ensureVisible(workInfo);
      await tester.pumpAndSettle();
      expect(find.text('Synthetic shared assignment'), findsOneWidget);
      expect(
        find.text('Synthetic employer VA - Synthetic shared assignment'),
        findsOneWidget,
      );
      expect(
        (await ScheduleRepository(database).getItems()).single.codeMeaning,
        isNull,
      );
    },
  );

  testWidgets('historical shift hides conflicting saved code meanings', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    const date = CivilDate(2026, 11, 24);
    final shift = ScheduleItem(
      id: 'synthetic-ambiguous-historical-code',
      kind: ScheduleKind.work,
      title: 'Synthetic ambiguous shift',
      startDate: date,
      intervals: [EventInterval.sameDay(startMinute: 600, endMinute: 960)],
      workCategory: WorkCategory.shift,
      code: 'VA',
      employerName: 'Synthetic employer',
    );
    await ScheduleRepository(database).save(shift);
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        workCodeLegendsProvider.overrideWith(
          (ref) => Stream.value([
            const WorkCodeLegend(
              id: 'synthetic-conflicting-code-first',
              employer: 'Synthetic employer',
              code: 'VA',
              assignmentDetails: 'Synthetic meaning first',
              effectiveStartDate: CivilDate(2026, 11, 1),
              effectiveEndDate: CivilDate(2026, 11, 30),
            ),
            const WorkCodeLegend(
              id: 'synthetic-conflicting-code-second',
              employer: 'Synthetic employer',
              code: 'VA',
              assignmentDetails: 'Synthetic meaning second',
              effectiveStartDate: CivilDate(2026, 11, 1),
              effectiveEndDate: CivilDate(2026, 11, 30),
            ),
          ]),
        ),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: TextButton(
                onPressed: () => showScheduleDetails(context, ref, shift),
                child: const Text('Open ambiguous code details'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open ambiguous code details'));
    await tester.pumpAndSettle();

    final workInfo = find.byKey(const ValueKey('schedule-details-work-info'));
    await tester.ensureVisible(workInfo);
    await tester.pumpAndSettle();
    expect(find.text('Synthetic meaning first'), findsNothing);
    expect(find.text('Synthetic meaning second'), findsNothing);
    expect(
      (await ScheduleRepository(database).getItems()).single.codeMeaning,
      isNull,
    );
  });

  testWidgets(
    'shift details distinguish a matched saved supervisor from coworkers',
    (tester) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      final date = const CivilDate(2026, 11, 24);
      final shift = ScheduleItem(
        id: 'synthetic-supervisor-match-shift',
        kind: ScheduleKind.work,
        title: 'Synthetic VA shift',
        startDate: date,
        intervals: [EventInterval.sameDay(startMinute: 600, endMinute: 960)],
        workCategory: WorkCategory.shift,
        code: 'VA',
        employerName: 'Synthetic employer',
      );
      await ScheduleRepository(database).save(shift);
      await WorkOccurrenceCoworkerRepository(database).restoreItems([
        WorkOccurrenceCoworkers(
          shiftItemId: shift.id,
          occurrenceDate: date,
          rosterCode: 'VA',
          employerName: 'Synthetic employer',
          coworkers: const ['Jordan.Smith', 'Synthetic teammate'],
        ),
      ], replaceExisting: true);
      await SupervisorRepository(database).save(
        const SupervisorProfile(
          id: 'synthetic-acting-supervisor',
          name: 'Jordan Smith',
          type: SupervisorType.acting,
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
            home: Consumer(
              builder: (context, ref, _) => Scaffold(
                body: TextButton(
                  onPressed: () => showScheduleDetails(context, ref, shift),
                  child: const Text('Open supervisor match'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open supervisor match'));
      await tester.pumpAndSettle();

      expect(find.text('Matched supervisor'), findsOneWidget);
      expect(find.textContaining('Jordan Smith'), findsOneWidget);
      expect(
        find.byIcon(Icons.star_rounded),
        findsOneWidget,
        reason: 'The saved supervisor is marked in shift details.',
      );
      final matchingCoworkers = find.text('2 coworkers');
      final matchingCoworkerRow = find.ancestor(
        of: matchingCoworkers,
        matching: find.byWidgetPredicate(
          (widget) => widget is InkWell && widget.onTap != null,
        ),
      );
      await tester.ensureVisible(matchingCoworkerRow.first);
      tester.widget<InkWell>(matchingCoworkerRow.first).onTap!();
      await tester.pumpAndSettle();
      expect(find.text('Coworkers'), findsNWidgets(2));
      expect(
        find.byIcon(Icons.star_rounded),
        findsNWidgets(2),
        reason: 'The dialog marks the saved supervisor among coworkers.',
      );
      expect(find.text('Acting supervisor'), findsOneWidget);
      expect(find.text('Synthetic teammate'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('historical assigned supervisor shows the saved profile role', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final date = const CivilDate(2026, 11, 12);
    final shift = ScheduleItem(
      id: 'synthetic-historical-assigned-supervisor',
      kind: ScheduleKind.work,
      title: 'Synthetic older shift',
      startDate: date,
      intervals: [EventInterval.sameDay(startMinute: 480, endMinute: 960)],
      workCategory: WorkCategory.shift,
      code: 'A1',
      employerName: 'Synthetic employer',
      supervisorName: 'Jordan.Smith',
    );
    await ScheduleRepository(database).save(shift);
    await SupervisorRepository(database).save(
      const SupervisorProfile(
        id: 'synthetic-historical-acting-supervisor',
        name: 'Jordan Smith',
        type: SupervisorType.acting,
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
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: TextButton(
                onPressed: () => showScheduleDetails(context, ref, shift),
                child: const Text('Open older shift'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open older shift'));
    await tester.pumpAndSettle();

    expect(find.text('Assigned supervisor'), findsOneWidget);
    expect(find.textContaining('Jordan.Smith'), findsOneWidget);
    final assignedText = tester.widget<Text>(
      find.textContaining('Jordan.Smith'),
    );
    expect(assignedText.data, contains('Acting supervisor'));
    expect(
      (await ScheduleRepository(database).getItems()).single.supervisorName,
      'Jordan.Smith',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'event detail actions fit narrow phone width with clear spacing',
    (tester) async {
      tester.view.physicalSize = const Size(320, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      final now = DateTime.utc(2026, 12, 16, 16);
      const currentMinute = 12 * 60;
      final rawEndMinute = currentMinute + 90;
      final shift = ScheduleItem(
        id: 'synthetic-narrow-actions',
        kind: ScheduleKind.work,
        title: 'Synthetic shift',
        startDate: CivilDate.fromDateTime(now),
        intervals: [
          EventInterval(
            startDayOffset: 0,
            startMinute: currentMinute,
            endDayOffset: rawEndMinute >= 1440 ? 1 : 0,
            endMinute: rawEndMinute >= 1440
                ? rawEndMinute - 1440
                : rawEndMinute,
          ),
        ],
        timeZoneId: 'America/Halifax',
      );
      await ScheduleRepository(database).save(shift);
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
            home: Consumer(
              builder: (context, ref, _) => Scaffold(
                body: TextButton(
                  onPressed: () =>
                      showScheduleDetails(context, ref, shift, clock: () => now),
                  child: const Text('Open narrow actions'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open narrow actions'));
      await tester.pumpAndSettle();
      await _scrollToDetailActions(tester);

      expect(tester.takeException(), isNull);
      final actionCard = tester.getRect(
        find.byKey(const ValueKey('schedule-details-actions')),
      );
      final editButton = tester.getRect(
        find.byKey(const ValueKey('schedule-details-edit')),
      );
      final moreButton = tester.getRect(
        find.ancestor(
          of: find.text('More actions'),
          matching: find.byType(OutlinedButton),
        ),
      );
      expect(editButton.height, greaterThanOrEqualTo(48));
      expect(moreButton.width, greaterThan(actionCard.width * .8));
      for (final action in ['Record start', 'Edit', 'More actions']) {
        await tester.ensureVisible(find.text(action));
        await tester.pumpAndSettle();
        final rect = tester.getRect(find.text(action));
        expect(rect.left, greaterThanOrEqualTo(0));
        expect(rect.right, lessThanOrEqualTo(320));
      }
      await tester.tap(
        find.byKey(const ValueKey('schedule-details-more-actions')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Finish shift'), findsOneWidget);
      expect(find.text('Delete shift'), findsOneWidget);
    },
  );

  testWidgets('fixed detail actions stay compact on a Galaxy-sized viewport', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.8125;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final shift = ScheduleItem(
      id: 'synthetic-galaxy-detail-footer',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.shift,
      title: 'Synthetic completed shift',
      codeMeaning: 'Synthetic work reference',
      startDate: CivilDate.fromDateTime(
        DateTime.now().subtract(const Duration(days: 1)),
      ),
      isCompleted: true,
      timeZoneId: 'America/Barbados',
      intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 1020)],
    );
    await ScheduleRepository(database).save(shift);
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
          theme: AppTheme.dark().copyWith(platform: TargetPlatform.android),
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: TextButton(
                onPressed: () => showScheduleDetails(context, ref, shift),
                child: const Text('Open Galaxy detail'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open Galaxy detail'));
    await tester.pumpAndSettle();

    final actions = tester.getSize(
      find.byKey(const ValueKey('schedule-details-actions')),
    );
    expect(
      actions.height,
      lessThanOrEqualTo(260),
      reason: 'The action area should stay compact and leave detail content visible.',
    );
    expect(find.byKey(const ValueKey('schedule-details-edit')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('schedule-details-edit-icon-theme')),
      findsNothing,
    );
    await tester.ensureVisible(find.text('Work details'));
    await tester.pumpAndSettle();
    final workDetails = tester.getRect(find.text('Work details'));
    expect(workDetails.top, greaterThanOrEqualTo(0));
    expect(workDetails.bottom, lessThanOrEqualTo(852));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'completed shift keeps its contextual bar and undo and delete in More',
    (tester) async {
      tester.view.physicalSize = const Size(393, 852);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      final shift = ScheduleItem(
        id: 'synthetic-completed-detail-actions',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.shift,
        title: 'Synthetic completed shift',
        startDate: CivilDate.fromDateTime(
          DateTime.now().subtract(const Duration(days: 1)),
        ),
        isCompleted: true,
        timeZoneId: 'America/Barbados',
        intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 1020)],
      );
      await ScheduleRepository(database).save(shift);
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
            theme: AppTheme.dark().copyWith(platform: TargetPlatform.android),
            home: Consumer(
              builder: (context, ref, _) => Scaffold(
                body: TextButton(
                  onPressed: () => showScheduleDetails(context, ref, shift),
                  child: const Text('Open completed shift actions'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open completed shift actions'));
      await tester.pumpAndSettle();

      final actionsCard = tester.getRect(
        find.byKey(const ValueKey('schedule-details-actions')),
      );
      expect(
        find.ancestor(
          of: find.byKey(const ValueKey('schedule-details-actions')),
          matching: find.byType(CustomScrollView),
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('schedule-details-action-footer')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('schedule-details-fixed-finish')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('schedule-details-edit')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('schedule-details-actions')),
          matching: find.byKey(const ValueKey('schedule-details-edit')),
        ),
        findsNothing,
        reason: 'Completed shifts expose Edit only in the fixed action bar.',
      );
      expect(
        tester
            .getRect(find.byKey(const ValueKey('schedule-details-edit')))
            .bottom,
        lessThanOrEqualTo(852),
      );
      expect(actionsCard.height, lessThan(500));
      expect(find.widgetWithText(FilledButton, 'Undo'), findsNothing);
      expect(find.text('More actions'), findsOneWidget);
      // The primary Edit shift action remains behind the modal. Verify the
      // More actions menu does not add a duplicate instead of asserting that
      // the text is absent from the entire (still-mounted) details sheet.
      expect(find.text('Edit shift'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey('schedule-details-more-actions')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Undo completion'), findsOneWidget);
      expect(find.text('Delete shift'), findsOneWidget);
      expect(find.text('Edit shift'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'shift actions follow the details and remain reachable by scrolling',
    (tester) async {
      tester.view.physicalSize = const Size(392, 872);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      final shift = ScheduleItem(
        id: 'synthetic-detail-spacing',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.shift,
        title: 'Synthetic ramp shift',
        startDate: CivilDate.fromDateTime(DateTime.now()),
        timeZoneId: 'America/Barbados',
        intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 1020)],
      );
      await ScheduleRepository(database).save(shift);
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
            home: Consumer(
              builder: (context, ref, _) => Scaffold(
                body: TextButton(
                  onPressed: () => showScheduleDetails(context, ref, shift),
                  child: const Text('Open spacing sample'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open spacing sample'));
      await tester.pumpAndSettle();

      expect(
        find.ancestor(
          of: find.byKey(const ValueKey('schedule-details-actions')),
          matching: find.byType(Scaffold),
        ),
        findsOneWidget,
      );
      final overview = tester.getRect(
        find.byKey(const ValueKey('schedule-details-overview')),
      );
      final actions = tester.getRect(
        find.byKey(const ValueKey('schedule-details-actions')),
      );
      expect(actions.top, greaterThan(overview.bottom));
      await tester.ensureVisible(
        find.byKey(const ValueKey('schedule-details-actions')),
      );
      await tester.pumpAndSettle();
      final visibleActions = tester.getRect(
        find.byKey(const ValueKey('schedule-details-actions')),
      );
      expect(visibleActions.bottom, lessThanOrEqualTo(872));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'all shift actions stay readable at narrow width and large text',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      final now = DateTime.now();
      var start = now.add(const Duration(minutes: 30));
      if (start.day != now.day || start.hour * 60 + start.minute >= 1380) {
        start = DateTime(now.year, now.month, now.day + 1, 0, 30);
      }
      final startMinute = start.hour * 60 + start.minute;
      final shift = ScheduleItem(
        id: 'synthetic-large-text-shift-actions',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.shift,
        title: 'Synthetic future shift',
        startDate: CivilDate.fromDateTime(start),
        timeZoneId: 'America/Barbados',
        intervals: [
          EventInterval.sameDay(
            startMinute: startMinute,
            endMinute: startMinute + 60,
          ),
        ],
      );
      await ScheduleRepository(database).save(shift);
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
            theme: AppTheme.light().copyWith(platform: TargetPlatform.android),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(1.75)),
              child: child!,
            ),
            home: Consumer(
              builder: (context, ref, _) => Scaffold(
                body: TextButton(
                  onPressed: () => showScheduleDetails(context, ref, shift),
                  child: const Text('Open large-text shift'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open large-text shift'));
      await tester.pumpAndSettle();
      await _scrollToDetailActions(tester);

      for (final label in ['Edit', 'More actions']) {
        final labelFinder = find.text(label);
        await tester.ensureVisible(labelFinder.first);
        await tester.pumpAndSettle();
        final text = tester.widget<Text>(labelFinder.first);
        if (label != 'Edit') {
          expect(text.maxLines, 1, reason: '$label should stay on one line');
          expect(text.overflow, TextOverflow.ellipsis);
        }
        final rect = tester.getRect(labelFinder.first);
        expect(rect.left, greaterThanOrEqualTo(0));
        expect(rect.right, lessThanOrEqualTo(360));
        expect(rect.top, greaterThanOrEqualTo(0));
        expect(rect.bottom, lessThanOrEqualTo(800));
      }
      await tester.tap(
        find.byKey(const ValueKey('schedule-details-more-actions')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Add to calendar'), findsOneWidget);
      expect(find.text('Set alarm'), findsOneWidget);
      await tester.ensureVisible(find.text('Delete shift'));
      final deleteRect = tester.getRect(find.text('Delete shift'));
      expect(deleteRect.left, greaterThanOrEqualTo(0));
      expect(deleteRect.right, lessThanOrEqualTo(360));
      expect(deleteRect.bottom, lessThanOrEqualTo(800));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('future shift cannot be marked finished before its start', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final repository = ScheduleRepository(database);
    final tomorrow = CivilDate.fromDateTime(
      DateTime.now().add(const Duration(days: 1)),
    );
    final shift = ScheduleItem(
      id: 'synthetic-future-shift-completion',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.shift,
      title: 'Synthetic future shift',
      startDate: tomorrow,
      timeZoneId: 'America/Barbados',
      intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 600)],
    );
    await repository.save(shift);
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
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: TextButton(
                onPressed: () => showScheduleDetails(context, ref, shift),
                child: const Text('Open future shift'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open future shift'));
    await tester.pumpAndSettle();

    expect(find.text('Upcoming'), findsOneWidget);
    expect(find.text('Mark complete'), findsNothing);
    expect(find.text('Start shift'), findsOneWidget);
    expect(find.byKey(const ValueKey('work-session-start')), findsOneWidget);
    await _scrollToDetailActions(tester);
    expect(find.text('Edit'), findsOneWidget);
    expect(find.text('Finish shift'), findsNothing);
    expect(
      find.byKey(const ValueKey('schedule-details-fixed-finish')),
      findsNothing,
    );
    await _openDetailMoreActions(tester);
    final overtimeTile = find.ancestor(
      of: find.text('Add overtime hours'),
      matching: find.byType(ListTile),
    );
    expect(overtimeTile, findsOneWidget);
    expect(tester.widget<ListTile>(overtimeTile).enabled, isFalse);
    expect((await repository.getItems()).single.isCompleted, isFalse);
  });

  testWidgets('main event actions remain reachable after long shift details', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final now = DateTime.now();
    final startMinute = (now.hour * 60 + now.minute - 30).clamp(0, 1438);
    final shift = ScheduleItem(
      id: 'synthetic-long-shift-details',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.shift,
      title: 'Synthetic ramp shift',
      startDate: CivilDate.fromDateTime(now),
      timeZoneId: 'America/Halifax',
      intervals: [
        EventInterval.sameDay(
          startMinute: startMinute,
          endMinute: (startMinute + 60).clamp(startMinute + 1, 1439),
        ),
      ],
      employerName: 'Synthetic airline handling',
      departmentName: 'Synthetic ramp operations',
      jobRole: 'Synthetic ground operative',
      reportingInstruction: ' '.padRight(220, 'Report at synthetic station. '),
      notes: ' '.padRight(220, 'Synthetic operational notes. '),
      supervisorName: 'Synthetic supervisor',
      supervisorPhone: '+10000000000',
      contactName: 'Synthetic desk',
      contactPhone: '+10000000001',
      code: 'SYN',
      codeMeaning: 'Synthetic roster description',
    );
    await ScheduleRepository(database).save(shift);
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
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: TextButton(
                onPressed: () => showScheduleDetails(context, ref, shift),
                child: const Text('Open populated shift'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open populated shift'));
    await tester.pumpAndSettle();
    await _scrollToDetailActions(tester);

    expect(find.textContaining('Synthetic roster description'), findsOneWidget);
    expect(
      find.textContaining('Opens a draft for you to review and save.'),
      findsNothing,
    );
    expect(find.textContaining('Opens a one-time alarm draft'), findsNothing);
    final start = tester.getRect(
      find.byKey(const ValueKey('work-session-start')),
    );
    expect(start.top, greaterThanOrEqualTo(0));
    expect(start.bottom, lessThanOrEqualTo(800));
    final moreAction = find.byKey(
      const ValueKey('schedule-details-more-actions'),
    );
    await tester.ensureVisible(moreAction);
    await tester.pumpAndSettle();
    final more = tester.getRect(moreAction);
    expect(more.top, greaterThanOrEqualTo(0));
    expect(more.bottom, lessThanOrEqualTo(800));
    await tester.tap(
      find.byKey(const ValueKey('schedule-details-more-actions')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Finish shift'), findsOneWidget);
    expect(find.text('Delete shift'), findsOneWidget);
  });

  testWidgets('work details show the saved department and job role', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final work = ScheduleItem(
      id: 'synthetic-work-details',
      kind: ScheduleKind.work,
      title: 'Synthetic ramp duty',
      startDate: CivilDate(2026, 11, 14),
      intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 1020)],
      departmentName: 'Synthetic ramp operations',
      jobRole: 'Ramp agent',
      location: 'BGI - Example Employer Ramp Airport Operations',
      notes: 'Roster issued November 17, 2026 by Example Employer Operations',
    );
    await ScheduleRepository(database).save(work);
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
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.75)),
            child: child!,
          ),
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: TextButton(
                onPressed: () => showScheduleDetails(context, ref, work),
                child: const Text('Open work details'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open work details'));
    await tester.pumpAndSettle();

    final departmentAndRole = find.text(
      'Synthetic ramp operations · Ramp agent',
    );
    expect(departmentAndRole, findsOneWidget);
    expect(tester.widget<Text>(departmentAndRole).overflow, isNull);
    final locationAndNotes = find.text(
      'BGI - Example Employer Ramp Airport Operations · Roster issued November 17, 2026 by Example Employer Operations',
    );
    expect(locationAndNotes, findsOneWidget);
    expect(tester.widget<Text>(locationAndNotes).overflow, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a deadline can be marked complete from its details', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final repository = ScheduleRepository(database);
    final assignment = ScheduleItem(
      id: 'synthetic-completable-assignment',
      kind: ScheduleKind.deadline,
      deadlineType: DeadlineType.assignment,
      title: 'Synthetic assignment completion check',
      startDate: CivilDate(2026, 11, 12),
      intervals: const [],
      code: 'CS 101',
    );
    await repository.save(assignment);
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
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () =>
                      showScheduleDetails(context, ref, assignment),
                  child: const Text('Open assignment details'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open assignment details'));
    await tester.pumpAndSettle();

    expect(find.text('Not completed'), findsOneWidget);
    expect(find.text('Course code: CS 101'), findsOneWidget);
    await tester.tap(find.text('Complete'));
    await tester.pumpAndSettle();

    final saved = (await repository.getItems()).single;
    expect(saved.id, assignment.id);
    expect(saved.isCompleted, isTrue);
  });

  testWidgets('finishing an overtime duty does not ask overtime again', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final repository = ScheduleRepository(database);
    final yesterday = CivilDate.fromDateTime(
      DateTime.now().subtract(const Duration(days: 1)),
    );
    final overtime = ScheduleItem(
      id: 'synthetic-overtime-completion',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.overtime,
      title: 'Synthetic overtime shift',
      startDate: yesterday,
      intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 600)],
    );
    await repository.save(overtime);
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
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: TextButton(
                onPressed: () => showScheduleDetails(context, ref, overtime),
                child: const Text('Open overtime details'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open overtime details'));
    await tester.pumpAndSettle();

    expect(find.text('Not completed'), findsOneWidget);
    await _tapDetailAction(tester, 'Finish shift');
    expect(find.text('Finish this duty?'), findsNothing);

    final saved = (await repository.getItems()).single;
    expect(saved.isCompleted, isTrue);
    expect(saved.workCategory, WorkCategory.overtime);
    expect(saved.intervals, overtime.intervals);
    expect(saved.actualIntervals, isNull);

    await tester.tap(find.text('Open overtime details'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Actual finish:'), findsNothing);
    await _tapDetailAction(tester, 'Undo');
    final cleared = (await repository.getItems()).single;
    expect(cleared.isCompleted, isFalse);
    expect(cleared.actualIntervals, isNull);
  });

  testWidgets(
    'finishing a shift preserves logged overtime without asking again',
    (tester) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      final repository = ScheduleRepository(database);
      final shift = ScheduleItem(
        id: 'synthetic-overtime-finish-time',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.shift,
        title: 'Synthetic scheduled shift',
        startDate: CivilDate.fromDateTime(
          DateTime.now().subtract(const Duration(days: 1)),
        ),
        intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 600)],
      );
      await repository.save(shift);
      await WorkOvertimeRepository(database)
          .setForOccurrence(shift, shift.startDate, 90);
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
            home: Consumer(
              builder: (context, ref, _) => Scaffold(
                body: TextButton(
                  onPressed: () => showScheduleDetails(context, ref, shift),
                  child: const Text('Open scheduled shift'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open scheduled shift'));
      await tester.pumpAndSettle();
      await _tapDetailAction(tester, 'Finish shift');
      expect(find.text('Shift wrap-up'), findsNothing);
      expect(
        find.text('Did you work extra hours on this shift?'),
        findsNothing,
      );

      final saved = (await repository.getItems()).single;
      expect(saved.isCompleted, isTrue);
      expect(saved.intervals.single.endMinute, 600);
      expect(saved.actualIntervals, isNull);
      final adjustment = await WorkOvertimeRepository(database)
          .getForOccurrence(saved.id, saved.startDate);
      expect(adjustment?.isCompleted, isTrue);
      expect(adjustment?.minutes, 90);
      expect(adjustment?.completedAt, isNotNull);
      await tester.tap(find.text('Open scheduled shift'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Finished at'), findsOneWidget);
    },
  );

  testWidgets('recurring shift completion applies only to its date', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final repository = ScheduleRepository(database);
    final pastDate = CivilDate.fromDateTime(
      DateTime.now().subtract(const Duration(days: 1)),
    );
    final nextDate = pastDate.addDays(7);
    final shift = ScheduleItem(
      id: 'synthetic-recurring-shift-completion',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.shift,
      title: 'Synthetic weekly shift',
      startDate: pastDate,
      intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 600)],
      recurrence: WeeklyRecurrence(
        weekdays: {pastDate.weekday},
        until: nextDate,
      ),
    );
    await repository.save(shift);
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
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: TextButton(
                onPressed: () => showScheduleDetails(
                  context,
                  ref,
                  shift,
                  occurrenceDate: pastDate,
                ),
                child: const Text('Open recurring shift'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open recurring shift'));
    await tester.pumpAndSettle();
    expect(find.text('Past'), findsOneWidget);
    final complete = find.widgetWithText(FilledButton, 'Mark complete');
    expect(complete.hitTestable(), findsOneWidget);
    await tester.tap(complete);
    await tester.tap(complete);
    await tester.pumpAndSettle();
    expect(await WorkSessionRepository(database).getAll(), isEmpty);
    expect((await repository.getItems()).single.actualIntervals, isNull);
    expect(find.text('Shift wrap-up'), findsNothing);

    expect((await repository.getItems()).single.isCompleted, isFalse);
    final overtime = WorkOvertimeRepository(database);
    final completed = await overtime.getForOccurrence(shift.id, pastDate);
    expect(completed?.isCompleted, isTrue);
    expect(completed?.minutes, 0);
    expect(await overtime.getForOccurrence(shift.id, nextDate), isNull);

    await tester.tap(find.text('Open recurring shift'));
    await tester.pumpAndSettle();
    expect(find.text('Completed'), findsOneWidget);
    await _tapDetailAction(tester, 'Undo');
    expect(await overtime.getForOccurrence(shift.id, pastDate), isNull);
  });

  testWidgets(
    'early completion marker shows previous time without rewriting history',
    (tester) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      const date = CivilDate(2034, 2, 3);
      final shift = ScheduleItem(
        id: 'review-old-marker',
        kind: ScheduleKind.work,
        title: 'Workshop',
        startDate: date,
        timeZoneId: 'UTC',
        intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 720)],
      );
      await ScheduleRepository(database).save(shift);
      final overtime = WorkOvertimeRepository(database);
      final marker = DateTime.utc(2034, 2, 3, 8);
      final prior = DateTime.utc(2034, 2, 3, 12);
      await database.transaction(
        () => overtime.completeOccurrenceInTransaction(
          shift,
          date,
          completedAt: marker,
        ),
      );
      final audit = WorkFinishTimeCorrection(
        id: 'review-old-entry',
        shiftItemId: shift.id,
        occurrenceDate: date,
        previousCompletedAt: prior,
        correctedCompletedAt: marker,
        correctedAt: DateTime.utc(2034, 2, 4),
      );
      await overtime.replaceFinishTimeCorrections([audit]);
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
            home: Consumer(
              builder: (context, ref, _) => Scaffold(
                body: TextButton(
                  onPressed: () => showScheduleDetails(context, ref, shift),
                  child: const Text('Open workshop'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open workshop'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Completed without tracking'), findsOneWidget);
      expect(find.textContaining('before the scheduled start'), findsOneWidget);
      expect(find.textContaining('Previous time'), findsOneWidget);
      expect(find.text('Estimated'), findsOneWidget);
      expect(find.text('Actual'), findsNothing);
      final hours = find.byKey(const ValueKey('open-work-hours'));
      await tester.ensureVisible(hours);
      await tester.pumpAndSettle();
      await tester.tap(hours);
      await tester.pumpAndSettle();
      expect(find.text('Estimated hours worked'), findsOneWidget);
      expect(find.text('Total actual hours worked'), findsNothing);
      expect(find.text('3h'), findsWidgets);
      expect(
        (await overtime.getForOccurrence(shift.id, date))?.completedAt,
        marker,
      );
      expect(await overtime.getFinishTimeCorrections(), [audit]);
      expect(await WorkSessionRepository(database).getAll(), isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('completed shift offers a way to correct its finish time', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final repository = ScheduleRepository(database);
    final date = CivilDate.fromDateTime(
      DateTime.now().subtract(const Duration(days: 1)),
    );
    final shift = ScheduleItem(
      id: 'synthetic-correctable-finish',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.shift,
      title: 'Synthetic shift',
      startDate: date,
      intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 1020)],
    );
    await repository.save(shift);
    await WorkOvertimeRepository(database).completeOccurrence(shift, date);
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
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: TextButton(
                onPressed: () => showScheduleDetails(context, ref, shift),
                child: const Text('Open correctable shift'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open correctable shift'));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('schedule-details-edit')), findsOneWidget);
    expect(find.text('Edit'), findsOneWidget);
    expect(find.text('Correct finish time'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('schedule-details-edit')));
    await tester.pumpAndSettle();
    expect(find.text('Edit shift'), findsOneWidget);
    expect(find.text('Edit finish time'), findsOneWidget);
    await tester.tap(find.text('Edit finish time'));
    await tester.pumpAndSettle();
    expect(find.byType(DatePickerDialog), findsOneWidget);
    expect(find.byTooltip('Edit finish time'), findsNothing);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.byType(TimePickerDialog), findsOneWidget);
    expect(find.byType(TextField), findsNWidgets(2));
    await tester.enterText(find.byType(TextField).first, '8');
    await tester.enterText(find.byType(TextField).last, '15');
    if (find.text('AM').evaluate().isNotEmpty) {
      await tester.tap(find.text('AM'));
    }
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    final updated = await WorkOvertimeRepository(database)
        .getForOccurrence(shift.id, date);
    expect(updated?.completedAt, isNotNull);
    expect(updated!.completedAt!.toLocal().hour, 8);
    expect(updated.completedAt!.toLocal().minute, 15);
    expect(tester.takeException(), isNull);
  });

  testWidgets('completed shift edits actual start without changing roster', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final repository = ScheduleRepository(database);
    final localDay = DateTime.now().subtract(const Duration(days: 1));
    final date = CivilDate.fromDateTime(localDay);
    final start = DateTime(date.year, date.month, date.day, 9).toUtc();
    final finish = DateTime(date.year, date.month, date.day, 17).toUtc();
    final shift = ScheduleItem(
      id: 'synthetic-edit-actual-start',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.shift,
      title: 'Synthetic corrected shift',
      startDate: date,
      intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 1020)],
    );
    await repository.save(shift);
    final sessions = WorkSessionRepository(database);
    final session = await sessions.startScheduled(
      shift,
      date,
      startedAt: start,
    );
    await sessions.finishScheduledOccurrence(shift, date, finishedAt: finish);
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
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: TextButton(
                onPressed: () => showScheduleDetails(context, ref, shift),
                child: const Text('Open corrected shift'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open corrected shift'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('schedule-details-edit')));
    await tester.pumpAndSettle();
    expect(find.text('Edit start time'), findsOneWidget);
    await tester.tap(find.text('Edit start time'));
    await tester.pumpAndSettle();
    expect(find.byType(DatePickerDialog), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.byType(TimePickerDialog), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, '8');
    await tester.enterText(find.byType(TextField).last, '15');
    if (find.text('AM').evaluate().isNotEmpty) {
      await tester.tap(find.text('AM'));
    }
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    final saved = await sessions.getById(session.id);
    expect(saved?.startedAt.toLocal().hour, 8);
    expect(saved?.startedAt.toLocal().minute, 15);
    expect(saved?.intervals.single.endedAt, finish);
    expect(
      saved?.workedDurationAt(finish),
      const Duration(hours: 8, minutes: 45),
    );
    expect((await repository.getItems()).single.intervals, shift.intervals);
    expect(tester.takeException(), isNull);
  });

  testWidgets('shift completion waits for its widget snapshot write', (
    tester,
  ) async {
    const snapshotChannel = MethodChannel('app.shiftstudy/widget_snapshot');
    final writeStarted = Completer<void>();
    final finishSnapshotWrite = Completer<bool>();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(snapshotChannel, (call) async {
          expect(call.method, 'saveSnapshot');
          final snapshot = call.arguments as String;
          expect(snapshot, contains('"id":"synthetic-widget-finish"'));
          expect(snapshot, contains('"deviceTimeZoneId":"UTC"'));
          expect(snapshot, contains('"isCompleted":true'));
          if (!writeStarted.isCompleted) writeStarted.complete();
          return finishSnapshotWrite.future;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(snapshotChannel, null),
    );
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final repository = ScheduleRepository(database);
    final shift = ScheduleItem(
      id: 'synthetic-widget-finish',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.shift,
      title: 'Synthetic widget finish',
      startDate: CivilDate.fromDateTime(DateTime.now()),
      intervals: [EventInterval.sameDay(startMinute: 0, endMinute: 1439)],
    );
    await repository.save(shift);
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
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: TextButton(
                onPressed: () => showScheduleDetails(context, ref, shift),
                child: const Text('Open widget finish shift'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open widget finish shift'));
    await tester.pumpAndSettle();
    await _tapDetailAction(tester, 'Finish shift');

    expect(writeStarted.isCompleted, isTrue);
    expect((await repository.getItems()).single.isCompleted, isTrue);
    expect(find.text('Synthetic widget finish'), findsOneWidget);
    finishSnapshotWrite.complete(true);
    await tester.pumpAndSettle();
    expect(find.text('Shift detail'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a recurring daylight-saving gap explains safe next actions', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final gapDate = CivilDate(2026, 3, 8);
    final weeklyClass = ScheduleItem(
      id: 'synthetic-spring-gap-class',
      kind: ScheduleKind.classSession,
      title: 'Synthetic Sunday class',
      startDate: CivilDate(2026, 3, 1),
      timeZoneId: 'America/New_York',
      intervals: [EventInterval.sameDay(startMinute: 150, endMinute: 210)],
      recurrence: WeeklyRecurrence(
        weekdays: {DateTime.sunday},
        until: CivilDate(2026, 3, 15),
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
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => showScheduleDetails(
                    context,
                    ref,
                    weeklyClass,
                    occurrenceDate: gapDate,
                  ),
                  child: const Text('Open gap occurrence'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open gap occurrence'));
    await tester.pumpAndSettle();

    expect(find.text('Time needs review'), findsOneWidget);
    expect(
      find.text(
        'Part 1: the start time falls in a daylight-saving clock gap on this date.',
      ),
      findsOneWidget,
    );
    expect(
      find.text(
        'Change the series time for every week, or skip this date to leave the other occurrences unchanged.',
      ),
      findsOneWidget,
    );
    expect(find.text('Edit series'), findsOneWidget);

    await _scrollToDetailActions(tester);
    await tester.ensureVisible(find.text('Skip this occurrence'));
    await tester.tap(find.text('Skip this occurrence'));
    await tester.pumpAndSettle();
    expect(
      (await container.read(scheduleRepositoryProvider).getItems())
          .single
          .recurrence!
          .exceptionDates,
      {gapDate},
    );
  });

  testWidgets('legacy event details call out the missing time zone', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final legacy = ScheduleItem(
      id: 'legacy-zone-details',
      kind: ScheduleKind.work,
      title: 'Legacy shift',
      startDate: CivilDate(2026, 11, 5),
      intervals: [EventInterval.sameDay(startMinute: 480, endMinute: 960)],
      supervisorName: 'Synthetic supervisor',
      supervisorPhone: '+1 246 555 0100',
      contactName: 'Synthetic operations desk',
      contactPhone: '+1 246 555 0101',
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
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => showScheduleDetails(context, ref, legacy),
                  child: const Text('Open legacy details'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open legacy details'));
    await tester.pumpAndSettle();

    expect(
      find.text('Time zone not saved. Edit this event to review or set one.'),
      findsOneWidget,
    );
    await _scrollToDetailActions(tester);
    expect(find.text('Edit'), findsOneWidget);
    expect(find.text('Synthetic supervisor · +1 246 555 0100'), findsOneWidget);
    expect(
      find.text('Synthetic operations desk · +1 246 555 0101'),
      findsOneWidget,
    );
  });

  testWidgets('open details refresh after the saved item changes', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final repository = ScheduleRepository(database);
    final item = ScheduleItem(
      id: 'synthetic-editable-class',
      kind: ScheduleKind.classSession,
      title: 'Original title',
      startDate: CivilDate(2026, 11, 4),
      intervals: [EventInterval.sameDay(startMinute: 600, endMinute: 660)],
    );
    await repository.save(item);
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
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => showScheduleDetails(context, ref, item),
                  child: const Text('Open details'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open details'));
    await tester.pumpAndSettle();
    expect(find.text('Original title'), findsOneWidget);

    await repository.save(
      ScheduleItem(
        id: item.id,
        kind: item.kind,
        title: 'Updated title',
        startDate: item.startDate,
        intervals: item.intervals,
      ),
    );
    container.invalidate(scheduleItemsProvider);
    await tester.pumpAndSettle();

    expect(find.text('Updated title'), findsOneWidget);
    expect(find.text('Original title'), findsNothing);
  });

  testWidgets('moved one-time event details use the saved date', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final repository = ScheduleRepository(database);
    const oldDate = CivilDate(2026, 11, 6);
    const newDate = CivilDate(2026, 11, 7);
    final item = ScheduleItem(
      id: 'synthetic-moved-event',
      kind: ScheduleKind.work,
      title: 'Synthetic moved shift',
      startDate: oldDate,
      intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 1020)],
    );
    await repository.save(item);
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
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => showScheduleDetails(
                    context,
                    ref,
                    item,
                    occurrenceDate: oldDate,
                    clock: () => DateTime(2026, 11, 8),
                  ),
                  child: const Text('Open moved event'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open moved event'));
    await tester.pumpAndSettle();

    final localizations = MaterialLocalizations.of(
      tester.element(find.text('Synthetic moved shift')),
    );
    expect(
      find.text(localizations.formatMediumDate(oldDate.toDateTime())),
      findsOneWidget,
    );

    await repository.save(
      ScheduleItem(
        id: item.id,
        kind: item.kind,
        title: item.title,
        startDate: newDate,
        intervals: item.intervals,
      ),
    );
    container.invalidate(scheduleItemsProvider);
    await tester.pumpAndSettle();

    expect(
      find.text(localizations.formatMediumDate(newDate.toDateTime())),
      findsOneWidget,
    );
    expect(
      find.text(localizations.formatMediumDate(oldDate.toDateTime())),
      findsNothing,
    );
  });

  testWidgets('a recurring occurrence can be skipped and restored', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final repository = ScheduleRepository(database);
    final skippedDate = CivilDate(2026, 11, 11); // Wednesday
    var occurrenceDate = skippedDate;
    var item = ScheduleItem(
      id: 'synthetic-weekly-class',
      kind: ScheduleKind.classSession,
      title: 'Synthetic lecture',
      startDate: CivilDate(2026, 11, 4),
      intervals: [EventInterval.sameDay(startMinute: 600, endMinute: 660)],
      recurrence: WeeklyRecurrence(
        weekdays: {DateTime.wednesday},
        until: CivilDate(2026, 11, 30),
      ),
    );
    await repository.save(item);
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
      ],
    );
    addTearDown(container.dispose);

    Widget harness() => UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: Consumer(
          builder: (context, ref, _) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => showScheduleDetails(
                  context,
                  ref,
                  item,
                  occurrenceDate: occurrenceDate,
                ),
                child: const Text('Open occurrence'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.pumpWidget(harness());
    await tester.tap(find.text('Open occurrence'));
    await tester.pumpAndSettle();
    await _scrollToDetailActions(tester);
    await tester.tap(find.text('Skip this occurrence'));
    await tester.pumpAndSettle();

    item = (await repository.getItems()).single;
    expect(item.recurrence!.exceptionDates, {skippedDate});
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    // A canceled date is no longer in the agenda; restore it from another
    // occurrence's series details, where the exception history is visible.
    occurrenceDate = CivilDate(2026, 11, 18);
    await tester.pumpWidget(harness());
    await tester.tap(find.text('Open occurrence'));
    await tester.pumpAndSettle();
    final canceledLabel = MaterialLocalizations.of(
      tester.element(find.text('Synthetic lecture')),
    ).formatShortDate(DateTime(2026, 11, 11));
    final restoreAction = find.text('Restore $canceledLabel');
    await tester.ensureVisible(restoreAction);
    await tester.tap(restoreAction);
    await tester.pumpAndSettle();
    expect(
      (await repository.getItems()).single.recurrence!.exceptionDates,
      isEmpty,
    );
  });
}

Future<void> _tapDetailAction(WidgetTester tester, String label) async {
  await _scrollToDetailActions(tester);
  if (label == 'Undo' ||
      label == 'Delete' ||
      label == 'Add overtime hours' ||
      label == 'Edit overtime hours' ||
      ((label == 'Finish shift' || label == 'Finish call-out') &&
          find.text(label).evaluate().isEmpty)) {
    await _openDetailMoreActions(tester);
  }
  final action = find.text(switch (label) {
    'Undo' => 'Undo completion',
    'Delete' => 'Delete shift',
    _ => label,
  });
  await tester.ensureVisible(action);
  await tester.pumpAndSettle();
  await tester.tap(action);
  await tester.pumpAndSettle();
}

Future<void> _openDetailMoreActions(WidgetTester tester) async {
  final moreAction = find.byKey(
    const ValueKey('schedule-details-more-actions'),
  );
  // The action card's LayoutBuilder runs only once the sliver is in range.
  if (moreAction.evaluate().isEmpty) await _scrollToDetailActions(tester);
  await tester.ensureVisible(moreAction);
  await tester.pumpAndSettle();
  await tester.tap(moreAction);
  await tester.pumpAndSettle();
}

Future<void> _scrollToDetailActions(WidgetTester tester) async {
  final actionCard = find.byKey(const ValueKey('schedule-details-actions'));
  if (actionCard.evaluate().isEmpty) {
    final scrollable = tester.state<ScrollableState>(
      find.byType(Scrollable).first,
    );
    scrollable.position.jumpTo(scrollable.position.maxScrollExtent);
    await tester.pumpAndSettle();
  }
  expect(actionCard, findsOneWidget);
  await tester.ensureVisible(actionCard);
  await tester.pumpAndSettle();
}
