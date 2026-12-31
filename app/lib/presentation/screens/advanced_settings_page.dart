import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../application/dependencies.dart';
import '../../platform/reminder_refill.dart';
import '../widgets/settings_list.dart';
import 'app_diagnostics_page.dart';
import 'notifications_settings_page.dart';

class AdvancedSettingsPage extends ConsumerStatefulWidget {
  const AdvancedSettingsPage({super.key});

  @override
  ConsumerState<AdvancedSettingsPage> createState() =>
      _AdvancedSettingsPageState();
}

class _AdvancedSettingsPageState extends ConsumerState<AdvancedSettingsPage> {
  bool _refreshingWidgets = false;
  bool _reconcilingReminders = false;

  Future<void> _refreshWidgets() async {
    if (_refreshingWidgets) return;
    setState(() => _refreshingWidgets = true);
    try {
      await refreshWidgetSnapshot(ref);
      _message('Home-screen widget refresh requested.');
    } catch (_) {
      _message('Widgets could not be refreshed. Try again later.');
    } finally {
      if (mounted) setState(() => _refreshingWidgets = false);
    }
  }

  Future<void> _reconcileReminders() async {
    if (_reconcilingReminders) return;
    setState(() => _reconcilingReminders = true);
    try {
      // Refresh all four inputs from committed data. Opening a schedule
      // stream here would also run its initial record repair pass.
      final service = ref.read(localReminderServiceProvider);
      final (items, preferences, sessions, adjustments) = await (
        ref.read(scheduleRepositoryProvider).getItems(),
        ref.read(preferencesRepositoryProvider).load(),
        ref.read(workSessionRepositoryProvider).getAll(),
        ref.read(workOvertimeRepositoryProvider).getAll(),
      ).wait;
      configureReminderService(service, preferences, sessions, adjustments);
      await service.reconcile(items);
      _message('Scheduled reminders checked.');
    } catch (_) {
      _message('Scheduled reminders could not be checked. Try again later.');
    } finally {
      if (mounted) setState(() => _reconcilingReminders = false);
    }
  }

  void _message(String value) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value)));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Advanced')),
    body: SettingsList(
      children: [
        SettingsSection(
          title: 'App and device',
          children: [
            SettingsNavigationRow(
              icon: Icons.bug_report_outlined,
              title: AppDiagnosticsPage.pageTitle,
              subtitle: 'Review app and device details before copying',
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const AppDiagnosticsPage(),
                ),
              ),
            ),
            SettingsNavigationRow(
              icon: Icons.notifications_active_outlined,
              title: NotificationsSettingsPage.pageTitle,
              subtitle: 'Check permissions and reminder timing',
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const NotificationsSettingsPage(),
                ),
              ),
            ),
          ],
        ),
        SettingsSection(
          title: 'Maintenance',
          children: [
            SettingsActionRow(
              icon: Icons.widgets_outlined,
              title: 'Refresh home-screen widgets',
              subtitle: _refreshingWidgets ? 'Refreshing…' : null,
              onTap: _refreshingWidgets ? null : _refreshWidgets,
            ),
            SettingsActionRow(
              icon: Icons.notifications_outlined,
              title: 'Refresh reminders',
              subtitle: _reconcilingReminders
                  ? 'Checking…'
                  : 'Match alerts to your saved schedule',
              onTap: _reconcilingReminders ? null : _reconcileReminders,
            ),
          ],
        ),
      ],
    ),
  );
}
