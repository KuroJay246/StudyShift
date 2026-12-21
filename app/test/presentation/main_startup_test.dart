import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/application/dependencies.dart';
import 'package:shift_study/data/preferences_repository.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/main.dart';
import 'package:shift_study/presentation/app.dart';
import 'package:shift_study/presentation/startup_launch_gate.dart';
import 'package:shift_study/presentation/screens/schedule_pages.dart';

void main() {
  testWidgets('opens the requested destination while local shifts load', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appPreferencesProvider.overrideWith(
            (ref) async =>
                const AppPreferences(scheduleMode: ScheduleMode.workAndSchool),
          ),
          scheduleItemsProvider.overrideWith(
            (ref) => const Stream<List<ScheduleItem>>.empty(),
          ),
          widgetLaunchDestinationProvider.overrideWith((ref) async => 'week'),
          widgetSnapshotSyncProvider.overrideWithValue(null),
          localReminderSyncProvider.overrideWithValue(null),
          deviceTimeZoneIdProvider.overrideWith(
            (ref) async => 'America/Halifax',
          ),
        ],
        child: const MainApp(),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1300));
    await tester.pump(const Duration(milliseconds: 250));

    expect(find.byType(WeekPage), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsWidgets);
    expect(
      tester
          .widget<MaterialApp>(find.byType(MaterialApp))
          .themeAnimationDuration,
      Duration.zero,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'planner mode selection opens the app while preferences refresh',
    (tester) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      final reloadedPreferences = Completer<AppPreferences>();
      var preferenceLoads = 0;
      final container = ProviderContainer(
        overrides: [
          scheduleDatabaseProvider.overrideWith((ref) {
            ref.onDispose(database.close);
            return database;
          }),
          preferencesRepositoryProvider.overrideWithValue(
            PreferencesRepository(database),
          ),
          appPreferencesProvider.overrideWith((ref) async {
            preferenceLoads++;
            if (preferenceLoads == 1) return const AppPreferences();
            return reloadedPreferences.future;
          }),
          scheduleItemsProvider.overrideWith(
            (ref) => const Stream<List<ScheduleItem>>.empty(),
          ),
          widgetLaunchDestinationProvider.overrideWith((ref) async => 'today'),
          widgetSnapshotSyncProvider.overrideWithValue(null),
          localReminderSyncProvider.overrideWithValue(null),
          deviceTimeZoneIdProvider.overrideWith((ref) async => 'UTC'),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: const MainApp()),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1300));
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byType(ModeSetupPage), findsOneWidget);

      await tester.ensureVisible(find.text('Work'));
      await tester.tap(find.text('Work'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Welcome to StudyShift'), findsOneWidget);
      await tester.tap(find.text('Skip'));
      await tester.pump();
      expect(find.byType(ScheduleShell), findsOneWidget);
      expect(find.byType(StartupLoadingScreen), findsNothing);

      reloadedPreferences.complete(
        const AppPreferences(scheduleMode: ScheduleMode.workOnly),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(ScheduleShell), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
