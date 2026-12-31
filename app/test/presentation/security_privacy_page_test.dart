import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:drift/native.dart';
import 'package:shift_study/application/dependencies.dart';
import 'package:shift_study/data/preferences_repository.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/platform/secure_screen_bridge.dart';
import 'package:shift_study/platform/local_reminders.dart';
import 'package:shift_study/presentation/app_theme.dart';
import 'package:shift_study/presentation/screens/security_privacy_page.dart';

void main() {
  const securityChannel = MethodChannel('app.shiftstudy/security');
  late ScheduleDatabase database;
  late LocalReminderService reminderService;

  setUp(() {
    database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    reminderService = _SpyLocalReminderService();
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(securityChannel, null);
    await database.close();
  });

  Future<void> pumpPage(
    WidgetTester tester, {
    ThemeData? theme,
    PreferencesRepository? repository,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          scheduleDatabaseProvider.overrideWithValue(database),
          appPreferencesProvider.overrideWith(
            (ref) async => const AppPreferences(),
          ),
          preferencesRepositoryProvider.overrideWithValue(
            repository ?? PreferencesRepository(database),
          ),
          secureScreenBridgeProvider.overrideWithValue(
            const SecureScreenBridge(supported: true),
          ),
          localReminderServiceProvider.overrideWithValue(reminderService),
        ],
        child: MaterialApp(theme: theme, home: const SecurityPrivacyPage()),
      ),
    );
    await tester.pumpAndSettle();
  }

  for (final theme in [AppTheme.light(), AppTheme.dark()]) {
    testWidgets('privacy contrast in ${theme.brightness.name} mode', (
      tester,
    ) async {
      await pumpPage(tester, theme: theme);
      final context = tester.element(
        find.byKey(const ValueKey('secureScreenSwitch')),
      );
      final switches = SwitchTheme.of(context);
      double contrast(Color a, Color b) {
        final x = a.computeLuminance() + .05;
        final y = b.computeLuminance() + .05;
        return x > y ? x / y : y / x;
      }

      for (final states in [
        <WidgetState>{},
        {WidgetState.selected},
      ]) {
        final thumb = switches.thumbColor!.resolve(states)!;
        final track = switches.trackColor!.resolve(states)!;
        expect(contrast(thumb, track), greaterThanOrEqualTo(3));
      }
      final subtitle = ListTileTheme.of(context).subtitleTextStyle!;
      expect(
        contrast(subtitle.color!, theme.scaffoldBackgroundColor),
        greaterThanOrEqualTo(4.5),
      );
    });
  }

  testWidgets('explains the Smart Import OCR privacy boundary', (tester) async {
    await pumpPage(tester);

    expect(
      find.text('Text recognition runs offline on this device.'),
      findsOneWidget,
    );
    await tester.drag(find.byType(ListView), const Offset(0, -360));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Privacy information'));
    await tester.pumpAndSettle();

    expect(
      find.textContaining(
        'The document and recognized text stay on your device',
      ),
      findsOneWidget,
    );
    expect(
      find.textContaining('Text recognition uses a bundled offline model'),
      findsOneWidget,
    );
  });

  testWidgets('secure screen switch applies and saves its setting', (
    tester,
  ) async {
    var lastValue = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(securityChannel, (call) async {
          expect(call.method, 'setSecureScreen');
          lastValue = call.arguments as bool;
          return true;
        });

    await pumpPage(tester);
    expect(find.text('Secure screen'), findsOneWidget);
    expect(
      tester
          .widget<SwitchListTile>(
            find.byKey(const ValueKey('secureScreenSwitch')),
          )
          .value,
      isFalse,
    );

    await tester.tap(find.byKey(const ValueKey('secureScreenSwitch')));
    await tester.pumpAndSettle();

    expect(lastValue, isTrue);
    expect(
      (await PreferencesRepository(database).load()).secureScreenEnabled,
      isTrue,
    );
  });

  testWidgets(
    'hide sensitive notification content updates and reconciles reminders',
    (tester) async {
      await pumpPage(tester);
      final switchFinder = find.byKey(
        const ValueKey('hideSensitiveNotificationContentSwitch'),
      );
      expect(tester.widget<SwitchListTile>(switchFinder).value, isFalse);

      await tester.tap(switchFinder);
      await tester.pumpAndSettle();

      expect(reminderService.hideSensitiveContent, isTrue);
      expect(
        (reminderService as _SpyLocalReminderService).reconciliationCount,
        1,
      );
      expect(
        (await PreferencesRepository(
          database,
        ).load()).hideSensitiveNotificationContent,
        isTrue,
      );
    },
  );

  testWidgets('does not save secure screen when Android rejects the change', (
    tester,
  ) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(securityChannel, (_) async => false);

    await pumpPage(tester);
    await tester.tap(find.byKey(const ValueKey('secureScreenSwitch')));
    await tester.pumpAndSettle();

    expect(
      (await PreferencesRepository(database).load()).secureScreenEnabled,
      isFalse,
    );
    expect(
      find.text('Screen protection could not be changed.'),
      findsOneWidget,
    );
  });

  testWidgets('a failed screen privacy read leaves Android untouched', (
    tester,
  ) async {
    var requests = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(securityChannel, (call) async {
          requests++;
          return true;
        });
    await pumpPage(tester, repository: _UnavailablePreferences(database));
    await tester.tap(find.byKey(const ValueKey('secureScreenSwitch')));
    await tester.pumpAndSettle();
    expect(requests, 0);
    expect(find.text('Screen protection could not be saved.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final secureScreen in [false, true]) {
    final setting = secureScreen ? 'secure screen' : 'reminder privacy';
    testWidgets('leaving privacy settings during $setting save is safe', (
      tester,
    ) async {
      final repository = _DelayedPreferences(database);
      final scope = ProviderContainer(
        overrides: [
          scheduleDatabaseProvider.overrideWithValue(database),
          preferencesRepositoryProvider.overrideWithValue(repository),
          secureScreenBridgeProvider.overrideWithValue(
            const SecureScreenBridge(supported: true),
          ),
          localReminderServiceProvider.overrideWithValue(reminderService),
        ],
      );
      addTearDown(scope.dispose);
      final nativeValues = <bool>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(securityChannel, (call) async {
            nativeValues.add(call.arguments as bool);
            return true;
          });
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: scope,
          child: const MaterialApp(home: SecurityPrivacyPage()),
        ),
      );
      await tester.pumpAndSettle();
      final finder = find.byKey(
        ValueKey(
          secureScreen
              ? 'secureScreenSwitch'
              : 'hideSensitiveNotificationContentSwitch',
        ),
      );
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await tester.pump();
      expect(repository.started, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      repository.release.complete();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final settings = await scope.read(appPreferencesProvider.future);
      if (secureScreen) {
        expect(nativeValues, [true]);
        expect(settings.secureScreenEnabled, isTrue);
      } else {
        expect(settings.hideSensitiveNotificationContent, isTrue);
        expect(reminderService.hideSensitiveContent, isTrue);
        expect(
          (reminderService as _SpyLocalReminderService).reconciliationCount,
          1,
        );
      }
    });
  }
}

class _UnavailablePreferences extends PreferencesRepository {
  _UnavailablePreferences(super.database);

  @override
  Future<AppPreferences> load() async => throw StateError('synthetic failure');
}

class _DelayedPreferences extends PreferencesRepository {
  _DelayedPreferences(super.database);
  final release = Completer<void>();
  bool started = false;

  @override
  Future<void> setHideSensitiveNotificationContent(bool value) async {
    started = true;
    await release.future;
    await super.setHideSensitiveNotificationContent(value);
  }

  @override
  Future<void> setSecureScreenEnabled(bool value) async {
    started = true;
    await release.future;
    await super.setSecureScreenEnabled(value);
  }
}

class _SpyLocalReminderService extends LocalReminderService {
  int reconciliationCount = 0;

  @override
  Future<void> reconcile(List<ScheduleItem> items, {DateTime? now}) async {
    reconciliationCount++;
  }
}
