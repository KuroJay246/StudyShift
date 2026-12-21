import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/application/dependencies.dart';
import 'package:shift_study/data/preferences_repository.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/presentation/app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'shows save progress, prevents duplicate choices, and persists the selected mode',
    (tester) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      final saveGate = Completer<void>();
      final preferences = _DelayedPreferencesRepository(database, saveGate);
      final container = ProviderContainer(
        overrides: [
          scheduleDatabaseProvider.overrideWith((ref) {
            ref.onDispose(database.close);
            return database;
          }),
          preferencesRepositoryProvider.overrideWithValue(preferences),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: ModeSetupPage()),
        ),
      );

      await tester.ensureVisible(find.text('Work'));
      await tester.tap(find.text('Work'));
      await tester.pump();

      expect(find.text('Saving your choice…'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(preferences.selectedMode, ScheduleMode.workOnly);

      await tester.ensureVisible(find.text('School'));
      await tester.tap(find.text('School'));
      await tester.pump();
      expect(preferences.selectedMode, ScheduleMode.workOnly);

      saveGate.complete();
      await tester.pumpAndSettle();

      expect(find.text('Saving your choice…'), findsNothing);
      expect((await preferences.load()).scheduleMode, ScheduleMode.workOnly);
      expect(tester.takeException(), isNull);
    },
  );
}

class _DelayedPreferencesRepository extends PreferencesRepository {
  _DelayedPreferencesRepository(super.database, this._saveGate);

  final Completer<void> _saveGate;
  ScheduleMode? selectedMode;

  @override
  Future<void> setScheduleMode(ScheduleMode value) async {
    selectedMode = value;
    await _saveGate.future;
    await super.setScheduleMode(value);
  }
}
