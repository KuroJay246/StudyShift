import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/data/android_update_service.dart';
import 'package:shift_study/data/pending_update_apk_store.dart';
import 'package:shift_study/domain/android_release_manifest.dart';

void main() {
  late Directory directory;
  late Map<String, String> preferences;
  late AndroidReleaseManifest release;
  late AndroidUpdateService service;
  late List<int> apkBytes;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('studyshift-pending-');
    preferences = {};
    apkBytes = utf8.encode('synthetic verified APK');
    release = _release(apkBytes);
    service = AndroidUpdateService(updateDirectory: directory);
  });

  tearDown(() async {
    await directory.delete(recursive: true);
  });

  PendingUpdateApkStore store() => PendingUpdateApkStore(
    readPreference: (key) async => preferences[key],
    writePreference: (key, value) async => preferences[key] = value,
    deletePreference: (key) async => preferences.remove(key),
  );

  test(
    'restores a saved APK only when the file still matches its release',
    () async {
      final file = File('${directory.path}/studyshift-update-62004.apk');
      await directory.create(recursive: true);
      await file.writeAsBytes(apkBytes);
      await store().save(file, release);

      final restored = await store().restore(release, service);

      expect(restored.hadPending, isTrue);
      expect(restored.file?.path, file.path);
    },
  );

  test('retires an older download without warning on a new offer', () async {
    preferences[PendingUpdateApkStore.preferenceKey] = jsonEncode({
      'versionCode': release.versionCode - 1,
      'path': 'older.apk',
    });

    final restored = await store().restore(release, service);

    expect(restored.hadPending, isFalse);
    expect(restored.file, isNull);
    expect(preferences, isEmpty);
  });

  test('warns if metadata for the offered version is incomplete', () async {
    preferences[PendingUpdateApkStore.preferenceKey] = jsonEncode({
      'versionCode': release.versionCode,
      'path': 'current.apk',
    });

    final restored = await store().restore(release, service);

    expect(restored.hadPending, isTrue);
    expect(restored.file, isNull);
    expect(preferences, isEmpty);
  });

  test('clears pending state when the saved APK has been removed', () async {
    final file = File('${directory.path}/studyshift-update-62004.apk');
    await store().save(file, release);

    final restored = await store().restore(release, service);

    expect(restored.hadPending, isTrue);
    expect(restored.file, isNull);
    expect(preferences, isEmpty);
  });

  test('clears pending state when the saved APK checksum changed', () async {
    final file = File('${directory.path}/studyshift-update-62004.apk');
    await directory.create(recursive: true);
    await file.writeAsBytes(utf8.encode('tampered APK'));
    await store().save(file, release);

    final restored = await store().restore(release, service);

    expect(restored.file, isNull);
    expect(preferences, isEmpty);
  });
}

AndroidReleaseManifest _release(List<int> bytes) =>
    AndroidReleaseManifest.parse({
      'schemaVersion': 2,
      'available': true,
      'applicationId': 'app.shiftstudy.mobile',
      'version': '0.4.2',
      'versionCode': 62004,
      'signingCertificateSha256': 'A' * 64,
      'minimumSdk': 26,
      'architectures': ['arm64-v8a'],
      'apkUrl': 'https://drive.google.com/uc?export=download&id=test-id',
      'apkSha256': sha256.convert(bytes).toString().toUpperCase(),
      'apkSizeBytes': bytes.length,
      'releaseNotes': ['Synthetic test update.'],
      'compatibilityNotice': null,
    });
