import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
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
  test('fast worker shows completed bytes while verification is pending', () async {
    final verifier = _DelayedVerifier(updateDirectory: dir);
    transfer = BackgroundUpdate(transfer.release, verifier, channel: channel);
    await transfer.file.writeAsBytes(bytes);
    final reports = <(int, int)>[];
    final result = transfer.wait(
      attached: () => true,
      cancellation: UpdateDownloadCancellation(),
      onProgress: (received, total) => reports.add((received, total)),
    );
    await verifier.started.future;
    final beforeVerification = reports.toList();
    verifier.finish.complete();
    await expectLater(result, throwsFormatException);
    expect(beforeVerification, [(bytes.length, bytes.length)]);
  });

  test('network failure never reports worker completion', () async {
    const worker = MethodChannel('app.shiftstudy/update_worker');
    final events = <String>[];
    messenger.setMockMethodCallHandler(worker, (call) async {
      events.add(call.method);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(worker, null));
    late String manifest;
    messenger.setMockMethodCallHandler(channel, (call) async {
      manifest = call.arguments as String;
      return null;
    });
    await transfer.start();
    var requested = false;
    await http.runWithClient(
      () => runUpdateWorker([manifest, dir.path]),
      () => MockClient((_) async {
        requested = true;
        throw const SocketException('offline');
      }),
    );
    expect(requested, isTrue);
    expect(events, ['failed']);
    expect(await dir.list().isEmpty, isTrue);
  });

  test('failed transfer cannot use a previous APK as its result', () async {
    await transfer.file.writeAsBytes(bytes);
    messenger.setMockMethodCallHandler(channel, (call) async => -1);
    await expectLater(wait(true), throwsFormatException);
    expect(await transfer.file.readAsBytes(), bytes);
  });

  test('cancel during verification wins over a late verification error', () async {
    final verifier = _DelayedVerifier(updateDirectory: dir);
    transfer = BackgroundUpdate(transfer.release, verifier, channel: channel);
    await transfer.file.writeAsBytes(bytes);
    final cancellation = UpdateDownloadCancellation();
    final result = transfer.wait(
      attached: () => true,
      cancellation: cancellation,
      onProgress: (_, _) {},
    );
    await verifier.started.future;
    cancellation.cancel();
    verifier.finish.complete();
    await expectLater(result, throwsA(isA<UpdateDownloadCancelled>()));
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

class _DelayedVerifier extends AndroidUpdateService {
  _DelayedVerifier({required super.updateDirectory});

  final started = Completer<void>();
  final finish = Completer<void>();

  @override
  Future<void> verifyDownloadedApk(
    File file,
    AndroidReleaseManifest release,
  ) async {
    started.complete();
    await finish.future;
    throw const FormatException('Synthetic verification failure');
  }
}
