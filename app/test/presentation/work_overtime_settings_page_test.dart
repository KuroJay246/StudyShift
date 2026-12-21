import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/application/dependencies.dart';
import 'package:shift_study/data/preferences_repository.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/presentation/screens/work_overtime_settings_page.dart';

void main() {
  late ScheduleDatabase database;

  setUp(() {
    database = ScheduleDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() async => database.close());

  testWidgets('explains separate employer overtime and call-out rates', (
    tester,
  ) async {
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
        child: const MaterialApp(home: WorkOvertimeSettingsPage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('How your rule works'), findsOneWidget);
    expect(
      find.text(
        'Set the standard-hours limit and overtime rate, plus a separate call-out rate. Call-outs are extra shifts worked on a day off. StudyShift tracks credited hours, not pay.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('not a payroll calculation'), findsNothing);
    expect(find.text('No employer rule is saved'), findsOneWidget);
    expect(
      find.text('Add an employer rule for overtime and call-out hours.'),
      findsOneWidget,
    );
    expect(find.text('Add employer rule'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('uses a compact title beside the add action', (tester) async {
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
        child: const MaterialApp(home: WorkOvertimeSettingsPage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Overtime rules'), findsOneWidget);
    expect(find.byTooltip('Add employer rule'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('worked example uses the saved threshold and multiplier', (
    tester,
  ) async {
    await PreferencesRepository(database)
        .setOvertimeThreshold('Synthetic Ramp Co', 9 * 60, multiplier: 2.25);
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
        child: const MaterialApp(home: WorkOvertimeSettingsPage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.text(
        'Example: 7h rostered + 3h extra · 2h standard-rate top-up · 1h at 2.25×',
      ),
      findsOneWidget,
    );
    expect(
      find.text('9h standard · 2.25× overtime · 1.5× call-out'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('saves separate overtime and call-out rates for one employer', (
    tester,
  ) async {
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
        child: const MaterialApp(home: WorkOvertimeSettingsPage()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Add employer rule'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextFormField>(find.byType(TextFormField).at(1))
          .controller!
          .text,
      isEmpty,
    );
    expect(
      tester
          .widget<InputDecorator>(
            find.descendant(
              of: find.byType(TextFormField).first,
              matching: find.byType(InputDecorator),
            ),
          )
          .decoration
          .hintText,
      'e.g. your employer',
    );
    expect(
      tester
          .widget<TextFormField>(find.byType(TextFormField).at(2))
          .controller!
          .text,
      '1.5',
    );
    expect(
      tester
          .widget<TextFormField>(find.byType(TextFormField).at(3))
          .controller!
          .text,
      '1.5',
    );
    await tester.enterText(
      find.byType(TextFormField).at(0),
      'Synthetic Ramp Co',
    );
    await tester.enterText(find.byType(TextFormField).at(1), '8');
    await tester.enterText(find.byType(TextFormField).at(2), '2.25');
    await tester.enterText(find.byType(TextFormField).at(3), '1.75');
    expect(find.byType(TextFormField), findsNWidgets(4));
    await tester.tap(find.text('Save rule'));
    await tester.pumpAndSettle();

    final saved = await PreferencesRepository(database).load();
    expect(saved.overtimeThresholdForEmployer('Synthetic Ramp Co'), 8 * 60);
    expect(saved.overtimeMultiplierForEmployer('Synthetic Ramp Co'), 2.25);
    expect(saved.callOutMultiplierForEmployer('Synthetic Ramp Co'), 1.75);
    expect(find.text('Synthetic Ramp Co'), findsOneWidget);
    expect(
      find.text('8h standard · 2.25× overtime · 1.75× call-out'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('overtime rule dialog stays usable on a compact display', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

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
          home: const WorkOvertimeSettingsPage(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.5)),
            child: child!,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Add employer rule'));
    await tester.pumpAndSettle();

    expect(find.text('Employer name'), findsOneWidget);
    expect(find.text('Standard hours per day'), findsOneWidget);
    expect(find.text('e.g. 8'), findsOneWidget);
    expect(find.text('Overtime multiplier'), findsOneWidget);
    expect(find.text('Call-out multiplier'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
