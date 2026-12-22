import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../data/android_update_service.dart';
import '../domain/android_release_manifest.dart';

Future<void> runUpdateWorker(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('app.shiftstudy/update_worker');
  try {
    final release = AndroidReleaseManifest.parse(jsonDecode(args.first));
    var lastPercent = -1;
    await AndroidUpdateService(updateDirectory: Directory(args.last)).download(
      release,
      onProgress: (received, total) {
        final percent = received * 100 ~/ total;
        if (percent == lastPercent) return;
        lastPercent = percent;
        unawaited(channel.invokeMethod<void>('progress', received));
      },
    );
  } on Exception {
    // Do not pass network details or signed URLs across the platform channel.
    await channel.invokeMethod<void>('failed');
    return;
  }
  await channel.invokeMethod<void>('done');
}

/// Android owns the transfer. Leaving a route only detaches its progress view.
class BackgroundUpdate {
  const BackgroundUpdate(
    this.release,
    this.service, {
    this.channel = const MethodChannel('app.shiftstudy/app_updates'),
  });
  final AndroidReleaseManifest release;
  final AndroidUpdateService service;
  final MethodChannel channel;

  File get file => File(
    '${service.updateDirectory.path}/studyshift-update-${release.versionCode}.apk',
  );

  Future<int?> progress() async {
    final bytes = await channel.invokeMethod<int>(
      'updateProgress',
      release.apkSha256,
    );
    if (bytes != null && bytes < 0) {
      throw const FormatException('Download interrupted. Try again.');
    }
    return bytes;
  }

  Future<void> cancel() =>
      channel.invokeMethod<void>('cancelUpdate', release.apkSha256);

  Future<void> start() => channel.invokeMethod<void>(
    'downloadUpdate',
    jsonEncode({
      'schemaVersion': AndroidReleaseManifest.expectedSchemaVersion,
      'available': true,
      'applicationId': release.applicationId,
      'version': release.version,
      'versionCode': release.versionCode,
      'signingCertificateSha256': release.signingCertificateSha256,
      'minimumSdk': release.minimumSdk,
      'architectures': release.architectures,
      'apkUrl': release.apkUrl.toString(),
      'apkSha256': release.apkSha256,
      'apkSizeBytes': release.apkSizeBytes,
      'releaseNotes': release.releaseNotes,
      'compatibilityNotice': release.compatibilityNotice,
    }),
  );

  Future<File> wait({
    required bool Function() attached,
    required UpdateDownloadCancellation cancellation,
    required void Function(int, int) onProgress,
  }) async {
    int? lastReported;
    while (attached()) {
      if (cancellation.isCancelled) throw const UpdateDownloadCancelled();
      final bytes = await progress();
      if (!attached() || cancellation.isCancelled) {
        throw const UpdateDownloadCancelled();
      }
      if (bytes == null) {
        if (!await file.exists()) {
          throw const FormatException('Download interrupted. Try again.');
        }
        // A fast worker can finish between polls. Report measured bytes
        // while the final file is being verified, never installation success.
        final length = await file.length();
        if (!attached() || cancellation.isCancelled) {
          throw const UpdateDownloadCancelled();
        }
        if (length == release.apkSizeBytes && lastReported != length) {
          onProgress(length, release.apkSizeBytes);
        }
        try {
          await service.verifyDownloadedApk(file, release);
        } on Exception {
          if (attached() && !cancellation.isCancelled) rethrow;
          throw const UpdateDownloadCancelled();
        }
        if (!attached() || cancellation.isCancelled) {
          throw const UpdateDownloadCancelled();
        }
        return file;
      }
      final changed = bytes != lastReported;
      if (changed) {
        lastReported = bytes;
        onProgress(bytes, release.apkSizeBytes);
      }
      // Sample active transfers more closely without rebuilding on stalls.
      await Future<void>.delayed(Duration(milliseconds: changed ? 200 : 500));
    }
    throw const UpdateDownloadCancelled();
  }
}
