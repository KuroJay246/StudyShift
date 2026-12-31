import 'dart:ui' show Tristate;

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/application/dependencies.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/data/preferences_repository.dart';
import 'package:shift_study/platform/local_reminders.dart';
import 'package:shift_study/platform/notification_settings_bridge.dart';
import 'package:shift_study/platform/startup_appearance_bridge.dart';
import 'package:shift_study/platform/widget_pin_requester.dart';
import 'package:shift_study/presentation/app_theme.dart';
import 'package:shift_study/presentation/screens/appearance_settings_page.dart';
import 'package:shift_study/presentation/screens/app_settings_page.dart';
import 'package:shift_study/presentation/screens/notifications_settings_page.dart';
import 'package:shift_study/presentation/screens/settings_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // These tests each use a new, isolated in-memory executor. Drift's global
  // instance counter warns after the first ScheduleDatabase even though the
  // databases do not share an executor, so silence that known-safe test setup.
  final previousMultipleDatabaseWarningSetting =
      driftRuntimeOptions.dontWarnAboutMultipleDatabases;
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });
  tearDownAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases =
        previousMultipleDatabaseWarningSetting;
  });
  const channel = MethodChannel('app.shiftstudy/widget');
  const startupAppearanceChannel = MethodChannel(
    'app.shiftstudy/launcher_icon',
  );
  const notificationSettingsChannel = MethodChannel('app.shiftstudy/settings');
  const locationChannel = MethodChannel('app.shiftstudy/location');
  const versionChannel = MethodChannel('app.shiftstudy/app_version');
  const deviceProfileChannel = MethodChannel('app.shiftstudy/app_updates');
  var requestCount = 0;
  var settingsOpenCount = 0;
  var notificationWasRequested = false;

  tearDown(() {
    requestCount = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(startupAppearanceChannel, null);
    StartupAppearanceBridge.resetForTesting();
    settingsOpenCount = 0;
    notificationWasRequested = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(notificationSettingsChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(locationChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      ..setMockMethodCallHandler(versionChannel, null)
      ..setMockMethodCallHandler(deviceProfileChannel, null);
  });

  Future<void> openMoreSection(WidgetTester tester, String title) async {
    title = switch (title) {
      'Plan' || 'Your planner' => 'Plan & organize',
      'StudyShift' || 'Your data' || 'About' => 'App',
      _ => title,
    };
    for (
      var attempt = 0;
      attempt < 3 && find.byType(SettingsPage).evaluate().isEmpty;
      attempt++
    ) {
      await tester.pageBack();
      await tester.pumpAndSettle();
    }
    final section = find.text(title);
    final listView = find.byType(ListView).first;
    for (
      var attempt = 0;
      attempt < 20 && section.evaluate().isEmpty;
      attempt++
    ) {
      await tester.drag(listView, const Offset(0, -240));
      await tester.pumpAndSettle();
    }
    expect(section, findsWidgets);
    await tester.ensureVisible(section.last);
    await tester.pumpAndSettle();
  }

  Future<void> openAppSettings(WidgetTester tester) async {
    await openMoreSection(tester, 'App');
    await tester.tap(find.widgetWithText(ListTile, 'Settings').last);
    await tester.pumpAndSettle();
    expect(find.text('General'), findsOneWidget);
    expect(find.text('Appearance'), findsOneWidget);
  }

  testWidgets('Notification access remains visible if saved reminders fail', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(notificationSettingsChannel, (call) async {
          if (call.method == 'notificationDiagnostics') {
            return {
              'notificationsEnabled': true,
              'reminderChannelExists': true,
              'reminderChannelEnabled': true,
              'exactAlarmsAllowed': true,
            };
          }
          return false;
        });
    var reads = 0;
    final container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        appPreferencesProvider.overrideWith((ref) async {
          if (++reads == 1) throw StateError('unavailable');
          return const AppPreferences(shiftCheckIns: true, studyDayBefore: true);
        }),
        localReminderServiceProvider.overrideWithValue(
          _PermissionPrompt(
            onRequest: () => fail('No permission request expected'),
            permissions: const ReminderPermissionResult(
              notificationsAllowed: true,
              exactTimingAllowed: true,
            ),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: NotificationsSettingsPage(
            settings: NotificationSettingsBridge(
              isWeb: false,
              platform: TargetPlatform.android,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Notification permission'), findsOneWidget);
    expect(find.text('Shift check-ins'), findsNothing);
    expect(reads, 1);
    expect(find.text('Retry'), findsOneWidget);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    for (final option in ['Shift check-ins', 'Day-before exam reminders']) {
      final tile = find.widgetWithText(SwitchListTile, option);
      await tester.scrollUntilVisible(tile, 120);
      expect(tester.widget<SwitchListTile>(tile).value, isTrue);
    }
    expect(reads, 2);
  });

  testWidgets('More uses concise helper text for its planning tools', (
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
        child: MaterialApp(
          theme: AppTheme.light().copyWith(platform: TargetPlatform.android),
          home: const Scaffold(
            body: SettingsPage(mode: ScheduleMode.workAndSchool),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await openMoreSection(tester, 'Plan & organize');
    expect(find.text('Search your schedule'), findsNothing);
    expect(find.textContaining('touch and hold'), findsNothing);
    expect(find.text('Data & storage'), findsOneWidget);
    await openMoreSection(tester, 'Calendar');
    expect(find.text('Smart Import'), findsOneWidget);
    expect(find.text('Export calendar'), findsOneWidget);
    await openMoreSection(tester, 'App');
    expect(
      find.text('Appearance, notifications, privacy and updates'),
      findsNothing,
    );
    await tester.drag(find.byType(ListView).first, const Offset(0, -1400));
    await tester.pumpAndSettle();
    await openMoreSection(tester, 'Your planner');
    await tester.ensureVisible(find.text('Planner setup'));
    await tester.pumpAndSettle();
    expect(find.text('Planner setup'), findsOneWidget);
    expect(find.text('Work and study settings'), findsNothing);
    expect(find.text('Work overtime rules'), findsNothing);
    await tester.tap(find.text('Planner setup'));
    await tester.pumpAndSettle();
    expect(find.text('Work & study profile'), findsOneWidget);
    expect(find.text('Work directory'), findsOneWidget);
    expect(find.text('Work overtime rules'), findsOneWidget);
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -1800));
    await tester.pumpAndSettle();
    expect(find.text('Stored on this device'), findsNothing);
    expect(
      find.text('Works offline. No account or cloud service.'),
      findsNothing,
    );
    expect(find.text('StudyShift · private alpha'), findsNothing);
  });

  testWidgets('More opens employer-specific overtime rules', (tester) async {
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
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const Scaffold(
            body: SettingsPage(mode: ScheduleMode.workAndSchool),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, -900));
    await tester.pumpAndSettle();
    await openMoreSection(tester, 'Your planner');
    await tester.ensureVisible(find.text('Planner setup'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Planner setup'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Work overtime rules'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Work overtime rules'));
    await tester.pumpAndSettle();

    expect(find.text('No employer rule is saved'), findsOneWidget);
    expect(find.text('Add employer rule'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('More opens the configurable Work Directory', (tester) async {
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
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const Scaffold(
            body: SettingsPage(mode: ScheduleMode.workAndSchool),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, -900));
    await tester.pumpAndSettle();
    await openMoreSection(tester, 'Your planner');
    await tester.ensureVisible(find.text('Planner setup'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Planner setup'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Work directory'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Work directory'));
    await tester.pumpAndSettle();

    expect(find.text('Choose the work details you use.'), findsOneWidget);
    expect(find.byType(SwitchListTile), findsNWidgets(3));
    expect(tester.takeException(), isNull);
  });

  testWidgets('More opens optional work and study profile', (tester) async {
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
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const Scaffold(
            body: SettingsPage(mode: ScheduleMode.workAndSchool),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, -520));
    await tester.pumpAndSettle();
    await openMoreSection(tester, 'Your planner');
    await tester.tap(find.text('Planner setup'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Work & study profile'));
    await tester.pumpAndSettle();

    expect(find.text('Personalize your planner'), findsOneWidget);
    expect(find.byKey(const ValueKey('work-industry')), findsOneWidget);
    await tester.drag(find.byType(ListView).last, const Offset(0, -600));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('study-institution')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('More opens the privacy-limited import history page', (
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
        child: MaterialApp(
          theme: AppTheme.light().copyWith(platform: TargetPlatform.android),
          home: const Scaffold(
            body: SettingsPage(mode: ScheduleMode.workAndSchool),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await openMoreSection(tester, 'Calendar');
    await tester.tap(find.text('Smart Import'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Import history'));
    await tester.pumpAndSettle();

    expect(find.text('No accepted imports yet'), findsOneWidget);
    expect(
      find.textContaining('Only the 50 most recent summaries'),
      findsOneWidget,
    );
    expect(find.text('Import history'), findsOneWidget);
  });

  testWidgets(
    'Notifications shows permission state before requesting or opening settings',
    (tester) async {
      final previousPlatform = debugDefaultTargetPlatformOverride;
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = previousPlatform);
      final locationCalls = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(locationChannel, (call) async {
            locationCalls.add(call.method);
            return false;
          });
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(notificationSettingsChannel, (call) async {
            switch (call.method) {
              case 'wasNotificationPermissionRequested':
                return notificationWasRequested;
              case 'recordNotificationPermissionRequest':
                notificationWasRequested = true;
                return true;
              case 'openNotificationSettings':
              case 'openExactAlarmSettings':
                settingsOpenCount++;
                return true;
              default:
                return null;
            }
          });
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      final container = ProviderContainer(
        overrides: [
          scheduleDatabaseProvider.overrideWith((ref) {
            ref.onDispose(database.close);
            return database;
          }),
          localReminderServiceProvider.overrideWith(
            (ref) => _PermissionPrompt(
              onRequest: () {
                requestCount++;
                notificationWasRequested = true;
              },
              permissions: const ReminderPermissionResult(
                notificationsAllowed: false,
                exactTimingAllowed: false,
              ),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.light().copyWith(platform: TargetPlatform.android),
            home: Scaffold(
              body: SettingsPage(mode: ScheduleMode.workAndSchool),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await openAppSettings(tester);
      await tester.tap(find.text('Notifications & reminders'));
      await tester.pumpAndSettle();
      expect(find.text('Notifications & reminders'), findsOneWidget);
      expect(
        find.text(
          'Access is requested only when you use a feature that needs it.',
        ),
        findsOneWidget,
      );
      expect(find.text('Not enabled yet'), findsOneWidget);
      expect(find.text('Exact timing is off'), findsOneWidget);
      expect(
        find.text('Choose which event reminders can appear.'),
        findsNothing,
      );
      expect(
        find.text('Set reminders on events. Battery Saver may delay them.'),
        findsNothing,
      );
      expect(find.text('Android may delay reminders.'), findsOneWidget);
      expect(find.text('Allow notifications'), findsOneWidget);
      expect(find.text('Open notification settings'), findsNothing);

      await tester.ensureVisible(find.text('Open exact alarm settings'));
      await tester.pumpAndSettle();
      expect(locationCalls, isEmpty);
      expect(find.text('Approximate location'), findsNothing);
      expect(find.text('Weather & location settings'), findsNothing);
      expect(find.text('Open exact alarm settings'), findsOneWidget);
      expect(requestCount, 0);
      expect(settingsOpenCount, 0);

      await tester.tap(find.text('Open exact alarm settings'));
      await tester.pumpAndSettle();
      expect(settingsOpenCount, 1);

      await tester.tap(find.text('Allow notifications'));
      await tester.pumpAndSettle();
      expect(requestCount, 1);
      expect(find.text('Open notification settings'), findsOneWidget);
      expect(settingsOpenCount, 1);
      await tester.ensureVisible(find.text('Open notification settings'));
      await tester.tap(find.text('Open notification settings'));
      await tester.pumpAndSettle();
      expect(settingsOpenCount, 2);
      debugDefaultTargetPlatformOverride = previousPlatform;
    },
  );

  testWidgets('Notifications exposes a blocked schedule reminder channel', (
    tester,
  ) async {
    final previousPlatform = debugDefaultTargetPlatformOverride;
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = previousPlatform);
    var channelEnabled = false;
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      ..setMockMethodCallHandler(locationChannel, (call) async => false)
      ..setMockMethodCallHandler(notificationSettingsChannel, (call) async {
        return switch (call.method) {
          'notificationDiagnostics' => {
            'notificationsEnabled': true,
            'reminderChannelExists': true,
            'reminderChannelEnabled': channelEnabled,
            'exactAlarmsAllowed': true,
          },
          'wasNotificationPermissionRequested' => true,
          'openNotificationSettings' => ++settingsOpenCount > 0,
          _ => null,
        };
      });
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWithValue(database),
        localReminderServiceProvider.overrideWithValue(
          _PermissionPrompt(
            onRequest: () {},
            permissions: const ReminderPermissionResult(
              notificationsAllowed: true,
              exactTimingAllowed: true,
            ),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light().copyWith(platform: TargetPlatform.android),
          home: NotificationsSettingsPage(
            settings: const NotificationSettingsBridge(
              isWeb: false,
              platform: TargetPlatform.android,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Schedule reminder channel'), findsOneWidget);
    expect(find.text('Blocked in Android settings'), findsOneWidget);
    expect(find.text('Manage reminder notifications'), findsOneWidget);
    expect(find.text('Day-before exam reminders'), findsNothing);

    await tester.tap(find.text('Manage reminder notifications'));
    await tester.pumpAndSettle();
    expect(settingsOpenCount, 1);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    channelEnabled = true;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('Blocked in Android settings'), findsNothing);
    expect(find.text('Manage reminder notifications'), findsNothing);
    expect(find.textContaining('up to 60 reminders'), findsOneWidget);
    expect(find.textContaining('in the background'), findsOneWidget);
    expect(
      find.textContaining('Android may delay background updates'),
      findsOneWidget,
    );
    expect(find.text('Notifications are on'), findsOneWidget);
    expect(find.text('Open notification settings'), findsOneWidget);
    final checkIns = find.text('Shift check-ins');
    await tester.ensureVisible(checkIns);
    await tester.tap(checkIns);
    await tester.pumpAndSettle();
    expect(
      (await container.read(preferencesRepositoryProvider).load())
          .shiftCheckIns,
      isTrue,
    );
    final exams = find.text('Day-before exam reminders');
    await tester.ensureVisible(exams);
    await tester.tap(exams);
    await tester.pumpAndSettle();
    final saved = await container.read(preferencesRepositoryProvider).load();
    expect(saved.studyDayBefore, isTrue);
    expect(saved.shiftCheckIns, isTrue);
    debugDefaultTargetPlatformOverride = previousPlatform;
  });

  testWidgets(
    'non-Android Permissions page explains unavailable OS controls without channel calls',
    (tester) async {
      final notificationCalls = <String>[];
      var permissionReadCount = 0;
      var notificationRequestCount = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(notificationSettingsChannel, (call) async {
            notificationCalls.add(call.method);
            return false;
          });
      final locationCalls = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(locationChannel, (call) async {
            locationCalls.add(call.method);
            return false;
          });
      final reminderService = _PermissionPrompt(
        onRequest: () => notificationRequestCount++,
        onRead: () => permissionReadCount++,
        permissions: const ReminderPermissionResult(
          notificationsAllowed: false,
          exactTimingAllowed: false,
        ),
      );
      final container = ProviderContainer(
        overrides: [
          localReminderServiceProvider.overrideWithValue(reminderService),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: NotificationsSettingsPage(
              settings: const NotificationSettingsBridge(
                isWeb: false,
                platform: TargetPlatform.iOS,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.text('Android notification controls unavailable'),
        findsOneWidget,
      );
      expect(find.text('Notification permission'), findsNothing);
      expect(find.text('Exact reminder timing'), findsNothing);
      expect(find.text('Allow notifications'), findsNothing);
      expect(find.text('Open notification settings'), findsNothing);
      expect(find.text('Open exact alarm settings'), findsNothing);
      expect(locationCalls, isEmpty);
      expect(find.text('Approximate location'), findsNothing);
      expect(find.text('Weather & location settings'), findsNothing);
      expect(permissionReadCount, 0);
      expect(notificationRequestCount, 0);
      expect(notificationCalls, isEmpty);
    },
  );

  testWidgets(
    'missing Android settings channel shows a safe unavailable message',
    (tester) async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            notificationSettingsChannel,
            (call) async => throw MissingPluginException(call.method),
          );
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(locationChannel, (call) async => false);
      final container = ProviderContainer(
        overrides: [
          localReminderServiceProvider.overrideWithValue(
            _PermissionPrompt(
              onRequest: () {},
              permissions: const ReminderPermissionResult(
                notificationsAllowed: false,
                exactTimingAllowed: false,
              ),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: NotificationsSettingsPage(
              settings: const NotificationSettingsBridge(
                isWeb: false,
                platform: TargetPlatform.android,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Not enabled yet'), findsOneWidget);
      expect(find.text('Open exact alarm settings'), findsOneWidget);
      await tester.tap(find.text('Open exact alarm settings'));
      await tester.pumpAndSettle();

      expect(
        find.text('Android settings could not be opened.'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('More opens the opt-in weather settings route', (tester) async {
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
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const Scaffold(
            body: SettingsPage(mode: ScheduleMode.workAndSchool),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await openAppSettings(tester);
    await tester.tap(find.text('Weather & location'));
    await tester.pumpAndSettle();

    expect(find.text('Local weather'), findsOneWidget);
    expect(find.text('Show weather on Today'), findsOneWidget);
    expect(find.text('Use my location'), findsOneWidget);
    expect(find.text('Search for a place'), findsOneWidget);
    expect(find.text('Search by town or city'), findsOneWidget);
  });

  testWidgets('More groups schedule, calendar, and daily tools separately', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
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
        child: MaterialApp(
          theme: AppTheme.light().copyWith(platform: TargetPlatform.android),
          home: const Scaffold(
            body: SettingsPage(mode: ScheduleMode.workAndSchool),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Plan & organize'), findsOneWidget);
    expect(find.text('Calendar'), findsOneWidget);
    expect(find.text('Settings'), findsWidgets);
    expect(find.text('Find an event'), findsOneWidget);
    expect(find.byType(ExpansionTile), findsNothing);
    expect(find.byIcon(Icons.expand_more_rounded), findsNothing);

    await openMoreSection(tester, 'Plan & organize');
    expect(find.byType(Card), findsNothing);
    expect(find.text('Home-screen widgets'), findsOneWidget);
    expect(find.text('Planner setup'), findsOneWidget);
    expect(find.byType(ExpansionTile), findsNothing);

    await openMoreSection(tester, 'Calendar');
    expect(find.text('Export calendar'), findsOneWidget);
    expect(find.text('Weather & location'), findsNothing);
    expect(find.byType(Card), findsNothing);
    expect(find.byType(ExpansionTile), findsNothing);

    await openAppSettings(tester);
    expect(find.text('Weather & location'), findsOneWidget);
    await tester.drag(find.byType(ListView).last, const Offset(0, -900));
    await tester.pumpAndSettle();
    expect(find.text('Notifications & reminders'), findsOneWidget);
    expect(find.byType(ExpansionTile), findsNothing);
  });

  testWidgets('Settings is a child route and Back returns to More', (
    tester,
  ) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      ..setMockMethodCallHandler(versionChannel, (call) async {
        return {'name': '0.4.1-review', 'code': 62004};
      })
      ..setMockMethodCallHandler(deviceProfileChannel, (call) async {
        return {
          'packageName': 'app.shiftstudy.mobile.review',
          'versionName': '0.4.1-review',
          'versionCode': 62004,
          'sdk': 36,
          'supportedAbis': ['arm64-v8a'],
        };
      })
      ..setMockMethodCallHandler(notificationSettingsChannel, (call) async {
        expect(call.method, 'notificationDiagnostics');
        return {
          'notificationsEnabled': true,
          'reminderChannelExists': true,
          'reminderChannelEnabled': true,
          'exactAlarmsAllowed': true,
        };
      });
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
        child: MaterialApp(
          theme: AppTheme.light().copyWith(platform: TargetPlatform.android),
          home: const Scaffold(
            body: SettingsPage(mode: ScheduleMode.workAndSchool),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await openAppSettings(tester);

    expect(find.text('Time format'), findsNothing);
    final advanced = find.text('Advanced');
    for (
      var attempt = 0;
      attempt < 10 && advanced.evaluate().isEmpty;
      attempt++
    ) {
      await tester.drag(find.byType(ListView).last, const Offset(0, -220));
      await tester.pumpAndSettle();
    }
    expect(advanced, findsOneWidget);
    await tester.ensureVisible(advanced);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Advanced'));
    await tester.pumpAndSettle();
    expect(find.text('Diagnostics'), findsOneWidget);
    expect(find.text('Check permissions and reminder timing'), findsOneWidget);
    expect(find.text('Refresh reminders'), findsOneWidget);
    await tester.tap(find.text('Diagnostics'));
    await tester.pumpAndSettle();
    expect(find.text('Diagnostics'), findsOneWidget);
    expect(find.text('App information'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(find.byType(SettingsPage), findsOneWidget);
    expect(find.byType(AppSettingsPage), findsNothing);
  });

  testWidgets('color theme selection persists its selected palette', (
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
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light().copyWith(platform: TargetPlatform.android),
          home: const Scaffold(
            body: SettingsPage(mode: ScheduleMode.workAndSchool),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await openAppSettings(tester);
    await tester.tap(find.text('Appearance'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Color theme'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Stylish Teal').last);
    await tester.pumpAndSettle();

    expect(
      (await PreferencesRepository(database).load()).accentTheme,
      AccentTheme.teal,
    );
    expect(find.text('Stylish Teal'), findsOneWidget);
  });

  Future<void> openBoldAppearance(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appPreferencesProvider.overrideWith(
            (ref) async => const AppPreferences(
              theme: ThemePreference.system,
              accentTheme: AccentTheme.studyShiftBlue,
              use24HourTime: true,
            ),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2), boldText: true),
            child: child!,
          ),
          home: const AppearanceSettingsPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('bold appearance preview respects time and greeting width', (
    tester,
  ) async {
    await openBoldAppearance(tester);
    final sample = find.text('Morning shift');
    await tester.ensureVisible(sample);
    await tester.pumpAndSettle();
    expect(find.text('09:00 – 13:00 · Work'), findsOneWidget);
    final greeting = tester.getRect(find.textContaining('Good '));
    final count = tester.getRect(find.text('1 event'));
    expect(count.top, greaterThanOrEqualTo(greeting.bottom));
    expect(tester.takeException(), isNull);
  });

  for (final (title, active) in [
    ('App theme', 'Follow system'),
    ('Color theme', 'Stylish Blue'),
  ]) {
    testWidgets('bold appearance announces explicit $title default', (
      tester,
    ) async {
      await openBoldAppearance(tester);
      await tester.tap(find.text(title));
      await tester.pumpAndSettle();
      final option = find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text(active),
      );
      expect(find.byIcon(Icons.check_rounded), findsOneWidget);
      expect(
        tester.getSemantics(option).flagsCollection.isSelected,
        Tristate.isTrue,
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('appearance selection sheet scrolls on compact landscape', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 360);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(startupAppearanceChannel, (_) async => true);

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
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(1.3)),
              child: const AppearanceSettingsPage(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('App theme'));
    await tester.pumpAndSettle();

    expect(find.byType(SingleChildScrollView), findsOneWidget);
    await tester.drag(find.byType(SingleChildScrollView), const Offset(0, -96));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dark').last);
    await tester.pumpAndSettle();

    expect(
      (await PreferencesRepository(database).load()).theme,
      ThemePreference.dark,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'appearance changes sync to the native launch screen before leaving',
    (tester) async {
      final synced = <Map<Object?, Object?>>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(startupAppearanceChannel, (call) async {
            expect(call.method, 'syncStartupAppearance');
            synced.add(Map<Object?, Object?>.from(call.arguments as Map));
            return true;
          });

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
          child: MaterialApp(
            theme: AppTheme.light().copyWith(platform: TargetPlatform.android),
            home: const Scaffold(
              body: SettingsPage(mode: ScheduleMode.workAndSchool),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await openAppSettings(tester);
      await tester.tap(find.text('Appearance'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('App theme'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Light').last);
      await tester.pumpAndSettle();

      expect(synced, isNotEmpty);
      expect(synced.last['theme'], 'light');
      expect(synced.last['accentTheme'], isNull);
      expect(
        (await PreferencesRepository(database).load()).theme,
        ThemePreference.light,
      );
    },
  );

  testWidgets('More offers only the two schedule widget families', (
    tester,
  ) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'activeInstances') return <Object?>[];
          expect(call.method, 'requestPin');
          expect(call.arguments, {
            'family': requestCount == 0 ? 'today' : 'nextEvent',
          });
          requestCount++;
          return true;
        });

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
        child: MaterialApp(
          theme: AppTheme.light().copyWith(platform: TargetPlatform.android),
          home: const Scaffold(
            body: SettingsPage(mode: ScheduleMode.workAndSchool),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await openMoreSection(tester, 'Plan & organize');
    expect(find.textContaining('touch and hold'), findsNothing);
    await tester.tap(find.text('Home-screen widgets'));
    await tester.pumpAndSettle();
    expect(
      find.text('No StudyShift widgets are on your Home screen yet.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Add a widget'));
    await tester.pumpAndSettle();
    expect(find.text('Add a StudyShift widget'), findsOneWidget);
    expect(find.textContaining('touch and hold'), findsNothing);
    expect(find.text('Next event'), findsOneWidget);
    expect(find.text('Today’s schedule'), findsOneWidget);
    expect(find.byType(RadioListTile<WidgetFamily>), findsNWidgets(2));
    for (final legacyLabel in [
      'Today’s schedule · expanded',
      'This week',
      'Month calendar',
      'Work summary',
      'Next class',
      'Upcoming deadline',
    ]) {
      expect(find.text(legacyLabel), findsNothing);
    }
    await tester.tap(find.text('Today’s schedule'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    expect(requestCount, 1);
    expect(
      find.text('Finish adding the widget in your launcher.'),
      findsOneWidget,
    );

    await tester.tap(find.text('Add a widget'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Next event'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    expect(requestCount, 2);
  });

  testWidgets('Home-screen widget action is hidden off Android', (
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
        child: MaterialApp(
          theme: AppTheme.light().copyWith(platform: TargetPlatform.iOS),
          home: const Scaffold(
            body: SettingsPage(mode: ScheduleMode.workAndSchool),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await openMoreSection(tester, 'Plan & organize');
    expect(find.text('Home-screen widgets'), findsNothing);
  });
}

class _PermissionPrompt extends LocalReminderService {
  _PermissionPrompt({
    required this.onRequest,
    required this.permissions,
    this.onRead,
  });
  final void Function() onRequest;
  final ReminderPermissionResult permissions;
  final void Function()? onRead;

  @override
  Future<ReminderPermissionResult> currentPermissions() async {
    onRead?.call();
    return permissions;
  }

  @override
  Future<bool> requestNotificationPermission() async {
    onRequest();
    return false;
  }
}
