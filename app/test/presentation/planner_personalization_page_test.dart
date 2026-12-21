import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/application/dependencies.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/data/preferences_repository.dart';
import 'package:shift_study/presentation/screens/planner_personalization_page.dart';

void main() {
  testWidgets('clears stale save feedback when planner details are reopened', (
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
    final messengerKey = GlobalKey<ScaffoldMessengerState>();

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          scaffoldMessengerKey: messengerKey,
          home: Builder(
            builder: (context) => Scaffold(
              body: Column(
                children: [
                  TextButton(
                    onPressed: () => messengerKey.currentState!.showSnackBar(
                      const SnackBar(
                        content: Text('Planner details saved'),
                        duration: Duration(minutes: 1),
                      ),
                    ),
                    child: const Text('Show old save feedback'),
                  ),
                  TextButton(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const PlannerPersonalizationPage(
                          mode: ScheduleMode.workOnly,
                        ),
                      ),
                    ),
                    child: const Text('Open planner details'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Show old save feedback'));
    await tester.pump();
    expect(find.text('Planner details saved'), findsOneWidget);

    await tester.tap(find.text('Open planner details'));
    await tester.pumpAndSettle();

    expect(find.text('Planner details saved'), findsNothing);
  });

  testWidgets('work and study setup saves context without creating events', (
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
        child: const MaterialApp(
          home: PlannerPersonalizationPage(mode: ScheduleMode.workAndSchool),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Workplace or employer'), findsOneWidget);
    expect(find.text('Industry (optional)'), findsOneWidget);
    expect(find.text('Your role (optional)'), findsOneWidget);
    expect(find.text('Occupation'), findsNothing);
    expect(
      tester
          .widget<InputDecorator>(
            find.descendant(
              of: find.byKey(const ValueKey('work-role')),
              matching: find.byType(InputDecorator),
            ),
          )
          .decoration
          .hintText,
      'e.g., Shift supervisor',
    );
    Future<void> enter(String key, String value) async {
      final field = find.descendant(
        of: find.byKey(ValueKey(key)),
        matching: find.byType(EditableText),
      );
      await tester.ensureVisible(field);
      await tester.enterText(field, value);
    }

    await enter('work-industry', 'Technology');
    await enter('work-role', 'Developer');
    tester.testTextInput.hide();
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, -900));
    await tester.pumpAndSettle();
    expect(find.text('School or institution'), findsOneWidget);
    expect(find.text('Program (optional)'), findsOneWidget);
    expect(find.text('Course term'), findsOneWidget);
    expect(find.text('Class term'), findsOneWidget);
    expect(
      tester
          .widget<InputDecorator>(
            find.descendant(
              of: find.byKey(const ValueKey('study-course-term')),
              matching: find.byType(InputDecorator),
            ),
          )
          .decoration
          .helperText,
      'Choose the word used for course entries.',
    );
    expect(
      tester
          .widget<InputDecorator>(
            find.descendant(
              of: find.byKey(const ValueKey('study-class-term')),
              matching: find.byType(InputDecorator),
            ),
          )
          .decoration
          .helperText,
      'Choose the word used for class meetings.',
    );
    expect(find.text('Call your courses'), findsNothing);
    expect(find.text('Call your class meetings'), findsNothing);
    await enter('study-institution', 'Synthetic college');
    await enter('study-program', 'Computing');
    await enter('course-entry', 'Systems design');
    tester.testTextInput.hide();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Add course'));
    await tester.pumpAndSettle();
    expect(find.text('Planner details saved'), findsNothing);

    final draft = (await container.read(preferencesRepositoryProvider).load())
        .personalization;
    expect(draft.work.industry, isNull);
    expect(draft.study.courses, isEmpty);
    await enter('course-entry', '  Mathematics  ');
    tester.testTextInput.hide();
    await tester.pumpAndSettle();

    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    expect(find.text('Planner details saved'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1600));
    await tester.pumpAndSettle();
    expect(find.text('Planner details saved'), findsNothing);

    final saved = (await container.read(preferencesRepositoryProvider).load())
        .personalization;
    expect(saved.work.industry, 'Technology');
    expect(saved.work.jobTitle, 'Developer');
    expect(saved.study.institution, 'Synthetic college');
    expect(saved.study.program, 'Computing');
    expect(saved.study.courses, ['Systems design', 'Mathematics']);
    expect(find.text('Mathematics'), findsOneWidget);
    expect(
      await container.read(scheduleRepositoryProvider).getItems(),
      isEmpty,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('study-only setup does not expose work fields', (tester) async {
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
        child: const MaterialApp(
          home: PlannerPersonalizationPage(mode: ScheduleMode.schoolOnly),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('study-institution')), findsOneWidget);
    expect(find.byKey(const ValueKey('work-industry')), findsNothing);
    expect(find.text('Optional profile details'), findsOneWidget);
    expect(
      find.text(
        'Optional details that personalize your work and study schedule.',
      ),
      findsOneWidget,
    );
  });
}
