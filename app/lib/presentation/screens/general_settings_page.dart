import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../application/dependencies.dart';
import '../../data/preferences_repository.dart';
import '../widgets/settings_list.dart';

class GeneralSettingsPage extends ConsumerWidget {
  const GeneralSettingsPage({super.key, required this.mode});

  final ScheduleMode mode;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final preferences = ref.watch(appPreferencesProvider).value;
    final effectiveMode = preferences?.scheduleMode ?? mode;
    return Scaffold(
      appBar: AppBar(title: const Text('General')),
      body: SettingsList(
        children: [
          SettingsSection(
            title: 'Preferences',
            children: [
              SettingsValueRow(
                icon: Icons.schedule_rounded,
                title: 'Time format',
                value: timeFormatLabel(preferences?.use24HourTime),
                onTap: () =>
                    _chooseTimeFormat(context, ref, preferences?.use24HourTime),
              ),
              ScheduleFocusRow(mode: effectiveMode),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _chooseTimeFormat(
    BuildContext context,
    WidgetRef ref,
    bool? current,
  ) async {
    final selected = await _choose<String>(
      context,
      'Time format',
      [('System', 'system'), ('12-hour', '12'), ('24-hour', '24')],
      current == null
          ? 'system'
          : current
          ? '24'
          : '12',
    );
    if (selected == null) return;
    final repo = ref.read(preferencesRepositoryProvider);
    if (selected == 'system') {
      await repo.clear('use_24_hour_time');
    } else {
      await repo.set24HourTime(selected == '24');
    }
    ref.invalidate(appPreferencesProvider);
  }
}

class ScheduleFocusRow extends ConsumerWidget {
  const ScheduleFocusRow({super.key, required this.mode});
  final ScheduleMode mode;

  @override
  Widget build(BuildContext context, WidgetRef ref) => SettingsValueRow(
    icon: Icons.tune_rounded,
    title: 'Schedule focus',
    value: _modeName(mode),
    onTap: () => _chooseMode(context, ref, mode),
  );

  Future<void> _chooseMode(
    BuildContext context,
    WidgetRef ref,
    ScheduleMode current,
  ) async {
    final selected = await _choose<ScheduleMode>(
      context,
      'Schedule focus',
      ScheduleMode.values.map((value) => (_modeName(value), value)).toList(),
      current,
    );
    if (selected == null) return;
    await ref.read(preferencesRepositoryProvider).setScheduleMode(selected);
    ref.invalidate(appPreferencesProvider);
  }
}

String timeFormatLabel(bool? use24Hour) => switch (use24Hour) {
  null => 'Follow system',
  true => '24-hour',
  false => '12-hour',
};

String _modeName(ScheduleMode mode) => switch (mode) {
  ScheduleMode.workOnly => 'Work',
  ScheduleMode.schoolOnly => 'School',
  ScheduleMode.workAndSchool => 'Work + School',
  ScheduleMode.personalPlanner => 'Personal planner',
};

Future<T?> _choose<T>(
  BuildContext context,
  String title,
  List<(String, T)> options,
  T selected,
) => showModalBottomSheet<T>(
  context: context,
  showDragHandle: true,
  builder: (context) => SafeArea(
    child: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(title, style: Theme.of(context).textTheme.titleLarge),
            ),
          ),
          for (final option in options)
            ListTile(
              title: Text(option.$1),
              trailing: option.$2 == selected
                  ? const Icon(Icons.check_rounded)
                  : null,
              onTap: () => Navigator.pop(context, option.$2),
            ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  ),
);
