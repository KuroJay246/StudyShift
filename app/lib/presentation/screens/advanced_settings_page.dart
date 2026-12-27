import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../application/dependencies.dart';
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
    setState(() => _refreshingWidgets = true);
    try {
      final items = await ref.read(scheduleRepositoryProvider).getItems();
      final preferences = await ref.read(appPreferencesProvider.future);
      final adjustments = await ref.read(
        workOvertimeAdjustmentsProvider.future,
      );
      await ref
          .read(widgetSnapshotPublisherProvider)
          .publish(
            items,
            DateTime.now(),
            overtimeAdjustments: adjustments,
            overtimeEmployerForItem: (item) => preferences.overtimeEmployerFor(
              employer: item.employerName,
              title: item.title,
            ),
            overtimeThresholdForItem: (item) {
              final employer = preferences.overtimeEmployerFor(
                employer: item.employerName,
                title: item.title,
              );
              return preferences.overtimeThresholdForEmployer(employer);
            },
          );
      _message('Home-screen widgets refreshed.');
    } catch (_) {
      _message('Widgets could not be refreshed. Try again later.');
    } finally {
      if (mounted) setState(() => _refreshingWidgets = false);
    }
  }

  Future<void> _reconcileReminders() async {
    setState(() => _reconcilingReminders = true);
    try {
      final items = await ref.read(scheduleRepositoryProvider).getItems();
      await ref.read(localReminderServiceProvider).reconcile(items);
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
              onTap: _refreshingWidgets ? () {} : _refreshWidgets,
            ),
            SettingsActionRow(
              icon: Icons.notifications_outlined,
              title: 'Refresh reminders',
              subtitle: _reconcilingReminders
                  ? 'Checking…'
                  : 'Match alerts to your saved schedule',
              onTap: _reconcilingReminders ? () {} : _reconcileReminders,
            ),
          ],
        ),
      ],
    ),
  );
}
