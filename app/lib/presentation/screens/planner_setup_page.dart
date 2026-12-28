import 'package:flutter/material.dart';

import '../../data/preferences_repository.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../application/dependencies.dart';
import '../widgets/settings_list.dart';
import 'general_settings_page.dart';
import 'academic_terms_page.dart';
import 'planner_personalization_page.dart';
import 'work_directory_settings_page.dart';
import 'work_overtime_settings_page.dart';

/// A focused entry point for the planner-specific setup destinations.
class PlannerSetupPage extends ConsumerWidget {
  const PlannerSetupPage({super.key, required this.mode});

  final ScheduleMode mode;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current =
        ref.watch(appPreferencesProvider).value?.scheduleMode ?? mode;
    final profile = switch (current) {
      ScheduleMode.workOnly => (
        'Work profile',
        'Workplace, role and schedule style',
      ),
      ScheduleMode.schoolOnly => ('Study profile', 'School, program and courses'),
      ScheduleMode.workAndSchool => (
        'Work & study profile',
        'Workplace, school and courses',
      ),
      ScheduleMode.personalPlanner => null,
    };

    void open(Widget page) =>
        Navigator.of(context)
            .push(MaterialPageRoute<void>(builder: (_) => page));
    return Scaffold(
      appBar: AppBar(title: const Text('Planner setup')),
      body: SettingsList(
        children: [
          SettingsSection(
            title: 'Your planner',
            dividers: false,
            children: [
              ScheduleFocusRow(mode: current),
              if (profile case (final title, final subtitle))
                SettingsNavigationRow(
                  icon: Icons.badge_outlined,
                  title: title,
                  subtitle: subtitle,
                  onTap: () => open(PlannerPersonalizationPage(mode: current)),
                ),
            ],
          ),
          if (current == ScheduleMode.workOnly ||
              current == ScheduleMode.workAndSchool)
            SettingsSection(
              title: 'Work',
              dividers: false,
              children: [
                SettingsNavigationRow(
                  icon: Icons.work_outline_rounded,
                  title: 'Work directory',
                  subtitle: 'Codes, supervisors and coworkers',
                  onTap: () => open(const WorkDirectorySettingsPage()),
                ),
                SettingsNavigationRow(
                  icon: Icons.more_time_rounded,
                  title: 'Work overtime rules',
                  subtitle: 'Extra hours and rates',
                  onTap: () => open(const WorkOvertimeSettingsPage()),
                ),
              ],
            ),
          if (current == ScheduleMode.schoolOnly ||
              current == ScheduleMode.workAndSchool)
            SettingsSection(
              title: 'Study',
              children: [
                SettingsNavigationRow(
                  icon: Icons.school_outlined,
                  title: 'Academic terms',
                  subtitle: 'Terms and study periods',
                  onTap: () => open(const AcademicTermsPage()),
                ),
              ],
            ),
        ],
      ),
    );
  }
}
