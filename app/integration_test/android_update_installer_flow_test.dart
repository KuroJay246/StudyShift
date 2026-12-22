import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shift_study/application/dependencies.dart';
import 'package:shift_study/data/android_update_service.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/data/schedule_repository.dart';
import 'package:shift_study/domain/android_release_manifest.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/platform/android_update_bridge.dart';
import 'package:shift_study/presentation/screens/app_update_page.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'hands a verified newer Personal APK to Android for confirmation',
    (tester) async {
      const expectedPackage = String.fromEnvironment(
        'EXPECTED_PACKAGE',
        defaultValue: 'app.shiftstudy.mobile',
      );
      const installedVersionCode = int.fromEnvironment(
        'INSTALLED_VERSION_CODE',
        defaultValue: 62059,
      );
      const updateVersionCode = int.fromEnvironment(
        'UPDATE_VERSION_CODE',
        defaultValue: 62060,
      );
      const updateVersionName = String.fromEnvironment(
        'UPDATE_VERSION_NAME',
        defaultValue: '0.4.1',
      );
      const updateFixturePort = int.fromEnvironment(
        'UPDATE_FIXTURE_PORT',
        defaultValue: 0,
      );
      const holdForExternalConfirmation = bool.fromEnvironment(
        'HOLD_FOR_EXTERNAL_CONFIRMATION',
      );
      const bridge = AndroidUpdateBridge();
      final device = await bridge.readDeviceProfile();
      expect(device.packageName, expectedPackage);
      expect(device.versionCode, installedVersionCode);
      expect(device.signingCertificateSha256, isNotNull);

      final directory = await bridge.readUpdateDirectory();
      final candidate = File(
        '${directory.path}${Platform.pathSeparator}'
        'studyshift-update-$updateVersionCode.apk',
      );
      if (updateFixturePort > 0) {
        final server = await ServerSocket.bind(
          InternetAddress.loopbackIPv4,
          updateFixturePort,
        );
        debugPrint('UPDATER_FIXTURE_READY port=$updateFixturePort');
        try {
          await tester.runAsync(() async {
            final connection = await server.first.timeout(
              const Duration(minutes: 1),
            );
            final fixtureBytes = BytesBuilder(copy: false);
            await for (final chunk in connection) {
              fixtureBytes.add(chunk);
            }
            await connection.close();
            await candidate.writeAsBytes(fixtureBytes.takeBytes(), flush: true);
          });
        } finally {
          await server.close();
        }
      }
      expect(await candidate.exists(), isTrue);
      final bytes = await candidate.readAsBytes();
      final release = AndroidReleaseManifest.parse({
        'schemaVersion': 2,
        'available': true,
        'applicationId': expectedPackage,
        'version': updateVersionName,
        'versionCode': updateVersionCode,
        'signingCertificateSha256': device.signingCertificateSha256,
        'minimumSdk': 26,
        'architectures': ['x86_64'],
        'apkUrl':
            'https://drive.usercontent.google.com/download?id=synthetic-update',
        'apkSha256': sha256.convert(bytes).toString().toUpperCase(),
        'apkSizeBytes': bytes.length,
        'releaseNotes': ['Synthetic updater installer acceptance fixture.'],
        'compatibilityNotice': null,
      });
      final service = AndroidUpdateService(updateDirectory: directory);
      final database = ScheduleDatabase();
      final repository = ScheduleRepository(database);
      const sentinelId = 'qa-update-preservation-sentinel';
      final existing = await repository.getItems();
      if (!existing.any((item) => item.id == sentinelId)) {
        await repository.save(
          ScheduleItem(
            id: sentinelId,
            kind: ScheduleKind.work,
            title: 'QA updater preservation sentinel',
            startDate: CivilDate.fromDateTime(DateTime.now()),
            intervals: [EventInterval.sameDay(startMinute: 0, endMinute: 1)],
          ),
        );
      }
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            scheduleDatabaseProvider.overrideWith((ref) {
              ref.onDispose(database.close);
              return database;
            }),
          ],
          child: MaterialApp(
            home: AppUpdatePage(
              updateService: service,
              updateBridge: bridge,
              initialDevice: device,
              initialResult: AndroidUpdateCheckResult(
                AndroidUpdateStatus.updateAvailable,
                release: release,
              ),
              initialDownloadedFile: candidate,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final install = find.text('Install update');
      expect(install, findsOneWidget);
      final permissionWasAllowed = await bridge.canInstallPackages();
      await tester.ensureVisible(install);
      await tester.tap(install);
      await tester.pumpAndSettle();
      if (!permissionWasAllowed) {
        expect(find.text('Allow app installs'), findsOneWidget);
        await tester.ensureVisible(find.text('Allow app installs'));
        await tester.tap(find.text('Allow app installs'));
        await tester.runAsync(() async {
          final deadline = DateTime.now().add(const Duration(minutes: 3));
          while (!await bridge.canInstallPackages() &&
              DateTime.now().isBefore(deadline)) {
            await Future<void>.delayed(const Duration(milliseconds: 250));
          }
          if (!await bridge.canInstallPackages()) {
            throw TimeoutException(
              'Android install permission was not granted in Settings.',
            );
          }
        });
        await tester.pumpAndSettle();
        if (find.text('Check permission').evaluate().isNotEmpty) {
          await tester.ensureVisible(find.text('Check permission'));
          await tester.tap(find.text('Check permission'));
        }
      }
      await tester.pumpAndSettle();
      expect(
        find.text('Android is waiting for your confirmation'),
        findsOneWidget,
      );

      // The Android installer replaces this package and stops its process.
      // Finish the Flutter test as soon as the OS confirmation is open; verify
      // the installed version and preserved database externally after the
      // system installer completes. Waiting for the old Dart VM here makes
      // flutter drive report a false failure when the update correctly stops
      // the process it is driving.
      debugPrint(
        'UPDATER_INSTALL_HANDOFF '
        'installed=$installedVersionCode update=$updateVersionCode '
        'sentinel=$sentinelId',
      );
      if (holdForExternalConfirmation) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(minutes: 2)),
        );
      }
    },
  );
}
