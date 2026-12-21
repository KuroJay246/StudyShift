import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/domain/android_release_manifest.dart';

void main() {
  group('AndroidReleaseManifest.parse', () {
    test('accepts complete release identity and artifact metadata', () {
      final release = AndroidReleaseManifest.parse(_manifest());

      expect(release.version, '0.4.1');
      expect(release.versionCode, 62003);
      expect(release.applicationId, 'app.shiftstudy.mobile');
      expect(release.signingCertificateSha256, 'A' * 64);
      expect(release.apkSha256, 'B' * 64);
      expect(release.apkSizeBytes, 123456);
      expect(release.minimumSdk, 26);
      expect(release.architectures, ['arm64-v8a', 'x86_64']);
      expect(release.releaseNotes, ['Improved schedule review.']);
    });

    test(
      'rejects release metadata without a version code or package identity',
      () {
        for (final invalid in [
          _manifest()..remove('versionCode'),
          _manifest()..['applicationId'] = 'app.shiftstudy.mobile.preview',
        ]) {
          expect(
            () => AndroidReleaseManifest.parse(invalid),
            throwsFormatException,
          );
        }
      },
    );

    test('rejects a Drive viewer page as an install artifact URL', () {
      final invalid = _manifest()
        ..['apkUrl'] =
            'https://drive.google.com/file/d/Abc123/view?usp=drivesdk';

      expect(
        () => AndroidReleaseManifest.parse(invalid),
        throwsFormatException,
      );
    });

    test('rejects an artifact without a valid checksum, size, or notes', () {
      for (final invalid in [
        _manifest()..['apkSha256'] = 'not-a-checksum',
        _manifest()..['apkSizeBytes'] = 0,
        _manifest()..['releaseNotes'] = <String>[],
      ]) {
        expect(
          () => AndroidReleaseManifest.parse(invalid),
          throwsFormatException,
        );
      }
    });

    test('release comparison uses monotonically increasing version codes', () {
      final installed = AndroidReleaseManifest.parse(
        _manifest()
          ..['version'] = '0.4.0'
          ..['versionCode'] = 62002,
      );
      final candidate = AndroidReleaseManifest.parse(_manifest());

      expect(candidate.isNewerThan(installed.versionCode), isTrue);
      expect(installed.isNewerThan(candidate.versionCode), isFalse);
    });
  });
}

Map<String, Object?> _manifest() => {
  'schemaVersion': 2,
  'available': true,
  'applicationId': 'app.shiftstudy.mobile',
  'version': '0.4.1',
  'versionCode': 62003,
  'signingCertificateSha256': 'A' * 64,
  'minimumSdk': 26,
  'architectures': ['arm64-v8a', 'x86_64'],
  'apkUrl': 'https://downloads.example.test/StudyShift-0.4.1.apk',
  'apkSha256': 'B' * 64,
  'apkSizeBytes': 123456,
  'releaseNotes': ['Improved schedule review.'],
  'compatibilityNotice': null,
};
