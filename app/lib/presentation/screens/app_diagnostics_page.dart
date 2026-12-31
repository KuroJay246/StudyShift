import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../data/local_diagnostic_report.dart';
import '../../platform/android_update_bridge.dart';
import '../../platform/notification_settings_bridge.dart';
import '../../platform/app_version_bridge.dart';
import '../design/studyshift_spacing.dart';

class AppDiagnosticsPage extends StatefulWidget {
  static const pageTitle = 'Diagnostics';

  const AppDiagnosticsPage({
    super.key,
    this.versionBridge = const AppVersionBridge(),
    this.deviceBridge = const AndroidUpdateBridge(),
    this.notificationBridge = const NotificationSettingsBridge(),
    this.copyText,
    this.initialReport,
    this.initialNotificationDiagnostics,
  });

  final AppVersionBridge versionBridge;
  final AndroidUpdateBridge deviceBridge;
  final NotificationSettingsBridge notificationBridge;
  final Future<void> Function(String value)? copyText;
  final Future<LocalDiagnosticReport>? initialReport;
  final AndroidNotificationDiagnostics? initialNotificationDiagnostics;

  @override
  State<AppDiagnosticsPage> createState() => _AppDiagnosticsPageState();
}

class _AppDiagnosticsPageState extends State<AppDiagnosticsPage> {
  late Future<LocalDiagnosticReport> _report;
  Future<AndroidNotificationDiagnostics>? _notificationDiagnostics;
  late final AppLifecycleListener _lifecycleListener;
  bool _copied = false;

  @override
  void initState() {
    super.initState();
    _report = widget.initialReport ?? _loadReport();
    if (_showAndroidDiagnostics) {
      _notificationDiagnostics = widget.initialNotificationDiagnostics == null
          ? _readNotificationDiagnostics()
          : Future.value(widget.initialNotificationDiagnostics);
    }
    _lifecycleListener = AppLifecycleListener(
      onResume: _refreshAfterSystemSettings,
    );
  }

  bool get _showAndroidDiagnostics =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  void dispose() {
    _lifecycleListener.dispose();
    super.dispose();
  }

  void _retry() {
    setState(() {
      _copied = false;
      _report = _loadReport();
      if (_showAndroidDiagnostics) {
        _notificationDiagnostics = _readNotificationDiagnostics();
      }
    });
  }

  Future<AndroidNotificationDiagnostics> _readNotificationDiagnostics() =>
      widget.notificationBridge.readNotificationDiagnostics();

  void _refreshAfterSystemSettings() {
    if (!mounted || !_showAndroidDiagnostics) return;
    setState(() {
      _notificationDiagnostics = _readNotificationDiagnostics();
    });
  }

  Future<void> _openNotificationSettings({required bool exactAlarm}) async {
    final opened = exactAlarm
        ? await widget.notificationBridge.openExactAlarmSettings()
        : await widget.notificationBridge.openNotificationSettings();
    if (!mounted || opened) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Android settings could not be opened.')),
    );
  }

  Future<LocalDiagnosticReport> _loadReport() async {
    final version = await widget.versionBridge.readInstalledVersion();
    AndroidUpdateDeviceProfile? device;
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      try {
        device = await widget.deviceBridge.readDeviceProfile();
      } on Object {
        // Keep the report usable when Android metadata is not available.
      }
    }
    return LocalDiagnosticReport(
      appVersion: version,
      platform: _platformName(),
      androidProfile: device,
    );
  }

  String _platformName() {
    if (kIsWeb) return 'Web preview';
    return switch (defaultTargetPlatform) {
      TargetPlatform.android => 'Android',
      TargetPlatform.iOS => 'iOS',
      TargetPlatform.macOS => 'macOS',
      TargetPlatform.windows => 'Windows',
      TargetPlatform.linux => 'Linux',
      TargetPlatform.fuchsia => 'Fuchsia',
    };
  }

  Future<void> _copy(String value) async {
    try {
      final copy = widget.copyText;
      if (copy == null) {
        await Clipboard.setData(ClipboardData(text: value));
      } else {
        await copy(value);
      }
      if (!mounted) return;
      setState(() => _copied = true);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Diagnostic summary copied.')),
      );
    } on Object {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not copy the diagnostic summary.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text(AppDiagnosticsPage.pageTitle)),
      body: ListView(
        padding: const EdgeInsets.all(StudyShiftSpacing.pageMargin).copyWith(
          bottom:
              StudyShiftSpacing.pageMargin +
              MediaQuery.paddingOf(context).bottom,
        ),
        children: [
          Semantics(
            header: true,
            child: Text('App information', style: textTheme.titleLarge),
          ),
          const SizedBox(height: StudyShiftSpacing.x2),
          const Text(
            'Review this technical summary before copying it to share. It contains app and device compatibility details only.',
          ),
          const SizedBox(height: StudyShiftSpacing.x4),
          FutureBuilder<LocalDiagnosticReport>(
            future: _report,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Card(
                  child: Padding(
                    padding: EdgeInsets.all(StudyShiftSpacing.cardPadding),
                    child: LinearProgressIndicator(),
                  ),
                );
              }
              if (snapshot.hasError) {
                return Card(
                  child: ListTile(
                    leading: const Icon(Icons.info_outline_rounded),
                    title: const Text('App details unavailable'),
                    subtitle: const Text(
                      'No report was copied. Try reading the details again.',
                    ),
                    trailing: IconButton(
                      tooltip: 'Retry',
                      onPressed: _retry,
                      icon: const Icon(Icons.refresh_rounded),
                    ),
                  ),
                );
              }
              final report = snapshot.requireData;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(
                        StudyShiftSpacing.cardPadding,
                      ),
                      child: SelectableText(report.text),
                    ),
                  ),
                  const SizedBox(height: StudyShiftSpacing.x3),
                  FilledButton.icon(
                    onPressed: () => _copy(report.text),
                    icon: Icon(
                      _copied ? Icons.check_rounded : Icons.copy_rounded,
                    ),
                    label: Text(
                      _copied ? 'Copy again' : 'Copy diagnostic summary',
                    ),
                  ),
                ],
              );
            },
          ),
          if (_showAndroidDiagnostics) ...[
            const SizedBox(height: StudyShiftSpacing.x6),
            _notificationStatusSection(textTheme),
          ],
          const SizedBox(height: StudyShiftSpacing.x6),
          Semantics(
            header: true,
            child: Text('Privacy', style: textTheme.titleMedium),
          ),
          const SizedBox(height: StudyShiftSpacing.x2),
          const Text(
            'StudyShift does not automatically send crash reports. This summary excludes schedules, names, imported files, database contents, signing details and raw system build identifiers.',
          ),
          const SizedBox(height: StudyShiftSpacing.x4),
          const Card(
            child: ListTile(
              leading: Icon(Icons.lock_outline_rounded),
              title: Text('No crash logs are available to share'),
              subtitle: Text(
                'This build does not collect a local crash log. Diagnostic sharing is initiated only when you copy the summary above.',
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _notificationStatusSection(TextTheme textTheme) {
    final future = _notificationDiagnostics;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: Text(
            'Notifications & permissions',
            style: textTheme.titleMedium,
          ),
        ),
        const SizedBox(height: StudyShiftSpacing.x2),
        if (future == null)
          const Card(
            child: ListTile(title: Text('Notification status unavailable')),
          )
        else
          FutureBuilder<AndroidNotificationDiagnostics>(
            future: future,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Card(
                  child: ListTile(
                    leading: SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    title: Text('Checking notification access'),
                  ),
                );
              }
              if (snapshot.hasError) {
                return Card(
                  child: ListTile(
                    leading: const Icon(Icons.info_outline_rounded),
                    title: const Text('Notification status unavailable'),
                    trailing: IconButton(
                      tooltip: 'Check again',
                      onPressed: _refreshAfterSystemSettings,
                      icon: const Icon(Icons.refresh_rounded),
                    ),
                  ),
                );
              }
              final status = snapshot.requireData;
              final restriction = switch (status.backgroundRestricted) {
                true => 'Restricted by Android',
                false => 'No app restriction reported',
                null => 'App restriction unknown',
              };
              final access = switch (status.approximateLocationAllowed) {
                true => 'Approximate access allowed',
                false => 'Approximate access not granted',
                null => 'Approximate access unknown',
              };
              return Card(
                child: Column(
                  children: [
                    ListTile(
                      leading: const Icon(Icons.notifications_outlined),
                      title: const Text('App notifications'),
                      subtitle: Text(switch (status.notificationsEnabled) {
                        true => 'Allowed',
                        false => 'Blocked',
                        null => 'Status unavailable',
                      }),
                    ),
                    ListTile(
                      leading: const Icon(Icons.alarm_outlined),
                      title: const Text('Schedule reminder channel'),
                      subtitle: Text(switch ((
                        status.reminderChannelExists,
                        status.reminderChannelEnabled,
                      )) {
                        (false, _) => 'Reminder channel has not been created',
                        (true, true)
                            when status.notificationsEnabled == false =>
                          'Channel on, app notifications blocked',
                        (true, true) => 'Channel on',
                        (true, false) => 'Turned off in Android settings',
                        _ => 'Status unavailable',
                      }),
                    ),
                    ListTile(
                      leading: const Icon(Icons.schedule_outlined),
                      title: const Text('Exact alarm access'),
                      subtitle: Text(switch (status.exactAlarmsAllowed) {
                        true => 'Available',
                        false => 'Not allowed; Android may delay reminders',
                        null => 'Status unavailable',
                      }),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        StudyShiftSpacing.cardPadding,
                        0,
                        StudyShiftSpacing.cardPadding,
                        StudyShiftSpacing.cardPadding,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          OutlinedButton.icon(
                            onPressed: () =>
                                _openNotificationSettings(exactAlarm: false),
                            icon: const Icon(Icons.settings_outlined),
                            label: const Text('Open notification settings'),
                          ),
                          if (status.exactAlarmsAllowed == false)
                            OutlinedButton.icon(
                              onPressed: () =>
                                  _openNotificationSettings(exactAlarm: true),
                              icon: const Icon(Icons.alarm_on_outlined),
                              label: const Text('Review exact alarm access'),
                            ),
                        ],
                      ),
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.battery_saver_outlined),
                      title: const Text('Background activity'),
                      subtitle: Text(
                        '$restriction\nPower saving ${_switchState(status.powerSaveMode)}',
                      ),
                    ),
                    ListTile(
                      leading: const Icon(Icons.location_on_outlined),
                      title: const Text('Weather location'),
                      subtitle: Text(
                        'Device location ${_switchState(status.locationEnabled)}\n$access',
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
      ],
    );
  }

  String _switchState(bool? value) => switch (value) {
    true => 'on',
    false => 'off',
    null => 'unknown',
  };
}
