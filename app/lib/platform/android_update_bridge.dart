import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class AndroidUpdateDeviceProfile {
  const AndroidUpdateDeviceProfile({
    required this.packageName,
    required this.versionName,
    required this.versionCode,
    required this.signingCertificateSha256,
    required this.sdk,
    required this.supportedAbis,
    this.installPending = false,
  });

  final String packageName;
  final String versionName;
  final int versionCode;
  final String? signingCertificateSha256;
  final int sdk;
  final List<String> supportedAbis;
  final bool installPending;

  static AndroidUpdateDeviceProfile fromPlatformValue(Object? value) {
    if (value is! Map) {
      throw const FormatException('Device update information is unavailable.');
    }
    final packageName = value['packageName'];
    final versionName = value['versionName'];
    final versionCode = value['versionCode'];
    final signer = value['signingCertificateSha256'];
    final sdk = value['sdk'];
    final abis = value['supportedAbis'];
    if (packageName is! String ||
        versionName is! String ||
        versionName.trim().isEmpty ||
        versionCode is! int ||
        versionCode <= 0 ||
        sdk is! int ||
        sdk <= 0 ||
        abis is! List ||
        abis.isEmpty ||
        abis.any((abi) => abi is! String || abi.trim().isEmpty) ||
        (signer != null &&
            (signer is! String ||
                !RegExp(r'^[A-Fa-f0-9]{64}$').hasMatch(signer)))) {
      throw const FormatException('Device update information is invalid.');
    }
    return AndroidUpdateDeviceProfile(
      packageName: packageName,
      versionName: versionName.trim(),
      versionCode: versionCode,
      installPending: value['installPending'] == true,
      signingCertificateSha256: (signer as String?)?.toUpperCase(),
      sdk: sdk,
      supportedAbis: List<String>.unmodifiable(abis.cast<String>()),
    );
  }
}

class AndroidUpdateBridge {
  const AndroidUpdateBridge({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('app.shiftstudy/app_updates');

  final MethodChannel _channel;

  Future<AndroidUpdateDeviceProfile> readDeviceProfile() async {
    if (kIsWeb) {
      throw const FormatException(
        'Android app updates are available in Android builds only.',
      );
    }
    return AndroidUpdateDeviceProfile.fromPlatformValue(
      await _channel.invokeMethod<Object?>('deviceProfile'),
    );
  }

  Future<bool> canInstallPackages() async =>
      await _channel.invokeMethod<bool>('canInstallPackages') ?? false;
  Future<Directory> readUpdateDirectory() async {
    if (kIsWeb) {
      throw const FormatException(
        'Android app updates are available in Android builds only.',
      );
    }
    final path = await _channel.invokeMethod<String>('updateDirectory');
    if (path == null || path.trim().isEmpty) {
      throw const FormatException('Android update storage is unavailable.');
    }
    final directory = Directory(path);
    if (!directory.isAbsolute) {
      throw const FormatException('Android update storage path is invalid.');
    }
    return directory;
  }

  Future<bool> requestInstallPermission() async =>
      await _channel.invokeMethod<bool>('requestInstallPermission') ?? false;

  Future<void> installVerifiedApk({
    required String path,
    required String applicationId,
    required String version,
    required int versionCode,
    required int minimumSdk,
    required List<String> architectures,
    required String signingCertificateSha256,
    required String apkSha256,
  }) async {
    await _channel.invokeMethod<bool>('installVerifiedApk', {
      'path': path,
      'applicationId': applicationId,
      'version': version,
      'versionCode': versionCode,
      'minimumSdk': minimumSdk,
      'architectures': architectures,
      'signingCertificateSha256': signingCertificateSha256,
      'apkSha256': apkSha256,
    });
  }
}
