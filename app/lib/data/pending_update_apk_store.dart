import 'dart:convert';
import 'dart:io';

import '../domain/android_release_manifest.dart';
import 'android_update_service.dart';

typedef ReadUpdatePreference = Future<String?> Function(String key);
typedef WriteUpdatePreference = Future<void> Function(String key, String value);
typedef DeleteUpdatePreference = Future<void> Function(String key);

class PendingUpdateApkRestore {
  const PendingUpdateApkRestore({this.file, required this.hadPending});

  final File? file;

  /// A superseded download does not count as pending for the offered release.
  final bool hadPending;
}

/// Persists only the verified APK path and public release integrity metadata.
class PendingUpdateApkStore {
  const PendingUpdateApkStore({
    required this.readPreference,
    required this.writePreference,
    required this.deletePreference,
  });

  static const preferenceKey = 'app_update_pending_apk';

  final ReadUpdatePreference readPreference;
  final WriteUpdatePreference writePreference;
  final DeleteUpdatePreference deletePreference;

  Future<void> save(File file, AndroidReleaseManifest release) async {
    await writePreference(
      preferenceKey,
      jsonEncode({
        'path': file.absolute.path,
        'versionCode': release.versionCode,
        'sha256': release.apkSha256,
        'sizeBytes': release.apkSizeBytes,
      }),
    );
  }

  Future<PendingUpdateApkRestore> restore(
    AndroidReleaseManifest release,
    AndroidUpdateService service,
  ) async {
    final raw = await readPreference(preferenceKey);
    if (raw == null) return const PendingUpdateApkRestore(hadPending: false);
    try {
      final value = jsonDecode(raw);
      // A successful self-update may end the process before it clears this
      // preference. Retire the old pointer without reporting a failed download.
      final code = value is Map ? value['versionCode'] : null;
      if (code is int && code > 0 && code < release.versionCode) {
        await clear();
        return const PendingUpdateApkRestore(hadPending: false);
      }
      if (value is! Map ||
          value['path'] is! String ||
          value['versionCode'] != release.versionCode ||
          value['sha256'] != release.apkSha256 ||
          value['sizeBytes'] != release.apkSizeBytes) {
        throw const FormatException(
          'Pending update metadata no longer matches.',
        );
      }
      final file = File(value['path'] as String);
      await service.verifyDownloadedApk(file, release);
      return PendingUpdateApkRestore(file: file, hadPending: true);
    } on Object {
      await deletePreference(preferenceKey);
      return const PendingUpdateApkRestore(hadPending: true);
    }
  }

  Future<void> clear() => deletePreference(preferenceKey);
}
