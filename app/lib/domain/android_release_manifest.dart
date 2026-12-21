/// Validated metadata needed before StudyShift may offer an Android APK.
///
/// This model does not download or install an artifact. The updater must also
/// pin its manifest origin, verify the artifact digest and signing certificate,
/// and use Android's user-confirmed package installer flow.
class AndroidReleaseManifest {
  const AndroidReleaseManifest({
    required this.applicationId,
    required this.version,
    required this.versionCode,
    required this.signingCertificateSha256,
    required this.minimumSdk,
    required this.architectures,
    required this.apkUrl,
    required this.apkSha256,
    required this.apkSizeBytes,
    required this.releaseNotes,
    this.compatibilityNotice,
  });

  static const expectedSchemaVersion = 2;
  static const expectedApplicationId = 'app.shiftstudy.mobile';

  final String applicationId;
  final String version;
  final int versionCode;
  final String signingCertificateSha256;
  final int minimumSdk;
  final List<String> architectures;
  final Uri apkUrl;
  final String apkSha256;
  final int apkSizeBytes;
  final List<String> releaseNotes;
  final String? compatibilityNotice;

  bool isNewerThan(int installedVersionCode) =>
      versionCode > installedVersionCode;

  static AndroidReleaseManifest parse(Object? value) {
    if (value is! Map) {
      throw const FormatException('Release information is not an object.');
    }

    if (value['schemaVersion'] != expectedSchemaVersion ||
        value['available'] != true) {
      throw const FormatException('No compatible release is available.');
    }

    final applicationId = value['applicationId'];
    final version = value['version'];
    final versionCode = value['versionCode'];
    final certificate = value['signingCertificateSha256'];
    final minimumSdk = value['minimumSdk'];
    final architectures = value['architectures'];
    final apkUrlValue = value['apkUrl'];
    final apkSha256 = value['apkSha256'];
    final apkSizeBytes = value['apkSizeBytes'];
    final notes = value['releaseNotes'];
    final compatibilityNotice = value['compatibilityNotice'];

    if (applicationId != expectedApplicationId) {
      throw const FormatException('The release belongs to another app.');
    }
    if (version is! String || !RegExp(r'^\d+\.\d+\.\d+$').hasMatch(version)) {
      throw const FormatException('The release version is invalid.');
    }
    if (versionCode is! int || versionCode <= 0) {
      throw const FormatException('The release version code is invalid.');
    }
    if (certificate is! String ||
        !RegExp(r'^[A-Fa-f0-9]{64}$').hasMatch(certificate)) {
      throw const FormatException('The release signing identity is invalid.');
    }
    if (minimumSdk is! int || minimumSdk <= 0) {
      throw const FormatException('The release Android requirement is invalid.');
    }
    if (architectures is! List ||
        architectures.isEmpty ||
        architectures.any(
          (architecture) =>
              architecture is! String ||
              !const {'arm64-v8a', 'armeabi-v7a', 'x86_64'}.contains(
                architecture,
              ),
        )) {
      throw const FormatException('The release device support is invalid.');
    }
    if (apkUrlValue is! String) {
      throw const FormatException('The release download link is missing.');
    }
    final apkUrl = Uri.tryParse(apkUrlValue);
    if (apkUrl == null ||
        apkUrl.scheme != 'https' ||
        apkUrl.host.isEmpty ||
        apkUrl.userInfo.isNotEmpty ||
        _isDriveViewerUrl(apkUrl)) {
      throw const FormatException('The release download link is not a direct HTTPS artifact.');
    }
    if (apkSha256 is! String ||
        !RegExp(r'^[A-Fa-f0-9]{64}$').hasMatch(apkSha256)) {
      throw const FormatException('The release file checksum is invalid.');
    }
    if (apkSizeBytes is! int || apkSizeBytes <= 0) {
      throw const FormatException('The release file size is invalid.');
    }
    if (notes is! List ||
        notes.isEmpty ||
        notes.any((note) => note is! String || note.trim().isEmpty)) {
      throw const FormatException('The release notes are missing or invalid.');
    }
    if (compatibilityNotice != null && compatibilityNotice is! String) {
      throw const FormatException('The compatibility notice is invalid.');
    }

    return AndroidReleaseManifest(
      applicationId: applicationId as String,
      version: version,
      versionCode: versionCode,
      signingCertificateSha256: certificate.toUpperCase(),
      minimumSdk: minimumSdk,
      architectures: List<String>.unmodifiable(architectures.cast<String>()),
      apkUrl: apkUrl,
      apkSha256: apkSha256.toUpperCase(),
      apkSizeBytes: apkSizeBytes,
      releaseNotes: List<String>.unmodifiable(
        notes.cast<String>().map((note) => note.trim()),
      ),
      compatibilityNotice: (compatibilityNotice as String?)?.trim(),
    );
  }

  static bool _isDriveViewerUrl(Uri uri) =>
      uri.host == 'drive.google.com' &&
      RegExp(r'^/file/d/[^/]+/view/?$').hasMatch(uri.path);
}
