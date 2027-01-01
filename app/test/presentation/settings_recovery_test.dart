import 'dart:async';
import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/application/dependencies.dart';
import 'package:shift_study/data/preferences_repository.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/data/schedule_repository.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/platform/local_reminders.dart';
import 'package:shift_study/presentation/app_theme.dart';
import 'package:shift_study/presentation/screens/advanced_settings_page.dart';
import 'package:shift_study/presentation/screens/appearance_settings_page.dart';
import 'package:shift_study/presentation/screens/general_settings_page.dart';
import 'package:shift_study/presentation/screens/weather_settings_page.dart';
import 'package:shift_study/presentation/screens/work_overtime_settings_page.dart';
import 'package:shift_study/presentation/screens/planner_setup_page.dart';
import 'package:shift_study/presentation/startup_launch_gate.dart';

class _UnavailableWrites extends PreferencesRepository {
  _UnavailableWrites(super.database);

  @override
  Future<void> setScheduleMode(ScheduleMode value) async =>
      throw StateError('Storage unavailable');

  @override
  Future<void> set24HourTime(bool value) async =>
      throw StateError('Storage unavailable');
}

class _DelayedSchedule extends ScheduleRepository {
  _DelayedSchedule(super.database);

  final release = Completer<void>();
  int reads = 0;

  @override
  Future<List<ScheduleItem>> getItems() async {
    reads++;
    final items = await super.getItems();
    await release.future;
    return items;
  }
}

class _ReminderRecorder extends LocalReminderService {
  final planned = <List<String>>[];

  @override
  Future<void> reconcile(List<ScheduleItem> items, {DateTime? now}) async {
    planned.add([for (final session in sessions) session.id]);
  }
}

void main() {
  for (final (page, label) in [
    (const WeatherSettingsPage(), 'Show weather on Today'),
    (
      const GeneralSettingsPage(mode: ScheduleMode.workAndSchool),
      'Time format',
    ),
    (const AppearanceSettingsPage(), 'App theme'),
    (const WorkOvertimeSettingsPage(), 'Overtime rules'),
  ]) {
    testWidgets('${page.runtimeType} waits for saved choices and retries', (
      tester,
    ) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      var reads = 0;
      final container = ProviderContainer(
        retry: (_, _) => null,
        overrides: [
          scheduleDatabaseProvider.overrideWithValue(database),
          appPreferencesProvider.overrideWith((ref) async {
            if (++reads == 1) throw StateError('synthetic failure');
            return const AppPreferences(weatherEnabled: true);
          }),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(home: page),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Retry'), findsOneWidget);
      expect(find.byTooltip('Add employer rule'), findsNothing);
      expect(find.byType(SwitchListTile), findsNothing);
      expect(find.textContaining('synthetic failure'), findsNothing);
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(reads, 2);
      expect(find.text('Retry'), findsNothing);
      expect(find.text(label), findsOneWidget);
      if (page is WeatherSettingsPage) {
        expect(
          tester
              .widget<SwitchListTile>(
                find.widgetWithText(SwitchListTile, label),
              )
              .value,
          isTrue,
        );
      }
      if (page is WorkOvertimeSettingsPage) {
        expect(find.byTooltip('Add employer rule'), findsOneWidget);
      }
    });
  }

  testWidgets('Startup failure keeps retry reachable in compact landscape', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(568, 240));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var retries = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(2)),
          child: child!,
        ),
        home: StartupFailureScreen(onRetry: () => retries++),
      ),
    );
    expect(tester.takeException(), isNull);
    final retry = find.text('Try again');
    await tester.ensureVisible(retry);
    await tester.pumpAndSettle();
    await tester.tap(retry);
    expect(retries, 1);
  });

  for (final setup in [false, true]) {
    final title = setup ? 'Schedule focus' : 'Time format';
    testWidgets('$title keeps the previous preference on save failure', (
      tester,
    ) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      final preferences = _UnavailableWrites(database);
      final container = ProviderContainer(
        overrides: [
          preferencesRepositoryProvider.overrideWithValue(preferences),
        ],
      );
      addTearDown(database.close);
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: setup
                ? const PlannerSetupPage(mode: ScheduleMode.workAndSchool)
                : const GeneralSettingsPage(mode: ScheduleMode.workAndSchool),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(title));
      await tester.pumpAndSettle();
      await tester.tap(find.text(setup ? 'School' : '24-hour'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        find.text('Could not save this preference. Try again.'),
        findsOneWidget,
      );
      expect(
        find.text(setup ? 'Work + School' : 'Follow system'),
        findsOneWidget,
      );
      await tester.tap(find.text(title));
      await tester.pumpAndSettle();
      final current = setup ? 'Work + School' : 'System';
      final tile = tester.widget<ListTile>(
        find.widgetWithText(ListTile, current).last,
      );
      expect(tile.selected, isTrue);
    });
  }

  setUp(() {
    const channel = MethodChannel('app.shiftstudy/time_zone');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'localIanaTimeZone');
      return 'UTC';
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  });

  testWidgets('late manual widget reads cannot erase a newer saved shift', (
    tester,
  ) async {
    const channel = MethodChannel('app.shiftstudy/widget_snapshot');
    final messenger = tester.binding.defaultBinaryMessenger;
    // Delay before the Drift read transaction. A write on the same
    // connection cannot commit while that transaction is open.
    final zone = Completer<String>();
    var requests = 0;
    messenger.setMockMethodCallHandler(
      const MethodChannel('app.shiftstudy/time_zone'), (call) async {
        requests++;
        return zone.future;
      },
    );
    final writes = <List<dynamic>>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      writes.add(jsonDecode(call.arguments as String)['today'] as List);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final db = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final schedule = _DelayedSchedule(db);
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWithValue(db),
        scheduleRepositoryProvider.overrideWithValue(schedule),
      ],
    );
    addTearDown(db.close);
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: AdvancedSettingsPage()),
      ),
    );
    final refresh = find.text('Refresh home-screen widgets');
    await tester.ensureVisible(refresh);
    await tester.tap(refresh);
    await tester.pumpAndSettle();
    expect(requests, 1);
    expect(schedule.reads, 0);

    // Leave the old lookup in flight while the passive sync publishes
    // a later, committed edit through the same Android bridge.
    final now = DateTime.now();
    final shift = ScheduleItem(
      id: 'synthetic-later-shift',
      title: 'Synthetic desk shift',
      kind: ScheduleKind.work,
      startDate: CivilDate.fromDateTime(now),
      intervals: [EventInterval.sameDay(startMinute: 480, endMinute: 540)],
    );
    await schedule.save(shift);
    await container.read(widgetSnapshotPublisherProvider).publish([shift], now);
    expect(writes.single.single['id'], shift.id);
    schedule.release.complete();
    zone.complete('UTC');
    await tester.pumpAndSettle();
    expect(schedule.reads, 0, reason: 'Stale generation must retire before reading.');
    expect(writes.last.single['id'], shift.id);
    expect(writes, hasLength(1));
  });

  for (final widgets in [true, false]) {
    final title = widgets ? 'Refresh home-screen widgets' : 'Refresh reminders';
    testWidgets('$title keeps persisted sessions after leaving Advanced', (
      tester,
    ) async {
      const channel = MethodChannel('app.shiftstudy/widget_snapshot');
      final messenger = tester.binding.defaultBinaryMessenger;
      final snapshots = <Map<String, dynamic>>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        snapshots.add(
          jsonDecode(call.arguments as String) as Map<String, dynamic>,
        );
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      final service = _ReminderRecorder();
      final schedule = _DelayedSchedule(database);
      final container = ProviderContainer(
        overrides: [
          scheduleDatabaseProvider.overrideWithValue(database),
          localReminderServiceProvider.overrideWithValue(service),
          scheduleRepositoryProvider.overrideWithValue(schedule),
        ],
      );
      addTearDown(database.close);
      addTearDown(container.dispose);
      final now = DateTime.now();
      final session = await container
          .read(workSessionRepositoryProvider)
          .startUnscheduled(
            title: 'Studio shift',
            category: WorkCategory.shift,
            startedAt: now.toUtc().subtract(const Duration(minutes: 10)),
            occurrenceDate: CivilDate.fromDateTime(now),
          );
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: AdvancedSettingsPage()),
        ),
      );
      final row = find.text(title);
      await tester.ensureVisible(row);
      await tester.tap(row);
      await tester.pump();
      final tile = tester.widget<ListTile>(
        find.widgetWithText(ListTile, title),
      );
      expect(tile.enabled, isFalse);
      expect(tile.onTap, isNull);
      expect(schedule.reads, 1);
      await tester.pumpWidget(const SizedBox.shrink());
      schedule.release.complete();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      if (widgets) {
        final actual = snapshots.single['actualWorkSessions'] as List;
        expect(actual, hasLength(1));
        expect(actual.single['state'], 'active');
      } else {
        expect(service.planned.single, [session.id]);
      }
    });
  }
}
