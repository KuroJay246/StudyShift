import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/platform/android_update_bridge.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test.studyshift/app_updates');
  final bridge = AndroidUpdateBridge(channel: channel);

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('parses package, version, signer and supported device ABI data', () {
    final profile = AndroidUpdateDeviceProfile.fromPlatformValue({
      'packageName': 'app.shiftstudy.mobile',
      'versionName': '0.4.1',
      'versionCode': 62003,
      'signingCertificateSha256': 'a' * 64,
      'sdk': 36,
      'supportedAbis': ['arm64-v8a', 'armeabi-v7a'],
    });

    expect(profile.packageName, 'app.shiftstudy.mobile');
    expect(profile.versionCode, 62003);
    expect(profile.signingCertificateSha256, 'A' * 64);
    expect(profile.supportedAbis, ['arm64-v8a', 'armeabi-v7a']);
  });

  test('rejects malformed signer and device profile fields', () {
    for (final value in [
      {
        'packageName': 'app.shiftstudy.mobile',
        'versionName': '0.4.1',
        'versionCode': 62003,
        'signingCertificateSha256': 'bad',
        'sdk': 36,
        'supportedAbis': ['arm64-v8a'],
      },
      {
        'packageName': 'app.shiftstudy.mobile',
        'versionName': '',
        'versionCode': 62003,
        'sdk': 36,
        'supportedAbis': ['arm64-v8a'],
      },
    ]) {
      expect(
        () => AndroidUpdateDeviceProfile.fromPlatformValue(value),
        throwsFormatException,
      );
    }
  });

  test('uses native installation checks and hands only verified metadata to Android', () async {
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return switch (call.method) {
            'canInstallPackages' => true,
            'requestInstallPermission' => true,
            'installVerifiedApk' => true,
            _ => null,
          };
        });

    expect(await bridge.canInstallPackages(), isTrue);
    expect(await bridge.requestInstallPermission(), isTrue);
    await bridge.installVerifiedApk(
      path: 'private-temp.apk',
      applicationId: 'app.shiftstudy.mobile',
      version: '0.4.2',
      versionCode: 62004,
      minimumSdk: 26,
      architectures: const ['arm64-v8a'],
      signingCertificateSha256: 'A' * 64,
      apkSha256: 'B' * 64,
    );

    final install = calls.last;
    expect(install.method, 'installVerifiedApk');
    expect(
      install.arguments,
      containsPair('applicationId', 'app.shiftstudy.mobile'),
    );
    expect(install.arguments, containsPair('apkSha256', 'B' * 64));
    expect(install.arguments, containsPair('versionCode', 62004));
  });

  test('reads the update folder selected by the native app cache', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          expect(call.method, 'updateDirectory');
          return r'C:\private\app-cache\updates';
        });

    final directory = await bridge.readUpdateDirectory();

    expect(directory.path, r'C:\private\app-cache\updates');
  });

  test('rejects an empty or relative native update folder', () async {
    for (final path in ['', 'updates', r'..\updates']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async => path);
      await expectLater(bridge.readUpdateDirectory(), throwsFormatException);
    }
  });
}
