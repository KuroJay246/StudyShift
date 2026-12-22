import 'package:flutter/material.dart';

import '../../data/preferences_repository.dart';
import '../widgets/settings_list.dart';
import 'advanced_settings_page.dart';
import 'appearance_settings_page.dart';
import 'app_update_page.dart';
import 'general_settings_page.dart';
import 'notifications_settings_page.dart';
import 'security_privacy_page.dart';
import 'weather_settings_page.dart';

/// Settings is a directory. Each category has one authoritative destination.
class AppSettingsPage extends StatelessWidget {
  const AppSettingsPage({super.key, required this.mode});

  final ScheduleMode mode;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Settings')),
    body: SettingsList(
      children: [
        SettingsNavigationRow(
          icon: Icons.tune_rounded,
          title: 'General',
          subtitle: 'Time format and schedule focus',
          onTap: () => _open(context, GeneralSettingsPage(mode: mode)),
        ),
        const Divider(height: 1, indent: 56),
        SettingsNavigationRow(
          icon: Icons.palette_outlined,
          title: 'Appearance',
          subtitle: 'Theme and colors',
          onTap: () => _open(context, const AppearanceSettingsPage()),
        ),
        const Divider(height: 1, indent: 56),
        SettingsNavigationRow(
          icon: Icons.cloud_outlined,
          title: 'Weather & location',
          subtitle: 'Location and forecast',
          onTap: () => _open(context, const WeatherSettingsPage()),
        ),
        const Divider(height: 1, indent: 56),
        SettingsNavigationRow(
          icon: Icons.notifications_none_rounded,
          title: NotificationsSettingsPage.pageTitle,
          subtitle: 'Alert timing and app permissions',
          onTap: () => _open(context, const NotificationsSettingsPage()),
        ),
        const Divider(height: 1, indent: 56),
        SettingsNavigationRow(
          icon: Icons.shield_outlined,
          title: 'Security & privacy',
          subtitle: 'Screen protection and private notifications',
          onTap: () => _open(context, const SecurityPrivacyPage()),
        ),
        const Divider(height: 1, indent: 56),
        SettingsNavigationRow(
          icon: Icons.system_update_alt_rounded,
          title: 'App updates',
          subtitle: 'Check for updates',
          onTap: () => _open(context, const AppUpdatePage()),
        ),
        const Divider(height: 1, indent: 56),
        SettingsNavigationRow(
          icon: Icons.build_outlined,
          title: 'Advanced',
          subtitle: 'Diagnostics and maintenance',
          onTap: () => _open(context, const AdvancedSettingsPage()),
        ),
      ],
    ),
  );

  void _open(BuildContext context, Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
}
