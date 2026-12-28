import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/application/dependencies.dart';
import 'package:shift_study/data/preferences_repository.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/presentation/screens/app_settings_page.dart';
import 'package:shift_study/presentation/screens/planner_setup_page.dart';
import 'package:shift_study/presentation/screens/settings_page.dart';
import 'package:shift_study/presentation/widgets/shift_brand_mark.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<({ScheduleDatabase database, ProviderContainer container})>
  setup() async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
      ],
    );
    return (database: database, container: container);
  }

  testWidgets('Planner setup shares focus and adapts existing destinations', (
    tester,
  ) async {
    final state = await setup();
    addTearDown(state.container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: state.container,
        child: const MaterialApp(
          home: PlannerSetupPage(mode: ScheduleMode.workAndSchool),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Work directory'), findsOneWidget);
    expect(find.text('Academic terms'), findsOneWidget);
    await tester.tap(find.text('Schedule focus'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('School'));
    await tester.pumpAndSettle();
    expect(find.text('Work directory'), findsNothing);
    expect(find.text('Study profile'), findsOneWidget);
    await tester.tap(find.text('Academic terms'));
    await tester.pumpAndSettle();
    expect(find.byType(AppBar), findsOneWidget);
    expect(find.text('Academic terms'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Study profile'), findsOneWidget);
  });

  testWidgets('Personal planner hides the empty profile until focus changes', (
    tester,
  ) async {
    final state = await setup();
    addTearDown(state.container.dispose);
    final preferences = state.container.read(preferencesRepositoryProvider);
    await preferences.setScheduleMode(ScheduleMode.personalPlanner);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: state.container,
        child: const MaterialApp(
          home: PlannerSetupPage(mode: ScheduleMode.workAndSchool),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Personal planner'), findsOneWidget);
    expect(find.byIcon(Icons.badge_outlined), findsNothing);
    expect(find.text('Work directory'), findsNothing);
    expect(find.text('Academic terms'), findsNothing);

    await tester.tap(find.text('Schedule focus'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Work'));
    await tester.pumpAndSettle();
    expect((await preferences.load()).scheduleMode, ScheduleMode.workOnly);
    expect(find.text('Workplace, role and schedule style'), findsOneWidget);
    await tester.tap(find.text('Work profile'));
    await tester.pumpAndSettle();
    expect(find.text('Workplace or employer'), findsOneWidget);
    expect(find.text('School or institution'), findsNothing);
  });

  testWidgets('More uses a modest brand header and flat navigation rows', (
    tester,
  ) async {
    final state = await setup();
    addTearDown(state.container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: state.container,
        child: const MaterialApp(
          home: Scaffold(body: SettingsPage(mode: ScheduleMode.workAndSchool)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(Card), findsNothing);
    expect(find.byType(StudyShiftBrandMark), findsOneWidget);
    expect(find.byType(StudyShiftWordmark), findsOneWidget);
    for (final title in [
      'Find an event',
      'Home-screen widgets',
      'Planner setup',
      'Smart Import',
      'Export calendar',
      'Data & storage',
      'Settings',
      'About StudyShift',
    ]) {
      expect(find.text(title), findsOneWidget);
    }
    expect(find.text('Schedules, rosters, exams and timetables'), findsNothing);
    expect(find.text('Search your schedule'), findsNothing);
    expect(find.text('App'), findsOneWidget);
  });

  testWidgets('Settings is a flat category directory with dedicated pages', (
    tester,
  ) async {
    final state = await setup();
    addTearDown(state.container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: state.container,
        child: const MaterialApp(
          home: AppSettingsPage(mode: ScheduleMode.workAndSchool),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(Card), findsNothing);
    for (final title in [
      'Preferences',
      'Notifications and privacy',
      'Application',
      'General',
      'Appearance',
      'Weather & location',
      'Notifications & reminders',
      'Security & privacy',
      'App updates',
      'Advanced',
    ]) {
      expect(find.text(title), findsOneWidget);
    }
    expect(find.text('Time format'), findsNothing);
    expect(find.text('Color theme'), findsNothing);

    await tester.tap(find.text('Appearance'));
    await tester.pumpAndSettle();
    expect(find.text('App theme'), findsOneWidget);
    expect(find.text('Color theme'), findsOneWidget);
    expect(find.text('Stylish Blue'), findsOneWidget);
    expect(find.text('Preview'), findsOneWidget);
    expect(find.text('Home-screen widgets'), findsNothing);
    expect(find.text('Widget appearance'), findsNothing);
    expect(find.textContaining('Good '), findsOneWidget);
    expect(find.text('Morning shift'), findsOneWidget);
    expect(find.text('9:00 AM – 1:00 PM · Work'), findsOneWidget);
    expect(
      tester.getSize(find.byKey(const Key('appearance-theme-preview'))).height,
      allOf(greaterThanOrEqualTo(120), lessThan(200)),
    );
    expect(find.byType(Card), findsOneWidget);
  });

  testWidgets(
    'General contains preferences without a duplicate planner route',
    (tester) async {
      final state = await setup();
      addTearDown(state.container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: state.container,
          child: const MaterialApp(
            home: AppSettingsPage(mode: ScheduleMode.workAndSchool),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('General'));
      await tester.pumpAndSettle();

      expect(find.text('Time format'), findsOneWidget);
      expect(find.text('Schedule focus'), findsOneWidget);
      expect(find.text('Planner setup'), findsNothing);
      expect(find.text('Manage your planner profile'), findsNothing);
    },
  );
}
