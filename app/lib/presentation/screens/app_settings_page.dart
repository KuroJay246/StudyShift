import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../application/dependencies.dart';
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
class AppSettingsPage extends ConsumerWidget {
  const AppSettingsPage({super.key, required this.mode});

  final ScheduleMode mode;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(appPreferencesProvider).value;
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: SettingsList(
        children: [
          SettingsSection(
            title: 'Preferences',
            dividers: false,
            children: [
              SettingsNavigationRow(
                icon: Icons.tune_rounded,
                title: 'General',
                subtitle: prefs == null
                    ? 'Time format and schedule focus'
                    : 'Time format · ${timeFormatLabel(prefs.use24HourTime)}',
                onTap: () => _open(context, GeneralSettingsPage(mode: mode)),
              ),
              SettingsNavigationRow(
                icon: Icons.palette_outlined,
                title: 'Appearance',
                subtitle: prefs == null
                    ? 'Theme and colors'
                    : '${appThemeLabel(prefs.theme)} · ${accentThemeLabel(prefs.accentTheme)}',
                onTap: () => _open(context, const AppearanceSettingsPage()),
              ),
              SettingsNavigationRow(
                icon: Icons.cloud_outlined,
                title: 'Weather & location',
                subtitle: 'Location and forecast',
                onTap: () => _open(context, const WeatherSettingsPage()),
              ),
            ],
          ),
          SettingsSection(
            title: 'Notifications and privacy',
            dividers: false,
            children: [
              SettingsNavigationRow(
                icon: Icons.notifications_none_rounded,
                title: NotificationsSettingsPage.pageTitle,
                subtitle: 'Alert timing and app permissions',
                onTap: () => _open(context, const NotificationsSettingsPage()),
              ),
              SettingsNavigationRow(
                icon: Icons.shield_outlined,
                title: 'Security & privacy',
                subtitle: 'Screen protection and private notifications',
                onTap: () => _open(context, const SecurityPrivacyPage()),
              ),
            ],
          ),
          SettingsSection(
            title: 'Application',
            dividers: false,
            children: [
              SettingsNavigationRow(
                icon: Icons.system_update_alt_rounded,
                title: 'App updates',
                subtitle: 'Check for updates',
                onTap: () => _open(context, const AppUpdatePage()),
              ),
              SettingsNavigationRow(
                icon: Icons.build_outlined,
                title: 'Advanced',
                subtitle: 'Diagnostics and maintenance',
                onTap: () => _open(context, const AdvancedSettingsPage()),
              ),
            ],
          ),
        ],
      ),
    );
  }

  void _open(BuildContext context, Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
}
