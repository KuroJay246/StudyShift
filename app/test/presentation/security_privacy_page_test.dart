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

  Future<void> pumpPage(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          scheduleDatabaseProvider.overrideWithValue(database),
          appPreferencesProvider.overrideWith(
            (ref) async => const AppPreferences(),
          ),
          preferencesRepositoryProvider.overrideWithValue(
            PreferencesRepository(database),
          ),
          secureScreenBridgeProvider.overrideWithValue(
            const SecureScreenBridge(supported: true),
          ),
          localReminderServiceProvider.overrideWithValue(reminderService),
        ],
        child: const MaterialApp(home: SecurityPrivacyPage()),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('explains the Smart Import OCR privacy boundary', (tester) async {
    await pumpPage(tester);

    expect(
      find.text('ML Kit may send technical metrics to Google.'),
      findsOneWidget,
    );
    await tester.drag(find.byType(ListView), const Offset(0, -360));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Privacy information'));
    await tester.pumpAndSettle();

    expect(
      find.textContaining(
        'does not send the document or recognized roster text to Google',
      ),
      findsOneWidget,
    );
    expect(
      find.textContaining(
        'device and app details, processing time, and image size',
      ),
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
}

class _SpyLocalReminderService extends LocalReminderService {
  int reconciliationCount = 0;

  @override
  Future<void> reconcile(List<ScheduleItem> items, {DateTime? now}) async {
    reconciliationCount++;
  }
}
