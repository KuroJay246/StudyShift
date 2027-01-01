import 'dart:async';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/application/dependencies.dart';
import 'package:shift_study/data/android_update_service.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/domain/android_release_manifest.dart';
import 'package:shift_study/platform/android_update_bridge.dart';
import 'package:shift_study/platform/app_version_bridge.dart';
import 'package:shift_study/presentation/app_theme.dart';
import 'package:shift_study/presentation/app_update_launch_check.dart';

class _TestUpdateBridge extends AndroidUpdateBridge {
  @override
  Future<AndroidUpdateDeviceProfile> readDeviceProfile() async =>
      const AndroidUpdateDeviceProfile(
        packageName: 'app.shiftstudy.mobile',
        versionName: '0.4.0',
        versionCode: 62032,
        signingCertificateSha256:
            'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
        sdk: 36,
        supportedAbis: ['arm64-v8a'],
      );
}

class _RetryingUpdateService extends AndroidUpdateService {
  _RetryingUpdateService() : super(updateDirectory: Directory.systemTemp);

  var checkCount = 0;
  Completer<void>? pending;
  AndroidReleaseManifest? newer;

  @override
  Future<AndroidUpdateCheckResult> check({
    required InstalledAppVersion installed,
    required int sdk,
    required List<String> supportedAbis,
  }) async {
    checkCount++;
    if (pending != null) await pending!.future;
    if (newer != null) {
      return AndroidUpdateCheckResult(
        AndroidUpdateStatus.updateAvailable,
        release: newer,
      );
    }
    return checkCount == 1
        ? const AndroidUpdateCheckResult(AndroidUpdateStatus.feedUnavailable)
        : const AndroidUpdateCheckResult(AndroidUpdateStatus.upToDate);
  }
}

void main() {
  group('automatic update check schedule', () {
    const officialPackage = 'app.shiftstudy.mobile';
    final now = DateTime.utc(2026, 12, 4, 18);

    test('throttles brief resumes within the same UTC day', () {
      expect(
        shouldCheckForAutomaticUpdate(
          now: now,
          lastCheckUtc: '2026-12-03T23:59:00Z',
          plannerSetupComplete: true,
          packageName: officialPackage,
        ),
        isTrue,
      );
      expect(
        shouldCheckForAutomaticUpdate(
          now: now,
          lastCheckUtc: '2026-12-04T01:00:00Z',
          plannerSetupComplete: true,
          packageName: officialPackage,
        ),
        isFalse,
      );
    });

    test('defers automatic checks until planner setup is complete', () {
      expect(
        shouldCheckForAutomaticUpdate(
          now: now,
          lastCheckUtc: null,
          plannerSetupComplete: false,
          packageName: officialPackage,
        ),
        isFalse,
      );
    });

    test('never performs automatic production checks in review builds', () {
      expect(
        shouldCheckForAutomaticUpdate(
          now: now,
          lastCheckUtc: null,
          plannerSetupComplete: true,
          packageName: 'app.shiftstudy.mobile.review',
        ),
        isFalse,
      );
    });
  });

  testWidgets('first setup defers the update check until the guide closes', (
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
    final service = _RetryingUpdateService();
    final now = DateTime.utc(2026, 12, 4, 18);

    Future<void> render(bool deferred) => tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: AppUpdateLaunchCheck(
            deferUntilGuideCloses: deferred,
            bridge: _TestUpdateBridge(),
            updateService: service,
            clock: () => now,
            child: const Scaffold(body: Text('Planner')),
          ),
        ),
      ),
    );
    await render(true);
    await tester.pumpAndSettle();
    expect(service.checkCount, 0);
    await render(false);
    await tester.pumpAndSettle();
    await render(false);
    await tester.pump();
    await tester.pumpAndSettle();

    expect(service.checkCount, 1);
  });

  testWidgets('a failed automatic check does not delay the next retry', (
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
    final service = _RetryingUpdateService();
    final now = DateTime.utc(2026, 12, 4, 18);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: AppUpdateLaunchCheck(
            bridge: _TestUpdateBridge(),
            updateService: service,
            clock: () => now,
            child: const Scaffold(body: Text('Planner')),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pumpAndSettle();

    expect(service.checkCount, 1);
    expect(
      (await database.getPreferences())['app_update_last_check_utc'],
      isNull,
    );

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pumpAndSettle();

    expect(service.checkCount, 2);
    expect(
      (await database.getPreferences())['app_update_last_check_utc'],
      isNotNull,
    );
  });

  testWidgets('late update cannot cover a draft or interrupt another screen', (
    tester,
  ) async {
    final db = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final service = _RetryingUpdateService()..pending = Completer<void>();
    const code = 62218;
    service.newer = AndroidReleaseManifest.parse({
      'schemaVersion': 2,
      'available': true,
      'applicationId': 'app.shiftstudy.mobile',
      'version': '0.4.${code - 62210}',
      'versionCode': code,
      'signingCertificateSha256': 'A' * 64,
      'minimumSdk': 26,
      'architectures': ['arm64-v8a'],
      'apkUrl': 'https://drive.google.com/uc?export=download&id=test-file',
      'apkSha256': 'B' * 64,
      'apkSizeBytes': 12345,
      'releaseNotes': ['Synthetic test update.'],
      'compatibilityNotice': null,
    });

    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [scheduleDatabaseProvider.overrideWithValue(db)],
        child: MaterialApp(
          navigatorKey: navigator,
          home: AppUpdateLaunchCheck(
            bridge: _TestUpdateBridge(),
            updateService: service,
            child: const Scaffold(body: Text('Planner')),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(service.checkCount, 1);
    unawaited(
      navigator.currentState!.push<void>(
        MaterialPageRoute(
          builder: (_) => const Scaffold(body: Text('Unfinished draft')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    service.pending!.complete();
    await tester.pumpAndSettle();
    expect(find.text('Unfinished draft'), findsOneWidget);
    expect(
      find.text('New version available', skipOffstage: false),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets(
      'same-day cold launch announces a new release once and honors skip in $mode',
      (tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final db = ScheduleDatabase.forTesting(NativeDatabase.memory());
        final container = ProviderContainer(
          overrides: [scheduleDatabaseProvider.overrideWithValue(db)],
        );
        addTearDown(db.close);
        addTearDown(container.dispose);
        final service = _RetryingUpdateService();
        final now = DateTime.utc(2026, 12, 21, 18);
        await db.setPreference(
          'app_update_last_check_utc',
          now.toIso8601String(),
        );
        Future<void> launch(int code) async {
          service.newer = AndroidReleaseManifest.parse({
            'schemaVersion': 2,
            'available': true,
            'applicationId': 'app.shiftstudy.mobile',
            'version': '0.4.${code - 62210}',
            'versionCode': code,
            'signingCertificateSha256': 'A' * 64,
            'minimumSdk': 26,
            'architectures': ['arm64-v8a'],
            'apkUrl':
                'https://drive.google.com/uc?export=download&id=test-file',
            'apkSha256': 'B' * 64,
            'apkSizeBytes': 12345,
            'releaseNotes': ['Synthetic test update.'],
            'compatibilityNotice': null,
          });
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
          final previousChecks = service.checkCount;
          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: container,
              child: MaterialApp(
                key: UniqueKey(),
                theme: AppTheme.light(),
                darkTheme: AppTheme.dark(),
                themeMode: mode,
                home: AppUpdateLaunchCheck(
                  bridge: _TestUpdateBridge(),
                  updateService: service,
                  clock: () => now,
                  child: const Scaffold(body: Text('Planner')),
                ),
              ),
            ),
          );
          await tester.pump();
          await tester.pumpAndSettle();
          expect(service.checkCount, previousChecks + 1);
        }

        await launch(62218);
        expect(find.text('New version available'), findsOneWidget);
        expect(find.text('Update'), findsOneWidget);
        expect(find.text('Update').hitTestable(), findsOneWidget);
        expect(
          Theme.of(tester.element(find.text('Update'))).brightness,
          mode == ThemeMode.dark ? Brightness.dark : Brightness.light,
        );
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        await tester.tap(find.text('Not now'));
        await tester.pumpAndSettle();
        expect(find.text('Planner'), findsOneWidget);
        await launch(62218);
        await tester.tap(find.text('Skip this version'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Skip version'));
        await tester.pumpAndSettle();
        await launch(62218);
        expect(find.text('Planner'), findsOneWidget);
        await launch(62219);
        expect(find.text('StudyShift 0.4.9'), findsOneWidget);
      },
    );
  }
}
