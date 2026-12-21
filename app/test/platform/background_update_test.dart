import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/data/android_update_service.dart';
import 'package:shift_study/domain/android_release_manifest.dart';
import 'package:shift_study/platform/background_update.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test/transfer');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late BackgroundUpdate transfer;
  late Directory dir;
  final calls = <String>[];
  const bytes = [1, 2, 3];
  setUp(() async {
    calls.clear();
    dir = await Directory.systemTemp.createTemp('ss-download-');
    transfer = BackgroundUpdate(
      AndroidReleaseManifest(
        applicationId: AndroidReleaseManifest.expectedApplicationId,
        version: '1.2.3',
        versionCode: 123,
        signingCertificateSha256: 'A' * 64,
        minimumSdk: 26,
        architectures: const ['arm64-v8a'],
        apkUrl: Uri.parse(
          'https://drive.google.com/uc?export=download&id=synthetic',
        ),
        apkSha256: sha256.convert(bytes).toString().toUpperCase(),
        apkSizeBytes: bytes.length,
        releaseNotes: const ['Example.'],
      ),
      AndroidUpdateService(updateDirectory: dir),
      channel: channel,
    );
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == 'downloadUpdate') {
        final release = AndroidReleaseManifest.parse(
          jsonDecode(call.arguments as String),
        );
        expect(release.apkSha256, transfer.release.apkSha256);
      } else {
        expect(call.arguments, transfer.release.apkSha256);
      }
      return null;
    });
  });
  tearDown(() async {
    messenger.setMockMethodCallHandler(channel, null);
    await dir.delete(recursive: true);
  });
  Future<File> wait(bool attached) => transfer.wait(
    attached: () => attached,
    cancellation: UpdateDownloadCancellation(),
    onProgress: (_, _) {},
  );
  test('leaving detaches without cancelling and reopening verifies completed bytes', () async {
    await transfer.start();
    await expectLater(wait(false), throwsA(isA<UpdateDownloadCancelled>()));
    expect(calls, ['downloadUpdate']);
    await transfer.file.writeAsBytes(bytes);
    expect((await wait(true)).path, transfer.file.path);
    expect(calls, ['downloadUpdate', 'updateProgress']);
  });
  test('interrupted download has no verified APK to install', () async {
    await expectLater(
      wait(true),
      throwsA(isA<FormatException>().having(
        (error) => error.message, 'message', 'Download interrupted. Try again.',
      )),
    );
    expect(calls, ['updateProgress']);
  });
  test('rejects same-size corruption and explicit cancel targets the right release', () async {
    await transfer.file.writeAsBytes([3, 2, 1]);
    await expectLater(wait(true), throwsFormatException);
    await transfer.cancel();
    expect(calls, ['updateProgress', 'cancelUpdate']);
  });
}
