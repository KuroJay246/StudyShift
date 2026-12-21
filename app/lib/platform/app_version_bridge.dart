import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'web_preview_environment.dart';

class InstalledAppVersion {
  const InstalledAppVersion({
    required this.name,
    required this.code,
    this.packageName,
    this.signingCertificateSha256,
    this.buildType,
  });

  final String name;
  final int code;
  final String? packageName;
  final String? signingCertificateSha256;
  final String? buildType;

  String get label => 'Version $name';

  /// Returns a channel only when the installed Android package identifies it.
  /// Unknown package identities stay unspecified rather than being presented
  /// as a Stable release.
  String? get releaseChannel => switch (packageName) {
    'app.shiftstudy.mobile.review' => 'Review',
    'app.shiftstudy.mobile.visualreview' => 'Visual review',
    'app.shiftstudy.mobile' => switch (buildType) {
      'release' => 'Stable',
      'debug' => 'Development',
      _ => null,
    },
    _ => null,
  };

  static InstalledAppVersion fromPlatformValue(Object? value) {
    if (value is! Map) {
      throw const FormatException('App version information is unavailable.');
    }
    final name = value['name'];
    final code = value['code'];
    if (name is! String || name.trim().isEmpty || code is! int || code <= 0) {
      throw const FormatException('App version information is invalid.');
    }
    final packageName = value['packageName'];
    final signer = value['signingCertificateSha256'];
    final buildType = value['buildType'];
    if ((packageName != null &&
            (packageName is! String || packageName.trim().isEmpty)) ||
        (signer != null &&
            (signer is! String ||
                !RegExp(r'^[A-Fa-f0-9]{64}$').hasMatch(signer))) ||
        (buildType != null &&
            (buildType is! String ||
                !const {'debug', 'release', 'profile'}.contains(buildType)))) {
      throw const FormatException('App identity information is invalid.');
    }
    return InstalledAppVersion(
      name: name.trim(),
      code: code,
      packageName: packageName as String?,
      signingCertificateSha256: (signer as String?)?.toUpperCase(),
      buildType: buildType as String?,
    );
  }
}

class AppVersionBridge {
  const AppVersionBridge({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('app.shiftstudy/app_version');

  final MethodChannel _channel;

  Future<InstalledAppVersion> readInstalledVersion() async {
    if (kIsWeb) {
      return InstalledAppVersion(
        name: WebPreviewEnvironment.displayedVersion,
        code: 1,
      );
    }
    return InstalledAppVersion.fromPlatformValue(
      await _channel.invokeMethod<Object?>('getAppVersion'),
    );
  }
}
