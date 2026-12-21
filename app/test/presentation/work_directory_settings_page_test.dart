import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/application/dependencies.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/domain/work_directory_preferences.dart';
import 'package:shift_study/presentation/screens/work_directory_settings_page.dart';

void main() {
  testWidgets('work directory sections can be renamed and hidden', (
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
        child: const MaterialApp(home: WorkDirectorySettingsPage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Work directory'), findsOneWidget);
    expect(find.text('Codes'), findsOneWidget);
    expect(find.text('Supervisors'), findsOneWidget);
    expect(find.text('Coworkers'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('rename-work-directory-codes')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Patterns');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(find.text('Patterns'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('work-directory-coworkers')));
    await tester.pumpAndSettle();

    final saved = await container.read(appPreferencesProvider.future);
    expect(
      saved.workDirectory.section(WorkDirectorySectionId.coworkers).enabled,
      isFalse,
    );
    expect(
      saved.workDirectory.section(WorkDirectorySectionId.codes).label,
      'Patterns',
    );
  });
}
