import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../application/dependencies.dart';
import '../../platform/local_reminders.dart';
import '../../platform/notification_settings_bridge.dart';
import '../design/studyshift_spacing.dart';
import '../widgets/settings_list.dart';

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
  int _refreshId = 0;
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
    final refreshId = ++_refreshId;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final permissions = _settings.isSupported
          ? await ref.read(localReminderServiceProvider).currentPermissions()
          : null;
      AndroidNotificationDiagnostics? notificationDiagnostics;
      if (_settings.isSupported) {
        try {
          notificationDiagnostics = await _settings
              .readNotificationDiagnostics();
        } catch (_) {
          // Keep the permission status useful if this optional
          // native diagnostics method is unavailable in the current build.
        }
      }
      final wasRequested = _settings.isSupported
          ? await _settings.wasNotificationPermissionRequested()
          : false;
      if (!mounted || refreshId != _refreshId) return;
      setState(() {
        _permissions = permissions;
        _notificationDiagnostics = notificationDiagnostics;
        _permissionRequestedBefore = wasRequested;
        _loading = false;
      });
    } catch (_) {
      if (!mounted || refreshId != _refreshId) return;
      setState(() {
        _loading = false;
        _permissions = null;
        _notificationDiagnostics = null;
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
      if (!mounted) return;
      await _refresh();
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'Android could not update notification access.',
        );
      }
      return;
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
    final allowed = permissions?.notificationsAllowed == true;
    final channelBlocked =
        allowed &&
        _notificationDiagnostics?.reminderChannelExists == true &&
        _notificationDiagnostics?.reminderChannelEnabled == false;
    final settings = _settings.isSupported && allowed && !channelBlocked
        ? ref.watch(appPreferencesProvider)
        : null;
    final preferences = settings?.hasError == true ? null : settings?.value;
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
                  : permissions == null
                  ? 'Status unavailable'
                  : allowed
                  ? 'Notifications are on'
                  : _permissionRequestedBefore
                  ? 'Notifications are off'
                  : 'Not enabled yet',
              detail: _loading || permissions == null || channelBlocked
                  ? ''
                  : !allowed
                  ? 'Allow notifications for your event reminders.'
                  : 'StudyShift queues up to ${ReminderPlanner.maxPending} reminders '
                        'for the next ${ReminderPlanner.horizonDays} days. '
                        'The list refreshes in the background and when you open the app. '
                        'Android may delay background updates.',
              enabled: !_loading && allowed,
            ),
            if (!_loading && channelBlocked) ...[
              const SizedBox(height: 12),
              const _StatusCard(
                icon: Icons.notifications_off_outlined,
                title: 'Schedule reminder channel',
                status: 'Blocked in Android settings',
                detail: 'Turn on schedule reminders in Android notification settings.',
                enabled: false,
              ),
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
            ],
            if (!_loading &&
                permissions != null &&
                !channelBlocked &&
                (allowed || _permissionRequestedBefore)) ...[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () => _openSettings(exactAlarm: false),
                icon: const Icon(Icons.settings_outlined),
                label: const Text('Open notification settings'),
              ),
            ],
            const SizedBox(height: 20),
            _StatusCard(
              icon: Icons.alarm_on_outlined,
              title: 'Exact reminder timing',
              status: _loading
                  ? 'Checking…'
                  : permissions == null
                  ? 'Status unavailable'
                  : permissions.exactTimingAllowed
                  ? 'Exact timing is on'
                  : 'Exact timing is off',
              detail:
                  _loading ||
                      permissions == null ||
                      permissions.exactTimingAllowed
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
          if (settings != null && preferences == null)
            SettingsReadStatus(
              loading: settings.isLoading,
              onRetry: () => ref.invalidate(appPreferencesProvider),
            ),
          if (preferences != null) ...[
            const SizedBox(height: 16),
            Card(
              child: SwitchListTile.adaptive(
                title: const Text('Shift check-ins'),
                subtitle: const Text(
                  'After you start work, get a reminder 5 minutes before your next split block and at the scheduled finish.',
                ),
                value: preferences.shiftCheckIns,
                onChanged: (enabled) async {
                  try {
                    await ref
                        .read(preferencesRepositoryProvider)
                        .setShiftCheckIns(enabled);
                    if (mounted) ref.invalidate(appPreferencesProvider);
                  } catch (_) {
                    if (mounted) {
                      setState(
                        () => _error = 'Could not save shift check-ins.',
                      );
                    }
                  }
                },
              ),
            ),
            const SizedBox(height: 8),
            Card(
              child: SwitchListTile.adaptive(
                title: const Text('Day-before exam reminders'),
                subtitle: const Text(
                  'Get an extra alert 24 hours before an exam if you already set a reminder closer to the start.',
                ),
                value: preferences.studyDayBefore,
                onChanged: (enabled) async {
                  try {
                    await ref
                        .read(preferencesRepositoryProvider)
                        .setStudyDayBefore(enabled);
                    if (mounted) ref.invalidate(appPreferencesProvider);
                  } catch (_) {
                    if (mounted) {
                      setState(() => _error = 'Could not save exam reminders.');
                    }
                  }
                },
              ),
            ),
          ],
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
