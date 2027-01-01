import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shift_study/application/dependencies.dart';
import 'package:shift_study/data/android_update_service.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/domain/android_release_manifest.dart';
import 'package:shift_study/platform/android_update_bridge.dart';
import 'package:shift_study/platform/studyshift_website_bridge.dart';
import 'package:shift_study/presentation/screens/app_update_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('app.shiftstudy/app_updates');
  const websiteChannel = MethodChannel('app.shiftstudy/website');
  late ScheduleDatabase database;
  late Directory updates;
  final websiteCalls = <MethodCall>[];

  setUp(() async {
    websiteCalls.clear();
    database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    updates = await Directory.systemTemp.createTemp('studyshift-update-ui-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(websiteChannel, (call) async {
          websiteCalls.add(call);
          return true;
        });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'deviceProfile') {
            return {
              'packageName': 'app.shiftstudy.mobile',
              'versionName': '0.4.1',
              'versionCode': 62003,
              'signingCertificateSha256': 'A' * 64,
              'sdk': 36,
              'supportedAbis': ['arm64-v8a'],
            };
          }
          return null;
        });
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(websiteChannel, null);
    await database.close();
    await updates.delete(recursive: true);
  });

  testWidgets(
    'offers official-site fallback for a legacy feed without claiming up to date',
    (tester) async {
      final service = AndroidUpdateService(
        client: MockClient(
          (request) async => http.Response(
            jsonEncode({
              'available': true,
              'version': '0.3.1',
              'apk': 'https://drive.google.com/file/d/private/view',
            }),
            200,
            headers: const {'content-type': 'application/json'},
            request: request,
          ),
        ),
        updateDirectory: updates,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [scheduleDatabaseProvider.overrideWithValue(database)],
          child: MaterialApp(
            home: AppUpdatePage(
              updateService: service,
              updateBridge: AndroidUpdateBridge(channel: channel),
              websiteBridge: StudyShiftWebsiteBridge(channel: websiteChannel),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pumpAndSettle();

      expect(find.text('App updates'), findsOneWidget);
      expect(find.text('0.4.1'), findsOneWidget);
      expect(
        find.textContaining('release list could not be verified'),
        findsOneWidget,
      );
      expect(find.text('Check for updates'), findsOneWidget);
      expect(find.text('StudyShift is up to date.'), findsNothing);
      expect(find.text('Update'), findsNothing);
      expect(find.text('Open official download website'), findsOneWidget);

      await tester.tap(find.text('Open official download website'));
      await tester.pumpAndSettle();

      expect(websiteCalls, hasLength(1));
      expect(websiteCalls.single.method, 'openStudyShiftUrl');
      expect(
        (websiteCalls.single.arguments as Map<Object?, Object?>)['url'],
        StudyShiftWebsiteBridge.websiteUri.toString(),
      );
      expect(find.text('StudyShift is up to date.'), findsNothing);
    },
  );

  testWidgets('excludes the production updater from review package identity', (
    tester,
  ) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'deviceProfile') {
            return {
              'packageName': 'app.shiftstudy.mobile.review',
              'versionName': '0.4.1-review',
              'versionCode': 62003,
              'signingCertificateSha256': 'B' * 64,
              'sdk': 36,
              'supportedAbis': ['x86_64'],
            };
          }
          return null;
        });
    final service = AndroidUpdateService(
      client: MockClient(
        (_) async => throw StateError('review build must not fetch'),
      ),
      updateDirectory: updates,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [scheduleDatabaseProvider.overrideWithValue(database)],
        child: MaterialApp(
          home: AppUpdatePage(
            updateService: service,
            updateBridge: AndroidUpdateBridge(channel: channel),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.text('Review builds cannot install production updates.'),
      findsOneWidget,
    );
    expect(find.text('Update'), findsNothing);
  });

  testWidgets('0.4.0 Stable UI discovers 0.4.1 candidate version code 62033', (
    tester,
  ) async {
    const certificate =
        '31d5ddc387f6511257d40be366fd1b08260f71048873b4eb7c51d19a409bc31e';
    await database.setPreference(
      'app_update_pending_apk',
      jsonEncode({'versionCode': 62032, 'path': 'older.apk'}),
    );
    final bytes = utf8.encode('synthetic 0.4.1 update package');
    final manifest = _manifestJson(bytes)
      ..['version'] = '0.4.1'
      ..['versionCode'] = 62033
      ..['compatibilityNotice'] =
          'Android 8.0 or newer. ARM64, ARMv7 and x86_64 Android devices.'
      ..['signingCertificateSha256'] = certificate;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'deviceProfile') {
            return {
              'packageName': 'app.shiftstudy.mobile',
              'versionName': '0.4.0',
              'versionCode': 62032,
              'signingCertificateSha256': certificate,
              'sdk': 36,
              'supportedAbis': ['arm64-v8a'],
            };
          }
          return null;
        });
    final service = AndroidUpdateService(
      client: MockClient(
        (request) async => _stableResponse(request, manifest),
      ),
      updateDirectory: updates,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [scheduleDatabaseProvider.overrideWithValue(database)],
        child: MaterialApp(
          home: AppUpdatePage(
            updateService: service,
            updateBridge: AndroidUpdateBridge(channel: channel),
          ),
        ),
      ),
    );
    await _waitForUpdate(tester);


    expect(find.text('0.4.0'), findsOneWidget);
    expect(find.text('StudyShift 0.4.1'), findsOneWidget);
    expect(find.text('Android 8.0 or newer'), findsOneWidget);
    expect(find.textContaining('ARM64'), findsNothing);
    expect(find.textContaining('ARMv7'), findsNothing);
    expect(find.textContaining('x86_64'), findsNothing);
    expect(find.textContaining('Android 8.0 or newer'), findsOneWidget);
    expect(find.textContaining('previous download'), findsNothing);
    expect(find.text('Try again'), findsNothing);
    expect(find.text('Check for updates'), findsNothing);
    expect(find.text('Synthetic test update.'), findsNothing);
    await tester.tap(find.text('What changed'));
    await tester.pumpAndSettle();
    expect(find.text('Synthetic test update.'), findsOneWidget);
    expect(find.text('Full release notes'), findsOneWidget);
    expect(find.text('Update'), findsOneWidget);
    expect(find.text('StudyShift is up to date.'), findsNothing);
  });

  testWidgets(
    'manual check redisplays a skipped version and Not now dismisses',
    (tester) async {
      final bytes = utf8.encode('synthetic apk');
      final release = _testRelease(bytes);
      await database.setPreference(
        'app_update_skipped_version',
        release.versionCode.toString(),
      );
      var checks = 0;
      final service = AndroidUpdateService(
        client: MockClient((request) async {
          if (request.url == AndroidUpdateService.releaseManifestUri) checks++;
          return _stableResponse(request, _manifestJson(bytes));
        }),
        updateDirectory: updates,
      );
      final device = _testDevice();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [scheduleDatabaseProvider.overrideWithValue(database)],
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => Navigator.of(context).push<void>(
                    MaterialPageRoute<void>(
                      builder: (_) => AppUpdatePage(
                        updateService: service,
                        initialDevice: device,
                        initialSkippedAnnouncement: true,
                        initialResult: AndroidUpdateCheckResult(
                          AndroidUpdateStatus.updateAvailable,
                          release: release,
                        ),
                      ),
                    ),
                  ),
                  child: const Text('Open updates'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open updates'));
      await tester.pumpAndSettle();
      expect(find.text('Update'), findsNothing);

      await tester.runAsync(() => tester.tap(find.text('Check for updates')));
      await _waitForUpdate(tester);
      expect(checks, 1);
      expect(find.text('Update'), findsOneWidget);

      await tester.tap(find.text('Skip this version'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Skip version'));
      await tester.pumpAndSettle();
      expect(find.text('Update'), findsNothing);
      expect(
        (await database.getPreferences())['app_update_skipped_version'],
        release.versionCode.toString(),
      );

      await tester.runAsync(() => tester.tap(find.text('Check for updates')));
      await _waitForUpdate(tester);
      expect(checks, 2);
      expect(find.text('Update'), findsOneWidget);

      await tester.tap(find.text('Not now'));
      await tester.pumpAndSettle();
      expect(find.text('Open updates'), findsOneWidget);
      expect(
        (await database.getPreferences())['app_update_skipped_version'],
        release.versionCode.toString(),
      );
    },
  );

  testWidgets('compact updater shows byte progress through installer handoff', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 480));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final release = _testRelease(List.filled(4096, 0));
    final transfer = Completer<void>();
    final verification = Completer<void>();
    final installer = Completer<bool>();
    final service = _UpdateServiceWithoutFileIo(updates)
      ..transfer = transfer.future
      ..verification = verification.future;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'canInstallPackages') return true;
          if (call.method == 'installVerifiedApk') return installer.future;
          return null;
        });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [scheduleDatabaseProvider.overrideWithValue(database)],
        child: MaterialApp(
          home: AppUpdatePage(
            updateService: service,
            updateBridge: AndroidUpdateBridge(channel: channel),
            initialDevice: _testDevice(),
            initialResult: AndroidUpdateCheckResult(
              AndroidUpdateStatus.updateAvailable,
              release: release,
            ),
          ),
        ),
      ),
    );
    await tester.runAsync(() async => database.getPreferences());
    await tester.pumpAndSettle();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.tap(find.text('What changed'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Update'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Update'));
    await tester.pump();
    await tester.pump();
    final bar = find.byType(LinearProgressIndicator);
    expect(find.text('Starting download…').hitTestable(), findsOneWidget);
    expect(tester.widget<LinearProgressIndicator>(bar).value, isNull);
    service.report!(1024, 4096);
    await tester.pump();
    expect(find.text('25% · 1 KB of 4 KB').hitTestable(), findsOneWidget);
    expect(tester.widget<LinearProgressIndicator>(bar).value, 0.25);
    expect(find.text('Cancel').hitTestable(), findsOneWidget);
    service.report!(4096, 4096);
    await tester.pump();
    expect(find.text('Finishing download…'), findsOneWidget);
    transfer.complete();
    await tester.pump();
    await tester.runAsync(() async => database.getPreferences());
    await tester.pump();
    await tester.pump();
    expect(find.text('Verifying update…').hitTestable(), findsOneWidget);
    expect(tester.widget<LinearProgressIndicator>(bar).value, isNull);
    verification.complete();
    await tester.pump();
    await tester.pump();
    expect(find.text('Opening Android installer…').hitTestable(), findsOneWidget);
    installer.complete(true);
    await tester.pumpAndSettle();
    expect(find.text('Update in progress'), findsOneWidget);
    expect(bar, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('reopening waits for saved APK verification before offering actions', (
    tester,
  ) async {
    final release = _testRelease(utf8.encode('synthetic package'));
    final file = File('${updates.path}/studyshift-update-${release.versionCode}.apk');
    await database.setPreference(
      'app_update_pending_apk',
      jsonEncode({
        'path': file.absolute.path,
        'versionCode': release.versionCode,
        'sha256': release.apkSha256,
        'sizeBytes': release.apkSizeBytes,
      }),
    );
    final verification = Completer<void>();
    final service = _UpdateServiceWithoutFileIo(updates)
      ..verification = verification.future;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [scheduleDatabaseProvider.overrideWithValue(database)],
        child: MaterialApp(
          home: AppUpdatePage(
            updateService: service,
            initialDevice: _testDevice(),
            automaticAnnouncement: true,
            initialResult: AndroidUpdateCheckResult(
              AndroidUpdateStatus.updateAvailable,
              release: release,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.runAsync(() async {
      await database.getPreferences();
    });
    await tester.pump();
    expect(find.text('Checking saved download...'), findsOneWidget);
    expect(find.text('Update'), findsNothing);
    expect(find.text('Install update'), findsNothing);
    verification.complete();
    await tester.pumpAndSettle();
    expect(find.text('Install update'), findsOneWidget);
    expect(find.text('Update'), findsNothing);
  });

  for (final mode in ['foreground', 'background', 'restored', 'silent', 'delayed', 'settling', 'pending']) {
    final restored = mode == 'restored';
    final fallback = mode == 'silent' || mode == 'delayed' || mode == 'settling';
    testWidgets(
      fallback
          ? '$mode installer reconciles without a second resume'
          : '$mode update opens the installer only in foreground and supports retry',
      (tester) async {
        final bytes = utf8.encode('synthetic signed package bytes');
        final release = _testRelease(bytes);
        var installedVersion = 62003;
        var installRequests = 0;
        var pendingSession = mode == 'pending';
        var failStatusCheck = false;
        if (restored) {
          final pendingApk = File(
            '${updates.path}/studyshift-update-${release.versionCode}.apk',
          );
          await database.setPreference(
            'app_update_pending_apk',
            jsonEncode({
              'path': pendingApk.absolute.path,
              'versionCode': release.versionCode,
              'sha256': release.apkSha256,
              'sizeBytes': release.apkSizeBytes,
            }),
          );
        }
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              switch (call.method) {
                case 'deviceProfile':
                  if (failStatusCheck) {
                    throw PlatformException(code: 'unavailable');
                  }
                  return {
                    'packageName': 'app.shiftstudy.mobile',
                    'versionName': installedVersion >= release.versionCode
                        ? release.version
                        : '0.4.1',
                    'versionCode': installedVersion,
                    'installPending': pendingSession,
                    'signingCertificateSha256': 'A' * 64,
                    'sdk': 36,
                    'supportedAbis': ['arm64-v8a'],
                  };
                case 'updateDirectory':
                  return updates.path;
                case 'canInstallPackages':
                  return true;
                case 'installVerifiedApk':
                  installRequests++;
                  return true;
                default:
                  return null;
              }
            });
        final service = _UpdateServiceWithoutFileIo(updates);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [scheduleDatabaseProvider.overrideWithValue(database)],
            child: MaterialApp(
              home: AppUpdatePage(
                updateService: service,
                updateBridge: AndroidUpdateBridge(channel: channel),
                initialDevice: _testDevice(),
                automaticAnnouncement: !restored,
                initialDownloadedFile: restored
                    ? File('${updates.path}/studyshift-update-${release.versionCode}.apk')
                    : null,
                initialResult: AndroidUpdateCheckResult(
                  AndroidUpdateStatus.updateAvailable,
                  release: release,
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();

        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        expect(installRequests, 0);
        final action = find.text(restored ? 'Install update' : 'Update');
        await tester.ensureVisible(action);
        await tester.tap(action);
        if (mode == 'background') {
          tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        }
        await tester.pump();
        await tester.runAsync(() async {
          await database.getPreferences();
        });
        await tester.pumpAndSettle();
        if (mode == 'background') {
          expect(installRequests, 0);
          tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
          await tester.pumpAndSettle();
        }
        expect(installRequests, 1);
        expect(
          find.text('Update in progress'),
          findsOneWidget,
        );

        expect(
          find.textContaining('tap the StudyShift icon to open the app'),
          findsOneWidget,
        );
        if (mode == 'silent' || mode == 'settling') {
          // In the settling case the package changes between the first
          // and second status reads. No lifecycle event arrives.
          await tester.pump(Duration(seconds: mode == 'settling' ? 4 : 13));
        } else {
          tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
          tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        }
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();
        if (mode == 'pending') {
          // Returning while Play Protect or the installer is still working
          // must never invite another submission, even past the old timeout.
          await tester.pump(const Duration(seconds: 21));
          await tester.pumpAndSettle();
          expect(installRequests, 1);
          expect(find.text('Update in progress'), findsOneWidget);
          expect(find.text('Install update'), findsNothing);
          expect(find.text('Update'), findsNothing);
          expect(find.textContaining('try again'), findsNothing);
          failStatusCheck = true;
          await tester.ensureVisible(find.text('Check installation status'));
          await tester.tap(find.text('Check installation status'));
          await tester.pumpAndSettle();
          final unavailable = find.textContaining('Could not check installation status');
          expect(unavailable, findsOneWidget);
          expect(find.text('Install update'), findsNothing);
          failStatusCheck = false;
          await tester.ensureVisible(find.text('Check installation status'));
          await tester.tap(find.text('Check installation status'));
          await tester.pumpAndSettle();
          expect(unavailable, findsNothing);
          expect(find.textContaining('tap the StudyShift icon'), findsOneWidget);
          expect(installRequests, 1);
          expect(find.text('Install update'), findsNothing);
          // Android removed the cancelled session. Retry the saved APK once.
          pendingSession = false;
          await tester.pump(const Duration(seconds: 5));
          await tester.pumpAndSettle();
        }
        expect(
          find.text('Update in progress'),
          findsNothing,
        );
        expect(find.text('Install update'), findsOneWidget);
        expect(find.textContaining('was not installed'), findsNothing);
        expect(find.textContaining('Update not yet confirmed'), findsOneWidget);
        expect(find.byIcon(Icons.info_outline_rounded), findsOneWidget);
        expect(
          (await database.getPreferences())['app_update_pending_apk'],
          isNotNull,
        );

        // Package replacement can finish after the first resume.
        // Other cases: the user cancelled and explicitly retries.
        if (mode != 'foreground' && !fallback) {
          await tester.ensureVisible(find.text('Install update'));
          await tester.tap(find.text('Install update'));
          await tester.pump();
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 100)),
          );
          await tester.pumpAndSettle();
        }
        installedVersion = release.versionCode;
        if (mode == 'delayed' || mode == 'settling') {
          await tester.pump(Duration(seconds: mode == 'settling' ? 4 : 13));
        } else {
          tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
          tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        }
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();

        expect(find.text(release.version), findsOneWidget);
        expect(installRequests, mode == 'foreground' || fallback ? 1 : 2);
        expect(find.textContaining('Update not yet confirmed'), findsNothing);
        expect(
          find.text('StudyShift is up to date.'),
          findsOneWidget,
        );
        expect(
          find.text('Update in progress'),
          findsNothing,
        );
        expect(find.text('Install update'), findsNothing);
        expect(
          (await database.getPreferences())['app_update_pending_apk'],
          isNull,
        );
      },
    );
  }
}

AndroidUpdateDeviceProfile _testDevice() => AndroidUpdateDeviceProfile(
  packageName: 'app.shiftstudy.mobile',
  versionName: '0.4.1',
  versionCode: 62003,
  signingCertificateSha256: 'A' * 64,
  sdk: 36,
  supportedAbis: ['arm64-v8a'],
);

class _UpdateServiceWithoutFileIo extends AndroidUpdateService {
  _UpdateServiceWithoutFileIo(Directory directory)
    : super(updateDirectory: directory);

  Future<void>? verification;
  Future<void>? transfer;
  void Function(int, int)? report;

  @override
  Future<File> download(
    AndroidReleaseManifest release, {
    void Function(int, int)? onProgress,
    UpdateDownloadCancellation? cancellation,
  }) async {
    report = onProgress;
    if (transfer != null) await transfer;
    return File('${updateDirectory.path}/studyshift-update-${release.versionCode}.apk');
  }

  @override
  Future<void> verifyDownloadedApk(
    File file,
    AndroidReleaseManifest release,
  ) async {
    await verification;
  }
}

AndroidReleaseManifest _testRelease(List<int> bytes) =>
    AndroidReleaseManifest.parse(_manifestJson(bytes));

Map<String, Object?> _manifestJson(List<int> bytes) => {
  'schemaVersion': 2,
  'available': true,
  'applicationId': 'app.shiftstudy.mobile',
  'version': '0.4.2',
  'versionCode': 62004,
  'signingCertificateSha256': 'A' * 64,
  'minimumSdk': 26,
  'architectures': ['arm64-v8a'],
  'apkUrl': 'https://drive.google.com/uc?export=download&id=test-file',
  'apkSha256': sha256.convert(bytes).toString().toUpperCase(),
  'apkSizeBytes': bytes.length,
  'releaseNotes': ['Synthetic test update.'],
  'compatibilityNotice': null,
};

http.Response _stableResponse(http.Request request, Map<String, Object?> manifest) {
  final version = manifest['version'];
  if (request.url == AndroidUpdateService.releaseManifestUri) {
    return http.Response('', 302, request: request, headers: {
      'location': 'https://github.com/KuroJay246/StudyShift/releases/tag/v$version',
    });
  }
  return http.Response(jsonEncode({
    ...manifest,
    'githubStable': {
      ...manifest,
      'status': 'Stable release',
      'apkUrl': 'https://github.com/KuroJay246/StudyShift/releases/download/v$version/app-personal-release.apk',
    },
  }), 200, headers: const {'content-type': 'application/json'}, request: request);
}

// Give HTTP and preference callbacks a chance to run between widget frames.
Future<void> _waitForUpdate(WidgetTester tester) async {
  for (var i = 0; i < 40; i++) {
    if (find.text('Update').evaluate().isNotEmpty &&
        find.text('Checking for updates…').evaluate().isEmpty) {
      break;
    }
    await tester.pump(const Duration(milliseconds: 50));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
  }
  await tester.pumpAndSettle();
}
