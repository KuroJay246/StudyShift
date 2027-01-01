import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../domain/android_release_manifest.dart';
import '../platform/app_version_bridge.dart';

enum AndroidUpdateStatus {
  updateAvailable,
  upToDate,
  unsupportedBuild,
  incompatibleRelease,
  feedUnavailable,
}

class AndroidUpdateCheckResult {
  const AndroidUpdateCheckResult(this.status, {this.release});

  final AndroidUpdateStatus status;
  final AndroidReleaseManifest? release;
}

class UpdateDownloadCancelled implements Exception {
  const UpdateDownloadCancelled();

  @override
  String toString() => 'The update download was cancelled.';
}

class UpdateDownloadCancellation {
  final Completer<void> _abort = Completer<void>();

  bool get isCancelled => _abort.isCompleted;
  Future<void> get abortTrigger => _abort.future;

  void cancel() {
    if (!_abort.isCompleted) _abort.complete();
  }
}

/// Reads a pinned, public release manifest and verifies an APK before handing
/// it to Android's user-confirmed package installer.
class AndroidUpdateService {
  AndroidUpdateService({
    http.Client? client,
    required this.updateDirectory,
    Uri? manifestUri,
    this.manifestReadTimeout = defaultManifestReadTimeout,
  }) : _client = client ?? http.Client(),
       _manifestUri = manifestUri ?? releaseManifestUri;

  static final Uri releaseManifestUri = Uri.https(
    'github.com',
    '/KuroJay246/StudyShift/releases/latest',
  );
  static const int maximumApkBytes = 200 * 1024 * 1024;
  static const int maximumManifestBytes = 64 * 1024;
  static const Duration defaultManifestReadTimeout = Duration(seconds: 20);
  static const int _maximumDriveWarningBytes = 1024 * 1024;
  static const _expectedPackage = 'app.shiftstudy.mobile';
  static const _allowedDriveHosts = {
    'drive.google.com',
    'drive.usercontent.google.com',
  };

  final http.Client _client;
  final Directory updateDirectory;
  final Uri _manifestUri;
  final Duration manifestReadTimeout;

  Future<AndroidUpdateCheckResult> check({
    required InstalledAppVersion installed,
    required int sdk,
    required List<String> supportedAbis,
  }) async {
    if (_manifestUri != releaseManifestUri) {
      return const AndroidUpdateCheckResult(
        AndroidUpdateStatus.feedUnavailable,
      );
    }
    if (installed.packageName != _expectedPackage) {
      return const AndroidUpdateCheckResult(
        AndroidUpdateStatus.unsupportedBuild,
      );
    }

    try {
      if (manifestReadTimeout <= Duration.zero) {
        return const AndroidUpdateCheckResult(
          AndroidUpdateStatus.feedUnavailable,
        );
      }
      final stopwatch = Stopwatch()..start();
      final latest = await _client
          .send(http.Request('GET', releaseManifestUri)..followRedirects = false)
          .timeout(_remainingManifestReadTime(stopwatch));
      await latest.stream.listen(null).cancel();
      final match = RegExp(
        r'^https://github\.com/KuroJay246/StudyShift/releases/tag/v([0-9]+\.[0-9]+\.[0-9]+)$',
      ).firstMatch(latest.headers['location'] ?? '');
      if (latest.statusCode != HttpStatus.found ||
          latest.request?.url != releaseManifestUri ||
          match == null) {
        throw const FormatException('Invalid stable release redirect.');
      }
      final version = match.group(1)!;
      final manifest = Uri.https(
        'raw.githubusercontent.com',
        '/KuroJay246/StudyShift/v$version/distribution-site/release.json',
      );
      final request = http.Request('GET', manifest)
        ..followRedirects = false
        ..headers['Accept'] = 'application/json';
      final response = await _client
          .send(request)
          .timeout(_remainingManifestReadTime(stopwatch));
      if (response.statusCode != HttpStatus.ok ||
          response.request?.url != manifest) {
        await response.stream.listen(null).cancel();
        throw const FormatException('Invalid stable release response.');
      }
      final body = await _readManifestBody(
        response.stream,
        timeout: _remainingManifestReadTime(stopwatch),
      );
      final release = _selectStableRelease(jsonDecode(body), version);
      if (release.apkSizeBytes > maximumApkBytes) {
        return const AndroidUpdateCheckResult(
          AndroidUpdateStatus.incompatibleRelease,
        );
      }
      if (installed.signingCertificateSha256 == null ||
          installed.signingCertificateSha256!.toUpperCase() !=
              release.signingCertificateSha256) {
        return const AndroidUpdateCheckResult(
          AndroidUpdateStatus.incompatibleRelease,
        );
      }
      if (release.minimumSdk > sdk ||
          !release.architectures.any(supportedAbis.contains)) {
        return const AndroidUpdateCheckResult(
          AndroidUpdateStatus.incompatibleRelease,
        );
      }
      if (!release.isNewerThan(installed.code)) {
        return const AndroidUpdateCheckResult(AndroidUpdateStatus.upToDate);
      }
      return AndroidUpdateCheckResult(
        AndroidUpdateStatus.updateAvailable,
        release: release,
      );
    } on FormatException {
      return const AndroidUpdateCheckResult(
        AndroidUpdateStatus.feedUnavailable,
      );
    } on Object {
      return const AndroidUpdateCheckResult(
        AndroidUpdateStatus.feedUnavailable,
      );
    }
  }

  // A legacy Drive entry alone cannot establish GitHub's latest version.
  static AndroidReleaseManifest _selectStableRelease(
    Object? feed,
    String version,
  ) {
    final legacy = AndroidReleaseManifest.parse(feed);
    if (feed is! Map) throw const FormatException('Missing stable release.');
    final entry = feed['githubStable'];
    final stable = AndroidReleaseManifest.parse(entry);
    if (entry is! Map ||
        entry['status'] != 'Stable release' ||
        stable.version != version ||
        stable.versionCode < legacy.versionCode ||
        !_isGitHubRelease(stable) ||
        stable.signingCertificateSha256 != legacy.signingCertificateSha256 ||
        (stable.versionCode == legacy.versionCode &&
            (stable.apkSha256 != legacy.apkSha256 ||
                stable.version != legacy.version))) {
      throw const FormatException('Conflicting Stable release metadata.');
    }
    return stable;
  }

  static bool _isGitHubRelease(AndroidReleaseManifest release) =>
      release.apkUrl.toString() ==
      'https://github.com/KuroJay246/StudyShift/releases/download/'
      'v${release.version}/app-personal-release.apk';

  // GitHub redirects to a signed asset scoped to the StudyShift repository ID.
  static bool _isGitHubAsset(Uri uri) =>
      uri.scheme == 'https' &&
      uri.host == 'release-assets.githubusercontent.com' &&
      uri.port == 443 &&
      uri.userInfo.isEmpty &&
      !uri.hasFragment &&
      RegExp(
        r'^/github-production-release-asset/1447645190/'
        r'[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$',
      ).hasMatch(uri.path);

  Duration _remainingManifestReadTime(Stopwatch stopwatch) {
    final remaining = manifestReadTimeout - stopwatch.elapsed;
    if (remaining <= Duration.zero) {
      throw TimeoutException('The release manifest took too long to read.');
    }
    return remaining;
  }

  static Future<String> _readManifestBody(
    Stream<List<int>> stream, {
    required Duration timeout,
  }) async {
    final iterator = StreamIterator<List<int>>(stream);
    final bytes = <int>[];
    Future<void>? cancelling;
    Future<void> cancel() => cancelling ??= iterator.cancel();

    Future<String> read() async {
      try {
        while (await iterator.moveNext()) {
          final chunk = iterator.current;
          if (bytes.length + chunk.length > maximumManifestBytes) {
            throw const FormatException(
              'The release manifest is larger than expected.',
            );
          }
          bytes.addAll(chunk);
        }
        return utf8.decode(bytes);
      } finally {
        await cancel();
      }
    }

    return read().timeout(
      timeout,
      onTimeout: () async {
        await cancel();
        throw TimeoutException('The release manifest took too long to read.');
      },
    );
  }

  Future<File> download(
    AndroidReleaseManifest release, {
    void Function(int receivedBytes, int totalBytes)? onProgress,
    UpdateDownloadCancellation? cancellation,
  }) async {
    final uri = release.apkUrl;
    final fileId = _driveFileId(uri);
    final github = _isGitHubRelease(release);
    if ((!github && fileId == null) || release.apkSizeBytes > maximumApkBytes) {
      throw const FormatException('The APK download source is not supported.');
    }
    if (cancellation?.isCancelled ?? false) {
      throw const UpdateDownloadCancelled();
    }

    final basename = 'studyshift-update-${release.versionCode}.apk';
    final partFile = File('${updateDirectory.path}/$basename.part');
    final verifiedFile = File('${updateDirectory.path}/$basename');
    await updateDirectory.create(recursive: true);

    try {
      var currentUri = uri;
      var confirmedWarning = false;
      http.StreamedResponse? response;
      for (var redirects = 0; redirects <= 3; redirects++) {
        if (cancellation?.isCancelled ?? false) {
          throw const UpdateDownloadCancelled();
        }
        final request =
            http.AbortableRequest(
                'GET',
                currentUri,
                abortTrigger: cancellation?.abortTrigger,
              )
              ..followRedirects = false
              ..headers['Accept'] =
                  'application/vnd.android.package-archive, application/octet-stream, text/html;q=0.5';
        response = await _client.send(request);
        if (cancellation?.isCancelled ?? false) {
          throw const UpdateDownloadCancelled();
        }
        final responseUri = response.request?.url ?? currentUri;
        if (github
            ? responseUri != currentUri
            : _driveFileId(responseUri) != fileId) {
          throw const FormatException(
            'The APK download location could not be verified.',
          );
        }
        if (response.statusCode >= 300 && response.statusCode < 400) {
          final location = response.headers['location'];
          if (location == null || redirects == 3) {
            throw const FormatException(
              'The APK download has too many redirects.',
            );
          }
          final nextUri = currentUri.resolve(location);
          await response.stream.listen(null).cancel();
          if (github
              ? redirects != 0 || !_isGitHubAsset(nextUri)
              : _driveFileId(nextUri) != fileId) {
            throw const FormatException(
              'The APK download location could not be verified.',
            );
          }
          currentUri = nextUri;
          continue;
        }

        final contentType = (response.headers['content-type'] ?? '')
            .split(';')
            .first
            .trim()
            .toLowerCase();
        if (contentType == 'text/html' && fileId != null) {
          if (confirmedWarning || response.statusCode != HttpStatus.ok) {
            throw const FormatException(
              'Google Drive did not provide the APK file.',
            );
          }
          final warning = await _readBoundedText(
            response.stream,
            maximumBytes: _maximumDriveWarningBytes,
            cancellation: cancellation,
          );
          currentUri = _confirmationUri(uri, warning, expectedFileId: fileId);
          confirmedWarning = true;
          continue;
        }
        if (contentType != 'application/octet-stream' &&
            contentType != 'application/vnd.android.package-archive') {
          throw const FormatException(
            'The download did not provide a verified APK file.',
          );
        }
        if (!_validFullFileResponse(response, release.apkSizeBytes)) {
          throw const FormatException(
            'The APK download response is incomplete or invalid.',
          );
        }
        break;
      }
      final apkResponse = response;
      if (apkResponse == null ||
          !_validFullFileResponse(apkResponse, release.apkSizeBytes)) {
        throw const FormatException(
          'The APK download response is incomplete or invalid.',
        );
      }
      final declaredLength = int.tryParse(
        apkResponse.headers['content-length'] ?? '',
      );
      if (declaredLength != null && declaredLength != release.apkSizeBytes) {
        throw const FormatException(
          'The APK file size does not match its release information.',
        );
      }

      onProgress?.call(0, release.apkSizeBytes);
      var received = 0;
      final sink = partFile.openWrite();
      try {
        await for (final chunk in apkResponse.stream) {
          if (cancellation?.isCancelled ?? false) {
            throw const UpdateDownloadCancelled();
          }
          received += chunk.length;
          if (received > release.apkSizeBytes || received > maximumApkBytes) {
            throw const FormatException(
              'The downloaded APK is larger than expected.',
            );
          }
          sink.add(chunk);
          onProgress?.call(received, release.apkSizeBytes);
        }
      } finally {
        await sink.close();
      }
      if (cancellation?.isCancelled ?? false) {
        throw const UpdateDownloadCancelled();
      }
      if (received != release.apkSizeBytes) {
        throw const FormatException('The downloaded APK is incomplete.');
      }
      final digest = await sha256.bind(partFile.openRead()).first;
      if (cancellation?.isCancelled ?? false) {
        throw const UpdateDownloadCancelled();
      }
      if (digest.toString().toUpperCase() != release.apkSha256) {
        throw const FormatException(
          'The downloaded APK failed its checksum check.',
        );
      }
      // Replace in one same-directory rename. Never remove the previous APK
      // while cancellation or a failed write could still leave a gap.
      return await partFile.rename(verifiedFile.path);
    } on http.RequestAbortedException {
      throw const UpdateDownloadCancelled();
    } finally {
      if (await partFile.exists()) await partFile.delete();
    }
  }

  Future<void> verifyDownloadedApk(
    File file,
    AndroidReleaseManifest release,
  ) async {
    final expectedFile = File(
      '${updateDirectory.path}/studyshift-update-${release.versionCode}.apk',
    );
    if (file.absolute.path != expectedFile.absolute.path ||
        !await file.exists() ||
        await file.length() != release.apkSizeBytes) {
      throw const FormatException(
        'The saved update file is missing or invalid.',
      );
    }
    final digest = await sha256.bind(file.openRead()).first;
    if (digest.toString().toUpperCase() != release.apkSha256) {
      throw const FormatException('The saved update file failed verification.');
    }
  }

  static bool _isAllowedDriveUrl(Uri uri) =>
      uri.scheme == 'https' &&
      _allowedDriveHosts.contains(uri.host) &&
      uri.userInfo.isEmpty &&
      ((uri.host == 'drive.google.com' && uri.path == '/uc') ||
          (uri.host == 'drive.usercontent.google.com' &&
              uri.path == '/download'));

  static bool _validFullFileResponse(
    http.StreamedResponse response,
    int expectedLength,
  ) {
    if (response.statusCode == HttpStatus.ok) return true;
    if (response.statusCode != HttpStatus.partialContent) return false;
    final range = response.headers['content-range'];
    return range == 'bytes 0-${expectedLength - 1}/$expectedLength';
  }

  static String? _driveFileId(Uri uri) {
    if (!_isAllowedDriveUrl(uri)) return null;
    final values = uri.queryParametersAll['id'];
    if (values == null ||
        values.length != 1 ||
        !RegExp(r'^[A-Za-z0-9_-]{1,200}$').hasMatch(values.single)) {
      return null;
    }
    return values.single;
  }

  static Future<String> _readBoundedText(
    Stream<List<int>> stream, {
    required int maximumBytes,
    UpdateDownloadCancellation? cancellation,
  }) async {
    final bytes = <int>[];
    await for (final chunk in stream) {
      if (cancellation?.isCancelled ?? false) {
        throw const UpdateDownloadCancelled();
      }
      if (bytes.length + chunk.length > maximumBytes) {
        throw const FormatException('The Google Drive response is too large.');
      }
      bytes.addAll(chunk);
    }
    return utf8.decode(bytes, allowMalformed: true);
  }

  static Uri _confirmationUri(
    Uri source,
    String html, {
    required String expectedFileId,
  }) {
    final formMatch = RegExp(
      r'<form\b([^>]*)>([\s\S]*?)</form\s*>',
      caseSensitive: false,
    ).firstMatch(html);
    if (formMatch == null) {
      throw const FormatException('Google Drive confirmation was not found.');
    }
    final formAttributes = _htmlAttributes(formMatch.group(1)!);
    final actionValue = formAttributes['action'];
    if (actionValue == null ||
        formAttributes['method']?.toLowerCase() != 'get') {
      throw const FormatException('Google Drive confirmation was invalid.');
    }
    final action = source.resolve(actionValue);
    if (!_isAllowedDriveUrl(action) || action.host != 'drive.google.com') {
      throw const FormatException('Google Drive confirmation was invalid.');
    }

    final fields = <String, String>{};
    final body = formMatch.group(2)!;
    for (final input in RegExp(
      r'<input\b([^>]*)>',
      caseSensitive: false,
    ).allMatches(body)) {
      final attributes = _htmlAttributes(input.group(1)!);
      final name = attributes['name'];
      final value = attributes['value'];
      if (name == null || value == null) continue;
      if (!const {'export', 'id', 'confirm', 'uuid'}.contains(name) ||
          fields.containsKey(name)) {
        throw const FormatException('Google Drive confirmation was invalid.');
      }
      fields[name] = value;
    }
    if (fields['id'] != expectedFileId ||
        fields['confirm'] != 't' ||
        (fields['export'] != null && fields['export'] != 'download') ||
        (fields['uuid'] != null &&
            !RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(fields['uuid']!))) {
      throw const FormatException('Google Drive confirmation was invalid.');
    }

    final parameters = <String, String>{...action.queryParameters, ...fields};
    if (parameters['id'] != expectedFileId ||
        parameters['confirm'] != 't' ||
        parameters['export'] != 'download') {
      throw const FormatException('Google Drive confirmation was invalid.');
    }
    return action.replace(queryParameters: parameters);
  }

  static Map<String, String> _htmlAttributes(String source) {
    final attributes = <String, String>{};
    final matcher = RegExp(
      r'''([A-Za-z_:][A-Za-z0-9_:.-]*)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))''',
    );
    for (final match in matcher.allMatches(source)) {
      final name = match.group(1)!.toLowerCase();
      if (attributes.containsKey(name)) continue;
      attributes[name] = match.group(2) ?? match.group(3) ?? match.group(4)!;
    }
    return attributes;
  }
}
