import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/application/dependencies.dart';
import 'package:shift_study/data/preferences_repository.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/presentation/screens/app_update_page.dart';
import 'package:shift_study/presentation/screens/about_page.dart';
import 'package:shift_study/presentation/screens/settings_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const versionChannel = MethodChannel('app.shiftstudy/app_version');
  const websiteChannel = MethodChannel('app.shiftstudy/website');

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(versionChannel, (call) async {
          expect(call.method, 'getAppVersion');
          return {
            'name': '0.4.1-review',
            'code': 62003,
            'packageName': 'app.shiftstudy.mobile.review',
            'buildType': 'debug',
          };
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(versionChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(websiteChannel, null);
  });

  testWidgets('Stable About keeps build details behind Installed version', (
    tester,
  ) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(versionChannel, (call) async {
          expect(call.method, 'getAppVersion');
          return {
            'name': '1.2.3',
            'code': 45678,
            'packageName': 'app.shiftstudy.mobile',
            'buildType': 'release',
          };
        });
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [scheduleDatabaseProvider.overrideWithValue(database)],
        child: const MaterialApp(home: AboutPage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('1.2.3'), findsOneWidget);
    expect(find.text('Release channel'), findsNothing);
    expect(find.textContaining('Stable'), findsNothing);
    expect(find.textContaining('45678'), findsNothing);
    await tester.tap(find.text('Installed version'));
    await tester.pumpAndSettle();
    expect(find.text('Stable · Build 45678'), findsOneWidget);
    await tester.tap(find.text('Installed version'));
    await tester.pumpAndSettle();
    expect(find.textContaining('45678'), findsNothing);
  });

  testWidgets('About shows installed version, official links, and branding', (
    tester,
  ) async {
    final websiteCalls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(websiteChannel, (call) async {
          websiteCalls.add(call);
          return true;
        });
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    await PreferencesRepository(database).setAccentTheme(AccentTheme.violet);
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
          home: Scaffold(body: SettingsPage(mode: ScheduleMode.workAndSchool)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _openMoreSection(tester, 'About StudyShift');
    await tester.tap(find.text('About StudyShift'));
    await tester.pumpAndSettle();

    expect(find.text('Installed version'), findsOneWidget);
    expect(find.text('0.4.1-review'), findsOneWidget);
    expect(find.text('Release channel'), findsOneWidget);
    expect(find.text('Review'), findsOneWidget);
    expect(find.textContaining('Build'), findsNothing);
    expect(find.text('Open source licenses'), findsOneWidget);
    expect(find.text('Official website'), findsOneWidget);
    expect(find.text('What’s new'), findsOneWidget);
    expect(find.text('Check for updates'), findsNothing);
    expect(find.text('App updates'), findsNothing);
    expect(find.text('Privacy policy'), findsOneWidget);
    expect(find.byType(Card), findsNothing);
    expect(
      (tester.widget<Image>(find.byType(Image).first).image as AssetImage)
          .assetName,
      'assets/branding/studyshift-symbol-violet.png',
    );

    await tester.tap(find.text('Privacy policy'));
    await tester.pumpAndSettle();
    expect(find.text('Your data stays on your device'), findsOneWidget);
    expect(
      find.textContaining('Smart Import reads documents on your device.'),
      findsOneWidget,
    );
    expect(find.text('Security & privacy'), findsNothing);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Official website'));
    await tester.pump();
    await tester.tap(find.text('What’s new'));
    await tester.pump();
    expect(websiteCalls, hasLength(2));
    expect(websiteCalls[0].method, 'openStudyShiftUrl');
    expect(websiteCalls[0].arguments, {
      'url': 'https://kurojay246.github.io/StudyShift/',
    });
    expect(websiteCalls[1].arguments, {
      'url': 'https://kurojay246.github.io/StudyShift/#release-notes',
    });
  });

  testWidgets('More opens the updater through Settings', (tester) async {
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
          home: Scaffold(body: SettingsPage(mode: ScheduleMode.workAndSchool)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await _openMoreSection(tester, 'Settings');
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('App updates'));
    await tester.pumpAndSettle();
    expect(find.text('Check for updates'), findsOneWidget);
    await tester.tap(find.text('App updates'));
    // The updater can be waiting on Android with an animated indicator.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.byType(AppUpdatePage), findsOneWidget);
    expect(find.text('App updates'), findsOneWidget);
  });

  testWidgets('About opens Flutter’s built-in license page', (tester) async {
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
          home: Scaffold(
            body: const AboutPage(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open source licenses'));
    await tester.pumpAndSettle();

    expect(find.byType(LicensePage), findsOneWidget);
    expect(find.text('Licenses'), findsOneWidget);
  });
}

Future<void> _openMoreSection(WidgetTester tester, String title) async {
  final section = find.text(title);
  final listView = find.byType(ListView).first;
  for (var attempt = 0; attempt < 20 && section.evaluate().isEmpty; attempt++) {
    await tester.drag(listView, const Offset(0, -240));
    await tester.pumpAndSettle();
  }
  expect(section, findsWidgets);
  await tester.ensureVisible(section.last);
  await tester.pumpAndSettle();
}
