import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../application/dependencies.dart';
import '../../data/preferences_repository.dart';
import '../../platform/web_preview_environment.dart';
import '../design/studyshift_spacing.dart';
import '../widgets/settings_list.dart';
import '../widgets/shift_brand_mark.dart';
import 'about_page.dart';
import 'app_settings_page.dart';
import 'backup_restore_page.dart';
import 'calendar_export_page.dart';
import 'planner_setup_page.dart';
import 'quick_guide.dart';
import 'schedule_import_page.dart';
import 'schedule_search_page.dart';
import 'web_preview_diagnostics_page.dart';
import 'widget_appearance_page.dart';

/// More is the app's compact navigation hub, not a second settings screen.
class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key, required this.mode});

  final ScheduleMode mode;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accent =
        ref.watch(appPreferencesProvider).value?.accentTheme ??
        AccentTheme.studyShiftBlue;
    return SettingsList(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            StudyShiftSpacing.x1,
            StudyShiftSpacing.x2,
            StudyShiftSpacing.x1,
            StudyShiftSpacing.x2,
          ),
          child: Row(
            children: [
              StudyShiftBrandMark(size: 38, accentTheme: accent),
              const SizedBox(width: StudyShiftSpacing.x2),
              const Flexible(child: StudyShiftWordmark()),
            ],
          ),
        ),
        SettingsSection(
          title: 'Plan & organize',
          children: [
            SettingsNavigationRow(
              icon: Icons.search_rounded,
              title: 'Find an event',
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const ScheduleSearchPage(),
                ),
              ),
            ),
            if (Theme.of(context).platform == TargetPlatform.android)
              SettingsNavigationRow(
                icon: Icons.grid_view_rounded,
                title: 'Home-screen widgets',
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const WidgetAppearancePage(),
                  ),
                ),
              ),
            SettingsNavigationRow(
              icon: Icons.tune_rounded,
              title: 'Planner setup',
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => PlannerSetupPage(mode: mode),
                ),
              ),
            ),
            SettingsNavigationRow(
              icon: Icons.storage_outlined,
              title: 'Data & storage',
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const BackupRestorePage(),
                ),
              ),
            ),
          ],
        ),
        SettingsSection(
          title: 'Calendar',
          children: [
            SettingsNavigationRow(
              icon: Icons.file_open_outlined,
              title: 'Smart Import',
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const ScheduleImportPage(),
                ),
              ),
            ),
            SettingsNavigationRow(
              icon: Icons.ios_share_rounded,
              title: 'Export calendar',
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const CalendarExportPage(),
                ),
              ),
            ),
          ],
        ),
        SettingsSection(
          title: 'App',
          children: [
            SettingsNavigationRow(
              icon: Icons.settings_outlined,
              title: 'Settings',
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => AppSettingsPage(mode: mode),
                ),
              ),
            ),
            SettingsNavigationRow(
              icon: Icons.help_outline_rounded,
              title: 'Quick guide',
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (context) => QuickGuide(
                    mode: mode,
                    onClose: () => Navigator.of(context).pop(),
                  ),
                ),
              ),
            ),
            if (WebPreviewEnvironment.enabled)
              SettingsNavigationRow(
                icon: Icons.developer_mode_rounded,
                title: 'Preview diagnostics',
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const WebPreviewDiagnosticsPage(),
                  ),
                ),
              ),
            SettingsNavigationRow(
              icon: Icons.info_outline_rounded,
              title: 'About StudyShift',
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const AboutPage()),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
