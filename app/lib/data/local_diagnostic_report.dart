import '../platform/android_update_bridge.dart';
import '../platform/app_version_bridge.dart';

/// A shareable, reviewed summary of app and device compatibility metadata.
/// Schedule data, filenames, signer hashes and raw system build strings are
/// deliberately excluded.
class LocalDiagnosticReport {
  const LocalDiagnosticReport({
    required this.appVersion,
    required this.platform,
    this.androidProfile,
  });

  final InstalledAppVersion appVersion;
  final String platform;
  final AndroidUpdateDeviceProfile? androidProfile;

  String get text {
    final lines = <String>[
      'StudyShift diagnostic summary',
      'App version: ${appVersion.name}',
      'Version code: ${appVersion.code}',
      'Platform: $platform',
      if (androidProfile != null) ...[
        'Android API: ${androidProfile!.sdk}',
        'Supported architectures: ${androidProfile!.supportedAbis.join(', ')}',
      ],
      'Crash reporting: Off',
      'Schedule and personal data: Not included',
    ];
    return lines.join('\n');
  }
}
