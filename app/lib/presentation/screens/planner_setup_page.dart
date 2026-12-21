import 'package:flutter/material.dart';

import '../../data/preferences_repository.dart';
import '../design/studyshift_spacing.dart';
import 'planner_personalization_page.dart';
import 'work_directory_settings_page.dart';
import 'work_overtime_settings_page.dart';

/// A focused entry point for the planner-specific setup destinations.
class PlannerSetupPage extends StatelessWidget {
  const PlannerSetupPage({super.key, required this.mode});

  final ScheduleMode mode;

  bool get _hasWorkSettings =>
      mode == ScheduleMode.workOnly || mode == ScheduleMode.workAndSchool;

  String get _profileTitle => switch (mode) {
    ScheduleMode.workOnly => 'Work profile',
    ScheduleMode.schoolOnly => 'Study profile',
    ScheduleMode.workAndSchool => 'Work & study profile',
    ScheduleMode.personalPlanner => 'Planner profile',
  };

  @override
  Widget build(BuildContext context) {
    final destinations = <_PlannerDestination>[
      _PlannerDestination(
        title: _profileTitle,
        subtitle: 'Names and planner details',
        icon: Icons.badge_outlined,
        page: PlannerPersonalizationPage(mode: mode),
      ),
      if (_hasWorkSettings) ...[
        const _PlannerDestination(
          title: 'Work directory',
          subtitle: 'Work codes and details',
          icon: Icons.work_outline_rounded,
          page: WorkDirectorySettingsPage(),
        ),
        const _PlannerDestination(
          title: 'Work overtime rules',
          subtitle: 'How extra work hours are tracked',
          icon: Icons.more_time_rounded,
          page: WorkOvertimeSettingsPage(),
        ),
      ],
    ];

    return Scaffold(
      appBar: AppBar(title: const Text('Planner setup')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(
                StudyShiftSpacing.pageMargin,
                StudyShiftSpacing.x4,
                StudyShiftSpacing.pageMargin,
                StudyShiftSpacing.x8,
              ),
              children: [
                Text(
                  'Choose the details used in your planner.',
                  style: Theme.of(context).textTheme.bodyLarge,
                ),
                const SizedBox(height: StudyShiftSpacing.x4),
                Card(
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    children: [
                      for (
                        var index = 0;
                        index < destinations.length;
                        index++
                      ) ...[
                        if (index > 0) const Divider(height: 1, indent: 56),
                        ListTile(
                          minVerticalPadding: StudyShiftSpacing.x3,
                          leading: Icon(destinations[index].icon),
                          title: Text(destinations[index].title),
                          subtitle: Text(destinations[index].subtitle),
                          trailing: const Icon(Icons.chevron_right_rounded),
                          onTap: () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => destinations[index].page,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PlannerDestination {
  const _PlannerDestination({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.page,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final Widget page;
}
