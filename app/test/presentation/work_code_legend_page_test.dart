import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/application/dependencies.dart';
import 'package:shift_study/data/preferences_repository.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/domain/planner_personalization.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/domain/supervisor_profile.dart';
import 'package:shift_study/domain/work_code_legend.dart';
import 'package:shift_study/domain/work_directory_preferences.dart';
import 'package:shift_study/domain/work_occurrence_coworkers.dart';
import 'package:shift_study/domain/work_overtime.dart';
import 'package:shift_study/presentation/screens/work_code_legend_page.dart';

Future<void> _selectCodeSearchScope(WidgetTester tester, String scope) async {
  await tester.tap(find.byKey(const ValueKey('work-code-search-scope')));
  await tester.pumpAndSettle();
  await tester.tap(find.text(scope).last);
  await tester.pumpAndSettle();
}

String _localizedTimeRange(
  WidgetTester tester,
  int startMinute,
  int endMinute,
) {
  final context = tester.element(find.byType(WorkCodeLegendPage));
  final localizations = MaterialLocalizations.of(context);
  final use24Hour = MediaQuery.alwaysUse24HourFormatOf(context);
  String format(int minute) => localizations.formatTimeOfDay(
    TimeOfDay(hour: minute ~/ 60, minute: minute % 60),
    alwaysUse24HourFormat: use24Hour,
  );
  return '${format(startMinute)} – ${format(endMinute)}';
}

String _localizedMediumDate(WidgetTester tester, DateTime date) =>
    MaterialLocalizations.of(tester.element(find.byType(WorkCodeLegendPage)))
        .formatMediumDate(date);

void main() {
  testWidgets('import review rejects a timed code without working times', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showDialog<WorkCodeLegend>(
                  context: context,
                  builder: (_) => const WorkCodeLegendEditorDialog(
                    persistOnSave: false,
                    suggestion: WorkCodeLegend(
                      id: 'synthetic-training-code',
                      code: 'GT',
                      assignmentDetails: 'Training',
                      effectiveStartDate: CivilDate(2026, 12, 16),
                      effectiveEndDate: CivilDate(2026, 12, 31),
                    ),
                  ),
                ),
                child: const Text('Review synthetic code'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Review synthetic code'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use in import'));
    await tester.pumpAndSettle();
    expect(find.text('Review shift code'), findsOneWidget);
    expect(find.text('Add working times.'), findsOneWidget);
  });

  testWidgets('saved code separates ambiguous legacy windows from current details', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(overrides: [
      scheduleDatabaseProvider.overrideWith((ref) {
        ref.onDispose(database.close);
        return database;
      }),
    ]);
    addTearDown(container.dispose);
    await container.read(preferencesRepositoryProvider).set24HourTime(true);
    await container.read(workCodeLegendRepositoryProvider).save(
      const WorkCodeLegend(
        id: 'legacy-split',
        employer: 'Test',
        code: 'AL',
        assignmentDetails: 'Split shift',
      ),
    );
    final repo = container.read(scheduleRepositoryProvider);
    for (final start in [360, 780]) {
      await repo.save(ScheduleItem(
        id: 'legacy-$start',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.shift,
        title: 'Historical shift',
        employerName: 'Test',
        code: 'AL',
        codeMeaning: 'Previous assignment',
        startDate: const CivilDate(2026, 11, 9),
        intervals: [EventInterval.sameDay(startMinute: start, endMinute: start + 180)],
      ));
    }
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: WorkCodeLegendPage()),
    ));
    await tester.pumpAndSettle();
    await _selectCodeSearchScope(tester, 'Details');
    await tester.enterText(find.byType(TextField).first, '16:00');
    await tester.pumpAndSettle();
    expect(find.text('No matching codes. Try another search.'), findsOneWidget);
    await tester.tap(find.byTooltip('Clear search'));
    await tester.pumpAndSettle();
    expect(find.text('Split shift'), findsOneWidget);
    expect(find.text('Previous assignment'), findsNothing);
    expect(find.textContaining('Saved time windows'), findsNothing);
    await tester.tap(find.text('AL'));
    await tester.pumpAndSettle();
    final dates = MaterialLocalizations.of(tester.element(find.byType(BottomSheet)));
    final savedDate = dates.formatShortDate(DateTime(2026, 11, 9));
    expect(find.text('Assignments on saved shifts'), findsOneWidget);
    expect(find.text('Test · Previous assignment · $savedDate'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text('View roster history'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Roster history'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Separate times from saved shifts'), findsOneWidget);
    expect(find.textContaining(_localizedMediumDate(tester, DateTime(2026, 11, 9))), findsNWidgets(2));
    expect((await repo.getItems()).map((row) => row.codeMeaning), everyElement('Previous assignment'));
  });

  testWidgets('directory orders spaced codes by roster end then start', (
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
    final repository = container.read(workCodeLegendRepositoryProvider);
    for (final (code, start, end, label) in [
      ('PM', 18, 20, 'Earlier end'),
      ('PM', 1, 31, 'Earlier start'),
      ('P M', 2, 31, 'Current assignment'),
    ]) {
      await repository.save(
        WorkCodeLegend(
          id: 'period-$start',
          code: code,
          employer: 'Synthetic employer',
          assignmentDetails: label,
          effectiveStartDate: CivilDate(2026, 12, start),
          effectiveEndDate: CivilDate(2026, 12, end),
          startMinute: 840,
          endMinute: 1200,
        ),
      );
    }
    await container.read(scheduleRepositoryProvider).save(
      ScheduleItem(
        id: 'historical-pm',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.shift,
        title: 'Earlier shift',
        employerName: 'Synthetic employer',
        code: 'PM',
        startDate: const CivilDate(2026, 12, 19),
        intervals: [EventInterval.sameDay(startMinute: 360, endMinute: 540)],
      ),
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: WorkCodeLegendPage()),
      ),
    );
    await tester.pumpAndSettle();
    for (final query in ['pm', 'p M']) {
      await tester.enterText(find.byType(TextField).first, query);
      await tester.pumpAndSettle();
      expect(find.text('PM'), findsOneWidget);
      expect(find.text('Current assignment'), findsWidgets);
      expect(find.textContaining('Earlier end'), findsNothing);
      expect(find.textContaining('Earlier start'), findsNothing);
      expect(find.text('1 observed shift pattern'), findsNothing);
    }
  });

  testWidgets('new roster code hides older patterns in the current directory', (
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
    await container
        .read(workCodeLegendRepositoryProvider)
        .save(
          const WorkCodeLegend(
            id: 'new-va',
            employer: 'Synthetic Employer',
            code: 'VA',
            assignmentDetails: 'Current assignment',
            timeWindows: [
              WorkCodeTimeWindow(startMinute: 840, endMinute: 1200),
            ],
            effectiveStartDate: CivilDate(2026, 12, 16),
            effectiveEndDate: CivilDate(2026, 12, 31),
          ),
        );
    for (final (id, date, start, end, meaning) in [
      (
        'old-va-shift',
        const CivilDate(2026, 12, 3),
        720,
        960,
        'Old assignment',
      ),
      (
        'new-va-shift',
        const CivilDate(2026, 12, 20),
        840,
        1200,
        'Current assignment',
      ),
    ]) {
      await container
          .read(scheduleRepositoryProvider)
          .save(
            ScheduleItem(
              id: id,
              kind: ScheduleKind.work,
              workCategory: WorkCategory.shift,
              title: 'Synthetic shift',
              employerName: 'Synthetic Employer',
              code: 'VA',
              codeMeaning: meaning,
              startDate: date,
              intervals: [
                EventInterval.sameDay(startMinute: start, endMinute: end),
              ],
            ),
          );
    }
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: WorkCodeLegendPage()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('1 observed shift pattern'), findsNothing);
    expect(find.text('Old assignment'), findsNothing);
    expect(find.text('Current assignment'), findsWidgets);
    await tester.tap(find.text('VA'));
    await tester.pumpAndSettle();
    final sheet = find.byType(BottomSheet);
    expect(
      find.descendant(
        of: sheet,
        matching: find.textContaining(_localizedTimeRange(tester, 840, 1200)),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: sheet,
        matching: find.textContaining(
          _localizedMediumDate(tester, DateTime(2026, 12, 20)),
        ),
      ),
      findsNothing,
    );
  });

  testWidgets('same-period roster revision keeps old hours only on the shift', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [scheduleDatabaseProvider.overrideWithValue(database)],
    );
    addTearDown(database.close);
    addTearDown(container.dispose);
    final schedule = container.read(scheduleRepositoryProvider);
    final original = ScheduleItem(
      id: 'retained-a1',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.shift,
      title: 'Synthetic shift',
      employerName: 'Example',
      code: 'A1',
      codeMeaning: 'Original assignment',
      startDate: const CivilDate(2026, 12, 18),
      intervals: [
        EventInterval.sameDay(startMinute: 360, endMinute: 540),
        EventInterval.sameDay(startMinute: 720, endMinute: 960),
      ],
    );
    await schedule.save(original);
    await schedule.applyRosterImport(
      eventItems: const [],
      coworkerUpdates: const [],
      replaceExisting: false,
      codeDefinitions: const [
        WorkCodeLegend(
          id: 'revised-a1',
          employer: 'Example',
          code: 'A1',
          assignmentDetails: 'Revised assignment',
          effectiveStartDate: CivilDate(2026, 12, 16),
          effectiveEndDate: CivilDate(2026, 12, 31),
          timeWindows: [
            WorkCodeTimeWindow(startMinute: 360, endMinute: 540),
            WorkCodeTimeWindow(startMinute: 780, endMinute: 1020),
          ],
        ),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: WorkCodeLegendPage()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('1 saved pattern'), findsNothing);
    expect(find.textContaining(_localizedTimeRange(tester, 360, 540)), findsWidgets);
    expect(find.textContaining(_localizedTimeRange(tester, 780, 1020)), findsWidgets);
    expect(find.textContaining(_localizedTimeRange(tester, 720, 960)), findsNothing);
    final historical = (await schedule.getItems()).single;
    expect(historical.id, original.id);
    expect(historical.intervals, original.intervals);
    expect(historical.codeMeaning, original.codeMeaning);
  });

  testWidgets('directory labels and visibility apply to the saved view', (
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
    await container
        .read(preferencesRepositoryProvider)
        .setWorkDirectory(
          WorkDirectoryPreferences.defaults
              .update(WorkDirectorySectionId.codes, label: 'Patterns')
              .update(WorkDirectorySectionId.supervisors, enabled: false),
        );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: WorkCodeLegendPage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Patterns'), findsOneWidget);
    expect(find.text('Supervisors'), findsNothing);
    expect(find.text('Coworkers'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('legend separates searchable codes from supervisor contacts', (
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
        child: const MaterialApp(home: WorkCodeLegendPage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Work directory'), findsOneWidget);
    expect(find.text('Codes'), findsOneWidget);
    expect(find.text('Supervisors'), findsOneWidget);
    expect(find.text('Coworkers'), findsOneWidget);
    expect(find.text('Search by code prefix'), findsOneWidget);
    expect(
      find.text('Matches the beginning of a code, ignoring case.'),
      findsOneWidget,
    );
    expect(find.text('No shift codes yet'), findsOneWidget);
    expect(
      find.text(
        'Add a shift code to save typical shift times and optional work details.',
      ),
      findsOneWidget,
    );
    expect(
      find.textContaining(RegExp('flight|airline|duty', caseSensitive: false)),
      findsNothing,
    );

    await tester.tap(find.text('Coworkers'));
    await tester.pumpAndSettle();

    expect(find.text('No coworker assignments yet'), findsOneWidget);
    expect(find.text('Search coworkers'), findsOneWidget);
  });

  testWidgets(
    'supervisor search stays within its section and clear restores all',
    (tester) async {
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
      final supervisors = container.read(supervisorRepositoryProvider);
      await supervisors.save(
        const SupervisorProfile(
          id: 'synthetic-search-supervisor-lee',
          name: 'Synthetic Lee',
          type: SupervisorType.permanent,
          phone: '5550101',
          notes: 'Synthetic ramp lead',
        ),
      );
      await supervisors.save(
        const SupervisorProfile(
          id: 'synthetic-search-supervisor-kim',
          name: 'Synthetic Kim',
          type: SupervisorType.acting,
          phone: '5550102',
          notes: 'Synthetic evening lead',
        ),
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: WorkCodeLegendPage()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Supervisors'));
      await tester.pumpAndSettle();

      final search = find.byType(TextField).first;
      await tester.enterText(search, 'sYnThEtIc lEe');
      await tester.pumpAndSettle();
      expect(find.text('Synthetic Lee'), findsOneWidget);
      expect(find.text('Synthetic Kim'), findsNothing);

      await tester.enterText(search, '5550102');
      await tester.pumpAndSettle();
      expect(find.text('Synthetic Kim'), findsOneWidget);
      expect(find.text('Synthetic Lee'), findsNothing);

      await tester.tap(find.byTooltip('Clear search'));
      await tester.pumpAndSettle();
      expect(find.text('Synthetic Kim'), findsOneWidget);
      expect(find.text('Synthetic Lee'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('shift-code search does not match code descriptions by default', (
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

    final repository = container.read(workCodeLegendRepositoryProvider);
    await repository.save(
      const WorkCodeLegend(
        id: 'synthetic-code-pm',
        code: 'PM',
        assignmentDetails: 'Afternoon block',
        startMinute: 360,
        endMinute: 540,
      ),
    );
    await repository.save(
      const WorkCodeLegend(
        id: 'synthetic-code-pm2',
        code: 'PM2',
        assignmentDetails: 'Late block',
      ),
    );
    await repository.save(
      const WorkCodeLegend(
        id: 'synthetic-code-xpm',
        code: 'XPM',
        assignmentDetails: 'Unrelated prefixed code',
      ),
    );
    await repository.save(
      const WorkCodeLegend(
        id: 'synthetic-code-tr',
        code: 'TR',
        assignmentDetails: 'General PM cover',
        effectiveStartDate: CivilDate(2026, 11, 1),
      ),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: WorkCodeLegendPage()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'pM');
    await tester.pumpAndSettle();

    expect(
      find.descendant(of: find.byType(Card), matching: find.text('PM')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: find.byType(Card), matching: find.text('PM2')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: find.byType(Card), matching: find.text('XPM')),
      findsNothing,
      reason:
          'A partial code query should match code prefixes, not substrings.',
    );
    expect(
      find.descendant(of: find.byType(Card), matching: find.text('TR')),
      findsNothing,
    );

    await tester.tap(find.byKey(const ValueKey('work-code-search-scope')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Details').last);
    await tester.pumpAndSettle();
    expect(
      find.text('Company, assignment, times or reference IDs. Dates excluded.'),
      findsOneWidget,
    );

    await tester.enterText(
      find.byKey(const ValueKey('work-code-search')),
      '6:00',
    );
    await tester.pumpAndSettle();
    expect(find.text('1 result'), findsOneWidget);
    expect(
      find.descendant(of: find.byType(Card), matching: find.text('PM')),
      findsOneWidget,
      reason: 'Details scope includes typical start times.',
    );
    expect(
      find.descendant(of: find.byType(Card), matching: find.text('PM2')),
      findsNothing,
    );

    await tester.enterText(
      find.byKey(const ValueKey('work-code-search')),
      'PM',
    );
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: find.byType(Card), matching: find.text('TR')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: find.byType(Card), matching: find.text('PM')),
      findsNothing,
    );
    expect(
      find.descendant(of: find.byType(Card), matching: find.text('PM2')),
      findsNothing,
    );

    await tester.enterText(
      find.byKey(const ValueKey('work-code-search')),
      '2026-11-01',
    );
    await tester.pumpAndSettle();
    expect(find.text('0 results'), findsOneWidget);
    expect(
      find.descendant(of: find.byType(Card), matching: find.text('TR')),
      findsNothing,
      reason: 'Effective dates are not searchable details.',
    );
    await tester.enterText(
      find.byKey(const ValueKey('work-code-search')),
      'PM',
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('work-code-search-scope')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Code + details').last);
    await tester.pumpAndSettle();
    expect(
      find.text('Matches code prefixes or details. Dates excluded.'),
      findsOneWidget,
    );

    expect(
      find.descendant(of: find.byType(Card), matching: find.text('PM')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: find.byType(Card), matching: find.text('PM2')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: find.byType(Card), matching: find.text('TR')),
      findsOneWidget,
    );

    await tester.tap(find.byTooltip('Clear search'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: find.byType(Card), matching: find.text('XPM')),
      findsOneWidget,
      reason: 'Clearing restores unfiltered code results in place.',
    );
  });

  testWidgets('directory searches displayed 24-hour times and resets scope', (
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
    await container.read(preferencesRepositoryProvider).set24HourTime(true);
    await container.read(workCodeLegendRepositoryProvider).save(
      const WorkCodeLegend(
        id: 'afternoon-24h',
        code: 'PM',
        assignmentDetails: 'Afternoon',
        startMinute: 870,
        endMinute: 1110,
      ),
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: WorkCodeLegendPage()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('14:30'), findsOneWidget);
    await _selectCodeSearchScope(tester, 'Details');
    await tester.enterText(find.byType(TextField).first, '14:30');
    await tester.pumpAndSettle();
    expect(find.text('PM'), findsOneWidget);
    await tester.tap(find.text('PM'));
    await tester.pumpAndSettle();
    expect(find.text('Shift time'), findsOneWidget);
    expect(find.text('Afternoon block'), findsNothing);
    expect(find.text('Saved definition'), findsNothing);
    Navigator.pop(tester.element(find.byType(BottomSheet)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Coworkers'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Codes'));
    await tester.pumpAndSettle();
    expect(find.text('Search by code prefix'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('switching directory sections clears the previous search', (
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
    final repository = container.read(workCodeLegendRepositoryProvider);
    await repository.save(
      const WorkCodeLegend(id: 'synthetic-search-pm', code: 'PM'),
    );
    await repository.save(
      const WorkCodeLegend(id: 'synthetic-search-pm2', code: 'PM2'),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: WorkCodeLegendPage()),
      ),
    );
    await tester.pumpAndSettle();

    final codeSearch = find.byKey(const ValueKey('work-code-search'));
    await tester.enterText(codeSearch, 'pM2');
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: find.byType(Card), matching: find.text('PM2')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: find.byType(Card), matching: find.text('PM')),
      findsNothing,
    );

    await tester.tap(find.text('Coworkers'));
    await tester.pumpAndSettle();
    expect(find.text('No coworker assignments yet'), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField).first).controller?.text,
      '',
    );

    await tester.tap(find.text('Codes'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: find.byType(Card), matching: find.text('PM')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: find.byType(Card), matching: find.text('PM2')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('supervisor section adds a local contact profile', (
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
        child: const MaterialApp(home: WorkCodeLegendPage()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Supervisors'));
    await tester.pumpAndSettle();
    expect(find.text('No supervisors saved'), findsOneWidget);

    await tester.tap(find.byTooltip('Add supervisor'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Name'),
      'Synthetic Supervisor',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Phone or contact number (optional)'),
      '555-0100',
    );
    await tester.tap(find.text('Save supervisor'));
    await tester.pumpAndSettle();

    expect(find.text('Synthetic Supervisor'), findsOneWidget);
    expect(find.text('555-0100'), findsOneWidget);
    expect(find.text('Permanent supervisors'), findsOneWidget);
  });

  testWidgets('supervisor search hint stays concise at large text size', (
    tester,
  ) async {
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
        child: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.75)),
          child: const MaterialApp(home: WorkCodeLegendPage()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Supervisors'));
    await tester.pumpAndSettle();

    expect(find.text('Search'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('coworkers section groups names with their roster shifts', (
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
    final shift = ScheduleItem(
      id: 'synthetic-coworker-shift',
      kind: ScheduleKind.work,
      title: 'Synthetic morning shift',
      startDate: CivilDate(2026, 11, 18),
      intervals: [EventInterval.sameDay(startMinute: 360, endMinute: 540)],
      workCategory: WorkCategory.shift,
      code: 'A1',
      coworkers: const ['Synthetic coworker', 'Synthetic coworker'],
    );
    await container.read(scheduleRepositoryProvider).save(shift);
    await container.read(workOccurrenceCoworkerRepositoryProvider).restoreItems(
      [
        WorkOccurrenceCoworkers(
          shiftItemId: shift.id,
          occurrenceDate: shift.startDate,
          rosterCode: 'A1',
          coworkers: const ['Synthetic coworker', 'Synthetic coworker'],
        ),
      ],
      replaceExisting: true,
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: WorkCodeLegendPage()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Coworkers'));
    await tester.pumpAndSettle();
    expect(find.text('1 coworker'), findsOneWidget);
    expect(find.text('Synthetic coworker ×2'), findsNothing);
    await tester.tap(find.byType(ExpansionTile).first);
    await tester.pumpAndSettle();
    expect(find.text('Synthetic coworker'), findsOneWidget);
    expect(find.textContaining('Synthetic morning shift'), findsOneWidget);
    expect(find.textContaining('Nov 18'), findsOneWidget);
    expect(find.byTooltip('Add coworker'), findsNothing);
  });

  testWidgets('coworker split periods occupy separate rows on narrow screens', (
    tester,
  ) async {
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
    final shift = ScheduleItem(
      id: 'synthetic-coworker-split',
      kind: ScheduleKind.work,
      title: 'Synthetic split S1',
      startDate: CivilDate(2026, 11, 18),
      intervals: [
        EventInterval.sameDay(startMinute: 360, endMinute: 540),
        EventInterval.sameDay(startMinute: 720, endMinute: 960),
      ],
      workCategory: WorkCategory.shift,
      code: 'S1',
      coworkers: const ['Synthetic Lee'],
    );
    await container.read(scheduleRepositoryProvider).save(shift);
    await container.read(workOccurrenceCoworkerRepositoryProvider).restoreItems(
      [
        WorkOccurrenceCoworkers(
          shiftItemId: shift.id,
          occurrenceDate: shift.startDate,
          rosterCode: 'S1',
          coworkers: const ['Synthetic Lee'],
        ),
      ],
      replaceExisting: true,
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: WorkCodeLegendPage()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Coworkers'));
    await tester.pumpAndSettle();

    expect(find.text('Search coworkers'), findsOneWidget);
    expect(find.text('Split shift'), findsOneWidget);
    expect(find.text('Synthetic split S1'), findsOneWidget);
    expect(find.text('Code · S1'), findsNothing);
    Finder timeRange(int start, int end) {
      final expected = _localizedTimeRange(tester, start, end);
      return find.byWidgetPredicate(
        (widget) =>
            widget is Text && widget.data?.replaceAll('\n', ' ') == expected,
      );
    }
    final morning = timeRange(360, 540);
    final afternoon = timeRange(720, 960);
    expect(
      tester.getTopLeft(afternoon).dy,
      greaterThanOrEqualTo(tester.getBottomLeft(morning).dy),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('coworker history ignores unlinked legacy schedule names', (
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
    await container
        .read(scheduleRepositoryProvider)
        .save(
          ScheduleItem(
            id: 'synthetic-unlinked-coworker-shift',
            kind: ScheduleKind.work,
            title: 'Synthetic legacy coworker shift',
            startDate: CivilDate(2026, 11, 18),
            intervals: [
              EventInterval.sameDay(startMinute: 360, endMinute: 540),
            ],
            workCategory: WorkCategory.shift,
            coworkers: const ['Synthetic legacy coworker'],
          ),
        );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: WorkCodeLegendPage()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Coworkers'));
    await tester.pumpAndSettle();

    expect(find.text('No coworker assignments yet'), findsOneWidget);
    expect(find.text('Synthetic legacy coworker'), findsNothing);
  });

  testWidgets('source-backed corrected cell shows saved coworker on its date', (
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
    await container
        .read(scheduleRepositoryProvider)
        .save(
          ScheduleItem(
            id: 'roster-correction-synthetic-cell',
            kind: ScheduleKind.work,
            title: 'Synthetic Z9 shift',
            startDate: CivilDate(2026, 12, 20),
            intervals: [
              EventInterval.sameDay(startMinute: 360, endMinute: 840),
            ],
            workCategory: WorkCategory.shift,
            code: 'Z9',
            coworkers: const ['Synthetic coworker'],
            importProvenance: ScheduleImportProvenance(
              format: 'csv-roster-table',
              uid: 'roster-correction-synthetic-cell',
              sourceName: 'synthetic.csv',
              sourceText: 'Roster cell Z9 corrected to Z9',
              importedAt: DateTime.utc(2026, 12, 15),
            ),
          ),
        );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: WorkCodeLegendPage()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Coworkers'));
    await tester.pumpAndSettle();

    expect(find.text('1 coworker'), findsOneWidget);
    expect(find.textContaining('Dec 20'), findsOneWidget);
    await tester.tap(find.byType(ExpansionTile).first);
    await tester.pumpAndSettle();
    expect(find.text('Synthetic coworker'), findsOneWidget);

    // The source list remains on the original item after clearing the dated
    // list. Opening Directory again must not bring those names back.
    final saved = (await container.read(scheduleRepositoryProvider).getItems()).single;
    await container.read(scheduleRepositoryProvider).updateCoworkersAtomically(
      const [],
      occurrenceUpdates: [
        WorkOccurrenceCoworkers(
          shiftItemId: saved.id,
          occurrenceDate: saved.startDate,
          rosterCode: saved.code!,
          coworkers: const [],
        ),
      ],
    );
    await tester.pumpAndSettle();
    expect(find.text('No coworker assignments yet'), findsOneWidget);
    expect(find.text('Synthetic coworker'), findsNothing);
  });

  testWidgets('source-backed corrected call-out keeps saved dated coworker', (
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
    await container
        .read(scheduleRepositoryProvider)
        .save(
          ScheduleItem(
            id: 'roster-correction-synthetic-callout',
            kind: ScheduleKind.work,
            title: 'Synthetic Z9 call-out',
            startDate: CivilDate(2026, 12, 20),
            intervals: [
              EventInterval.sameDay(startMinute: 360, endMinute: 840),
            ],
            workCategory: WorkCategory.callOut,
            code: 'Z9',
            coworkers: const ['Synthetic coworker'],
            importProvenance: ScheduleImportProvenance(
              format: 'csv-roster-table',
              uid: 'roster-correction-synthetic-callout',
              sourceName: 'synthetic.csv',
              sourceText: 'Roster cell Z9 corrected to Z9',
              importedAt: DateTime.utc(2026, 12, 15),
            ),
          ),
        );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: WorkCodeLegendPage()),
      ),
    );
    await tester.pumpAndSettle();
    // The call-out remains in history, without creating a new code card.
    expect(find.text('Z9'), findsNothing);
    expect(find.textContaining('Separate times from saved shifts'), findsNothing);
    await tester.tap(find.text('Coworkers'));
    await tester.pumpAndSettle();

    expect(find.text('1 coworker'), findsOneWidget);
    expect(find.textContaining('Dec 20'), findsOneWidget);
    await tester.tap(find.byType(ExpansionTile).first);
    await tester.pumpAndSettle();
    expect(find.text('Synthetic coworker'), findsOneWidget);
  });

  testWidgets('saved supervisors not listed on a shift are not matched', (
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

    final shift = ScheduleItem(
      id: 'synthetic-supervisor-chip-shift',
      kind: ScheduleKind.work,
      title: 'Synthetic afternoon shift',
      startDate: CivilDate(2026, 11, 25),
      intervals: [EventInterval.sameDay(startMinute: 720, endMinute: 960)],
      workCategory: WorkCategory.shift,
      code: 'A1',
      coworkers: const ['Synthetic coworker'],
    );
    await container.read(scheduleRepositoryProvider).save(shift);
    await container.read(workOccurrenceCoworkerRepositoryProvider).restoreItems(
      [
        WorkOccurrenceCoworkers(
          shiftItemId: shift.id,
          occurrenceDate: shift.startDate,
          rosterCode: 'A1',
          coworkers: const ['Synthetic coworker'],
        ),
      ],
      replaceExisting: false,
    );
    await container
        .read(supervisorRepositoryProvider)
        .save(
          const SupervisorProfile(
            id: 'synthetic-acting-supervisor',
            name: 'synthetic  acting supervisor',
            type: SupervisorType.acting,
          ),
        );
    await container
        .read(supervisorRepositoryProvider)
        .save(
          const SupervisorProfile(
            id: 'synthetic-not-on-shift',
            name: 'Synthetic supervisor not on shift',
            type: SupervisorType.permanent,
          ),
        );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: WorkCodeLegendPage()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Coworkers'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(ExpansionTile).first);
    await tester.pumpAndSettle();

    expect(find.text('Synthetic coworker'), findsOneWidget);
    expect(find.text('Synthetic Acting Supervisor'), findsNothing);
    expect(find.byTooltip('Acting supervisor'), findsNothing);
    expect(find.byTooltip('Permanent supervisor'), findsNothing);
  });

  testWidgets('ambiguous supervisor profiles do not mark a coworker', (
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

    final shift = ScheduleItem(
      id: 'synthetic-name-only-supervisor-match',
      kind: ScheduleKind.work,
      title: 'Synthetic shift with a same-name coworker',
      startDate: CivilDate(2026, 11, 26),
      intervals: [EventInterval.sameDay(startMinute: 720, endMinute: 960)],
      workCategory: WorkCategory.shift,
      code: 'A1',
      supervisorName: 'Synthetic Shared Name',
      coworkers: const ['Synthetic Shared Name'],
    );
    await container.read(scheduleRepositoryProvider).save(shift);
    await container.read(workOccurrenceCoworkerRepositoryProvider).restoreItems(
      [
        WorkOccurrenceCoworkers(
          shiftItemId: shift.id,
          occurrenceDate: shift.startDate,
          rosterCode: 'A1',
          coworkers: const ['Synthetic Shared Name'],
        ),
      ],
      replaceExisting: true,
    );
    await container
        .read(supervisorRepositoryProvider)
        .save(
          const SupervisorProfile(
            id: 'synthetic-name-only-supervisor-profile',
            name: 'Synthetic Shared Name',
            type: SupervisorType.acting,
          ),
        );
    await container
        .read(supervisorRepositoryProvider)
        .save(
          const SupervisorProfile(
            id: 'synthetic-name-only-supervisor-profile-duplicate',
            name: 'Synthetic Shared Name',
            type: SupervisorType.permanent,
          ),
        );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: WorkCodeLegendPage()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Coworkers'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(ExpansionTile).first);
    await tester.pumpAndSettle();

    expect(find.text('Supervisor: Synthetic Shared Name'), findsOneWidget);
    expect(find.text('Synthetic Shared Name'), findsOneWidget);
    expect(find.byTooltip('Acting supervisor'), findsNothing);
    expect(find.byTooltip('Permanent supervisor'), findsNothing);
  });

  testWidgets('coworker history opens the linked shift occurrence details', (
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

    final date = CivilDate(2026, 11, 25);
    final shift = ScheduleItem(
      id: 'synthetic-history-detail-shift',
      kind: ScheduleKind.work,
      title: 'Synthetic history shift',
      startDate: CivilDate(2026, 11, 18),
      intervals: [EventInterval.sameDay(startMinute: 480, endMinute: 960)],
      recurrence: WeeklyRecurrence(
        weekdays: {DateTime.wednesday},
        until: CivilDate(2026, 12, 2),
      ),
      workCategory: WorkCategory.shift,
      code: 'A1',
      employerName: 'Synthetic workplace',
      supervisorName: 'Synthetic supervisor',
    );
    await container.read(scheduleRepositoryProvider).save(shift);
    await container.read(workOccurrenceCoworkerRepositoryProvider).restoreItems(
      [
        WorkOccurrenceCoworkers(
          shiftItemId: shift.id,
          occurrenceDate: date,
          rosterCode: 'A1',
          employerName: 'Synthetic workplace',
          coworkers: const ['Synthetic supervisor', 'Synthetic coworker'],
        ),
        WorkOccurrenceCoworkers(
          shiftItemId: shift.id,
          occurrenceDate: CivilDate(2026, 12, 2),
          rosterCode: 'A1',
          employerName: 'Synthetic workplace',
          coworkers: const ['Other occurrence coworker'],
        ),
      ],
      replaceExisting: true,
    );
    await container
        .read(supervisorRepositoryProvider)
        .save(
          const SupervisorProfile(
            id: 'synthetic-history-supervisor',
            name: 'Synthetic supervisor',
            type: SupervisorType.acting,
          ),
        );
    await container
        .read(workOvertimeRepositoryProvider)
        .saveSubmissionForOccurrence(
          shift,
          date,
          minutes: 60,
          actualWorkingTimes: '16:00–17:00',
          flightAssignment: 'Synthetic work assignment',
          supervisorName: 'Synthetic supervisor',
          submissionStatus: WorkOvertimeSubmissionStatus.draft,
          notes: 'Synthetic overtime note',
        );
    await container
        .read(workOvertimeRepositoryProvider)
        .saveSubmissionForOccurrence(
          shift,
          CivilDate(2026, 12, 2),
          minutes: 120,
          actualWorkingTimes: '17:00–19:00',
          flightAssignment: 'Other occurrence assignment',
          supervisorName: 'Synthetic supervisor',
          submissionStatus: WorkOvertimeSubmissionStatus.draft,
          notes: 'Other occurrence note',
        );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: WorkCodeLegendPage()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Coworkers'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(ValueKey('coworker-shift-${shift.id}-2026-11-25')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Synthetic supervisor'), findsOneWidget);
    expect(find.text('Synthetic coworker'), findsOneWidget);
    expect(find.text('Other occurrence coworker'), findsNothing);

    final detailsAction = find.text('View shift details');
    expect(detailsAction, findsOneWidget);
    await tester.ensureVisible(detailsAction);
    await tester.tap(detailsAction);
    await tester.pumpAndSettle();

    expect(find.text('Synthetic history shift'), findsOneWidget);
    // Shift Detail includes the full month and year for past years.
    expect(find.textContaining(RegExp(r'Nov(?:ember)? 25\b')), findsOneWidget);
    expect(find.text('Assigned supervisor'), findsOneWidget);
    expect(find.text('Coworkers'), findsOneWidget);
    expect(find.textContaining('Other occurrence coworker'), findsNothing);
    expect(find.textContaining('Acting supervisor'), findsOneWidget);
    expect(find.text('Overtime details'), findsOneWidget);
    await tester.tap(find.text('Overtime details'));
    await tester.pumpAndSettle();
    expect(find.text('Actual working times'), findsNothing);
    expect(find.text('Synthetic work assignment'), findsNothing);
    expect(find.text('Work assignment'), findsNothing);
    expect(find.text('Mark as submitted'), findsNothing);
    expect(find.text('Synthetic overtime note'), findsOneWidget);
    expect(find.textContaining('Other occurrence assignment'), findsNothing);
    expect(find.textContaining('Other occurrence note'), findsNothing);
  });

  testWidgets('coworker shift history shows the newest dates first', (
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
    for (final day in [2, 14]) {
      final shift = ScheduleItem(
        id: 'synthetic-history-shift-$day',
        kind: ScheduleKind.work,
        title: 'Synthetic shift $day',
        startDate: CivilDate(2026, 11, day),
        intervals: [EventInterval.sameDay(startMinute: 480, endMinute: 960)],
        workCategory: WorkCategory.shift,
        code: 'A1',
        coworkers: ['Synthetic coworker $day'],
      );
      await repository.save(shift);
      await container
          .read(workOccurrenceCoworkerRepositoryProvider)
          .restoreItems([
            WorkOccurrenceCoworkers(
              shiftItemId: shift.id,
              occurrenceDate: shift.startDate,
              rosterCode: 'A1',
              coworkers: ['Synthetic coworker $day'],
            ),
          ], replaceExisting: false);
    }

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: WorkCodeLegendPage()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Coworkers'));
    await tester.pumpAndSettle();

    final shiftCards = find.byType(ExpansionTile);
    expect(shiftCards, findsNWidgets(2));
    final newestFirst = tester.widget<ExpansionTile>(shiftCards.first);
    final nextEntry = tester.widget<ExpansionTile>(shiftCards.last);
    expect(
      newestFirst.key,
      const ValueKey('coworker-shift-synthetic-history-shift-14-2026-11-14'),
    );
    expect(
      nextEntry.key,
      const ValueKey('coworker-shift-synthetic-history-shift-2-2026-11-02'),
    );
  });

  testWidgets(
    'coworker history search matches names, codes, dates and clears',
    (tester) async {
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
      final shift = ScheduleItem(
        id: 'synthetic-search-history-shift',
        kind: ScheduleKind.work,
        title: 'Synthetic afternoon shift',
        startDate: CivilDate(2026, 11, 18),
        intervals: [EventInterval.sameDay(startMinute: 720, endMinute: 960)],
        workCategory: WorkCategory.shift,
        code: 'PM',
        supervisorName: 'Synthetic Supervisor',
        coworkers: const ['Synthetic Lee'],
      );
      await container.read(scheduleRepositoryProvider).save(shift);
      await container
          .read(workOccurrenceCoworkerRepositoryProvider)
          .restoreItems([
            WorkOccurrenceCoworkers(
              shiftItemId: shift.id,
              occurrenceDate: shift.startDate,
              rosterCode: 'PM',
              coworkers: const ['Synthetic Lee'],
            ),
          ], replaceExisting: true);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: WorkCodeLegendPage()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Coworkers'));
      await tester.pumpAndSettle();

      final search = find.byType(TextField).first;
      await tester.enterText(search, 'synthetic lee');
      await tester.pumpAndSettle();
      expect(find.text('Synthetic afternoon shift'), findsOneWidget);

      await tester.enterText(search, 'pm');
      await tester.pumpAndSettle();
      expect(find.text('Synthetic afternoon shift'), findsOneWidget);

      await tester.enterText(search, '2026-11-18');
      await tester.pumpAndSettle();
      expect(find.text('Synthetic afternoon shift'), findsOneWidget);

      await tester.enterText(search, 'synthetic supervisor');
      await tester.pumpAndSettle();
      expect(find.text('Synthetic afternoon shift'), findsOneWidget);

      await tester.enterText(search, 'no-such-person');
      await tester.pumpAndSettle();
      expect(find.text('No matching coworkers'), findsOneWidget);

      await tester.tap(find.byTooltip('Clear search'));
      await tester.pumpAndSettle();
      expect(find.text('Synthetic afternoon shift'), findsOneWidget);
      expect(find.text('No matching coworkers'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('coworkers section shows roster names for one shift occurrence', (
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
    const shiftId = 'synthetic-occurrence-coworker-shift';
    final recurringShift = ScheduleItem(
      id: shiftId,
      kind: ScheduleKind.work,
      workCategory: WorkCategory.shift,
      title: 'Synthetic recurring ramp shift',
      startDate: CivilDate(2026, 11, 23),
      intervals: [EventInterval.sameDay(startMinute: 600, endMinute: 1020)],
      code: 'A1',
      supervisorName: 'Synthetic saved supervisor',
      recurrence: WeeklyRecurrence(
        weekdays: {DateTime.monday},
        until: CivilDate(2026, 12, 31),
      ),
    );
    await container.read(scheduleRepositoryProvider).save(recurringShift);
    await container.read(workOccurrenceCoworkerRepositoryProvider).restoreItems(
      [
        WorkOccurrenceCoworkers(
          shiftItemId: shiftId,
          occurrenceDate: CivilDate(2026, 11, 30),
          rosterCode: 'A1',
          coworkers: const ['Synthetic roster coworker'],
        ),
      ],
      replaceExisting: false,
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: WorkCodeLegendPage()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Coworkers'));
    await tester.pumpAndSettle();
    expect(find.text('1 coworker'), findsOneWidget);
    expect(find.text('Synthetic roster coworker'), findsNothing);
    await tester.tap(find.byType(ExpansionTile).first);
    await tester.pumpAndSettle();

    expect(find.text('Synthetic roster coworker'), findsOneWidget);
    expect(
      find.textContaining('Synthetic recurring ramp shift'),
      findsOneWidget,
    );
    expect(find.textContaining('Nov 30'), findsOneWidget);
    expect(find.textContaining('A1'), findsOneWidget);
    expect(find.text('Supervisor: Synthetic saved supervisor'), findsOneWidget);
  });

  testWidgets(
    'coworker supervisor marker ignores punctuation differences in names',
    (tester) async {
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
      const shiftId = 'synthetic-punctuated-supervisor-shift';
      final shift = ScheduleItem(
        id: shiftId,
        kind: ScheduleKind.work,
        workCategory: WorkCategory.shift,
        title: 'Synthetic afternoon shift',
        startDate: CivilDate(2026, 11, 30),
        intervals: [EventInterval.sameDay(startMinute: 600, endMinute: 1020)],
        code: 'PM',
        employerName: 'Synthetic employer',
        supervisorName: 'Jordan Smith',
      );
      await container.read(scheduleRepositoryProvider).save(shift);
      await container
          .read(workOccurrenceCoworkerRepositoryProvider)
          .restoreItems([
            WorkOccurrenceCoworkers(
              shiftItemId: shiftId,
              occurrenceDate: shift.startDate,
              rosterCode: 'PM',
              employerName: 'Synthetic employer',
              coworkers: const ['Jordan.Smith'],
            ),
          ], replaceExisting: false);
      await container
          .read(supervisorRepositoryProvider)
          .save(
            const SupervisorProfile(
              id: 'synthetic-punctuated-acting-supervisor',
              name: 'Jordan Smith',
              type: SupervisorType.acting,
            ),
          );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: WorkCodeLegendPage()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Coworkers'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(ExpansionTile).first);
      await tester.pumpAndSettle();

      expect(find.text('Jordan.Smith'), findsOneWidget);
      expect(find.byTooltip('Acting supervisor'), findsOneWidget);
    },
  );

  testWidgets(
    'coworker is not marked as supervisor from directory name alone',
    (tester) async {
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

      const shiftId = 'synthetic-unassigned-supervisor-shift';
      final shift = ScheduleItem(
        id: shiftId,
        kind: ScheduleKind.work,
        workCategory: WorkCategory.shift,
        title: 'Synthetic evening shift',
        startDate: CivilDate(2026, 11, 30),
        intervals: [EventInterval.sameDay(startMinute: 720, endMinute: 1020)],
        code: 'PM',
        employerName: 'Synthetic employer',
        supervisorName: 'A different assigned supervisor',
      );
      await container.read(scheduleRepositoryProvider).save(shift);
      await container
          .read(workOccurrenceCoworkerRepositoryProvider)
          .restoreItems([
            WorkOccurrenceCoworkers(
              shiftItemId: shiftId,
              occurrenceDate: shift.startDate,
              rosterCode: 'PM',
              employerName: 'Synthetic employer',
              coworkers: const ['Jordan Smith'],
            ),
          ], replaceExisting: false);
      await container
          .read(supervisorRepositoryProvider)
          .save(
            const SupervisorProfile(
              id: 'synthetic-global-supervisor-profile',
              name: 'Jordan Smith',
              type: SupervisorType.acting,
            ),
          );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: WorkCodeLegendPage()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Coworkers'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(ExpansionTile).first);
      await tester.pumpAndSettle();

      expect(find.text('Jordan Smith'), findsOneWidget);
      expect(find.byTooltip('Acting supervisor'), findsNothing);
      expect(find.byTooltip('Permanent supervisor'), findsNothing);
    },
  );

  testWidgets('coworker names stay collapsed until a shift is opened', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    tester.view.physicalSize = const Size(411, 914);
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
    final shift = ScheduleItem(
      id: 'synthetic-five-coworker-shift',
      kind: ScheduleKind.work,
      title: 'Synthetic afternoon shift',
      startDate: CivilDate(2026, 11, 24),
      intervals: [EventInterval.sameDay(startMinute: 600, endMinute: 1080)],
      workCategory: WorkCategory.shift,
      code: 'A1',
      coworkers: const [
        'Synthetic Alex',
        'Synthetic Bailey',
        'Synthetic Casey',
        'Synthetic Devon',
        'Synthetic Ellis',
      ],
    );
    await container.read(scheduleRepositoryProvider).save(shift);
    await container.read(workOccurrenceCoworkerRepositoryProvider).restoreItems(
      [
        WorkOccurrenceCoworkers(
          shiftItemId: shift.id,
          occurrenceDate: shift.startDate,
          rosterCode: 'A1',
          coworkers: const [
            'Synthetic Alex',
            'Synthetic Bailey',
            'Synthetic Casey',
            'Synthetic Devon',
            'Synthetic Ellis',
          ],
        ),
      ],
      replaceExisting: true,
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: WorkCodeLegendPage()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Coworkers'));
    await tester.pumpAndSettle();

    expect(find.text('5 coworkers'), findsOneWidget);
    for (final name in [
      'Synthetic Alex',
      'Synthetic Bailey',
      'Synthetic Casey',
      'Synthetic Devon',
      'Synthetic Ellis',
    ]) {
      expect(find.text(name), findsNothing);
    }
    final shiftCard = tester.widgetList<Card>(find.byType(Card)).first;
    expect(tester.getSize(find.byWidget(shiftCard)).height, lessThan(210));

    await tester.tap(find.byType(ExpansionTile).first);
    await tester.pumpAndSettle();
    for (final name in [
      'Synthetic Alex',
      'Synthetic Bailey',
      'Synthetic Casey',
      'Synthetic Devon',
      'Synthetic Ellis',
    ]) {
      expect(find.text(name), findsOneWidget);
    }
    semantics.dispose();
  });

  testWidgets('supervisors are grouped by permanent and acting type', (
    tester,
  ) async {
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
    final repository = container.read(supervisorRepositoryProvider);
    await repository.save(
      const SupervisorProfile(
        id: 'synthetic-permanent-supervisor',
        name: 'Synthetic Permanent Supervisor',
      ),
    );
    await repository.save(
      const SupervisorProfile(
        id: 'synthetic-second-permanent-supervisor',
        name: 'Synthetic Second Permanent Supervisor',
      ),
    );
    await repository.save(
      const SupervisorProfile(
        id: 'synthetic-acting-supervisor',
        name: 'Synthetic Acting Supervisor',
        type: SupervisorType.acting,
      ),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.3)),
          child: const MaterialApp(home: WorkCodeLegendPage()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Supervisors'));
    await tester.pumpAndSettle();

    expect(find.text('Permanent supervisors'), findsOneWidget);
    expect(find.text('Acting supervisors'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Permanent supervisors')).dy,
      lessThan(
        tester.getTopLeft(find.text('Synthetic Permanent Supervisor')).dy,
      ),
    );
    expect(
      tester.getTopLeft(find.text('Synthetic Permanent Supervisor')).dy,
      lessThan(
        tester
            .getTopLeft(find.text('Synthetic Second Permanent Supervisor'))
            .dy,
      ),
    );
    final firstSupervisorCard = tester.getRect(
      find.ancestor(
        of: find.text('Synthetic Permanent Supervisor'),
        matching: find.byType(Card),
      ),
    );
    final secondSupervisorCard = tester.getRect(
      find.ancestor(
        of: find.text('Synthetic Second Permanent Supervisor'),
        matching: find.byType(Card),
      ),
    );
    expect(
      secondSupervisorCard.top - firstSupervisorCard.bottom,
      greaterThanOrEqualTo(12),
    );
    expect(
      tester.getTopLeft(find.text('Synthetic Second Permanent Supervisor')).dy,
      lessThan(tester.getTopLeft(find.text('Acting supervisors')).dy),
    );
    // The narrow list lazily builds the acting row below the viewport.
    // Bring the group into view before measuring both positions together.
    await tester.ensureVisible(find.text('Acting supervisors'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Synthetic Acting Supervisor'));
    await tester.pumpAndSettle();
    expect(find.text('Synthetic Acting Supervisor').hitTestable(), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Acting supervisors')).dy,
      lessThan(tester.getTopLeft(find.text('Synthetic Acting Supervisor')).dy),
    );
    expect(tester.takeException(), isNull);

    await tester.enterText(find.byType(TextField), 'acting');
    await tester.pumpAndSettle();
    expect(find.text('Permanent supervisors'), findsNothing);
    expect(find.text('Acting supervisors'), findsOneWidget);
    expect(find.text('Synthetic Acting Supervisor'), findsOneWidget);
    expect(find.text('Synthetic Permanent Supervisor'), findsNothing);
  });

  testWidgets('code card shows meaning, split times, and reference count', (
    tester,
  ) async {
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
    await container
        .read(workCodeLegendRepositoryProvider)
        .save(
          const WorkCodeLegend(
            id: 'synthetic-a1-legend',
            code: 'A1',
            assignmentDetails: 'Split shift · Flights: SYN100, SYN200, SYN300',
            flightIds: ['SYN100', 'SYN200', 'SYN300'],
          ),
        );
    await container
        .read(workCodeLegendRepositoryProvider)
        .save(
          const WorkCodeLegend(
            id: 'synthetic-saved-only-legend',
            code: 'ZZSAVED',
            assignmentDetails: 'Saved only reference',
          ),
        );
    await container
        .read(scheduleRepositoryProvider)
        .save(
          ScheduleItem(
            id: 'synthetic-a1-morning-duty',
            kind: ScheduleKind.work,
            title: 'Synthetic A1 morning shift',
            startDate: CivilDate(2026, 11, 16),
            intervals: [
              EventInterval.sameDay(startMinute: 360, endMinute: 540),
            ],
            code: 'A1',
            codeMeaning: 'Split shift · Flights: SYN100, SYN200, SYN300',
            workCategory: WorkCategory.shift,
          ),
        );
    await container
        .read(scheduleRepositoryProvider)
        .save(
          ScheduleItem(
            id: 'synthetic-a1-afternoon-duty',
            kind: ScheduleKind.work,
            title: 'Synthetic A1 afternoon shift',
            startDate: CivilDate(2026, 11, 17),
            intervals: [
              EventInterval.sameDay(startMinute: 720, endMinute: 960),
            ],
            code: 'A1',
            codeMeaning: 'Split shift · Flights: SYN100, SYN200, SYN300',
            workCategory: WorkCategory.shift,
          ),
        );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: WorkCodeLegendPage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Split shift'), findsOneWidget);
    expect(find.text('Shift codes'), findsOneWidget);
    expect(find.text('3 related references'), findsNothing);
    expect(find.text('2 observed shift patterns'), findsNothing);
    final morningRange = _localizedTimeRange(tester, 360, 540);
    final afternoonRange = _localizedTimeRange(tester, 720, 960);
    expect(find.text(morningRange), findsOneWidget);
    expect(find.text(afternoonRange), findsOneWidget);
    final morning = tester.getTopLeft(find.text(morningRange));
    final afternoon = tester.getTopLeft(find.text(afternoonRange));
    expect(morning.dy, lessThan(afternoon.dy));
    expect(find.text('Continuous shift · 3h'), findsOneWidget);
    expect(find.text('Continuous shift · 4h'), findsOneWidget);
    await tester.tap(find.text('Split shift'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('Related references'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('SYN300'),
      ),
      findsOneWidget,
    );
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(FloatingActionButton), findsNothing);
    expect(find.byTooltip('Add shift code'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'ZZSAVED');
    await tester.pumpAndSettle();
    expect(find.text('Shift codes'), findsOneWidget);
    expect(find.text('From your work roster'), findsNothing);
  });

  testWidgets('roster code card does not repeat its time windows as meaning', (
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
    await container
        .read(scheduleRepositoryProvider)
        .save(
          ScheduleItem(
            id: 'synthetic-split-code-with-repeated-times',
            kind: ScheduleKind.work,
            title: 'Synthetic split shift',
            startDate: CivilDate(2026, 11, 18),
            intervals: [
              EventInterval.sameDay(startMinute: 360, endMinute: 540),
              EventInterval.sameDay(startMinute: 720, endMinute: 960),
            ],
            code: 'SYN1',
            codeMeaning: 'Split shift: 06:00-09:00 and 12:00-16:00',
            workCategory: WorkCategory.shift,
          ),
        );
    await container
        .read(scheduleRepositoryProvider)
        .save(
          ScheduleItem(
            id: 'synthetic-split-code-with-different-times',
            kind: ScheduleKind.work,
            title: 'Synthetic mismatched split shift',
            startDate: CivilDate(2026, 11, 19),
            intervals: [
              EventInterval.sameDay(startMinute: 360, endMinute: 540),
              EventInterval.sameDay(startMinute: 720, endMinute: 960),
            ],
            code: 'SYN2',
            codeMeaning: 'Split shift: 06:00-10:00 and 12:00-16:00',
            workCategory: WorkCategory.shift,
          ),
        );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: WorkCodeLegendPage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('Split shift · 7h'), findsNWidgets(2));
    final repeatedTimeCard = find.ancestor(
      of: find.text('SYN1'),
      matching: find.byType(Card),
    );
    final mismatchedTimeCard = find.ancestor(
      of: find.text('SYN2'),
      matching: find.byType(Card),
    );
    expect(
      find.descendant(
        of: mismatchedTimeCard,
        matching: find.text('Split shift: 06:00-10:00 and 12:00-16:00'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: repeatedTimeCard,
        matching: find.textContaining('06:00-09:00'),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: repeatedTimeCard,
        matching: find.textContaining('12:00-16:00'),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: repeatedTimeCard,
        matching: find.textContaining('Morning block:'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: repeatedTimeCard,
        matching: find.textContaining('Afternoon block:'),
      ),
      findsOneWidget,
    );

    await tester.tap(find.text('SYN1'));
    await tester.pumpAndSettle();
    expect(find.text('Related references'), findsNothing);
    expect(
      find.textContaining(RegExp('flight|airline|duty', caseSensitive: false)),
      findsNothing,
    );
    expect(find.byType(Chip), findsNothing);
    expect(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.textContaining(_localizedTimeRange(tester, 360, 540)),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.textContaining(_localizedTimeRange(tester, 720, 960)),
      ),
      findsOneWidget,
    );
  });

  testWidgets('grouped time variants show their shared shift description', (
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
        id: 'synthetic-a1-morning-summary',
        kind: ScheduleKind.work,
        title: 'Synthetic A1 morning shift',
        startDate: CivilDate(2026, 11, 16),
        intervals: [EventInterval.sameDay(startMinute: 360, endMinute: 540)],
        code: 'A1',
        codeMeaning: 'Split shift - morning block',
        workCategory: WorkCategory.shift,
      ),
    );
    await repository.save(
      ScheduleItem(
        id: 'synthetic-a1-afternoon-summary',
        kind: ScheduleKind.work,
        title: 'Synthetic A1 afternoon shift',
        startDate: CivilDate(2026, 11, 17),
        intervals: [EventInterval.sameDay(startMinute: 720, endMinute: 960)],
        code: 'A1',
        codeMeaning: 'Split shift - afternoon block',
        workCategory: WorkCategory.shift,
      ),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: WorkCodeLegendPage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('A1'), findsOneWidget);
    expect(find.text('Split shift'), findsOneWidget);
    expect(find.text('Split shift - afternoon block'), findsNothing);
    expect(find.text('Split shift - morning block'), findsNothing);
  });

  testWidgets('same-time code actions identify the assignment before removal', (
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
    final legends = container.read(workCodeLegendRepositoryProvider);
    for (final duty in ['Arrivals', 'Departures']) {
      await legends.save(
        WorkCodeLegend(
          id: 'synthetic-$duty',
          employer: 'Terminal',
          code: 'PM',
          assignmentDetails: duty,
          flightIds: [duty == 'Arrivals' ? 'SYN100' : 'SYN200'],
          startMinute: 840,
          endMinute: 1080,
        ),
      );
    }
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: WorkCodeLegendPage()),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    await tap(find.text('PM').first);
    await tap(find.text('Edit a variant'));
    Finder choice(String duty) => find.descendant(
      of: find.byType(AlertDialog),
      matching: find.textContaining(duty),
    );
    expect(choice('Arrivals'), findsOneWidget);
    expect(choice('Departures'), findsOneWidget);
    await tap(find.text('Cancel'));
    await tap(find.text('PM').first);
    await tap(find.byTooltip('Actions for PM'));
    await tap(find.descendant(
      of: find.byType(PopupMenuItem<String>),
      matching: find.textContaining('SYN200'),
    ));
    expect(choice('Departures'), findsOneWidget);
    expect(choice('SYN200'), findsOneWidget);
    expect(choice('Arrivals'), findsNothing);
    await tap(find.text('Keep'));
    expect(await legends.getItems(), hasLength(2));
  });

  testWidgets('observed assignments keep their dates at identical hours', (
    tester,
  ) async {
    final db = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final container = ProviderContainer(
      overrides: [scheduleDatabaseProvider.overrideWithValue(db)],
    );
    addTearDown(container.dispose);
    for (final (day, detail) in [(1, 'TX012 Dock'), (7, 'TX12 Dock')]) {
      await container.read(scheduleRepositoryProvider).save(
        ScheduleItem(
          id: 'dock-$day',
          kind: ScheduleKind.work,
          title: 'Workshop',
          startDate: CivilDate(2033, 3, day),
          intervals: [EventInterval.sameDay(startMinute: 480, endMinute: 720)],
          code: 'Q7',
          codeMeaning: detail,
          workCategory: WorkCategory.shift,
        ),
      );
    }
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: WorkCodeLegendPage()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('2 assignments'), findsOneWidget);
    await tester.tap(find.text('Q7'));
    await tester.pumpAndSettle();
    final local = MaterialLocalizations.of(tester.element(find.text('Define shift code')));
    for (final (day, detail) in [(1, 'TX012 Dock'), (7, 'TX12 Dock')]) {
      final date = local.formatShortDate(DateTime(2033, 3, day));
      expect(find.text('$detail · $date'), findsOneWidget);
    }
    await tester.tap(find.text('Define shift code'));
    await tester.pumpAndSettle();
    final field = find.descendant(
      of: find.widgetWithText(TextFormField, 'Work details (optional)'),
      matching: find.byType(EditableText),
    );
    expect(tester.widget<EditableText>(field).controller.text, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('same code groups its employer variants without losing details', (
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
    final legends = container.read(workCodeLegendRepositoryProvider);
    await legends.save(
      const WorkCodeLegend(
        id: 'employer-a-a1',
        employer: 'Employer A',
        code: 'A1',
        assignmentDetails: 'Morning arrivals',
        flightIds: ['SYN100'],
        startMinute: 360,
        endMinute: 540,
      ),
    );
    await legends.save(
      const WorkCodeLegend(
        id: 'employer-b-a1',
        employer: 'Employer B',
        code: 'A1',
        assignmentDetails: 'Afternoon departures',
        flightIds: ['SYN200'],
        startMinute: 360,
        endMinute: 540,
      ),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: WorkCodeLegendPage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(Card), findsOneWidget);
    expect(find.text('A1'), findsOneWidget);
    expect(find.text('2 saved patterns'), findsNothing);
    expect(find.textContaining('Employer A'), findsOneWidget);
    expect(find.textContaining('Employer B'), findsOneWidget);
    await _selectCodeSearchScope(tester, 'Details');
    await tester.enterText(find.byType(TextField), 'Employer B');
    await tester.pumpAndSettle();
    expect(find.text('1 result'), findsOneWidget);
    expect(find.text('A1'), findsOneWidget);
    await tester.tap(find.text('A1'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Schedule variants'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('Afternoon departures'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('Morning arrivals'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('SYN200'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('SYN100'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('only the latest roster times appear and remain editable', (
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
    final legends = container.read(workCodeLegendRepositoryProvider);
    await legends.save(
      const WorkCodeLegend(
        id: 'synthetic-al-summer',
        employer: 'Synthetic employer',
        code: 'AL',
        assignmentDetails: 'Split shift',
        timeWindows: [
          WorkCodeTimeWindow(startMinute: 360, endMinute: 540),
          WorkCodeTimeWindow(startMinute: 780, endMinute: 960),
        ],
        effectiveStartDate: CivilDate(2026, 6, 1),
        effectiveEndDate: CivilDate(2026, 10, 31),
      ),
    );
    await legends.save(
      const WorkCodeLegend(
        id: 'synthetic-al-winter',
        employer: 'Synthetic employer',
        code: 'AL ',
        assignmentDetails: 'Split shift',
        timeWindows: [
          WorkCodeTimeWindow(startMinute: 255, endMinute: 435),
          WorkCodeTimeWindow(startMinute: 720, endMinute: 960),
        ],
        effectiveStartDate: CivilDate(2026, 11, 1),
      ),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: WorkCodeLegendPage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(Card), findsOneWidget);
    expect(find.text('AL'), findsOneWidget);
    expect(find.textContaining('pattern'), findsNothing);
    expect(find.textContaining(_localizedTimeRange(tester, 360, 540)), findsNothing);
    expect(find.textContaining(_localizedTimeRange(tester, 255, 435)), findsOneWidget);
    await tester.tap(find.text('AL'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Schedule variants'), findsNothing);
    expect(find.text('Definition effective dates'), findsNothing);
    expect(find.textContaining(_localizedTimeRange(tester, 360, 540)), findsNothing);
    await tester.ensureVisible(find.text('Edit shift code'));
    await tester.tap(find.text('Edit shift code'));
    await tester.pumpAndSettle();
    expect(find.text('Edit shift code'), findsOneWidget);
    expect(find.text('Effective from'), findsNothing);
    expect(find.text('Effective through'), findsNothing);
    expect(
      find.text('Set dates when the code changes by period.'),
      findsNothing,
    );
    await tester.tap(find.text('Save shift code'));
    await tester.pumpAndSettle();
    final savedWinter = (await legends.getItems()).singleWhere(
      (entry) => entry.id == 'synthetic-al-winter',
    );
    expect(savedWinter.effectiveStartDate, const CivilDate(2026, 11, 1));
    expect(savedWinter.effectiveEndDate, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('current code survives rotation at enlarged text', (tester) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final container = ProviderContainer(overrides: [
      scheduleDatabaseProvider.overrideWithValue(database),
    ]);
    addTearDown(container.dispose);
    await container.read(workCodeLegendRepositoryProvider).save(
      const WorkCodeLegend(
        id: 'current',
        code: 'VA',
        employer: 'Example',
        assignmentDetails: 'Morning and afternoon duties',
        timeWindows: [
          WorkCodeTimeWindow(startMinute: 360, endMinute: 540),
          WorkCodeTimeWindow(startMinute: 720, endMinute: 960),
        ],
      ),
    );
    tester.view.physicalSize = const Size(384, 832);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: ThemeData.dark(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.5)),
          child: child!,
        ),
        home: const WorkCodeLegendPage(),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('VA'), findsOneWidget);
    await tester.tap(find.text('VA'));
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(832, 384);
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsOneWidget);
    await tester.ensureVisible(find.text('Edit shift code'));
    await tester.pumpAndSettle();
    expect(find.text('Edit shift code').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('wrapped seasonal time windows remain visibly separated', (
    tester,
  ) async {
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
    final legends = container.read(workCodeLegendRepositoryProvider);
    await legends.save(
      const WorkCodeLegend(
        id: 'synthetic-wrapped-summer',
        employer: 'Summer',
        code: 'AL',
        assignmentDetails: 'Split shift',
        timeWindows: [
          WorkCodeTimeWindow(startMinute: 360, endMinute: 540),
          WorkCodeTimeWindow(startMinute: 780, endMinute: 960),
        ],
      ),
    );
    await legends.save(
      const WorkCodeLegend(
        id: 'synthetic-wrapped-winter',
        employer: 'Winter',
        code: 'AL',
        assignmentDetails: 'Split shift',
        timeWindows: [
          WorkCodeTimeWindow(startMinute: 255, endMinute: 435),
          WorkCodeTimeWindow(startMinute: 720, endMinute: 960),
        ],
      ),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: WorkCodeLegendPage()),
      ),
    );
    await tester.pumpAndSettle();

    final card = find.ancestor(
      of: find.text('AL'),
      matching: find.byType(Card),
    );
    expect(card, findsOneWidget);
    expect(
      find.descendant(of: card, matching: find.text('2 saved patterns')),
      findsNothing,
    );
    expect(
      find.descendant(of: card, matching: find.textContaining('Split shift ·')),
      findsNWidgets(2),
    );
    final winterFirstBlock = tester.getTopLeft(
      find.textContaining(_localizedTimeRange(tester, 255, 435)),
    );
    final winterSecondBlock = tester.getTopLeft(
      find.textContaining(_localizedTimeRange(tester, 720, 960)),
    );
    expect(winterFirstBlock.dy, lessThan(winterSecondBlock.dy));
    final summerFirstBlock = tester.getTopLeft(
      find.textContaining(_localizedTimeRange(tester, 360, 540)),
    );
    final summerSecondBlock = tester.getTopLeft(
      find.textContaining(_localizedTimeRange(tester, 780, 960)),
    );
    expect(summerFirstBlock.dy, lessThan(summerSecondBlock.dy));
    expect(tester.takeException(), isNull);
  });

  testWidgets('search and detail sheet expose references linked to a code', (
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
    await container
        .read(workCodeLegendRepositoryProvider)
        .save(
          const WorkCodeLegend(
            id: 'synthetic-a1-legend',
            code: 'A1',
            assignmentDetails: 'Split shift · Flights: SYN100, SYN200, SYN300',
            flightIds: ['SYN100', 'SYN200', 'SYN300'],
            startMinute: 360,
            endMinute: 540,
          ),
        );
    await container
        .read(scheduleRepositoryProvider)
        .save(
          ScheduleItem(
            id: 'synthetic-a1-reference',
            kind: ScheduleKind.work,
            title: 'Synthetic A1 roster entry',
            startDate: CivilDate(2026, 11, 16),
            intervals: [
              EventInterval.sameDay(startMinute: 360, endMinute: 540),
              EventInterval.sameDay(startMinute: 720, endMinute: 960),
            ],
            code: 'A1',
            codeMeaning: 'Split shift · Flights: SYN100, SYN200, SYN300',
            workCategory: WorkCategory.shift,
          ),
        );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: WorkCodeLegendPage()),
      ),
    );
    await tester.pumpAndSettle();
    await _selectCodeSearchScope(tester, 'Details');
    await tester.enterText(find.byType(TextField), 'SYN100');
    await tester.pumpAndSettle();
    expect(find.text('1 result'), findsOneWidget);
    expect(find.text('A1'), findsOneWidget);
    expect(find.text('Split shift'), findsOneWidget);

    await tester.tap(find.text('Split shift'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('Related references'),
      ),
      findsOneWidget,
      reason: 'Show each reference once within its saved definition.',
    );
    expect(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('SYN100'),
      ),
      findsOneWidget,
    );
    expect(find.text('SYN200'), findsOneWidget);
    expect(find.text('SYN300'), findsOneWidget);
    expect(find.text('Reusable details for this work code.'), findsNothing);
  });

  testWidgets('single legend list fits phone width', (tester) async {
    tester.view.physicalSize = const Size(432, 960);
    tester.view.devicePixelRatio = 1.2;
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
        child: const MaterialApp(home: WorkCodeLegendPage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(TextField).hitTestable(), findsOneWidget);
    expect(find.text('Flights'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('split code card shows both saved time windows', (tester) async {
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
    await container
        .read(workCodeLegendRepositoryProvider)
        .save(
          const WorkCodeLegend(
            id: 'synthetic-split-code',
            code: 'R2',
            assignmentDetails: 'Synthetic morning and evening operations',
            timeWindows: [
              WorkCodeTimeWindow(startMinute: 360, endMinute: 540),
              WorkCodeTimeWindow(startMinute: 720, endMinute: 960),
            ],
          ),
        );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: WorkCodeLegendPage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.textContaining(_localizedTimeRange(tester, 360, 540)),
      findsOneWidget,
    );
    expect(
      find.textContaining(_localizedTimeRange(tester, 720, 960)),
      findsOneWidget,
    );
    expect(
      find.text('Synthetic morning and evening operations'),
      findsOneWidget,
    );
  });

  testWidgets('saved code form adds work details and references', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        appPreferencesProvider.overrideWith(
          (_) async => AppPreferences(
            personalizationJson: PlannerPersonalizationPreferences(
              work: WorkProfilePreferences(workplace: 'Profile workplace'),
            ).encode(),
          ),
        ),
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
        child: const MaterialApp(home: WorkCodeLegendPage()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Add shift code'));
    await tester.pumpAndSettle();
    final employerField = tester.widget<TextField>(
      find.descendant(
        of: find.widgetWithText(TextFormField, 'Employer (optional)'),
        matching: find.byType(TextField),
      ),
    );
    expect(employerField.controller?.text, 'Profile workplace');
    expect(employerField.decoration?.helperMaxLines, 2);
    final workDetailsField = tester.widget<TextField>(
      find.descendant(
        of: find.widgetWithText(TextFormField, 'Work details (optional)'),
        matching: find.byType(TextField),
      ),
    );
    expect(workDetailsField.maxLines, 2);
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Shift code'),
      'R1',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Employer (optional)'),
      'Employer A',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Work details (optional)'),
      'Synthetic departures duty',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'References (optional)'),
      'SYN100, SYN200',
    );
    await tester.tap(find.text('Save shift code'));
    await tester.pumpAndSettle();

    expect(find.text('Add shift code'), findsNothing);
    expect(find.text('No shift codes yet'), findsNothing);
    expect(find.text('Synthetic departures duty'), findsOneWidget);
    await tester.tap(find.text('Synthetic departures duty'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('Related references'),
      ),
      findsOneWidget,
      reason: 'Show each reference once within its saved definition.',
    );
    expect(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('Employer A'),
      ),
      findsOneWidget,
    );
    expect(find.text('SYN100'), findsOneWidget);
    expect(find.text('SYN200'), findsOneWidget);
  });

  testWidgets('saved code details expose editing and preserve flight list', (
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
    await container
        .read(workCodeLegendRepositoryProvider)
        .save(
          const WorkCodeLegend(
            id: 'synthetic-editable-code',
            code: 'QX',
            assignmentDetails: 'Synthetic ramp reference',
            flightIds: ['SYN100', 'SYN200'],
          ),
        );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: WorkCodeLegendPage()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('Edit QX'), findsNothing);
    await tester.tap(find.text('Synthetic ramp reference'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit shift code'));
    await tester.pumpAndSettle();
    expect(find.text('Save shift code'), findsOneWidget);
    expect(
      find.widgetWithText(TextFormField, 'References (optional)'),
      findsOneWidget,
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'References (optional)'),
      'SYN100, SYN300',
    );
    await tester.tap(find.text('Save shift code'));
    await tester.pumpAndSettle();
    expect(
      (await container.read(workCodeLegendRepositoryProvider).getItems())
          .single
          .flightIds,
      ['SYN100', 'SYN300'],
    );
  });

  testWidgets('legacy partial code time stays visible and editable', (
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
    await container.read(workCodeLegendRepositoryProvider).restoreItems([
      const WorkCodeLegend(
        id: 'synthetic-legacy-partial-code',
        employer: 'Synthetic Employer',
        code: 'QX',
        assignmentDetails: 'Synthetic shift reference',
        startMinute: 7 * 60,
      ),
    ], replaceExisting: true);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: WorkCodeLegendPage()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('QX'));
    await tester.pumpAndSettle();
    expect(find.textContaining('One saved time is incomplete'), findsOneWidget);
    await tester.tap(find.text('Edit shift code'));
    await tester.pumpAndSettle();

    expect(find.text('7:00 AM'), findsOneWidget);
    expect(find.text('Ends'), findsOneWidget);
    expect(
      find.textContaining('Add the missing time before using this code'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('roster-only code defines from its details sheet', (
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
    // A previously observed code was renamed by its owner. Its ID survives.
    final repository = container.read(workCodeLegendRepositoryProvider);
    const previousId = 'legend-observed-general-qx';
    await repository.save(
      const WorkCodeLegend(
        id: previousId,
        code: 'ZX',
        assignmentDetails: 'Earlier definition',
      ),
    );
    await container
        .read(scheduleRepositoryProvider)
        .save(
          ScheduleItem(
            id: 'synthetic-observed-code',
            kind: ScheduleKind.work,
            title: 'Synthetic ramp duty',
            startDate: CivilDate(2026, 11, 18),
            intervals: [
              EventInterval.sameDay(startMinute: 360, endMinute: 540),
            ],
            code: 'QX',
            codeMeaning: 'Synthetic ramp handling',
            workCategory: WorkCategory.shift,
          ),
        );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: WorkCodeLegendPage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byTooltip('Define QX'), findsNothing);
    expect(find.text('Define shift code'), findsNothing);
    await tester.tap(find.text('Synthetic ramp handling'));
    await tester.pumpAndSettle();
    expect(find.text('Related references'), findsNothing);
    expect(find.text('Define shift code'), findsOneWidget);
    await tester.tap(find.text('Define shift code'));
    await tester.pumpAndSettle();
    expect(find.text('Add shift code'), findsOneWidget);
    await tester.tap(find.text('Save shift code'));
    await tester.pumpAndSettle();
    final saved = await repository.getItems();
    expect(saved.map((entry) => entry.code), unorderedEquals(['ZX', 'QX']));
    expect(saved.singleWhere((entry) => entry.id == previousId).code, 'ZX');
  });

  testWidgets(
    'legacy shifts show times without pattern counts',
    (tester) async {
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
      await container
          .read(workCodeLegendRepositoryProvider)
          .save(
            const WorkCodeLegend(
              id: 'synthetic-split-code',
              employer: 'Synthetic Employer',
              code: 'SYN3',
              assignmentDetails: 'Split shift: 06:00-09:00 and 12:00-16:00',
            ),
          );
      await container
          .read(scheduleRepositoryProvider)
          .save(
            ScheduleItem(
              id: 'synthetic-observed-morning-code',
              kind: ScheduleKind.work,
              title: 'Synthetic morning shift',
              startDate: CivilDate(2026, 11, 18),
              intervals: [
                EventInterval.sameDay(startMinute: 360, endMinute: 540),
              ],
              code: 'SYN3',
              employerName: 'Synthetic Employer',
              codeMeaning: 'Split shift: 06:00-09:00 and 12:00-16:00',
              workCategory: WorkCategory.shift,
            ),
          );
      await container
          .read(scheduleRepositoryProvider)
          .save(
            ScheduleItem(
              id: 'synthetic-observed-afternoon-code',
              kind: ScheduleKind.work,
              title: 'Synthetic afternoon shift',
              startDate: CivilDate(2026, 11, 19),
              intervals: [
                EventInterval.sameDay(startMinute: 720, endMinute: 960),
              ],
              code: 'SYN3',
              employerName: 'Synthetic Employer',
              codeMeaning: 'Split shift: 06:00-09:00 and 12:00-16:00',
              workCategory: WorkCategory.shift,
            ),
          );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: WorkCodeLegendPage()),
        ),
      );
      await tester.pumpAndSettle();

      final codeCard = find.ancestor(
        of: find.text('SYN3'),
        matching: find.byType(Card),
      );
      expect(
        find.descendant(of: codeCard, matching: find.text('Split shift')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: codeCard,
          matching: find.textContaining('pattern'),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: codeCard,
          matching: find.textContaining('Synthetic Employer'),
        ),
        findsOneWidget,
        reason: 'A single workplace should not repeat inside each pattern.',
      );
      expect(
        find.descendant(
          of: codeCard,
          matching: find.textContaining(_localizedTimeRange(tester, 360, 540)),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: codeCard,
          matching: find.textContaining(_localizedTimeRange(tester, 720, 960)),
        ),
        findsOneWidget,
      );

      await tester.tap(find.text('Split shift'));
      await tester.pumpAndSettle();
      expect(find.text('Times from saved shifts'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.textContaining(_localizedTimeRange(tester, 360, 540)),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.textContaining(_localizedTimeRange(tester, 720, 960)),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.text(
            'Observed ${_localizedMediumDate(tester, DateTime(2026, 11, 18))}',
          ),
        ),
        findsOneWidget,
        reason:
            'Observed roster dates belong in details, not the compact card.',
      );
    },
  );

  testWidgets('legacy code card limits times and opens the full list', (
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
    final dates = [
      CivilDate(2026, 11, 18),
      CivilDate(2026, 11, 19),
      CivilDate(2026, 11, 20),
    ];
    final intervals = [
      EventInterval.sameDay(startMinute: 360, endMinute: 540),
      EventInterval.sameDay(startMinute: 720, endMinute: 960),
      EventInterval.sameDay(startMinute: 1020, endMinute: 1200),
    ];
    for (var index = 0; index < dates.length; index++) {
      await repository.save(
        ScheduleItem(
          id: 'synthetic-more-pattern-$index',
          kind: ScheduleKind.work,
          title: 'Synthetic pattern $index',
          startDate: dates[index],
          intervals: [intervals[index]],
          employerName: 'Synthetic employer',
          code: 'SYNMORE',
          codeMeaning: 'Synthetic arrivals',
          workCategory: WorkCategory.shift,
        ),
      );
    }

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: WorkCodeLegendPage()),
      ),
    );
    await tester.pumpAndSettle();

    final card = find.ancestor(
      of: find.text('SYNMORE'),
      matching: find.byType(Card),
    );
    expect(
      find.descendant(
        of: card,
        matching: find.textContaining('pattern'),
        ),
        findsNothing,
    );
    expect(
      find.descendant(
        of: card,
        matching: find.textContaining(_localizedTimeRange(tester, 360, 540)),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: card,
        matching: find.textContaining(_localizedTimeRange(tester, 720, 960)),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: card,
        matching: find.textContaining(_localizedTimeRange(tester, 1020, 1200)),
      ),
      findsNothing,
    );
    await tester.tap(find.text('View all times'));
    await tester.pumpAndSettle();

    expect(find.text('Times from saved shifts'), findsOneWidget);
    expect(
      find.textContaining(_localizedTimeRange(tester, 1020, 1200)),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text(
          'Observed ${_localizedMediumDate(tester, DateTime(2026, 11, 18))}',
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text(
          'Observed ${_localizedMediumDate(tester, DateTime(2026, 11, 19))}',
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text(
          'Observed ${_localizedMediumDate(tester, DateTime(2026, 11, 20))}',
        ),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('ambiguous same-day windows stay explicitly ungrouped', (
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
    final date = CivilDate(2026, 11, 18);
    for (final entry in [
      ('synthetic-ambiguous-morning', 360, 540),
      ('synthetic-ambiguous-evening', 1020, 1200),
    ]) {
      await repository.save(
        ScheduleItem(
          id: entry.$1,
          kind: ScheduleKind.work,
          title: 'Synthetic ambiguous shift',
          startDate: date,
          intervals: [
            EventInterval.sameDay(startMinute: entry.$2, endMinute: entry.$3),
          ],
          employerName: 'Synthetic employer',
          code: 'SYNAMB',
          codeMeaning: 'Synthetic assignment',
          workCategory: WorkCategory.shift,
        ),
      );
    }

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: WorkCodeLegendPage()),
      ),
    );
    await tester.pumpAndSettle();

    final card = find.ancestor(
      of: find.text('SYNAMB'),
      matching: find.byType(Card),
    );
    expect(
      find.descendant(
        of: card,
        matching: find.text(
          'Separate times from saved shifts.',
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: card, matching: find.text('Synthetic employer')),
      findsOneWidget,
      reason: 'The single employer is already shown above the time windows.',
    );
    expect(
      find.descendant(
        of: card,
        matching: find.textContaining(_localizedTimeRange(tester, 360, 540)),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: card,
        matching: find.textContaining(_localizedTimeRange(tester, 1020, 1200)),
      ),
      findsOneWidget,
    );
    expect(find.text('0 observed shift patterns'), findsNothing);
    await tester.tap(find.text('SYNAMB'));
    await tester.pumpAndSettle();

    expect(
      find.text('Separate times from saved shifts'),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text(
          '${_localizedMediumDate(tester, DateTime(2026, 11, 18))} · ${_localizedTimeRange(tester, 360, 540)}',
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.textContaining(_localizedTimeRange(tester, 360, 540)),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.textContaining(_localizedTimeRange(tester, 1020, 1200)),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'repeated observed code groups alternate windows and assignments',
    (tester) async {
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
          id: 'synthetic-observed-al-summer',
          kind: ScheduleKind.work,
          title: 'Synthetic summer duty',
          startDate: CivilDate(2026, 7, 18),
          intervals: [EventInterval.sameDay(startMinute: 360, endMinute: 540)],
          employerName: 'Synthetic employer',
          code: 'AL',
          codeMeaning: 'Flight work · Synthetic summer arrivals',
          workCategory: WorkCategory.shift,
        ),
      );
      await repository.save(
        ScheduleItem(
          id: 'synthetic-observed-al-winter',
          kind: ScheduleKind.work,
          title: 'Synthetic winter duty',
          startDate: CivilDate(2026, 11, 18),
          intervals: [EventInterval.sameDay(startMinute: 255, endMinute: 435)],
          employerName: 'Synthetic employer',
          code: 'AL ',
          codeMeaning: 'Flight work · Synthetic winter arrivals',
          workCategory: WorkCategory.shift,
        ),
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: WorkCodeLegendPage()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(Card), findsOneWidget);
      expect(find.text('AL'), findsOneWidget);
      final codeCard = find.ancestor(
        of: find.text('AL'),
        matching: find.byType(Card),
      );
      expect(
        find.descendant(
          of: codeCard,
          matching: find.textContaining(_localizedTimeRange(tester, 360, 540)),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: codeCard,
          matching: find.textContaining(_localizedTimeRange(tester, 255, 435)),
        ),
        findsOneWidget,
      );

      await tester.tap(find.text('AL'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Synthetic summer arrivals'), findsOneWidget);
      expect(find.textContaining('Synthetic winter arrivals'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('ambiguous windows retain their employer in code details', (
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
    final date = CivilDate(2026, 11, 18);
    for (final employer in ['Synthetic Alpha', 'Synthetic Beta']) {
      for (final interval in [(360, 480), (780, 900)]) {
        final suffix =
            '${employer.replaceAll(' ', '').toLowerCase()}-${interval.$1}';
        await repository.save(
          ScheduleItem(
            id: 'ambiguous-$suffix',
            kind: ScheduleKind.work,
            title: 'Synthetic ambiguous work',
            startDate: date,
            intervals: [
              EventInterval.sameDay(
                startMinute: interval.$1,
                endMinute: interval.$2,
              ),
            ],
            employerName: employer,
            code: 'SHARED',
            codeMeaning: 'Synthetic assignment',
            workCategory: WorkCategory.shift,
          ),
        );
      }
    }

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: WorkCodeLegendPage()),
      ),
    );
    await tester.pumpAndSettle();

    final card = find.ancestor(
      of: find.text('SHARED'),
      matching: find.byType(Card),
    );
    expect(
      find.descendant(
        of: card,
        matching: find.text(
          'Separate times from saved shifts.',
        ),
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('SHARED'));
    await tester.pumpAndSettle();

    final details = find.byType(BottomSheet);
    expect(
      find.descendant(
        of: details,
        matching: find.textContaining('Synthetic Alpha'),
      ),
      findsNWidgets(2),
    );
    expect(
      find.descendant(
        of: details,
        matching: find.textContaining('Synthetic Beta'),
      ),
      findsNWidgets(2),
    );
    expect(tester.takeException(), isNull);
  });
}
