import 'dart:async';
import 'dart:ui' show Tristate;

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/application/dependencies.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/data/schedule_repository.dart';
import 'package:shift_study/data/preferences_repository.dart';
import 'package:shift_study/data/academic_term_repository.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/domain/academic_term.dart';
import 'package:shift_study/domain/supervisor_profile.dart';
import 'package:shift_study/domain/work_code_legend.dart';
import 'package:shift_study/domain/work_occurrence_coworkers.dart';
import 'package:shift_study/domain/planner_personalization.dart';
import 'package:shift_study/platform/device_time_zone.dart';
import 'package:shift_study/platform/local_reminders.dart';
import 'package:shift_study/presentation/app_theme.dart';
import 'package:shift_study/presentation/screens/event_editor_page.dart';

class _TestTimeZone implements DeviceTimeZone {
  @override
  Future<String> getLocalIanaId() async => 'America/Barbados';
}

class _TestReminderService extends LocalReminderService {
  @override
  Future<ReminderPermissionResult> requestPermissions() async =>
      const ReminderPermissionResult(
        notificationsAllowed: true,
        exactTimingAllowed: true,
      );
}

class _DeniedReminderService extends LocalReminderService {
  var permissionRequests = 0;

  @override
  Future<ReminderPermissionResult> requestPermissions() async {
    permissionRequests++;
    return const ReminderPermissionResult(
      notificationsAllowed: false,
      exactTimingAllowed: false,
    );
  }
}

class _UnavailableReminderService extends LocalReminderService {
  @override
  Future<ReminderPermissionResult> requestPermissions() async {
    throw StateError('Service unavailable');
  }
}

class _ControlledSave extends ScheduleRepository {
  _ControlledSave(super.database);
  final ids = <String>[];
  final proceed = Completer<void>();

  @override
  Future<void> save(ScheduleItem item) async {
    ids.add(item.id);
    if (ids.length == 1) throw const FormatException('Storage busy');
    await proceed.future;
    await super.save(item);
  }
}

void main() {
  Future<void> openEditor(WidgetTester tester, ScheduleRepository repo) async {
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWithValue(repo.database),
        scheduleRepositoryProvider.overrideWithValue(repo),
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
      ],
    );
    addTearDown(repo.database.close);
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: Text('Home'))),
      ),
    );
    unawaited(
      Navigator.of(tester.element(find.text('Home'))).push<void>(
        MaterialPageRoute(
          builder: (_) => const EventEditorPage(kind: ScheduleKind.personal),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, 'Draft event');
    await tester.pumpAndSettle();
  }

  testWidgets(
    'post-save reminder exception leaves one saved event and reports setup separately',
    (tester) async {
      final repo = ScheduleRepository(
        ScheduleDatabase.forTesting(NativeDatabase.memory()),
      );
      final container = ProviderContainer(
        overrides: [
          scheduleDatabaseProvider.overrideWithValue(repo.database),
          deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
          localReminderServiceProvider.overrideWithValue(
            _UnavailableReminderService(),
          ),
        ],
      );
      addTearDown(repo.database.close);
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: Scaffold(body: Text('Home'))),
        ),
      );
      unawaited(
        Navigator.of(tester.element(find.text('Home'))).push<void>(
          MaterialPageRoute(
            builder: (_) => const EventEditorPage(kind: ScheduleKind.work),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).first, 'QA shift');
      await tester.scrollUntilVisible(
        find.text('Reminder'),
        400,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.byType(DropdownButtonFormField<int?>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('15 minutes before').last);
      await tester.pumpAndSettle();
      await _saveEvent(tester);
      expect(find.text('Home'), findsOneWidget);
      expect(
        find.text('Saved. Check reminder setup in Settings.'),
        findsOneWidget,
      );
      expect((await repo.getItems()).single.reminderMinutesBefore, 15);
    },
  );

  testWidgets('dirty editor protects unsaved changes until explicit discard', (
    tester,
  ) async {
    final repo = ScheduleRepository(
      ScheduleDatabase.forTesting(NativeDatabase.memory()),
    );
    await openEditor(tester, repo);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Discard changes?'), findsOneWidget);
    await tester.tap(find.text('Keep editing'));
    await tester.pumpAndSettle();
    expect(find.text('Draft event'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();
    expect(find.text('Home'), findsOneWidget);
    expect(await repo.getItems(), isEmpty);
  });

  testWidgets(
    'editor retry keeps identity, blocks double save and preserves covering route',
    (tester) async {
      final repo = _ControlledSave(
        ScheduleDatabase.forTesting(NativeDatabase.memory()),
      );
      await openEditor(tester, repo);
      final save = find.byKey(const ValueKey('event-save-button'));
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(repo.ids, hasLength(1));
      await tester.tap(save);
      await tester.tap(save);
      await tester.pump();
      expect(repo.ids, [repo.ids.first, repo.ids.first]);
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(find.byType(EventEditorPage), findsOneWidget);
      unawaited(
        showDialog<void>(
          context: tester.element(find.byType(EventEditorPage)),
          builder: (_) => const AlertDialog(title: Text('Independent dialog')),
        ),
      );
      repo.proceed.complete();
      await tester.pumpAndSettle();
      expect(find.text('Independent dialog'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Home'), findsOneWidget);
      expect((await repo.getItems()).single.id, repo.ids.first);
    },
  );
  testWidgets('study profile terminology appears in add form', (tester) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final personalization = PlannerPersonalizationPreferences(
      study: StudyProfilePreferences(
        courseTerm: StudyCourseTerm.subject,
        classTerm: StudyClassTerm.lesson,
      ),
    );
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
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
        child: const MaterialApp(
          home: EventEditorPage(kind: ScheduleKind.classSession),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Add lesson'), findsOneWidget);
    expect(_fieldLabel(tester, 'event-title-field'), 'Lesson title');
    expect(find.text('Enter a lesson title.'), findsNothing);
    final additionalDetailsSection = find.byKey(
      const ValueKey('additional-details-section'),
    );
    await tester.scrollUntilVisible(
      additionalDetailsSection,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(additionalDetailsSection);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('event-code-field')),
      400,
      scrollable: find.byType(Scrollable).first,
    );

    expect(_fieldLabel(tester, 'event-code-field'), 'Subject code · optional');

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: EventEditorPage(
            key: const ValueKey('edit-lesson'),
            kind: ScheduleKind.classSession,
            existing: ScheduleItem(
              id: 'synthetic-existing-lesson',
              kind: ScheduleKind.classSession,
              title: 'Synthetic lesson',
              startDate: CivilDate(2026, 11, 30),
              intervals: [
                EventInterval.sameDay(startMinute: 540, endMinute: 600),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Edit lesson'), findsOneWidget);
    expect(_fieldLabel(tester, 'event-title-field'), 'Lesson title');
  });

  testWidgets(
    'new study entry uses profile course and matching active term only',
    (tester) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      final today = CivilDate.fromDateTime(DateTime.now());
      const termId = 'synthetic-profile-term';
      await AcademicTermRepository(database).save(
        AcademicTerm(
          id: termId,
          institution: 'Synthetic University',
          name: 'Current term',
          startDate: today.addDays(-20),
          endDate: today.addDays(90),
        ),
      );
      final personalization = PlannerPersonalizationPreferences(
        study: StudyProfilePreferences(
          institution: 'Synthetic University',
          program: 'Synthetic program',
          courses: const ['Chemistry'],
        ),
      );
      final container = ProviderContainer(
        overrides: [
          scheduleDatabaseProvider.overrideWith((ref) {
            ref.onDispose(database.close);
            return database;
          }),
          deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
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
          child: const MaterialApp(
            home: EventEditorPage(
              kind: ScheduleKind.classSession,
              initialDate: null,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        tester
            .widget<TextFormField>(
              find.byKey(const ValueKey('event-title-field')),
            )
            .controller
            ?.text,
        'Chemistry',
      );
      expect(
        find.text('Synthetic University · Synthetic program'),
        findsOneWidget,
      );
      final details = find.byKey(const ValueKey('additional-details-section'));
      await tester.scrollUntilVisible(
        details,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(details);
      await tester.pumpAndSettle();
      final termField = tester.widget<DropdownButtonFormField<String?>>(
        find.byKey(const ValueKey('academic-term-field')),
      );
      expect(termField.initialValue, termId);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: EventEditorPage(
              key: ValueKey('explicit-profile-title'),
              kind: ScheduleKind.classSession,
              initialTitle: 'Explicit lesson title',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextFormField>(
              find.byKey(const ValueKey('event-title-field')),
            )
            .controller
            ?.text,
        'Explicit lesson title',
      );

      final existing = ScheduleItem(
        id: 'synthetic-existing-profile-class',
        kind: ScheduleKind.classSession,
        title: 'Existing class title',
        startDate: today,
        intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 600)],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: EventEditorPage(
              key: const ValueKey('existing-profile-class'),
              kind: ScheduleKind.classSession,
              existing: existing,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextFormField>(
              find.byKey(const ValueKey('event-title-field')),
            )
            .controller
            ?.text,
        'Existing class title',
      );
      expect(
        find.text('Synthetic University · Synthetic program'),
        findsNothing,
      );
    },
  );

  testWidgets('course defaults stay usable while terms are unavailable', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final profile = PlannerPersonalizationPreferences(
      study: StudyProfilePreferences(courses: const ['Botany']),
    );
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
        appPreferencesProvider.overrideWith(
          (ref) async => AppPreferences(personalizationJson: profile.encode()),
        ),
        academicTermsProvider.overrideWith(
          (ref) => const Stream<List<AcademicTerm>>.empty(),
        ),
      ],
    );
    addTearDown(container.dispose);
    Future<void> openForm(ScheduleKind kind) async {
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: EventEditorPage(key: ValueKey(kind), kind: kind),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    final field = find.byKey(const ValueKey('event-title-field'));
    String title() => tester.widget<TextFormField>(field).controller!.text;
    await openForm(ScheduleKind.classSession);
    expect(title(), 'Botany');
    await tester.enterText(field, 'Plant anatomy');
    container.invalidate(academicTermsProvider);
    await tester.pumpAndSettle();
    expect(title(), 'Plant anatomy');

    await openForm(ScheduleKind.deadline);
    expect(title(), isEmpty);
    await tester.tap(find.widgetWithText(ActionChip, 'Botany'));
    await tester.pumpAndSettle();
    expect(title(), 'Botany');
  });

  testWidgets('new work uses optional profile defaults without roster codes', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final personalization = PlannerPersonalizationPreferences(
      work: WorkProfilePreferences(
        workplace: 'Synthetic workplace',
        occupation: 'Synthetic occupation',
        jobTitle: 'Synthetic role',
        usesRosterCodes: RosterCodeUsage.no,
      ),
    );
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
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
        child: const MaterialApp(
          home: EventEditorPage(kind: ScheduleKind.work),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final workDetailsSection = find.byKey(
      const ValueKey('work-details-section'),
    );
    await tester.scrollUntilVisible(
      workDetailsSection,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(workDetailsSection);
    await tester.pumpAndSettle();

    final workplaceField = tester.widget<TextFormField>(
      find.byKey(const ValueKey('work-employer-field')),
    );
    final roleField = tester.widget<TextFormField>(
      find.byKey(const ValueKey('work-role-field')),
    );
    expect(workplaceField.controller?.text, 'Synthetic workplace');
    expect(roleField.controller?.text, 'Synthetic role');
    expect(
      find.byKey(const ValueKey('work-code-legend-selector')),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('work-code-field')), findsNothing);
  });

  testWidgets('work profile leaves imported shift source intact on title edit', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final repository = ScheduleRepository(database);
    final original = ScheduleItem(
      id: 'synthetic-older-shift',
      kind: ScheduleKind.work,
      title: 'Early shift',
      startDate: CivilDate(2026, 2, 2),
      code: 'AM',
      codeMeaning: 'Flight references: SYN101',
      employerName: 'Original employer',
      timeZoneId: 'America/Barbados',
      intervals: [EventInterval.sameDay(startMinute: 360, endMinute: 720)],
    );
    await repository.save(original);
    final profile = PlannerPersonalizationPreferences(
      work: WorkProfilePreferences(
        workplace: 'New employer',
        jobTitle: 'New role',
        usesRosterCodes: RosterCodeUsage.no,
      ),
    );
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        appPreferencesProvider.overrideWith(
          (ref) async => AppPreferences(personalizationJson: profile.encode()),
        ),
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: EventEditorPage(kind: ScheduleKind.work, existing: original),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('event-title-field')),
      'Updated title',
    );
    await _saveEvent(tester);
    final saved = (await repository.getItems()).single;
    expect(saved.title, 'Updated title');
    expect(saved.employerName, original.employerName);
    expect(saved.jobRole, isNull);
    expect(saved.code, original.code);
    expect(saved.codeMeaning, original.codeMeaning);
    expect(saved.intervals, original.intervals);
  });

  testWidgets('new event form does not open the keyboard automatically', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: EventEditorPage(kind: ScheduleKind.work),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.testTextInput.isVisible, isFalse);
    expect(find.text('Shift title'), findsOneWidget);
    expect(find.byKey(const ValueKey('event-save-button')), findsOneWidget);
    expect(
      find.ancestor(
        of: find.byKey(const ValueKey('event-save-button')),
        matching: find.byType(ListView),
      ),
      findsNothing,
      reason: 'The primary save action stays anchored outside the form scroll.',
    );
    await tester.tap(find.byKey(const ValueKey('event-save-button')));
    await tester.pumpAndSettle();
    expect(find.text('Enter a shift title.'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('event-title-field')),
      'Morning',
    );
    await tester.pumpAndSettle();
    final start = find.byKey(const ValueKey('event-start-time-0'));
    await tester.ensureVisible(start);
    await tester.tap(start);
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isFalse);
  });

  testWidgets('choosing call-out on an entry activates its 1.5x rule', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: EventEditorPage(kind: ScheduleKind.work),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final category = find.byType(DropdownButtonFormField<WorkCategory>);
    await tester.ensureVisible(category);
    await tester.tap(category);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Call-out').last);
    await tester.pumpAndSettle();

    expect(find.text('Call-out'), findsOneWidget);
    expect(find.text('Add call-out'), findsOneWidget);
    expect(find.textContaining('1.5\u00d7 from the first hour'), findsOneWidget);
    expect(find.text('Repeat weekly'), findsNothing);
    expect(
      find.text('This call-out entry is credited at time-and-a-half (1.5×).'),
      findsNothing,
    );
  });

  testWidgets('a day-off form identifies the entry being added', (tester) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: EventEditorPage(
            kind: ScheduleKind.work,
            initialWorkCategory: WorkCategory.dayOff,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Add day off'), findsOneWidget);
    expect(find.text('Add shift'), findsNothing);
  });

  testWidgets('editing an event labels the primary action Save changes', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: EventEditorPage(
            kind: ScheduleKind.work,
            existing: ScheduleItem(
              id: 'synthetic-edit-label',
              kind: ScheduleKind.work,
              title: 'Synthetic shift',
              workCategory: WorkCategory.shift,
              startDate: CivilDate(2026, 11, 25),
              intervals: [
                EventInterval.sameDay(startMinute: 600, endMinute: 660),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Save changes'), findsOneWidget);
    expect(find.text('Save event'), findsNothing);
  });

  testWidgets('date buttons keep the full date available on a narrow phone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 720);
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
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: EventEditorPage(
            kind: ScheduleKind.work,
            initialDate: CivilDate(2026, 11, 17),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final startDate = tester.widget<Text>(
      find.byKey(const ValueKey('event-start-date-value')),
    );
    final endDate = tester.widget<Text>(
      find.byKey(const ValueKey('event-end-date-value')),
    );
    expect(startDate.maxLines, 2);
    expect(startDate.overflow, isNull);
    expect(endDate.maxLines, 2);
    expect(endDate.overflow, isNull);
  });

  testWidgets('new work shift date picker allows future dates', (tester) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: EventEditorPage(
            kind: ScheduleKind.work,
            initialDate: CivilDate(2026, 11, 30),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Start date'));
    await tester.pumpAndSettle();

    final datePicker = tester.widget<CalendarDatePicker>(
      find.byType(CalendarDatePicker),
    );
    expect(datePicker.lastDate, DateTime(2100, 12, 31));
  });

  testWidgets('work editor explains where to manage saved roster references', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: EventEditorPage(kind: ScheduleKind.work),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Work details'),
      360,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Work details'));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('manage-roster-references')),
      findsOneWidget,
    );
  });

  testWidgets('work interval controls remain compact on a narrow phone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 720);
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
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: EventEditorPage(kind: ScheduleKind.work),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final starts = tester.getRect(find.text('Starts'));
    final ends = tester.getRect(find.text('Ends'));
    expect(starts.left, greaterThanOrEqualTo(0));
    expect(ends.right, lessThanOrEqualTo(320));
    expect(
      find.ancestor(of: find.text('Starts'), matching: find.byType(Card)),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('new split interval starts after the existing interval', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(393, 852);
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
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: EventEditorPage(kind: ScheduleKind.work),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final addSplit = find.text('Add split interval');
    await tester.scrollUntilVisible(
      addSplit,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(addSplit);
    await tester.pumpAndSettle();

    expect(find.text('9:00 AM'), findsOneWidget);
    expect(find.text('5:00 PM'), findsOneWidget);
    expect(find.text('6:00 PM'), findsOneWidget);
    expect(find.text('10:00 PM'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('changing start date preserves a chosen end date', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: EventEditorPage(
            kind: ScheduleKind.work,
            initialDate: CivilDate(2026, 11, 17),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('End date'));
    await tester.pumpAndSettle();
    expect(find.byType(CalendarDatePicker), findsOneWidget);
    await tester.tap(find.text('20').last);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    final endDateBeforeStartChange = _dateButtonValue(tester, 'End date');

    await tester.tap(find.text('Start date'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('18').last);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    expect(_dateButtonValue(tester, 'End date'), endDateBeforeStartChange);
  });

  testWidgets('work time zone controls fit a narrow phone width', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 720);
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
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: EventEditorPage(kind: ScheduleKind.work),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final timeZoneHeading = find.text('Advanced');
    await tester.scrollUntilVisible(
      timeZoneHeading,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(timeZoneHeading);
    await tester.pumpAndSettle();
    await tester.tap(timeZoneHeading);
    await tester.pumpAndSettle();

    expect(find.text('Time zone'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('shift date and time pickers use the form field surface', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final theme = AppTheme.dark();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          scheduleDatabaseProvider.overrideWith((ref) {
            ref.onDispose(database.close);
            return database;
          }),
          deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
        ],
        child: MaterialApp(
          theme: theme,
          home: const EventEditorPage(kind: ScheduleKind.work),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final key in [
      'event-start-date-button',
      'event-end-date-button',
      'event-start-time-0',
      'event-end-time-0',
    ]) {
      final picker = find.byKey(ValueKey(key));
      final style = tester.widget<OutlinedButton>(picker).style!;
      expect(
        style.backgroundColor?.resolve({}),
        theme.inputDecorationTheme.fillColor,
      );
      expect(style.alignment, AlignmentDirectional.centerStart);
      expect(tester.getSize(picker).height, greaterThanOrEqualTo(48));
    }
    // Dispose the scope while Drift can still finish closing its streams.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('work time zone label sits clear of the input border', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const EventEditorPage(kind: ScheduleKind.work),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final advancedHeading = find.text('Advanced');
    await tester.scrollUntilVisible(
      advancedHeading,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(advancedHeading);
    await tester.pumpAndSettle();

    final label = find.text('Time zone');
    expect(label, findsOneWidget);
    expect(
      find.ancestor(of: label, matching: find.byType(TextFormField)),
      findsNothing,
    );
    final semantics = tester.ensureSemantics();
    expect(
      tester
          .getSemantics(find.byKey(const ValueKey('event-time-zone-field')))
          .label,
      contains('Time zone'),
    );
    semantics.dispose();
    expect(tester.takeException(), isNull);
  });

  testWidgets('work and study event forms group fields by task', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
      ],
    );
    addTearDown(container.dispose);

    for (final (kind, labels) in [
      (
        ScheduleKind.work,
        [
          'Essential details',
          'Date and time',
          'Work details',
          'Additional details',
        ],
      ),
      (
        ScheduleKind.classSession,
        ['Essential details', 'Date and time', 'Additional details'],
      ),
    ]) {
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: EventEditorPage(key: ValueKey(kind), kind: kind),
          ),
        ),
      );
      await tester.pumpAndSettle();

      if (kind == ScheduleKind.work) {
        expect(find.byKey(const ValueKey('work-employer-field')), findsNothing);
        expect(
          find.byKey(const ValueKey('work-code-assignment-field')),
          findsNothing,
        );
      }

      for (final label in labels) {
        if (label == 'Work details' || label == 'Additional details') {
          await tester.scrollUntilVisible(
            find.text(label),
            500,
            scrollable: find.byType(Scrollable).first,
          );
        }
        expect(find.text(label), findsOneWidget);
        if (label == 'Work details' || label == 'Additional details') {
          await tester.tap(find.text(label));
          await tester.pumpAndSettle();
        }
      }
    }
  });

  testWidgets('work form orders time, reminder, and color by importance', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(393, 1400);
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
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: EventEditorPage(kind: ScheduleKind.work),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final starts = tester.getRect(find.text('Starts'));
    final ends = tester.getRect(find.text('Ends'));
    final reminder = tester.getRect(find.text('Reminder'));
    final color = tester.getRect(find.text('Work color'));
    expect(reminder.top, greaterThan(ends.bottom));
    expect(color.top, greaterThan(reminder.bottom));
    expect(starts.top, greaterThan(0));
    expect(tester.takeException(), isNull);
  });

  testWidgets('call-out team uses only the saved occurrence and unique roles', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final item = ScheduleItem(
      id: 'synthetic-callout',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.callOut,
      title: 'Synthetic call-out',
      code: 'DA',
      employerName: 'Synthetic Air',
      startDate: CivilDate.fromDateTime(DateTime.now()),
      timeZoneId: 'America/Barbados',
      intervals: [EventInterval.sameDay(startMinute: 360, endMinute: 540)],
    );
    await ScheduleRepository(database).save(item);
    WorkOccurrenceCoworkers link(
      String id,
      CivilDate date,
      String employer,
      String code,
      List<String> names,
    ) => WorkOccurrenceCoworkers(
      shiftItemId: id,
      occurrenceDate: date,
      employerName: employer,
      rosterCode: code,
      coworkers: names,
    );
    final date = item.startDate;
    const workplace = 'Synthetic Air';
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWithValue(database),
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
        workOccurrenceCoworkersProvider.overrideWith((ref) => Stream.value([
          link(item.id, date, workplace, 'DA', ['Alpha', 'Beta', 'Gamma']),
          link('other', date, workplace, 'DA', ['Other shift']),
          link(item.id, date.addDays(1), workplace, 'DA', ['Other day']),
          link(item.id, date, 'Elsewhere', 'DA', ['Other workplace']),
          link(item.id, date, workplace, 'PM', ['Other code']),
        ])),
        supervisorProfilesProvider.overrideWith((ref) => Stream.value(const [
          SupervisorProfile(id: 'a', name: 'Alpha', type: SupervisorType.acting),
          SupervisorProfile(id: 'b', name: 'Beta'),
          SupervisorProfile(id: 'g1', name: 'Gamma'),
          SupervisorProfile(id: 'g2', name: 'Gamma', type: SupervisorType.acting),
        ])),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: EventEditorPage(kind: ScheduleKind.work, existing: item),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Additional details'),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Additional details'));
    await tester.pumpAndSettle();
    final team = find.byKey(const ValueKey('call-out-roster-team'));
    await tester.ensureVisible(team);
    await tester.pumpAndSettle();
    await tester.tap(find.text('On this roster (3)'));
    await tester.pumpAndSettle();
    expect(find.text('Alpha · Acting supervisor'), findsOneWidget);
    expect(find.text('Beta · Permanent supervisor'), findsOneWidget);
    expect(find.text('Gamma'), findsOneWidget);
    expect(find.descendant(of: team, matching: find.textContaining('Other')), findsNothing);
    await _saveEvent(tester);
    final saved = (await ScheduleRepository(database).getItems()).single;
    expect(saved.id, item.id);
    expect(saved.coworkers, isEmpty);
    expect(saved.supervisorName, isNull);
    // Dispose the scope before draining Drift's deferred stream cleanup.
    await tester.pumpWidget(const SizedBox.shrink());
    container.dispose();
    await tester.pump(const Duration(milliseconds: 1));
  });

  testWidgets('work form can select a saved supervisor profile', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 1000);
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
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
      ],
    );
    addTearDown(container.dispose);
    await container
        .read(supervisorRepositoryProvider)
        .save(
          const SupervisorProfile(
            id: 'synthetic-supervisor-profile',
            name: 'Synthetic Acting Supervisor',
            type: SupervisorType.acting,
            phone: '+1 246 555 0100',
          ),
        );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: EventEditorPage(kind: ScheduleKind.work),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Additional details'),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Additional details'));
    await tester.pumpAndSettle();

    final selector = find.byKey(const ValueKey('saved-supervisor-selector'));
    await tester.drag(find.byType(ListView).first, const Offset(0, -260));
    await tester.pumpAndSettle();
    await tester.ensureVisible(selector);
    await tester.pumpAndSettle();
    await tester.tap(selector);
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Synthetic Acting Supervisor'));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('supervisor-name-field')),
      findsNothing,
      reason: 'A saved supervisor selector replaces the duplicate name field.',
    );
    expect(
      tester
          .widget<TextFormField>(
            find.byKey(const ValueKey('supervisor-phone-field')),
          )
          .controller
          ?.text,
      '+1 246 555 0100',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('supervisor dropdown stays within a landscape form viewport', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(854, 393);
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
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
      ],
    );
    addTearDown(container.dispose);
    for (var index = 1; index <= 8; index++) {
      await container
          .read(supervisorRepositoryProvider)
          .save(
            SupervisorProfile(
              id: 'synthetic-landscape-supervisor-$index',
              name: 'Synthetic Supervisor $index',
              type: SupervisorType.acting,
            ),
          );
    }

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: EventEditorPage(kind: ScheduleKind.work),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Additional details'),
      260,
      scrollable: find.byType(Scrollable).first,
    );
    // A partially visible expansion row can sit under the sticky Save action.
    await Scrollable.ensureVisible(
      tester.element(find.text('Additional details')),
      alignment: 0.4,
    );
    await tester.pumpAndSettle();
    expect(find.text('Additional details').hitTestable(), findsOneWidget);
    await tester.tap(find.text('Additional details'));
    await tester.pumpAndSettle();
    final selector = find.byKey(const ValueKey('saved-supervisor-selector'));
    await tester.scrollUntilVisible(
      selector,
      220,
      scrollable: find.byType(Scrollable).first,
    );
    await Scrollable.ensureVisible(tester.element(selector), alignment: 0.4);
    await tester.pumpAndSettle();

    final dropdown = tester.widget<DropdownButton<String?>>(
      find.descendant(
        of: selector,
        matching: find.byType(DropdownButton<String?>),
      ),
    );
    expect(dropdown.menuMaxHeight, isNotNull);
    expect(dropdown.menuMaxHeight, lessThanOrEqualTo(221));
    expect(tester.getRect(selector).bottom, lessThanOrEqualTo(393));
    await tester.tap(selector);
    await tester.pumpAndSettle();
    expect(find.textContaining('Synthetic Supervisor 1'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'work event uses matching shift-code assignment and time guidance',
    (tester) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      final container = ProviderContainer(
        overrides: [
          scheduleDatabaseProvider.overrideWith((ref) {
            ref.onDispose(database.close);
            return database;
          }),
          deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
        ],
      );
      addTearDown(container.dispose);
      await container
          .read(workCodeLegendRepositoryProvider)
          .save(
            const WorkCodeLegend(
              id: 'test-legend',
              employer: 'Synthetic Air',
              code: 'R1',
              assignmentDetails: 'Synthetic arrivals and departures',
              startMinute: 360,
              endMinute: 840,
            ),
          );
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: EventEditorPage(kind: ScheduleKind.work),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextFormField).first,
        'Synthetic shift',
      );
      await tester.scrollUntilVisible(
        find.text('Work details'),
        400,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('Work details'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('work-employer-field')),
        'Synthetic Air',
      );
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('work-department-field')),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.enterText(
        find.byKey(const ValueKey('work-department-field')),
        'Synthetic ramp operations',
      );
      await tester.enterText(
        find.byKey(const ValueKey('work-role-field')),
        'Ramp agent',
      );
      final codeSelector = find.byKey(
        const ValueKey('work-code-legend-selector'),
      );
      await tester.scrollUntilVisible(
        codeSelector,
        400,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(codeSelector);
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('Synthetic Air · R1'));
      await tester.pumpAndSettle();
      await tester.pumpAndSettle();
      await _saveEvent(tester);
      expect(find.text('Enter a shift title.'), findsNothing);
      expect(find.text('Enter a time zone.'), findsNothing);
      expect(find.text('Choose at least one weekday.'), findsNothing);
      final saved =
          (await container.read(scheduleRepositoryProvider).getItems()).single;
      expect(saved.employerName, 'Synthetic Air');
      expect(saved.departmentName, 'Synthetic ramp operations');
      expect(saved.jobRole, 'Ramp agent');
      expect(saved.codeMeaning, 'Synthetic arrivals and departures');
      expect(saved.intervals, [
        EventInterval.sameDay(startMinute: 360, endMinute: 840),
      ]);
    },
  );

  testWidgets('call-out excludes day off and drops stale duties on code change', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(393, 852);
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
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
      ],
    );
    addTearDown(container.dispose);
    await container
        .read(workCodeLegendRepositoryProvider)
        .save(
          const WorkCodeLegend(
            id: 'synthetic-direct-select',
            employer: 'Synthetic Air',
            code: 'R2',
            assignmentDetails: '',
            timeWindows: [
              WorkCodeTimeWindow(startMinute: 360, endMinute: 540),
              WorkCodeTimeWindow(startMinute: 720, endMinute: 960),
            ],
          ),
        );


    await container.read(workCodeLegendRepositoryProvider).save(
      const WorkCodeLegend(
        id: 'synthetic-off',
        employer: 'Synthetic Air',
        code: 'OFF',
        assignmentDetails: 'Day off',
      ),
    );
    final item = ScheduleItem(
      id: 'synthetic-conversion',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.dayOff,
      title: 'Synthetic work',
      code: 'OFF',
      codeMeaning: 'Day off',
      employerName: 'Synthetic Air',
      startDate: CivilDate.fromDateTime(DateTime.now()),
      timeZoneId: 'America/Barbados',
      intervals: const [],
    );
    await container.read(scheduleRepositoryProvider).save(item);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: EventEditorPage(kind: ScheduleKind.work, existing: item),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final category = find.byType(DropdownButtonFormField<WorkCategory>);
    await tester.ensureVisible(category);
    await tester.tap(category);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Call-out').last);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Work details'),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Work details'));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('work-code-legend-selector')),
      findsOneWidget,
    );
    final selector = find.byKey(const ValueKey('work-code-legend-selector'));
    await tester.scrollUntilVisible(
      selector,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(selector);
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -180));
    await tester.pumpAndSettle();
    await tester.tap(selector);
    await tester.pumpAndSettle();
    expect(find.textContaining('Synthetic Air \u00b7 OFF'), findsNothing);
    await tester.tap(find.textContaining('Synthetic Air · R2'));
    await tester.pumpAndSettle();
    await _saveEvent(tester);
    final saved = (await container.read(scheduleRepositoryProvider).getItems()).single;
    expect(saved.id, item.id);
    expect(saved.workCategory, WorkCategory.callOut);
    expect(saved.code, 'R2');
    expect(saved.codeMeaning, isNull);
    expect(saved.intervals, [
      EventInterval.sameDay(startMinute: 360, endMinute: 540),
      EventInterval.sameDay(startMinute: 720, endMinute: 960),
    ]);
  });

  testWidgets('work form offers saved roster codes for direct selection', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(393, 852);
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
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
      ],
    );
    addTearDown(container.dispose);
    await container
        .read(workCodeLegendRepositoryProvider)
        .save(
          const WorkCodeLegend(
            id: 'synthetic-direct-select',
            employer: 'Synthetic Air',
            code: 'R2',
            assignmentDetails: 'Synthetic evening operations',
            flightIds: ['SYN-FLT-1'],
            timeWindows: [
              WorkCodeTimeWindow(startMinute: 360, endMinute: 540),
              WorkCodeTimeWindow(startMinute: 720, endMinute: 960),
            ],
          ),
        );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: EventEditorPage(kind: ScheduleKind.work),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('event-title-field')),
      'Synthetic selected roster code',
    );
    tester.testTextInput.hide();
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Work details'),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Work details'));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('work-code-legend-selector')),
      findsOneWidget,
    );
    final selector = find.byKey(const ValueKey('work-code-legend-selector'));
    await tester.scrollUntilVisible(
      selector,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(selector);
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -180));
    await tester.pumpAndSettle();
    await tester.tap(selector);
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Synthetic Air · R2'));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('work-code-field')),
      findsNothing,
      reason: 'Saved roster codes are selected, never retyped.',
    );
    expect(
      tester
          .widget<TextFormField>(
            find.byKey(const ValueKey('work-code-assignment-field')),
          )
          .controller
          ?.text,
      'Synthetic evening operations\nReferences: SYN-FLT-1',
    );
    expect(find.text('Work details · optional'), findsOneWidget);
    expect(
      find.textContaining(RegExp('flight|airline|duty', caseSensitive: false)),
      findsNothing,
    );
    final startsButton = find.byKey(const ValueKey('event-start-time-0'));
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 1400));
    await tester.pumpAndSettle();
    expect(startsButton, findsOneWidget);
    await Scrollable.ensureVisible(
      tester.element(startsButton),
      alignment: 0.5,
    );
    await tester.pumpAndSettle();
    await tester.tap(startsButton);
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.keyboard_outlined));
    await tester.pumpAndSettle();
    final timeFields = find.descendant(
      of: find.byType(TimePickerDialog),
      matching: find.byType(TextField),
    );
    expect(timeFields, findsNWidgets(2));
    await tester.enterText(timeFields.first, '7');
    await tester.enterText(timeFields.last, '30');
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await _saveEvent(tester);

    final savedItems = await container
        .read(scheduleRepositoryProvider)
        .getItems();
    expect(
      savedItems,
      isNotEmpty,
      reason: tester
          .widgetList<Text>(find.byType(Text))
          .map((widget) => widget.data)
          .where((text) => text != null)
          .join(' | '),
    );
    final saved = savedItems.single;
    expect(saved.code, 'R2');
    expect(
      saved.codeMeaning,
      'Synthetic evening operations\nReferences: SYN-FLT-1',
    );
    expect(saved.intervals, [
      EventInterval.sameDay(startMinute: 450, endMinute: 540),
      EventInterval.sameDay(startMinute: 720, endMinute: 960),
    ]);
  });
  testWidgets('saved seasonal code is chosen for the shift date', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(393, 852);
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
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
      ],
    );
    addTearDown(container.dispose);
    final repository = container.read(workCodeLegendRepositoryProvider);
    await repository.save(
      const WorkCodeLegend(
        id: 'seasonal-code-summer',
        employer: 'Synthetic Air',
        code: 'R3',
        assignmentDetails: 'Synthetic summer operation',
        timeWindows: [WorkCodeTimeWindow(startMinute: 360, endMinute: 840)],
        effectiveEndDate: CivilDate(2026, 11, 30),
      ),
    );
    await repository.save(
      const WorkCodeLegend(
        id: 'seasonal-code-winter',
        employer: 'Synthetic Air',
        code: 'R3',
        assignmentDetails: 'Synthetic winter operation',
        timeWindows: [WorkCodeTimeWindow(startMinute: 720, endMinute: 1200)],
        effectiveStartDate: CivilDate(2026, 12, 1),
      ),
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: EventEditorPage(
            kind: ScheduleKind.work,
            initialDate: CivilDate(2026, 12, 3),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('event-title-field')),
      'Synthetic winter shift',
    );
    tester.testTextInput.hide();
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Work details'),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Work details'));
    await tester.pumpAndSettle();
    final selector = find.byKey(const ValueKey('work-code-legend-selector'));
    await tester.scrollUntilVisible(
      selector,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(selector);
    await tester.pumpAndSettle();
    expect(find.textContaining('Synthetic winter operation'), findsOneWidget);
    expect(find.textContaining('Synthetic summer operation'), findsNothing);
    await tester.tap(find.textContaining('Synthetic winter operation'));
    await tester.pumpAndSettle();
    await _saveEvent(tester);
    final saved =
        (await container.read(scheduleRepositoryProvider).getItems()).single;
    expect(saved.code, 'R3');
    expect(saved.codeMeaning, 'Synthetic winter operation');
    expect(saved.intervals.single.startMinute, 720);
  });
  testWidgets('overlapping same-code variants require an explicit choice', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(393, 852);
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
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
      ],
    );
    addTearDown(container.dispose);
    final repository = container.read(workCodeLegendRepositoryProvider);
    await repository.save(
      const WorkCodeLegend(
        id: 'overlap-variant-one',
        employer: 'Synthetic Air North',
        code: 'R4',
        assignmentDetails: 'Synthetic early variant',
        timeWindows: [WorkCodeTimeWindow(startMinute: 360, endMinute: 540)],
        effectiveStartDate: CivilDate(2026, 11, 1),
        effectiveEndDate: CivilDate(2026, 12, 1),
      ),
    );
    await repository.save(
      const WorkCodeLegend(
        id: 'overlap-variant-two',
        employer: 'Synthetic Air South',
        code: 'R4',
        assignmentDetails: 'Synthetic late variant',
        timeWindows: [WorkCodeTimeWindow(startMinute: 720, endMinute: 960)],
        effectiveStartDate: CivilDate(2026, 11, 20),
        effectiveEndDate: CivilDate(2026, 12, 15),
      ),
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: EventEditorPage(
            kind: ScheduleKind.work,
            initialDate: CivilDate(2026, 11, 25),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('event-title-field')),
      'Synthetic ambiguous shift',
    );
    tester.testTextInput.hide();
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Work details'),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Work details'));
    await tester.pumpAndSettle();
    final selector = find.byKey(const ValueKey('work-code-legend-selector'));
    final dropdown = tester.widget<DropdownButtonFormField<String?>>(selector);
    expect(dropdown.initialValue, isNull);
    await tester.scrollUntilVisible(
      selector,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(selector);
    await tester.pumpAndSettle();
    await tester.tap(selector);
    await tester.pumpAndSettle();
    expect(find.textContaining('Synthetic early variant'), findsOneWidget);
    expect(find.textContaining('Synthetic late variant'), findsOneWidget);
    await tester.tap(find.textContaining('Synthetic late variant'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextFormField>(
            find.byKey(const ValueKey('work-code-assignment-field')),
          )
          .controller
          ?.text,
      'Synthetic late variant',
    );
    await _saveEvent(tester);
    final saved =
        (await container.read(scheduleRepositoryProvider).getItems()).single;
    expect(saved.code, 'R4');
    expect(saved.intervals.single.startMinute, 720);
    expect(saved.codeMeaning, 'Synthetic late variant');
  });
  testWidgets('work form allows manual code entry with no matching legend', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(393, 852);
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
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
      ],
    );
    addTearDown(container.dispose);
    await container
        .read(workCodeLegendRepositoryProvider)
        .save(
          const WorkCodeLegend(
            id: 'synthetic-unrelated-legend',
            employer: 'Synthetic Air',
            code: 'SAVED',
            assignmentDetails: 'Synthetic saved definition',
            startMinute: 360,
            endMinute: 840,
          ),
        );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: EventEditorPage(kind: ScheduleKind.work),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('event-title-field')),
      'Synthetic manual-code shift',
    );
    tester.testTextInput.hide();
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Work details'),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Work details'));
    await tester.pumpAndSettle();
    final manualToggle = find.byKey(
      const ValueKey('manual-roster-code-toggle'),
    );
    await tester.scrollUntilVisible(
      manualToggle,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(manualToggle);
    await tester.pumpAndSettle();
    final codeField = find.byKey(const ValueKey('work-code-field'));
    await tester.scrollUntilVisible(
      codeField,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(codeField, 'CUSTOM');
    await _saveEvent(tester);
    final saved =
        (await container.read(scheduleRepositoryProvider).getItems()).single;
    expect(saved.code, 'CUSTOM');
  });

  testWidgets('editing split overnight work preserves end-day offsets', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final repository = ScheduleRepository(database);
    final item = ScheduleItem(
      id: 'synthetic-split-overnight',
      kind: ScheduleKind.work,
      title: 'Synthetic split overnight shift',
      startDate: CivilDate(2026, 11, 5),
      timeZoneId: 'America/Barbados',
      intervals: const [
        EventInterval(
          startDayOffset: 0,
          startMinute: 360,
          endDayOffset: 0,
          endMinute: 540,
        ),
        EventInterval(
          startDayOffset: 0,
          startMinute: 720,
          endDayOffset: 1,
          endMinute: 120,
        ),
      ],
    );
    await repository.save(item);
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: EventEditorPage(kind: ScheduleKind.work, existing: item),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      _saveButton(tester),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    await _saveEvent(tester);

    final saved = (await repository.getItems()).single;
    expect(saved.intervals, item.intervals);
    expect(saved.intervals.last.endDayOffset, 1);
  });

  testWidgets('editing a completed shift preserves its completion record', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final repository = ScheduleRepository(database);
    const actual = EventInterval(
      startDayOffset: 0,
      startMinute: 720,
      endDayOffset: 0,
      endMinute: 1020,
    );
    final item = ScheduleItem(
      id: 'synthetic-completed-shift',
      kind: ScheduleKind.work,
      title: 'Completed shift',
      startDate: CivilDate(2026, 11, 18),
      timeZoneId: 'America/Barbados',
      intervals: const [
        EventInterval(
          startDayOffset: 0,
          startMinute: 720,
          endDayOffset: 0,
          endMinute: 960,
        ),
      ],
      actualIntervals: const [actual],
      isCompleted: true,
    );
    await repository.save(item);
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: EventEditorPage(kind: ScheduleKind.work, existing: item),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _saveEvent(tester);

    final saved = (await repository.getItems()).single;
    expect(saved.isCompleted, isTrue);
    expect(saved.actualIntervals, const [actual]);
  });

  testWidgets('study color can be changed from the class add form', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: EventEditorPage(kind: ScheduleKind.classSession),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('e.g. Chemistry lecture'), findsOneWidget);
    expect(find.text('Study color'), findsOneWidget);
    expect(find.text('10:00 AM'), findsOneWidget);
    expect(find.text('11:30 AM'), findsOneWidget);
    await tester.tap(find.byTooltip('Choose Study color'));
    await tester.pumpAndSettle();
    expect(find.text('Choose a calendar color'), findsOneWidget);
    expect(find.byType(Slider), findsNothing);
    expect(find.bySemanticsLabel('Violet calendar color'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('calendar-color-violet')));
    await tester.pumpAndSettle();

    expect(
      (await PreferencesRepository(database).load()).schoolColor,
      0xFF7C4DFF,
    );
  });

  testWidgets('large text separates time and daylight-saving controls', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2400);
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
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.3)),
          child: const MaterialApp(
            home: EventEditorPage(kind: ScheduleKind.classSession),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final timeHeading = find.text('Time');
    final startsLabel = find.text('Starts');
    final endsLabel = find.text('Ends');
    final daylightSavingLabel = find.text('If the clock time repeats');
    await tester.ensureVisible(daylightSavingLabel);
    await tester.pumpAndSettle();

    expect(
      tester.getTopLeft(daylightSavingLabel).dy,
      greaterThan(tester.getBottomRight(timeHeading).dy),
    );
    await tester.ensureVisible(startsLabel);
    await tester.pumpAndSettle();
    final startsRect = tester.getRect(startsLabel);
    final endsRect = tester.getRect(endsLabel);
    expect(
      endsRect.top,
      greaterThanOrEqualTo(startsRect.bottom),
      reason: 'Large text should stack start and end time controls.',
    );
    expect(tester.takeException(), isNull);
  });

  for (final kind in [
    ScheduleKind.work,
    ScheduleKind.classSession,
    ScheduleKind.deadline,
  ]) {
    testWidgets('$kind editor renders at 175 percent text scale', (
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
          deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(1.75)),
            child: MaterialApp(home: EventEditorPage(kind: kind)),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        tester.takeException(),
        isNull,
        reason:
            '$kind editor should remain scrollable without layout overflow.',
      );
      await tester.scrollUntilVisible(
        find.text('Additional details'),
        320,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Additional details'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('timed examination form keeps detail sections usable at 175%', (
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
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.75)),
          child: const MaterialApp(
            home: EventEditorPage(
              kind: ScheduleKind.deadline,
              initialDeadlineType: DeadlineType.examination,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('School item'), findsOneWidget);
    expect(find.text('Examination'), findsOneWidget);
    expect(find.text('Date and time'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.scrollUntilVisible(
      find.text('Additional details'),
      320,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Additional details'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('work entry saves the selected local reminder', (tester) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
        localReminderServiceProvider.overrideWith(
          (ref) => _TestReminderService(),
        ),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: EventEditorPage(kind: ScheduleKind.work),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, 'QA shift');
    await tester.scrollUntilVisible(
      find.text('Reminder'),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byType(DropdownButtonFormField<int?>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('15 minutes before').last);
    await tester.pumpAndSettle();
    tester.testTextInput.hide();
    await tester.scrollUntilVisible(
      _saveButton(tester),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(_saveButton(tester));
    await _saveEvent(tester);

    final saved =
        (await container.read(scheduleRepositoryProvider).getItems()).single;
    expect(saved.reminderMinutesBefore, 15);
  });

  testWidgets('denied reminder permission does not discard a saved event', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final reminders = _DeniedReminderService();
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
        localReminderServiceProvider.overrideWithValue(reminders),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: EventEditorPage(kind: ScheduleKind.work),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, 'QA shift');
    await tester.scrollUntilVisible(
      find.text('Reminder'),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byType(DropdownButtonFormField<int?>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('15 minutes before').last);
    await tester.pumpAndSettle();
    tester.testTextInput.hide();
    await tester.scrollUntilVisible(
      _saveButton(tester),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(_saveButton(tester));
    await _saveEvent(tester);

    final saved =
        (await container.read(scheduleRepositoryProvider).getItems()).single;
    expect(saved.title, 'QA shift');
    expect(saved.reminderMinutesBefore, 15);
    expect(reminders.permissionRequests, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('legacy event needs explicit time-zone review before saving', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final repository = ScheduleRepository(database);
    final legacy = ScheduleItem(
      id: 'legacy-event-without-zone',
      kind: ScheduleKind.work,
      title: 'Legacy shift',
      startDate: CivilDate(2026, 11, 5),
      intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 1020)],
    );
    await repository.save(legacy);
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: EventEditorPage(kind: ScheduleKind.work, existing: legacy),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, -1800));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, -900));
    await tester.pumpAndSettle();
    expect(find.text('Time zone'), findsOneWidget);
    expect(find.text('Time zone · IANA ID'), findsNothing);
    final timeZoneField = tester.widget<TextFormField>(
      find.byKey(const ValueKey('event-time-zone-field')),
    );
    expect(timeZoneField.controller!.text, isEmpty);

    await tester.ensureVisible(_saveButton(tester));
    await _saveEvent(tester);
    expect(find.text('Enter a time zone.'), findsOneWidget);
    expect((await repository.getItems()).single.timeZoneId, isNull);

    final confirmZone = find.text('Use device time zone: America/Barbados');
    await tester.ensureVisible(confirmZone);
    await tester.tap(confirmZone);
    await tester.pumpAndSettle();
    await tester.ensureVisible(_saveButton(tester));
    await _saveEvent(tester);

    expect((await repository.getItems()).single.timeZoneId, 'America/Barbados');
  });

  testWidgets('manual work entry saves its default interval in local SQLite', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: EventEditorPage(kind: ScheduleKind.work),
        ),
      ),
    );
    await tester.enterText(
      find.byType(TextFormField).first,
      'Synthetic ramp shift',
    );
    tester.testTextInput.hide();
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Work details'),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Work details'));
    await tester.pumpAndSettle();
    final meaningField = find.widgetWithText(
      TextFormField,
      'Work details · optional',
    );
    await tester.scrollUntilVisible(
      meaningField,
      400,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(meaningField, 'Synthetic roster code meaning');
    tester.testTextInput.hide();
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Additional details'),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('Additional details'));
    await tester.tap(find.text('Additional details'));
    await tester.pumpAndSettle();
    final reportingField = find.widgetWithText(
      TextFormField,
      'Reporting instructions · optional',
    );
    await tester.scrollUntilVisible(
      reportingField,
      400,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(reportingField, 'Synthetic report at north gate');
    tester.testTextInput.hide();
    await tester.pumpAndSettle();
    for (final (label, value) in [
      ('Supervisor · optional', 'Synthetic supervisor'),
      ('Supervisor phone · optional', '+1 246 555 0100'),
      ('Shift contact · optional', 'Synthetic operations desk'),
      ('Contact phone · optional', '+1 246 555 0101'),
    ]) {
      final field = find.widgetWithText(TextFormField, label);
      await tester.scrollUntilVisible(
        field,
        400,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.enterText(field, value);
      tester.testTextInput.hide();
      await tester.pumpAndSettle();
    }
    await _saveEvent(tester);

    final saved = await container.read(scheduleRepositoryProvider).getItems();
    expect(saved, hasLength(1));
    expect(saved.single.title, 'Synthetic ramp shift');
    expect(saved.single.intervals, [
      EventInterval.sameDay(startMinute: 540, endMinute: 1020),
    ]);
    expect(saved.single.timeZoneId, 'America/Barbados');
    expect(saved.single.codeMeaning, 'Synthetic roster code meaning');
    expect(saved.single.reportingInstruction, 'Synthetic report at north gate');
    expect(saved.single.supervisorName, 'Synthetic supervisor');
    expect(saved.single.supervisorPhone, '+1 246 555 0100');
    expect(saved.single.contactName, 'Synthetic operations desk');
    expect(saved.single.contactPhone, '+1 246 555 0101');
  });

  testWidgets('new work form does not offer a standalone overtime entry', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: EventEditorPage(kind: ScheduleKind.work),
        ),
      ),
    );
    await tester.enterText(find.byType(TextFormField).first, 'Synthetic OT');
    tester.testTextInput.hide();
    await tester.pumpAndSettle();

    final categoryField = find.byType(DropdownButtonFormField<WorkCategory>);
    await tester.ensureVisible(categoryField);
    await tester.tap(categoryField);
    await tester.pumpAndSettle();
    expect(find.text('Overtime'), findsNothing);
  });

  testWidgets('call-out saves separately from an existing day off', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final repository = ScheduleRepository(database);
    final today = CivilDate.fromDateTime(DateTime.now());
    final dayOff = ScheduleItem(
      id: 'synthetic-existing-day-off',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.dayOff,
      title: 'Scheduled day off',
      startDate: today,
      intervals: const [],
    );
    await repository.save(dayOff);
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: EventEditorPage(kind: ScheduleKind.work),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey('event-title-field')),
      'Extra cover',
    );
    tester.testTextInput.hide();
    await tester.pumpAndSettle();
    final categoryField = find.byType(DropdownButtonFormField<WorkCategory>);
    await tester.ensureVisible(categoryField);
    await tester.tap(categoryField);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Call-out').last);
    await tester.pumpAndSettle();

    expect(find.text('Add call-out'), findsOneWidget);
    expect(
      find.text('This call-out entry is credited at time-and-a-half (1.5×).'),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
    expect(find.byType(EventEditorPage), findsOneWidget);
    expect(find.text('Work type'), findsOneWidget);
    expect(find.text('Roster entry'), findsNothing);
    await tester.drag(find.byType(ListView).first, const Offset(0, 1000));
    await tester.pumpAndSettle();
    expect(_fieldLabel(tester, 'event-title-field'), 'Shift title');
    await tester.enterText(find.byKey(const ValueKey('event-title-field')), '');
    tester.testTextInput.hide();
    await tester.pumpAndSettle();
    await _saveEvent(tester);
    expect(find.text('Enter a shift title.'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('event-title-field')),
      'Extra cover',
    );
    tester.testTextInput.hide();
    await tester.pumpAndSettle();
    await _saveEvent(tester);

    final saved = await repository.getItems();
    expect(saved, hasLength(2));
    expect(
      saved.firstWhere((item) => item.id == dayOff.id).title,
      dayOff.title,
    );
    final callOut = saved.singleWhere(
      (item) => item.workCategory == WorkCategory.callOut,
    );
    expect(callOut.title, 'Extra cover');
    expect(callOut.hasNoTime, isFalse);
    expect(callOut.intervals, hasLength(1));
  });

  testWidgets('converting all-day work entries to timed types stays editable', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final repository = ScheduleRepository(database);
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
      ],
    );
    addTearDown(container.dispose);

    final cases = <(WorkCategory, WorkCategory, String)>[
      (WorkCategory.dayOff, WorkCategory.shift, 'Shift'),
      (WorkCategory.restDay, WorkCategory.training, 'Training'),
      (WorkCategory.leave, WorkCategory.callOut, 'Call-out'),
    ];

    for (final (sourceCategory, targetCategory, targetLabel) in cases) {
      final item = ScheduleItem(
        id: 'synthetic-empty-$sourceCategory-to-$targetCategory',
        kind: ScheduleKind.work,
        workCategory: sourceCategory,
        title: 'Synthetic all-day work entry',
        startDate: CivilDate.fromDateTime(DateTime.now()),
        timeZoneId: 'America/Barbados',
        intervals: const [],
      );
      await repository.save(item);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: EventEditorPage(
              key: ValueKey(item.id),
              kind: ScheduleKind.work,
              existing: item,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      final categoryField = find.byType(DropdownButtonFormField<WorkCategory>);
      await tester.ensureVisible(categoryField);
      await tester.tap(categoryField);
      await tester.pumpAndSettle();
      await tester.tap(find.text(targetLabel).last);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('event-start-time-0')), findsOneWidget);
      expect(find.byKey(const ValueKey('event-end-time-0')), findsOneWidget);
    }
  });

  testWidgets('legacy overtime entry remains editable without conversion', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final repository = ScheduleRepository(database);
    final legacyOvertime = ScheduleItem(
      id: 'legacy-standalone-overtime',
      kind: ScheduleKind.work,
      title: 'Legacy overtime cover',
      startDate: CivilDate(2026, 11, 12),
      timeZoneId: 'America/Barbados',
      intervals: [EventInterval.sameDay(startMinute: 1080, endMinute: 1200)],
      workCategory: WorkCategory.overtime,
    );
    await repository.save(legacyOvertime);
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: EventEditorPage(
            kind: ScheduleKind.work,
            existing: legacyOvertime,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final categoryField = find.byType(DropdownButtonFormField<WorkCategory>);
    expect(find.text('Overtime'), findsOneWidget);
    await tester.ensureVisible(categoryField);
    await tester.tap(categoryField);
    await tester.pumpAndSettle();
    expect(find.text('Overtime'), findsWidgets);
    await tester.tap(find.text('Overtime').last);
    await tester.pumpAndSettle();
    await _saveEvent(tester);

    final saved = (await repository.getItems()).single;
    expect(saved.id, legacyOvertime.id);
    expect(saved.workCategory, WorkCategory.overtime);
    expect(saved.intervals, legacyOvertime.intervals);
    expect(tester.takeException(), isNull);
  });

  testWidgets('work editor saves an all-day rest day without fake hours', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: EventEditorPage(kind: ScheduleKind.work),
        ),
      ),
    );
    await tester.enterText(find.byType(TextFormField).first, 'Roster rest day');
    await tester.tap(find.byType(DropdownButtonFormField<WorkCategory>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rest day').last);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Rest day · all day'),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Starts'), findsNothing);
    expect(find.text('Rest day · all day'), findsOneWidget);
    tester.testTextInput.hide();
    await tester.drag(find.byType(ListView), const Offset(0, -1600));
    await tester.pumpAndSettle();
    await _saveEvent(tester);

    final saved =
        (await container.read(scheduleRepositoryProvider).getItems()).single;
    expect(saved.workCategory, WorkCategory.restDay);
    expect(saved.hasNoTime, isTrue);
    expect(saved.intervals, isEmpty);
  });

  testWidgets('assignment editor saves a date-only deadline', (tester) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: EventEditorPage(
            kind: ScheduleKind.deadline,
            initialDeadlineType: DeadlineType.assignment,
          ),
        ),
      ),
    );
    await tester.enterText(
      find.byType(TextFormField).first,
      'Synthetic biology assignment',
    );
    await tester.pumpAndSettle();
    expect(find.text('Assignment · due this day'), findsOneWidget);
    expect(find.text('Due date'), findsOneWidget);
    expect(find.text('Start date'), findsNothing);
    expect(find.text('Starts'), findsNothing);
    tester.testTextInput.hide();
    await tester.drag(find.byType(ListView), const Offset(0, -1600));
    await tester.pumpAndSettle();
    await _saveEvent(tester);

    final saved =
        (await container.read(scheduleRepositoryProvider).getItems()).single;
    expect(saved.kind, ScheduleKind.deadline);
    expect(saved.deadlineType, DeadlineType.assignment);
    expect(saved.hasNoTime, isTrue);
    expect(saved.intervals, isEmpty);
  });

  testWidgets('examination editor saves a timed school event', (tester) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: EventEditorPage(
            kind: ScheduleKind.deadline,
            initialDeadlineType: DeadlineType.examination,
          ),
        ),
      ),
    );
    await tester.enterText(
      find.byType(TextFormField).first,
      'Synthetic biology exam',
    );
    tester.testTextInput.hide();
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Additional details'),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('Additional details'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Additional details'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('event-code-field')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(
      find.byKey(const ValueKey('event-code-field')),
      'CS 101',
    );
    await tester.pumpAndSettle();
    tester.testTextInput.hide();
    await tester.drag(find.byType(ListView), const Offset(0, -1600));
    await tester.pumpAndSettle();
    await _saveEvent(tester);

    final saved =
        (await container.read(scheduleRepositoryProvider).getItems()).single;
    expect(saved.kind, ScheduleKind.deadline);
    expect(saved.deadlineType, DeadlineType.examination);
    expect(saved.code, 'CS 101');
    expect(saved.hasNoTime, isFalse);
    expect(saved.intervals, hasLength(1));
  });

  testWidgets('weekly class entry saves the selected weekday', (tester) async {
    final semantics = tester.ensureSemantics();
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: EventEditorPage(
            kind: ScheduleKind.classSession,
            initialDate: CivilDate(2026, 11, 6),
          ),
        ),
      ),
    );
    await tester.enterText(
      find.byType(TextFormField).first,
      'Synthetic lecture',
    );
    await tester.drag(find.byType(ListView), const Offset(0, -1200));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Repeat weekly'));
    await tester.tap(find.byType(SwitchListTile).first);
    await tester.pumpAndSettle();
    expect(find.byType(FilterChip), findsWidgets);
    final tuesday = find.byType(FilterChip).at(1);
    await tester.scrollUntilVisible(
      tuesday,
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(tuesday);
    tester.testTextInput.hide();
    await tester.pumpAndSettle();
    final tuesdayNode = tester.getSemantics(find.bySemanticsLabel('Tuesday'));
    expect(
      tuesdayNode.getSemanticsData().flagsCollection.isSelected,
      Tristate.isTrue,
    );
    expect(find.bySemanticsLabel('Thursday'), findsOneWidget);
    await tester.drag(find.byType(ListView), const Offset(0, -1600));
    await tester.pumpAndSettle();
    await _saveEvent(tester);

    final saved = await container.read(scheduleRepositoryProvider).getItems();
    expect(saved.single.kind, ScheduleKind.classSession);
    expect(saved.single.startDate, const CivilDate(2026, 11, 6));
    expect(saved.single.recurrence?.weekdays, {DateTime.tuesday});
    semantics.dispose();
  });

  testWidgets('weekly class entry saves an optional recurrence end date', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: EventEditorPage(kind: ScheduleKind.classSession),
        ),
      ),
    );
    await tester.enterText(find.byType(TextFormField).first, 'Term class');
    for (
      var attempt = 0;
      attempt < 4 && find.text('Repeat weekly').evaluate().isEmpty;
      attempt++
    ) {
      await tester.drag(find.byType(ListView), const Offset(0, -400));
      await tester.pumpAndSettle();
    }
    expect(find.text('Repeat weekly'), findsOneWidget);
    await tester.ensureVisible(find.text('Repeat weekly'));
    await tester.drag(find.byType(ListView).first, const Offset(0, -120));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(SwitchListTile).first);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('End date · optional'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.drag(find.byType(ListView), const Offset(0, -180));
    await tester.pumpAndSettle();
    expect(find.byType(FilterChip), findsNWidgets(7));
    final tuesday = find.byType(FilterChip).at(1);
    await tester.tap(tuesday);
    final endDate = find.text('End date · optional');
    await Scrollable.ensureVisible(tester.element(endDate), alignment: 0.5);
    await tester.pumpAndSettle();
    await tester.tap(endDate);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Next month'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('25').last);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    tester.testTextInput.hide();
    await tester.drag(find.byType(ListView), const Offset(0, -1600));
    await tester.pumpAndSettle();
    await _saveEvent(tester);

    final saved = await container.read(scheduleRepositoryProvider).getItems();
    expect(saved.single.recurrence?.until, isNotNull);
    expect(
      saved.single.recurrence!.until!.compareTo(saved.single.startDate),
      greaterThanOrEqualTo(0),
    );
    expect(saved.single.recurrence!.until!.day, 25);
  });

  testWidgets('academic term bounds a recurring class from an outside date', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
      ],
    );
    addTearDown(container.dispose);
    final term = AcademicTerm(
      id: 'synthetic-term',
      institution: 'Example University',
      name: 'Autumn Term',
      startDate: CivilDate(2026, 9, 1),
      endDate: CivilDate(2026, 12, 15),
    );
    await container.read(academicTermRepositoryProvider).save(term);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: EventEditorPage(
            kind: ScheduleKind.classSession,
            initialDate: CivilDate(2026, 8, 15),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextFormField).first,
      'Synthetic term class',
    );
    await tester.scrollUntilVisible(
      find.text('Repeat weekly'),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.drag(find.byType(ListView).first, const Offset(0, -120));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Repeat weekly'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, -180));
    await tester.pumpAndSettle();
    expect(find.byType(FilterChip), findsNWidgets(7));
    final monday = find.byType(FilterChip).first;
    await tester.tap(monday);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Additional details'),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('Additional details'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Additional details'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('academic-term-field')),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const ValueKey('academic-term-field')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Example University · Autumn Term'));
    await tester.pumpAndSettle();
    expect(find.text('Example University · Autumn Term'), findsOneWidget);

    await _saveEvent(tester);

    final saved =
        (await container.read(scheduleRepositoryProvider).getItems()).single;
    expect(saved.academicTermId, term.id);
    expect(saved.startDate, term.startDate);
    expect(saved.recurrence?.until, term.endDate);
  });
}

String _dateButtonValue(WidgetTester tester, String label) {
  final texts = tester
      .widgetList<Text>(find.byType(Text))
      .map((text) => text.data)
      .toList();
  return texts[texts.indexOf(label) + 1]!;
}

String? _fieldLabel(WidgetTester tester, String key) {
  final decorator = tester.widget<InputDecorator>(
    find.descendant(
      of: find.byKey(ValueKey(key)),
      matching: find.byType(InputDecorator),
    ),
  );
  return decorator.decoration.labelText;
}

Future<void> _saveEvent(WidgetTester tester) async {
  final button = _saveButton(tester);
  final scrollable = find.byType(Scrollable).first;
  await tester.scrollUntilVisible(button, 400, scrollable: scrollable);
  // Give the bottom form action enough inset from the test viewport edge.
  await tester.drag(scrollable, const Offset(0, -80));
  await tester.pumpAndSettle();
  await tester.tap(button, warnIfMissed: false);
  await tester.pumpAndSettle();
}

Finder _saveButton(WidgetTester tester) {
  final saveChanges = find.text('Save changes');
  return saveChanges.evaluate().isNotEmpty
      ? saveChanges
      : find.text('Save event');
}
