import 'dart:async';
import 'dart:io';

import '../../platform/background_update.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../application/dependencies.dart';
import '../../data/android_update_service.dart';
import '../../data/pending_update_apk_store.dart';
import '../../domain/android_release_manifest.dart';
import '../../platform/app_version_bridge.dart';
import '../../platform/android_update_bridge.dart';
import '../../platform/studyshift_website_bridge.dart';
import '../design/studyshift_spacing.dart';

class AppUpdatePage extends ConsumerStatefulWidget {
  const AppUpdatePage({
    super.key,
    this.updateService,
    this.updateBridge = const AndroidUpdateBridge(),
    this.websiteBridge,
    this.initialDevice,
    this.initialResult,
    this.initialDownloadedFile,
    this.initialSkippedAnnouncement = false,
    this.automaticAnnouncement = false,
  });

  final AndroidUpdateService? updateService;
  final AndroidUpdateBridge updateBridge;
  final StudyShiftWebsiteBridge? websiteBridge;
  final AndroidUpdateDeviceProfile? initialDevice;
  final AndroidUpdateCheckResult? initialResult;
  final File? initialDownloadedFile;
  final bool initialSkippedAnnouncement;
  final bool automaticAnnouncement;

  @override
  ConsumerState<AppUpdatePage> createState() => _AppUpdatePageState();
}

class _AppUpdatePageState extends ConsumerState<AppUpdatePage>
    with WidgetsBindingObserver {
  AndroidUpdateService? _service;
  AndroidUpdateDeviceProfile? _device;
  AndroidUpdateCheckResult? _result;
  AndroidReleaseManifest? _release;
  UpdateDownloadCancellation? _cancellation;
  BackgroundUpdate? _transfer;
  File? _downloadedFile;
  String? _error;
  String? _installerReturnMessage;
  int _downloadedBytes = 0;
  int? _downloadTotal;
  bool _needsFreshDownload = false;
  bool _checking = false;
  bool _restoring = false;
  bool _downloading = false;
  bool _installing = false;
  bool _openingInstaller = false;
  // Deliberately route-local. A restored download never initiates an install.
  bool _resumeInstall = false;
  bool _installerOpened = false;
  Timer? _installerRecheck;
  bool _refreshingInstallerResult = false;
  bool _installPermissionRequired = false;
  bool _skippedAnnouncement = false;
  Directory? _updateDirectory;

  @override
  void initState() {
    super.initState();
    _device = widget.initialDevice;
    _result = widget.initialResult;
    _release = widget.initialResult?.release;
    _downloadedFile = widget.initialDownloadedFile;
    _installerOpened = _release != null && _device?.installPending == true;
    _restoring = _release != null && _downloadedFile == null;
    _skippedAnnouncement = widget.initialSkippedAnnouncement;
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.initialResult == null) {
        _checkForUpdate(manual: false);
      } else if (_installerOpened) {
        _scheduleInstallerRecheck();
        if (_downloadedFile == null) {
          unawaited(_restorePendingApk(_release));
        }
      } else if (_downloadedFile == null) {
        _restorePendingApk(widget.initialResult!.release);
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _installerRecheck?.cancel();
    if (_transfer == null) _cancellation?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed || !mounted) return;
    if (_resumeInstall && _canPresentInstaller) {
      unawaited(_install());
    } else if (_installPermissionRequired) {
      _checkInstallPermission();
    } else if ((_installerOpened || _installerReturnMessage != null) &&
        !_refreshingInstallerResult &&
        !_installing) {
      _scheduleInstallerRecheck();
      unawaited(_refreshAfterInstallerReturn());
    }
  }

  Future<AndroidUpdateService> _getService() async {
    if (widget.updateService != null) return widget.updateService!;
    final directory = _updateDirectory ??= await widget.updateBridge
        .readUpdateDirectory();
    return _service ??= AndroidUpdateService(updateDirectory: directory);
  }

  PendingUpdateApkStore _pendingApkStore() {
    final database = ref.read(scheduleDatabaseProvider);
    return PendingUpdateApkStore(
      readPreference: (key) async => (await database.getPreferences())[key],
      writePreference: database.setPreference,
      deletePreference: database.deletePreference,
    );
  }

  Future<void> _restorePendingApk(AndroidReleaseManifest? release) async {
    if (release == null) return;
    try {
      final restore = await _pendingApkStore().restore(
        release,
        await _getService(),
      );
      if (!mounted || _downloading || _installing || _downloadedFile != null) return;
      setState(() {
        _downloadedFile = restore.file;
        _needsFreshDownload = restore.hadPending && restore.file == null;
      });
      if (!_installerOpened && restore.file == null && Platform.isAndroid) {
        unawaited(_download(attachOnly: true));
      }
    } on Object catch (error) {
      if (mounted) setState(() => _error = _friendlyError(error));
    } finally {
      if (mounted) setState(() => _restoring = false);
    }
  }

  Future<void> _checkForUpdate({required bool manual}) async {
    _installerRecheck?.cancel();
    setState(() {
      _checking = true;
      _error = null;
      _installerOpened = false;
      _installPermissionRequired = false;
      if (manual) _skippedAnnouncement = false;
    });
    try {
      final device = await widget.updateBridge.readDeviceProfile();
      final service = await _getService();
      final result = await service.check(
        installed: InstalledAppVersion(
          name: device.versionName,
          code: device.versionCode,
          packageName: device.packageName,
          signingCertificateSha256: device.signingCertificateSha256,
        ),
        sdk: device.sdk,
        supportedAbis: device.supportedAbis,
      );
      final preferences = await ref
          .read(scheduleDatabaseProvider)
          .getPreferences();
      final skipCode = int.tryParse(
        preferences['app_update_skipped_version'] ?? '',
      );
      final skipped =
          !manual &&
          result.status == AndroidUpdateStatus.updateAvailable &&
          result.release?.versionCode == skipCode;
      await ref
          .read(scheduleDatabaseProvider)
          .setPreference(
            'app_update_last_check_utc',
            DateTime.now().toUtc().toIso8601String(),
          );
      File? pendingFile;
      var pendingHadFile = false;
      if (result.release != null) {
        final pending = await _pendingApkStore().restore(
          result.release!,
          service,
        );
        pendingFile = pending.file;
        pendingHadFile = pending.hadPending;
      } else if (result.status == AndroidUpdateStatus.upToDate) {
        await _pendingApkStore().clear();
      }
      if (!mounted) return;
      setState(() {
        _device = device;
        _result = result;
        _release = result.release;
        _installerOpened = result.release != null && device.installPending;
        _skippedAnnouncement = skipped && !_installerOpened;
        _downloadedFile = pendingFile;
        _needsFreshDownload = pendingHadFile && pendingFile == null;
      });
      if (_installerOpened) {
        _scheduleInstallerRecheck();
      } else if (pendingFile == null && Platform.isAndroid && !skipped) {
        unawaited(_download(attachOnly: true));
      }
    } on Object catch (error) {
      if (!mounted) return;
      setState(() => _error = _friendlyError(error));
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _download({bool attachOnly = false}) async {
    final release = _release;
    if (release == null || _downloading || _installing || _cancellation != null) {
      return;
    }
    if (!attachOnly) {
      setState(() {
        _downloading = true;
        _downloadedBytes = 0;
        _downloadTotal = release.apkSizeBytes;
      });
    }
    final cancellation = UpdateDownloadCancellation();
    _cancellation = cancellation;
    try {
      final service = await _getService();
      if (!mounted || _cancellation != cancellation) return;
      final transfer = Platform.isAndroid
          ? BackgroundUpdate(release, service)
          : null;
      if (attachOnly && await transfer?.progress() == null) {
        // Completion may race the initial cache lookup.
        if (transfer != null && await transfer.file.exists()) {
          await service.verifyDownloadedApk(transfer.file, release);
          if (mounted) await _pendingApkStore().save(transfer.file, release);
          if (mounted && _release == release && _cancellation == cancellation) {
            setState(() => _downloadedFile = transfer.file);
          }
        }
        return;
      }
      if (!mounted || _cancellation != cancellation || _release != release) {
        return;
      }
      _transfer = transfer;
      setState(() {
        _downloading = true;
        _needsFreshDownload = false;
        _downloadedBytes = 0;
        _downloadTotal = release.apkSizeBytes;
        _downloadedFile = null;
        _error = null;
      });
      void progress(int received, int total) {
        if (!mounted) return;
        setState(() {
          _downloadedBytes = received;
          _downloadTotal = total;
        });
      }

      if (!attachOnly) await transfer?.start();
      final file = transfer == null
          ? await service.download(
              release,
              cancellation: cancellation,
              onProgress: progress,
            )
          : await transfer.wait(
              attached: () => mounted,
              cancellation: cancellation,
              onProgress: progress,
            );
      if (!mounted || _release != release) return;
      if (cancellation.isCancelled) throw const UpdateDownloadCancelled();
      await _pendingApkStore().save(file, release);
      if (!mounted || _release != release || cancellation.isCancelled) return;
      setState(() {
        _downloadedFile = file;
        _downloading = false;
      });
      if (!attachOnly) {
        if (_canPresentInstaller) {
          await _install();
        } else if (ModalRoute.of(context)?.isCurrent == true) {
          _resumeInstall = true;
        }
      }
    } on UpdateDownloadCancelled {
      if (mounted) {
        setState(() => _error = 'Download cancelled. You can try again.');
      }
    } on Object catch (error) {
      if (mounted) setState(() => _error = _friendlyError(error));
    } finally {
      if (_cancellation == cancellation) {
        _transfer = null;
        _cancellation = null;
        if (mounted) setState(() => _downloading = false);
      }
    }
  }

  Future<void> _cancelDownload() async {
    _cancellation?.cancel();
    await _transfer?.cancel();
  }

  Future<void> _skipVersion() async {
    final release = _release;
    if (release == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Skip this version?'),
        content: Text(
          'StudyShift will stop announcing version ${release.version}. You can still find it with Check for updates.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep update'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Skip version'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await ref
        .read(scheduleDatabaseProvider)
        .setPreference(
          'app_update_skipped_version',
          release.versionCode.toString(),
        );
    if (!mounted) return;
    setState(() => _skippedAnnouncement = true);
    if (widget.automaticAnnouncement && Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

  bool get _canPresentInstaller =>
      mounted &&
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
      ModalRoute.of(context)?.isCurrent == true;

  Future<void> _install() async {
    final release = _release;
    final file = _downloadedFile;
    if (release == null || file == null || _installing || _installerOpened) return;
    _installerRecheck?.cancel();
    setState(() {
      _resumeInstall = false;
      _installing = true;
      _error = null;
      _installerReturnMessage = null;
    });
    try {
      await (await _getService()).verifyDownloadedApk(file, release);
      if (!_canPresentInstaller) {
        _resumeInstall = mounted && ModalRoute.of(context)?.isCurrent == true;
        return;
      }
      if (!await widget.updateBridge.canInstallPackages()) {
        if (mounted) setState(() => _installPermissionRequired = true);
        return;
      }
      if (!_canPresentInstaller) {
        _resumeInstall = mounted && ModalRoute.of(context)?.isCurrent == true;
        return;
      }
      setState(() => _openingInstaller = true);
      await widget.updateBridge.installVerifiedApk(
        path: file.path,
        applicationId: release.applicationId,
        version: release.version,
        versionCode: release.versionCode,
        minimumSdk: release.minimumSdk,
        architectures: release.architectures,
        signingCertificateSha256: release.signingCertificateSha256,
        apkSha256: release.apkSha256,
      );
      if (!mounted) return;
      setState(() => _installerOpened = true);
      _scheduleInstallerRecheck();
    } on Object catch (error) {
      if (mounted) setState(() => _error = _friendlyError(error));
    } finally {
      if (mounted) {
        setState(() {
          _installing = false;
          _openingInstaller = false;
        });
      }
    }
  }

  Future<void> _requestInstallPermission() async {
    try {
      final opened = await widget.updateBridge.requestInstallPermission();
      if (!opened && mounted) {
        setState(() => _error = 'Android settings could not be opened.');
      }
    } on Object catch (error) {
      if (mounted) setState(() => _error = _friendlyError(error));
    }
  }

  Future<void> _checkInstallPermission() async {
    try {
      final allowed = await widget.updateBridge.canInstallPackages();
      if (mounted && allowed) {
        setState(() => _installPermissionRequired = false);
        await _install();
      }
    } on Object catch (error) {
      if (mounted) setState(() => _error = _friendlyError(error));
    }
  }

  // Session commit does not guarantee Android presented confirmation. A
  // rejected session can leave us in the foreground with no resume event.
  // While Android owns a pending session, poll only on the active screen.
  // Never resubmit the downloaded package on a timer.
  void _scheduleInstallerRecheck() {
    _installerRecheck?.cancel();
    _installerRecheck = Timer(const Duration(seconds: 4), () {
      if (!_canPresentInstaller || _installing || _checking) return;
      if (_installerOpened || _installerReturnMessage != null) {
        unawaited(_refreshAfterInstallerReturn());
      }
    });
  }

  Future<void> _refreshAfterInstallerReturn() async {
    final release = _release;
    if (release == null || _refreshingInstallerResult) return;
    setState(() => _refreshingInstallerResult = true);
    try {
      final device = await widget.updateBridge.readDeviceProfile();
      if (!mounted) return;
      final installed = device.versionCode >= release.versionCode;
      setState(() {
        _device = device;
        _installerOpened = !installed && device.installPending;
        _refreshingInstallerResult = false;
        _error = null;
        if (installed) {
          _release = null;
          _downloadedFile = null;
          _downloadedBytes = 0;
          _downloadTotal = null;
          _installerReturnMessage = null;
          _result = const AndroidUpdateCheckResult(
            AndroidUpdateStatus.upToDate,
          );
        } else if (_installerOpened) {
          _installerReturnMessage = null;
          _scheduleInstallerRecheck();
        } else {
          // Replacement can finish after Android drops the session, even
          // without another resume. Recheck once without resubmitting.
          if (_installerReturnMessage == null) _scheduleInstallerRecheck();
          _installerReturnMessage =
              'Update not yet confirmed. Wait for Android to finish. '
              'If you cancelled, tap Install update to use the saved download.';
        }
      });
      if (installed) {
        _installerRecheck?.cancel();
        await _pendingApkStore().clear();
      }
    } on Object catch (error) {
      if (mounted) {
        setState(() {
          final checkingStatus = _refreshingInstallerResult;
          _refreshingInstallerResult = false;
          _error = checkingStatus
              ? 'Could not check installation status. Android may still be installing the update.'
              : _friendlyError(error);
          if (_installerOpened) _scheduleInstallerRecheck();
        });
      }
    }
  }

  Future<void> _openReleaseNotes() async {
    final opened = await (widget.websiteBridge ?? StudyShiftWebsiteBridge())
        .open(StudyShiftWebsiteBridge.releaseNotesUri);
    if (!mounted || opened) return;
    setState(() => _error = 'The StudyShift website could not be opened.');
  }

  Future<void> _openOfficialDownloadWebsite() async {
    final opened = await (widget.websiteBridge ?? StudyShiftWebsiteBridge())
        .open(StudyShiftWebsiteBridge.websiteUri);
    if (!mounted || opened) return;
    setState(() => _error = 'The StudyShift website could not be opened.');
  }

  Future<void> _notNow() async {
    if (Navigator.of(context).canPop()) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // Keep the active step visible even with expanded notes on a short screen.
    final active = _downloading || _installing || _installerOpened ||
        _installPermissionRequired || _refreshingInstallerResult;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.automaticAnnouncement && _release != null
              ? 'New version available'
              : 'App updates',
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(StudyShiftSpacing.pageMargin),
        children: [
          if (!active && (!widget.automaticAnnouncement || _release == null))
            Card(
              child: Padding(
                padding: const EdgeInsets.all(StudyShiftSpacing.x4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.system_update_alt_rounded),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            'Installed version',
                            style: theme.textTheme.titleMedium,
                          ),
                        ),
                        if (_device != null) Text(_device!.versionName),
                      ],
                    ),
                    if (_checking) ...[
                      const SizedBox(height: 16),
                      const LinearProgressIndicator(),
                      const SizedBox(height: 8),
                      const Text('Checking for updates…'),
                    ] else ...[
                      const SizedBox(height: 12),
                      if (_release == null || _skippedAnnouncement)
                        Text(_statusText, style: theme.textTheme.bodyMedium),
                    ],
                    if (_result?.status ==
                        AndroidUpdateStatus.incompatibleRelease)
                      const Padding(
                        padding: EdgeInsets.only(top: 8),
                        child: Text(
                          'This release is not compatible with this app installation or device.',
                        ),
                      ),
                    if (_result?.status == AndroidUpdateStatus.unsupportedBuild)
                      const Padding(
                        padding: EdgeInsets.only(top: 8),
                        child: Text(
                          'Review builds cannot install production updates.',
                        ),
                      ),
                  ],
                ),
              ),
            ),
          if (_release != null && !_skippedAnnouncement) ...[
            if (!active) ...[
              const SizedBox(height: StudyShiftSpacing.x3),
              _ReleaseAnnouncement(
                release: _release!,
                onOpenReleaseNotes: _openReleaseNotes,
              ),
            ] else
              Text('StudyShift ${_release!.version}', style: theme.textTheme.titleLarge),
            const SizedBox(height: StudyShiftSpacing.x2),
            if (_downloading) ...[
              _DownloadProgress(
                receivedBytes: _downloadedBytes,
                totalBytes: _downloadTotal,
                onCancel: _cancelDownload,
              ),
            ] else if (_installerOpened) ...[
              Semantics(
                liveRegion: true,
                child: Text(
                  'Update in progress',
                  style: theme.textTheme.titleMedium,
                ),
              ),
              const SizedBox(height: StudyShiftSpacing.x2),
              Semantics(
                liveRegion: true,
                child: Text(
                  _error ??
                      'Confirm the update if Android asks. If you return to '
                      'the home screen, tap the StudyShift icon to open the app.',
                ),
              ),
              TextButton.icon(
                onPressed: _refreshingInstallerResult
                    ? null
                    : _refreshAfterInstallerReturn,
                icon: const Icon(Icons.refresh_rounded),
                label: Text(
                  _refreshingInstallerResult
                      ? 'Checking installation…'
                      : 'Check installation status',
                ),
              ),
            ] else if (_installing || _refreshingInstallerResult) ...[
              Semantics(
                liveRegion: true,
                child: Text(
                  _refreshingInstallerResult
                      ? 'Checking installed version…'
                      : _openingInstaller
                      ? 'Opening Android installer…'
                      : 'Verifying update…',
                ),
              ),
              const SizedBox(height: StudyShiftSpacing.x3),
              const LinearProgressIndicator(),
            ] else if (_restoring || _cancellation != null) ...[
              // The worker may already have finished while the route was
              // closed. Do not offer a second transfer during verification.
              const Text('Checking saved download...'),
            ] else if (_downloadedFile != null) ...[
              if (_installerReturnMessage != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.info_outline_rounded,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          _installerReturnMessage!,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Text(
                    _error!,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                ),
              if (_installPermissionRequired)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(StudyShiftSpacing.x3),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Allow updates from StudyShift in Android settings, then return here.',
                        ),
                        const SizedBox(height: 10),
                        OutlinedButton.icon(
                          onPressed: _requestInstallPermission,
                          icon: const Icon(Icons.settings_outlined),
                          label: const Text('Allow app installs'),
                        ),
                        TextButton(
                          onPressed: _checkInstallPermission,
                          child: const Text('Check permission'),
                        ),
                      ],
                    ),
                  ),
                )
              else
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: _install,
                      icon: const Icon(Icons.install_mobile_rounded),
                      label: const Text('Install update'),
                    ),
                    TextButton(
                      onPressed: _notNow,
                      child: const Text('Install later'),
                    ),
                  ],
                ),
            ] else ...[
              if (_error != null || _needsFreshDownload)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    _error ??
                        'The previous download can’t be used for this update.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: _error == null
                          ? theme.colorScheme.onSurfaceVariant
                          : theme.colorScheme.error,
                    ),
                  ),
                ),
              FilledButton.icon(
                onPressed: _download,
                icon: const Icon(Icons.download_rounded),
                label: const Text('Update'),
              ),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                children: [
                  TextButton(onPressed: _notNow, child: const Text('Not now')),
                  TextButton(
                    onPressed: _skipVersion,
                    child: const Text('Skip this version'),
                  ),
                ],
              ),
            ],
          ],
          if (_error != null && _release == null) ...[
            const SizedBox(height: 8),
            _InlineError(
              message: _error!,
              onRetry: () => _checkForUpdate(manual: true),
            ),
          ],
          if (_result?.status == AndroidUpdateStatus.feedUnavailable) ...[
            const SizedBox(height: 8),
            Text(
              'Automatic updates are unavailable. Check the website for the approved download and confirm its version before installing.',
              style: theme.textTheme.bodySmall,
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: _openOfficialDownloadWebsite,
                icon: const Icon(Icons.open_in_new_rounded),
                label: const Text('Open official download website'),
              ),
            ),
          ],
          if (!_checking && (_release == null || _skippedAnnouncement)) ...[
            const SizedBox(height: StudyShiftSpacing.x3),
            if (_error == null || _skippedAnnouncement)
              FilledButton.icon(
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Check for updates'),
                onPressed: () => _checkForUpdate(manual: true),
              ),
            TextButton.icon(
              icon: const Icon(Icons.open_in_new_rounded),
              label: const Text("What's new"),
              onPressed: _openReleaseNotes,
            ),
          ],
        ],
      ),
    );
  }

  String get _statusText {
    if (_result == null) {
      return 'Check the release list to see if an update is available.';
    }
    if (_skippedAnnouncement) {
      return 'The skipped version is hidden from automatic announcements. Check manually to see it again.';
    }
    return switch (_result!.status) {
      AndroidUpdateStatus.updateAvailable =>
        'An update is available.',
      AndroidUpdateStatus.upToDate => 'StudyShift is up to date.',
      AndroidUpdateStatus.unsupportedBuild =>
        'Update checks are only available in the official Android app.',
      AndroidUpdateStatus.incompatibleRelease =>
        'A release is listed, but it cannot safely update this installation.',
      AndroidUpdateStatus.feedUnavailable => 'The release list could not be verified. Your current app and schedule are unchanged.',
    };
  }
}

class _ReleaseAnnouncement extends StatelessWidget {
  const _ReleaseAnnouncement({
    required this.release,
    required this.onOpenReleaseNotes,
  });

  final AndroidReleaseManifest release;
  final VoidCallback onOpenReleaseNotes;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final supplementalNotice = _supplementalCompatibilityNotice(
      release.compatibilityNotice,
      release.minimumSdk,
    );
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(StudyShiftSpacing.x4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'StudyShift ${release.version}',
              style: theme.textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            Text(_minimumAndroidRequirement(release.minimumSdk)),
            if (supplementalNotice != null) ...[
              const SizedBox(height: 8),
              Text(supplementalNotice, style: theme.textTheme.bodyMedium),
            ],
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: const Text('What changed'),
              children: [
                for (final note in release.releaseNotes)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('•  '),
                        Expanded(child: Text(note)),
                      ],
                    ),
                  ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: onOpenReleaseNotes,
                    icon: const Icon(Icons.open_in_new_rounded),
                    label: const Text('Full release notes'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

String _minimumAndroidRequirement(int minimumSdk) {
  final version = switch (minimumSdk) {
    21 => '5.0',
    22 => '5.1',
    23 => '6.0',
    24 => '7.0',
    25 => '7.1',
    26 => '8.0',
    27 => '8.1',
    28 => '9',
    29 => '10',
    30 => '11',
    31 => '12',
    32 => '12L',
    33 => '13',
    34 => '14',
    35 => '15',
    36 => '16',
    _ => null,
  };
  return version == null
      ? 'Android API $minimumSdk or newer'
      : 'Android $version or newer';
}

String? _supplementalCompatibilityNotice(String? notice, int minimumSdk) {
  if (notice == null || notice.trim().isEmpty) return null;
  final apiLabel = _minimumAndroidRequirement(minimumSdk);
  final architectureTerms = RegExp(
    r'\b(?:arm64(?:-v8a)?|armv7(?:-v7a)?|armeabi(?:-v7a)?|x86(?:_64|-64)?|abi|abis|architecture|architectures)\b',
    caseSensitive: false,
  );
  final sentences = notice
      .split(RegExp(r'(?<=[.!?])\s+'))
      .where((sentence) => sentence.trim().isNotEmpty)
      .where((sentence) => !architectureTerms.hasMatch(sentence))
      .where(
        (sentence) =>
            sentence.trim().replaceFirst(RegExp(r'[.!]+$'), '').toLowerCase() !=
            apiLabel.toLowerCase(),
      )
      .toList();
  return sentences.isEmpty ? null : sentences.join(' ').trim();
}

class _DownloadProgress extends StatelessWidget {
  const _DownloadProgress({
    required this.receivedBytes,
    required this.totalBytes,
    required this.onCancel,
  });

  final int receivedBytes;
  final int? totalBytes;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final total = totalBytes;
    final progress = total == null || total <= 0
        ? null
        : (receivedBytes / total).clamp(0.0, 1.0);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(StudyShiftSpacing.x3),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              receivedBytes == 0
                  ? 'Starting download…'
                  : progress == 1
                  ? 'Finishing download…'
                  : 'Downloading update',
            ),
            const SizedBox(height: 10),
            LinearProgressIndicator(
              value: receivedBytes == 0 || progress == 1 ? null : progress,
              semanticsLabel: 'Update download',
            ),
            const SizedBox(height: 8),
            if (progress != null && total != null)
              Text(
                '${receivedBytes * 100 ~/ total}% · '
                '${_formatBytes(receivedBytes)} of ${_formatBytes(total)}',
              ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: onCancel,
                child: const Text('Cancel'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _InlineError extends StatelessWidget {
  const _InlineError({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(StudyShiftSpacing.x3),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(message),
          const SizedBox(height: 8),
          TextButton.icon(
            onPressed: onRetry,
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('Try again'),
          ),
        ],
      ),
    ),
  );
}

String _friendlyError(Object error) => switch (error) {
  UpdateDownloadCancelled() => 'Download cancelled. You can try again.',
  FormatException(:final message) when message.isNotEmpty => message,
  _ => 'The update could not be verified. You can retry later.',
};

String _formatBytes(int bytes) {
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}
