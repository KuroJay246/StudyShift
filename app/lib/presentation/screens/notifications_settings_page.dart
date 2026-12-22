import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../application/dependencies.dart';
import '../../platform/local_reminders.dart';
import '../../platform/notification_settings_bridge.dart';
import 'weather_settings_page.dart';
import '../design/studyshift_spacing.dart';

class NotificationsSettingsPage extends ConsumerStatefulWidget {
  const NotificationsSettingsPage({
    super.key,
    this.settings = const NotificationSettingsBridge(),
  });

  static const pageTitle = 'Notifications & reminders';

  final NotificationSettingsBridge settings;

  @override
  ConsumerState<NotificationsSettingsPage> createState() =>
      _NotificationsSettingsPageState();
}

class _NotificationsSettingsPageState
    extends ConsumerState<NotificationsSettingsPage> {
  NotificationSettingsBridge get _settings => widget.settings;
  ReminderPermissionResult? _permissions;
  AndroidNotificationDiagnostics? _notificationDiagnostics;
  bool? _locationAllowed;
  bool _permissionRequestedBefore = false;
  bool _loading = true;
  bool _requesting = false;
  String? _error;
  late final AppLifecycleListener _lifecycleListener;

  @override
  void initState() {
    super.initState();
    _lifecycleListener = AppLifecycleListener(onResume: _refresh);
    _refresh();
  }

  @override
  void dispose() {
    _lifecycleListener.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final locationAllowed = await ref
          .read(approximateWeatherLocationProvider)
          .hasPermission();
      final permissions = _settings.isSupported
          ? await ref.read(localReminderServiceProvider).currentPermissions()
          : null;
      AndroidNotificationDiagnostics? notificationDiagnostics;
      if (_settings.isSupported) {
        try {
          notificationDiagnostics = await _settings
              .readNotificationDiagnostics();
        } catch (_) {
          // Keep the permission and location status useful if this optional
          // native diagnostics method is unavailable in the current build.
        }
      }
      final wasRequested = _settings.isSupported
          ? await _settings.wasNotificationPermissionRequested()
          : false;
      if (!mounted) return;
      setState(() {
        _permissions = permissions;
        _notificationDiagnostics = notificationDiagnostics;
        _locationAllowed = locationAllowed;
        _permissionRequestedBefore = wasRequested;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Permission status could not be checked.';
      });
    }
  }

  Future<void> _requestNotifications() async {
    if (!_settings.isSupported) return;
    setState(() => _requesting = true);
    var allowed = false;
    try {
      allowed = await ref
          .read(localReminderServiceProvider)
          .requestNotificationPermission();
      await _refresh();
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'Android could not update notification access.',
        );
      }
    } finally {
      if (mounted) setState(() => _requesting = false);
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            allowed ? 'Notifications are enabled.' : 'Notifications remain off. You can change this in Android settings.',
          ),
        ),
      );
    }
  }

  Future<void> _openSettings({required bool exactAlarm}) async {
    if (!_settings.isSupported) return;
    final opened = exactAlarm
        ? await _settings.openExactAlarmSettings()
        : await _settings.openNotificationSettings();
    if (!mounted) return;
    if (!opened) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Android settings could not be opened.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final permissions = _permissions;
    return Scaffold(
      appBar: AppBar(title: const Text(NotificationsSettingsPage.pageTitle)),
      body: ListView(
        padding: const EdgeInsets.all(StudyShiftSpacing.pageMargin),
        children: [
          const SizedBox(height: 4),
          Text(
            'Access is requested only when you use a feature that needs it.',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: 16),
          if (_settings.isSupported) ...[
            _StatusCard(
              icon: Icons.notifications_active_outlined,
              title: 'Notification permission',
              status: _loading
                  ? 'Checking…'
                  : permissions?.notificationsAllowed == true
                  ? 'Notifications are on'
                  : _permissionRequestedBefore
                  ? 'Notifications are off'
                  : 'Not enabled yet',
              detail: permissions?.notificationsAllowed == true
                  ? ''
                  : 'Allow notifications for your event reminders.',
              enabled: permissions?.notificationsAllowed == true,
            ),
            const SizedBox(height: 12),
            _StatusCard(
              icon: Icons.notifications_outlined,
              title: 'Schedule reminder channel',
              status: _loading
                  ? 'Checking…'
                  : switch ((
                      _notificationDiagnostics?.reminderChannelExists,
                      _notificationDiagnostics?.reminderChannelEnabled,
                    )) {
                      (true, true) => 'Enabled in Android settings',
                      (true, false) => 'Blocked in Android settings',
                      (false, _) => 'Not created yet',
                      _ => 'Status unavailable',
                    },
              detail: switch ((
                _notificationDiagnostics?.reminderChannelExists,
                _notificationDiagnostics?.reminderChannelEnabled,
              )) {
                (true, false) => 'Android is blocking reminders on this channel. Turn it on in notification settings.',
                (false, _) => 'Android creates this channel when StudyShift schedules a reminder.',
                _ => '',
              },
              enabled: _notificationDiagnostics?.reminderChannelEnabled == true,
            ),
            if (!_loading &&
                _notificationDiagnostics?.reminderChannelExists == true &&
                _notificationDiagnostics?.reminderChannelEnabled == false) ...[
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: () => _openSettings(exactAlarm: false),
                icon: const Icon(Icons.settings_outlined),
                label: const Text('Manage reminder notifications'),
              ),
            ],
            if (!_loading &&
                permissions != null &&
                !permissions.notificationsAllowed) ...[
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: _requesting ? null : _requestNotifications,
                icon: _requesting
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.notifications_outlined),
                label: Text(
                  _requesting
                      ? 'Requesting permission…'
                      : 'Allow notifications',
                ),
              ),
              if (_permissionRequestedBefore) ...[
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () => _openSettings(exactAlarm: false),
                  icon: const Icon(Icons.settings_outlined),
                  label: const Text('Open notification settings'),
                ),
              ],
            ],
            const SizedBox(height: 20),
            _StatusCard(
              icon: Icons.alarm_on_outlined,
              title: 'Exact reminder timing',
              status: _loading
                  ? 'Checking…'
                  : permissions?.exactTimingAllowed == true
                  ? 'Exact timing is on'
                  : 'Exact timing is off',
              detail: permissions?.exactTimingAllowed == true
                  ? ''
                  : 'Android may delay reminders.',
              enabled: permissions?.exactTimingAllowed == true,
            ),
            if (!_loading &&
                permissions != null &&
                !permissions.exactTimingAllowed) ...[
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: () => _openSettings(exactAlarm: true),
                icon: const Icon(Icons.alarm_add_outlined),
                label: const Text('Open exact alarm settings'),
              ),
            ],
          ] else
            const Card(
              child: ListTile(
                leading: Icon(Icons.info_outline_rounded),
                title: Text('Android notification controls unavailable'),
                subtitle: Text(
                  'Notification permission and exact-alarm settings are managed by Android. They are available in StudyShift on Android.',
                ),
              ),
            ),
          const SizedBox(height: 20),
          _StatusCard(
            icon: Icons.location_on_outlined,
            title: 'Approximate location',
            status: _loading
                ? 'Checking…'
                : _locationAllowed == true
                ? 'Allowed'
                : _locationAllowed == false
                ? 'Not allowed'
                : 'Status unavailable',
            detail: 'Used for weather only when you choose your current area.',
            enabled: _locationAllowed == true,
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const WeatherSettingsPage(),
              ),
            ),
            icon: const Icon(Icons.cloud_outlined),
            label: const Text('Weather & location settings'),
          ),
          if (_error != null) ...[
            const SizedBox(height: 16),
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
            TextButton.icon(
              onPressed: _refresh,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Check again'),
            ),
          ],
        ],
      ),
    );
  }
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({
    required this.icon,
    required this.title,
    required this.status,
    required this.detail,
    required this.enabled,
  });

  final IconData icon;
  final String title;
  final String status;
  final String detail;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final color = enabled
        ? Theme.of(context).colorScheme.primary
        : Theme.of(context).colorScheme.onSurfaceVariant;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(StudyShiftSpacing.cardPadding),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: color),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 4),
                  Text(
                    status,
                    style: Theme.of(context).textTheme.titleSmall
                        ?.copyWith(color: color, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 4),
                  if (detail.isNotEmpty)
                    Text(detail, style: Theme.of(context).textTheme.bodyMedium),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
