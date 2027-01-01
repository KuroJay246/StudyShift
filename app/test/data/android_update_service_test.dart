import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shift_study/data/android_update_service.dart';
import 'package:shift_study/domain/android_release_manifest.dart';
import 'package:shift_study/platform/app_version_bridge.dart';

void main() {
  group('GitHub Stable', () {
    const asset =
        'https://github.com/KuroJay246/StudyShift/releases/download/v0.4.2/app-personal-release.apk';
    const cdn =
        'https://release-assets.githubusercontent.com/github-production-release-asset/1447645190/b9b380b6-32fd-43e2-b099-78a966648199?sig=test';
    final bytes = utf8.encode('synthetic APK bytes');

    Future<AndroidUpdateCheckResult> check(Map<String, Object?> changes) {
      final feed = _manifest(versionCode: 62003)
        ..['githubStable'] = {
          ..._manifest(apkUrl: asset),
          'status': 'Stable release',
          ...changes,
        };
      return AndroidUpdateService(
        client: MockClient((request) async => _jsonResponse(feed, request)),
        updateDirectory: Directory.systemTemp,
      ).check(installed: _installed(), sdk: 36, supportedAbis: ['arm64-v8a']);
    }

    test(
      'newer pinned GitHub build supersedes the legacy Drive entry',
      () async {
        final result = await check({});
        expect(result.status, AndroidUpdateStatus.updateAvailable);
        expect(result.release?.apkUrl.toString(), asset);
        for (final changes in [
          {
            'version': '0.4.3',
            'apkUrl': asset.replaceFirst('0.4.2', '0.4.3'),
          },
          {'versionCode': 62002},
          {'status': 'Preview'},
          {'apkUrl': asset.replaceFirst('KuroJay246', 'other')},
          {'apkUrl': '$asset?url=other'},
          {'signingCertificateSha256': 'F' * 64},
        ]) {
          expect(
            (await check(changes)).status,
            AndroidUpdateStatus.feedUnavailable,
          );
        }
      },
    );

    test('validates the latest tag before requesting its exact manifest', () async {
      const tag = 'https://github.com/KuroJay246/StudyShift/releases/tag/v0.5.6';
      for (final location in [
        tag,
        tag.replaceFirst('KuroJay246', 'other'),
        tag.replaceFirst('https:', 'http:'),
        '$tag-preview',
        '$tag?other',
        '$tag/../main',
      ]) {
        final requests = <http.Request>[];
        final result = await AndroidUpdateService(
          client: MockClient((request) async {
            requests.add(request);
            if (requests.length == 1) {
              return http.Response('', 302, headers: {'location': location}, request: request);
            }
            // A valid Drive-only manifest cannot establish the latest version.
            return http.Response(jsonEncode(_manifest()), 200, request: request);
          }),
          updateDirectory: Directory.systemTemp,
        ).check(installed: _installed(), sdk: 36, supportedAbis: ['arm64-v8a']);
        expect(result.status, AndroidUpdateStatus.feedUnavailable);
        expect(requests.every((request) => !request.followRedirects), isTrue);
        expect(requests.map((request) => request.url.toString()), [
          'https://github.com/KuroJay246/StudyShift/releases/latest',
          if (location == tag)
            'https://raw.githubusercontent.com/KuroJay246/StudyShift/v0.5.6/distribution-site/release.json',
        ]);
      }
    });

    test(
      'accepts only a matching GitHub repository redirect and digest',
      () async {
        final dir = await Directory.systemTemp.createTemp('ss-gh-');
        addTearDown(() => dir.delete(recursive: true));
        for (final target in [
          cdn,
          cdn.replaceFirst('1447645190', '999'),
          cdn.replaceFirst('https:', 'http:'),
          cdn.replaceFirst('.com/', '.com.invalid/'),
          cdn.replaceFirst('.com/', '.com:9999/'),
          cdn.replaceFirst('https://', 'https://other@'),
          asset,
        ]) {
          var requests = 0;
          final service = AndroidUpdateService(
            updateDirectory: dir,
            client: MockClient((request) async {
              if (++requests == 1) {
                return http.Response(
                  '',
                  302,
                  headers: {'location': target},
                  request: request,
                );
              }
              return http.Response.bytes(
                bytes,
                200,
                headers: {'content-type': 'application/octet-stream'},
                request: request,
              );
            }),
          );
          final transfer = service.download(
            _release(apkUrl: Uri.parse(asset), bytes: bytes),
          );
          if (target == cdn) {
            expect(await (await transfer).readAsBytes(), bytes);
            expect(requests, 2);
          } else {
            await expectLater(transfer, throwsFormatException);
            expect(requests, 1);
          }
        }
      },
    );
  });

  group('AndroidUpdateService.check', () {
    test('uses the pinned StudyShift release feed', () {
      expect(
        AndroidUpdateService.releaseManifestUri,
        Uri.https('github.com', '/KuroJay246/StudyShift/releases/latest'),
      );
    });

    test(
      'rejects the current legacy site manifest instead of claiming up to date',
      () async {
        final service = AndroidUpdateService(
          client: MockClient(
            (request) async => _jsonResponse(_legacyManifest(), request),
          ),
          updateDirectory: Directory.systemTemp,
        );

        final result = await service.check(
          installed: _installed(),
          sdk: 36,
          supportedAbis: const ['x86_64'],
        );

        expect(result.status, AndroidUpdateStatus.feedUnavailable);
        expect(result.release, isNull);
      },
    );

    test(
      'rejects a release manifest larger than the safe byte limit',
      () async {
        final oversizedManifest = _manifest()
          ..['extra'] = 'x' * (AndroidUpdateService.maximumManifestBytes + 1);
        final responseBytes = utf8.encode(jsonEncode(oversizedManifest));
        final service = AndroidUpdateService(
          client: _StreamedResponseClient(
            (request) => http.StreamedResponse(
              Stream<List<int>>.value(responseBytes),
              HttpStatus.ok,
              headers: const {'content-type': 'application/json'},
              request: request,
            ),
          ),
          updateDirectory: Directory.systemTemp,
        );

        final result = await service.check(
          installed: _installed(),
          sdk: 36,
          supportedAbis: const ['arm64-v8a'],
        );

        expect(result.status, AndroidUpdateStatus.feedUnavailable);
        expect(result.release, isNull);
      },
    );

    test('returns feed unavailable when the release body stalls', () async {
      final body = StreamController<List<int>>();
      final service = AndroidUpdateService(
        client: _StreamedResponseClient(
          (request) => http.StreamedResponse(
            body.stream,
            HttpStatus.ok,
            headers: const {'content-type': 'application/json'},
            request: request,
          ),
        ),
        updateDirectory: Directory.systemTemp,
        manifestReadTimeout: const Duration(milliseconds: 100),
      );

      final result = await service.check(
        installed: _installed(),
        sdk: 36,
        supportedAbis: const ['arm64-v8a'],
      );
      await body.close();

      expect(result.status, AndroidUpdateStatus.feedUnavailable);
    });

    test(
      'rejects an update feed served from a noncanonical endpoint',
      () async {
        final service = AndroidUpdateService(
          client: MockClient(
            (request) async => _jsonResponse(_manifest(), request),
          ),
          updateDirectory: Directory.systemTemp,
          manifestUri: Uri.https('updates.example.test', '/releases.json'),
        );

        final result = await service.check(
          installed: _installed(),
          sdk: 36,
          supportedAbis: const ['arm64-v8a'],
        );

        expect(result.status, AndroidUpdateStatus.feedUnavailable);
      },
    );

    test('does not offer the production APK to a review package', () async {
      final service = AndroidUpdateService(
        client: MockClient(
          (request) async => _jsonResponse(_manifest(), request),
        ),
        updateDirectory: Directory.systemTemp,
      );

      final result = await service.check(
        installed: InstalledAppVersion(
          name: '0.4.1-review',
          code: 62003,
          packageName: 'app.shiftstudy.mobile.review',
          signingCertificateSha256: 'A' * 64,
        ),
        sdk: 36,
        supportedAbis: const ['x86_64'],
      );

      expect(result.status, AndroidUpdateStatus.unsupportedBuild);
    });

    test(
      'offers only a newer, signer-compatible and device-compatible release',
      () async {
        final service = AndroidUpdateService(
          client: MockClient(
            (request) async => _jsonResponse(_manifest(), request),
          ),
          updateDirectory: Directory.systemTemp,
        );

        final result = await service.check(
          installed: _installed(),
          sdk: 36,
          supportedAbis: const ['arm64-v8a', 'armeabi-v7a'],
        );

        expect(result.status, AndroidUpdateStatus.updateAvailable);
        expect(result.release?.versionCode, 62004);
      },
    );

    test('0.4.0 Stable discovers the exact 0.4.1 ARM64 candidate', () async {
      final service = AndroidUpdateService(
        client: MockClient(
          (request) async => _jsonResponse(
            _manifest(
              version: '0.4.1',
              versionCode: 62033,
              signingCertificateSha256: '31d5ddc387f6511257d40be366fd1b08260f71048873b4eb7c51d19a409bc31e',
            ),
            request,
          ),
        ),
        updateDirectory: Directory.systemTemp,
      );

      final result = await service.check(
        installed: InstalledAppVersion(
          name: '0.4.0',
          code: 62032,
          packageName: 'app.shiftstudy.mobile',
          signingCertificateSha256: '31d5ddc387f6511257d40be366fd1b08260f71048873b4eb7c51d19a409bc31e',
        ),
        sdk: 36,
        supportedAbis: const ['arm64-v8a'],
      );

      expect(result.status, AndroidUpdateStatus.updateAvailable);
      expect(result.release?.version, '0.4.1');
      expect(result.release?.versionCode, 62033);
      expect(result.release?.architectures, ['arm64-v8a']);
    });

    test('reports no update when the feed version is not newer', () async {
      final service = AndroidUpdateService(
        client: MockClient(
          (request) async =>
              _jsonResponse(_manifest(versionCode: 62003), request),
        ),
        updateDirectory: Directory.systemTemp,
      );

      final result = await service.check(
        installed: _installed(),
        sdk: 36,
        supportedAbis: const ['arm64-v8a'],
      );

      expect(result.status, AndroidUpdateStatus.upToDate);
    });

    test('rejects incompatible SDK, ABI or signing certificate', () async {
      final service = AndroidUpdateService(
        client: MockClient(
          (request) async => _jsonResponse(_manifest(), request),
        ),
        updateDirectory: Directory.systemTemp,
      );

      for (final result in [
        await service.check(
          installed: _installed(),
          sdk: 25,
          supportedAbis: const ['arm64-v8a'],
        ),
        await service.check(
          installed: _installed(),
          sdk: 36,
          supportedAbis: const ['riscv64'],
        ),
        await service.check(
          installed: InstalledAppVersion(
            name: '0.4.1',
            code: 62003,
            packageName: 'app.shiftstudy.mobile',
            signingCertificateSha256: 'C' * 64,
          ),
          sdk: 36,
          supportedAbis: const ['arm64-v8a'],
        ),
      ]) {
        expect(result.status, AndroidUpdateStatus.incompatibleRelease);
      }
    });
  });

  group('AndroidUpdateService.download', () {
    test('streams progress and keeps only an APK with the declared size and digest', () async {
      final directory = await Directory.systemTemp.createTemp(
        'studyshift-update-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final bytes = utf8.encode('synthetic APK bytes');
      final uri = Uri.https('drive.google.com', '/uc', {
        'export': 'download',
        'id': 'fake',
      });
      final service = AndroidUpdateService(
        client: MockClient((request) async {
          expect(request.url, uri);
          return http.Response.bytes(
            bytes,
            200,
            headers: const {'content-type': 'application/octet-stream'},
            request: request,
          );
        }),
        updateDirectory: directory,
      );
      final progress = <(int, int?)>[];

      final file = await service.download(
        _release(apkUrl: uri, bytes: bytes),
        onProgress: (received, total) => progress.add((received, total)),
      );

      expect(await file.readAsBytes(), bytes);
      expect(progress, isNotEmpty);
      expect(progress.last.$1, bytes.length);
    });

    test('downloads a verified APK from the direct Drive user-content URL', () async {
      final directory = await Directory.systemTemp.createTemp(
        'studyshift-update-usercontent-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final bytes = utf8.encode('synthetic APK bytes');
      final uri = Uri.https('drive.usercontent.google.com', '/download', {
        'id': 'fake',
        'export': 'download',
        'confirm': 't',
      });
      final service = AndroidUpdateService(
        client: MockClient((request) async {
          expect(request.url, uri);
          return http.Response.bytes(
            bytes,
            200,
            headers: const {
              'content-type': 'application/octet-stream',
              'content-length': '19',
            },
            request: request,
          );
        }),
        updateDirectory: directory,
      );

      final file = await service.download(
        _release(apkUrl: uri, bytes: bytes),
      );

      expect(await file.readAsBytes(), bytes);
    });

    test(
      'confirms the expected Google Drive warning form before APK stream',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'studyshift-update-Drive-',
        );
        addTearDown(() => directory.delete(recursive: true));
        final bytes = utf8.encode('synthetic APK bytes');
        final source = Uri.https('drive.google.com', '/uc', {
          'export': 'download',
          'id': 'fake',
        });
        final service = AndroidUpdateService(
          client: MockClient((request) async {
            expect(request.followRedirects, isFalse);
            if (request.url == source) {
              return http.Response(
                _driveWarningHtml(),
                200,
                headers: const {'content-type': 'text/html; charset=utf-8'},
                request: request,
              );
            }
            if (request.url ==
                Uri.https('drive.google.com', '/uc', {
                  'export': 'download',
                  'id': 'fake',
                  'confirm': 't',
                  'uuid': 'synthetic-token',
                })) {
              return http.Response(
                '',
                302,
                headers: const {
                  'location': 'https://drive.usercontent.google.com/download?export=download&id=fake&confirm=t&uuid=synthetic-token',
                },
                request: request,
              );
            }
            expect(
              request.url,
              Uri.https('drive.usercontent.google.com', '/download', {
                'export': 'download',
                'id': 'fake',
                'confirm': 't',
                'uuid': 'synthetic-token',
              }),
            );
            return http.Response.bytes(
              bytes,
              206,
              headers: {
                'content-type': 'application/octet-stream',
                'content-range': 'bytes 0-${bytes.length - 1}/${bytes.length}',
                'content-length': '${bytes.length}',
              },
              request: request,
            );
          }),
          updateDirectory: directory,
        );

        final file = await service.download(
          _release(apkUrl: source, bytes: bytes),
        );

        expect(await file.readAsBytes(), bytes);
      },
    );

    test('rejects a Drive warning form with a different file ID', () async {
      final directory = await Directory.systemTemp.createTemp(
        'studyshift-update-Drive-id-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final source = Uri.https('drive.google.com', '/uc', {
        'export': 'download',
        'id': 'fake',
      });
      final service = AndroidUpdateService(
        client: MockClient(
          (request) async => http.Response(
            _driveWarningHtml(id: 'other-file'),
            200,
            headers: const {'content-type': 'text/html'},
            request: request,
          ),
        ),
        updateDirectory: directory,
      );

      await expectLater(
        service.download(_release(apkUrl: source)),
        throwsA(isA<FormatException>()),
      );
      expect(directory.listSync(), isEmpty);
    });

    test(
      'rejects a Drive warning form that submits to an untrusted host',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'studyshift-update-Drive-host-',
        );
        addTearDown(() => directory.delete(recursive: true));
        final source = Uri.https('drive.google.com', '/uc', {
          'export': 'download',
          'id': 'fake',
        });
        final service = AndroidUpdateService(
          client: MockClient(
            (request) async => http.Response(
              _driveWarningHtml(action: 'https://example.test/steal'),
              200,
              headers: const {'content-type': 'text/html'},
              request: request,
            ),
          ),
          updateDirectory: directory,
        );

        await expectLater(
          service.download(_release(apkUrl: source)),
          throwsA(isA<FormatException>()),
        );
        expect(directory.listSync(), isEmpty);
      },
    );

    test('deletes the partial file when the checksum does not match', () async {
      final directory = await Directory.systemTemp.createTemp(
        'studyshift-update-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final bytes = utf8.encode('tampered bytes');
      final uri = Uri.https('drive.google.com', '/uc', {
        'export': 'download',
        'id': 'fake',
      });
      final service = AndroidUpdateService(
        client: MockClient(
          (request) async => http.Response.bytes(bytes, 200, request: request),
        ),
        updateDirectory: directory,
      );

      await expectLater(
        service.download(
          _release(apkUrl: uri, bytes: utf8.encode('expected bytes')),
        ),
        throwsA(isA<FormatException>()),
      );
      expect(directory.listSync(), isEmpty);
    });

    test(
      'rejects redirects to hosts outside the Google Drive download service',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'studyshift-update-',
        );
        addTearDown(() => directory.delete(recursive: true));
        final uri = Uri.https('drive.google.com', '/uc', {
          'export': 'download',
          'id': 'fake',
        });
        final service = AndroidUpdateService(
          client: MockClient((request) async {
            return http.Response.bytes(
              utf8.encode('fake'),
              200,
              request: http.Request(
                'GET',
                Uri.https('example.test', '/file.apk'),
              ),
            );
          }),
          updateDirectory: directory,
        );

        await expectLater(
          service.download(_release(apkUrl: uri)),
          throwsA(isA<FormatException>()),
        );
        expect(directory.listSync(), isEmpty);
      },
    );

    test('full disk on final flush preserves verified file and permits retry', () async {
      final directory = await Directory.systemTemp.createTemp('studyshift-retry-');
      addTearDown(() => directory.delete(recursive: true));
      final uri = Uri.https('drive.google.com', '/uc', {
        'export': 'download',
        'id': 'fake',
      });
      final bytes = utf8.encode('synthetic APK bytes');
      final release = _release(apkUrl: uri, bytes: bytes);
      final service = AndroidUpdateService(
        client: MockClient((request) async => http.Response.bytes(
          bytes,
          200,
          headers: const {'content-type': 'application/octet-stream'},
          request: request,
        )),
        updateDirectory: directory,
      );
      final saved = await service.download(release);
      final part = File('${saved.path}.part');
      await IOOverrides.runZoned(() async {
        await expectLater(
          service.download(release),
          throwsA(isA<FileSystemException>().having(
            (e) => e.osError?.errorCode, 'ENOSPC', 28,
          )),
        );
      }, createFile: (path) {
        if (path == part.path) return _FullDiskPart(part);
        if (path == saved.path) return saved;
        throw StateError('Unexpected update file');
      });
      expect(await part.exists(), isFalse);
      expect(await saved.readAsBytes(), bytes);
      expect(await (await service.download(release)).readAsBytes(), bytes);
      expect(directory.listSync(), hasLength(1));
    });

    test('late cancellation preserves the saved APK until a verified retry', () async {
      final directory = await Directory.systemTemp.createTemp('studyshift-retry-');
      addTearDown(() => directory.delete(recursive: true));
      final uri = Uri.https('drive.google.com', '/uc', {
        'export': 'download',
        'id': 'fake',
      });
      final bytes = utf8.encode('synthetic APK bytes');
      final release = _release(apkUrl: uri, bytes: bytes);
      final service = AndroidUpdateService(
        client: MockClient((request) async => http.Response.bytes(
          bytes,
          200,
          headers: const {'content-type': 'application/octet-stream'},
          request: request,
        )),
        updateDirectory: directory,
      );
      final saved = await service.download(release);
      final cancellation = UpdateDownloadCancellation();
      await expectLater(
        service.download(
          release,
          cancellation: cancellation,
          onProgress: (received, total) {
            if (received == bytes.length) cancellation.cancel();
          },
        ),
        throwsA(isA<UpdateDownloadCancelled>()),
      );
      expect(await saved.readAsBytes(), bytes);
      expect(directory.listSync(), hasLength(1));
      await saved.writeAsString('stale');
      final replacement = await service.download(release);
      expect(replacement.path, saved.path);
      expect(await replacement.readAsBytes(), bytes);
      expect(directory.listSync(), hasLength(1));
    });

    test('cancellation removes partial download data', () async {
      final directory = await Directory.systemTemp.createTemp(
        'studyshift-update-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final controller = UpdateDownloadCancellation();
      final uri = Uri.https('drive.google.com', '/uc', {
        'export': 'download',
        'id': 'fake',
      });
      final service = AndroidUpdateService(
        client: MockClient((request) async {
          controller.cancel();
          return http.Response.bytes(
            utf8.encode('fake'),
            200,
            request: request,
          );
        }),
        updateDirectory: directory,
      );

      await expectLater(
        service.download(_release(apkUrl: uri), cancellation: controller),
        throwsA(isA<UpdateDownloadCancelled>()),
      );
      expect(directory.listSync(), isEmpty);
    });
  });
}

InstalledAppVersion _installed() => InstalledAppVersion(
  name: '0.4.1',
  code: 62003,
  packageName: 'app.shiftstudy.mobile',
  signingCertificateSha256: 'A' * 64,
);

AndroidReleaseManifest _release({Uri? apkUrl, List<int>? bytes}) =>
    AndroidReleaseManifest.parse(
      _manifest(
        apkUrl: apkUrl?.toString(),
        apkSizeBytes: bytes?.length ?? 19,
        apkSha256: bytes == null ? null : _sha256(bytes),
      ),
    );

Map<String, Object?> _manifest({
  int versionCode = 62004,
  String version = '0.4.2',
  String? signingCertificateSha256,
  String? apkUrl,
  int apkSizeBytes = 123456,
  String? apkSha256,
}) => {
  'schemaVersion': 2,
  'available': true,
  'applicationId': 'app.shiftstudy.mobile',
  'version': version,
  'versionCode': versionCode,
  'signingCertificateSha256': signingCertificateSha256 ?? 'A' * 64,
  'minimumSdk': 26,
  'architectures': ['arm64-v8a'],
  'apkUrl': apkUrl ?? 'https://drive.google.com/uc?export=download&id=fake',
  'apkSha256': apkSha256 ?? 'B' * 64,
  'apkSizeBytes': apkSizeBytes,
  'releaseNotes': ['Verified synthetic update.'],
  'compatibilityNotice': null,
};

Map<String, Object?> _legacyManifest() => {
  'available': true,
  'version': '0.3.1',
  'apk': 'https://drive.google.com/file/d/fake/view',
};

String _sha256(List<int> bytes) => crypto.sha256.convert(bytes).toString();

class _StreamedResponseClient extends http.BaseClient {
  _StreamedResponseClient(this._responseFor);

  final http.StreamedResponse Function(http.BaseRequest request) _responseFor;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async =>
      request.url == AndroidUpdateService.releaseManifestUri
      ? http.StreamedResponse(
          const Stream.empty(),
          302,
          headers: const {
            'location': 'https://github.com/KuroJay246/StudyShift/releases/tag/v0.4.2',
          },
          request: request,
        )
      : _responseFor(request);
}

http.Response _jsonResponse(Map<String, Object?> value, http.BaseRequest request) {
  final version = value['version'];
  if (request.url == AndroidUpdateService.releaseManifestUri) {
    return http.Response('', 302, request: request, headers: {
      'location': 'https://github.com/KuroJay246/StudyShift/releases/tag/v$version',
    });
  }
  return http.Response(jsonEncode({
    ...value,
    if (!value.containsKey('githubStable') && value['schemaVersion'] == 2)
      'githubStable': {
        ...value,
        'status': 'Stable release',
        'apkUrl': 'https://github.com/KuroJay246/StudyShift/releases/download/v$version/app-personal-release.apk',
      },
  }), 200, headers: const {'content-type': 'application/json'}, request: request);
}

String _driveWarningHtml({
  String id = 'fake',
  String action = 'https://drive.google.com/uc?export=download',
}) =>
    '''<!doctype html><html><body>
<form action="$action" method="get">
<input type="hidden" name="export" value="download">
<input type="hidden" name="id" value="$id">
<input type="hidden" name="confirm" value="t">
<input type="hidden" name="uuid" value="synthetic-token">
</form></body></html>''';

// Inject the write failure without exhausting the host or emulator volume.
class _FullDiskPart extends Fake implements File {
  _FullDiskPart(this.file);
  final File file;
  @override
  Future<bool> exists() => file.exists();
  @override
  Future<FileSystemEntity> delete({bool recursive = false}) => file.delete();
  @override
  IOSink openWrite({FileMode mode = FileMode.write, Encoding encoding = utf8}) =>
      _FullDiskSink(file.openWrite());
}

class _FullDiskSink extends Fake implements IOSink {
  _FullDiskSink(this.sink);
  final IOSink sink;
  @override
  void add(List<int> data) => sink.add(data);
  @override
  Future<void> close() async {
    await sink.close();
    throw const FileSystemException('Write failed', '', OSError('No space left', 28));
  }
}
