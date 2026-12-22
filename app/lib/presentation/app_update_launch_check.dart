import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/dependencies.dart';
import '../data/android_update_service.dart';
import '../domain/android_release_manifest.dart';
import '../platform/android_update_bridge.dart';
import '../platform/app_version_bridge.dart';
import 'screens/app_update_page.dart';

bool shouldCheckForAutomaticUpdate({
  required DateTime now,
  required String? lastCheckUtc,
  bool freshLaunch = false,
  required bool plannerSetupComplete,
  required String packageName,
}) {
  if (!plannerSetupComplete ||
      packageName != AndroidReleaseManifest.expectedApplicationId) {
    return false;
  }
  final lastCheck = DateTime.tryParse(lastCheckUtc ?? '')?.toUtc();
  final utcNow = now.toUtc();
  return freshLaunch ||
      lastCheck == null ||
      lastCheck.year != utcNow.year ||
      lastCheck.month != utcNow.month ||
      lastCheck.day != utcNow.day;
}

class AppUpdateLaunchCheck extends ConsumerStatefulWidget {
  const AppUpdateLaunchCheck({
    required this.child,
    this.deferUntilGuideCloses = false,
    this.bridge = const AndroidUpdateBridge(),
    this.updateService,
    this.clock,
    super.key,
  });

  final Widget child;
  final bool deferUntilGuideCloses;
  final AndroidUpdateBridge bridge;
  final AndroidUpdateService? updateService;
  final DateTime Function()? clock;

  @override
  ConsumerState<AppUpdateLaunchCheck> createState() =>
      _AppUpdateLaunchCheckState();
}

class _AppUpdateLaunchCheckState extends ConsumerState<AppUpdateLaunchCheck>
    with WidgetsBindingObserver {
  bool _checking = false;
  DateTime? _pausedAt;
  AndroidUpdateService? _service;

  DateTime _now() => widget.clock?.call() ?? DateTime.now();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_checkIfDue(freshLaunch: true));
    });
  }

  @override
  void didUpdateWidget(AppUpdateLaunchCheck oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.deferUntilGuideCloses && !widget.deferUntilGuideCloses) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_checkIfDue(freshLaunch: true));
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) _pausedAt = _now();
    if (state == AppLifecycleState.resumed && mounted) {
      final pausedAt = _pausedAt;
      _pausedAt = null;
      // Ignore brief interruptions such as permission dialogs and file pickers.
      unawaited(
        _checkIfDue(
          freshLaunch:
              pausedAt != null &&
              _now().difference(pausedAt) >= const Duration(minutes: 15),
        ),
      );
    }
  }

  Future<void> _checkIfDue({required bool freshLaunch}) async {
    if (widget.deferUntilGuideCloses ||
        _checking ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    _checking = true;
    try {
      final device = await widget.bridge.readDeviceProfile();
      if (device.packageName != AndroidReleaseManifest.expectedApplicationId) {
        return;
      }
      final database = ref.read(scheduleDatabaseProvider);
      final preferences = await database.getPreferences();
      if (!shouldCheckForAutomaticUpdate(
        now: _now(),
        freshLaunch: freshLaunch,
        lastCheckUtc: preferences['app_update_last_check_utc'],
        plannerSetupComplete: true,
        packageName: device.packageName,
      )) {
        return;
      }

      final service = _service ??= widget.updateService ?? await _getService();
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
      if (result.status != AndroidUpdateStatus.feedUnavailable) {
        await database.setPreference(
          'app_update_last_check_utc',
          _now().toUtc().toIso8601String(),
        );
      }
      if (!mounted || result.status != AndroidUpdateStatus.updateAvailable) {
        return;
      }
      final skipCode = int.tryParse(
        preferences['app_update_skipped_version'] ?? '',
      );
      if (result.release == null ||
          result.release!.versionCode == skipCode ||
          ModalRoute.of(context)?.isCurrent != true ||
          _pausedAt != null) {
        return;
      }
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          fullscreenDialog: true,
          builder: (_) => AppUpdatePage(
            updateBridge: widget.bridge,
            updateService: service,
            initialDevice: device,
            initialResult: result,
            automaticAnnouncement: true,
          ),
        ),
      );
    } on Object {
      // A failed automatic check is quiet. The Settings page exposes the error
      // and a manual retry without interrupting the user's schedule.
    } finally {
      _checking = false;
    }
  }

  Future<AndroidUpdateService> _getService() async => AndroidUpdateService(
    updateDirectory: await widget.bridge.readUpdateDirectory(),
  );

  @override
  Widget build(BuildContext context) => widget.child;
}
