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
    final settings = ref.watch(appPreferencesProvider);
    final preferences = settings.hasError ? null : settings.value;
    if (preferences == null) {
      return SettingsReadStatus.page(
        title: 'General',
        loading: settings.isLoading,
        onRetry: () => ref.invalidate(appPreferencesProvider),
      );
    }
    final effectiveMode = preferences.scheduleMode ?? mode;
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
                value: timeFormatLabel(preferences.use24HourTime),
                onTap: () =>
                    _chooseTimeFormat(context, preferences.use24HourTime),
              ),
              ScheduleFocusRow(mode: effectiveMode),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _chooseTimeFormat(BuildContext context, bool? current) async {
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
    if (selected == null || !context.mounted) return;
    await _savePreference(
      context,
      (repo) => selected == 'system'
          ? repo.clear('use_24_hour_time')
          : repo.set24HourTime(selected == '24'),
    );
  }
}

class ScheduleFocusRow extends StatelessWidget {
  const ScheduleFocusRow({super.key, required this.mode});
  final ScheduleMode mode;

  @override
  Widget build(BuildContext context) => SettingsValueRow(
    icon: Icons.tune_rounded,
    title: 'Schedule focus',
    value: _modeName(mode),
    onTap: () => _chooseMode(context, mode),
  );

  Future<void> _chooseMode(BuildContext context, ScheduleMode current) async {
    final selected = await _choose<ScheduleMode>(
      context,
      'Schedule focus',
      ScheduleMode.values.map((value) => (_modeName(value), value)).toList(),
      current,
    );
    if (selected == null || !context.mounted) return;
    await _savePreference(context, (repo) => repo.setScheduleMode(selected));
  }
}

Future<void> _savePreference(
  BuildContext context,
  Future<void> Function(PreferencesRepository) save,
) async {
  // The initiating page may close while storage is writing. Refresh the
  // owning scope on success without retaining a disposed widget reference.
  final container = ProviderScope.containerOf(context, listen: false);
  try {
    await save(container.read(preferencesRepositoryProvider));
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not save this preference. Try again.'),
        ),
      );
    }
    return;
  }
  container.invalidate(appPreferencesProvider);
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
              alignment: AlignmentDirectional.centerStart,
              child: Text(title, style: Theme.of(context).textTheme.titleLarge),
            ),
          ),
          for (final option in options)
            ListTile(
              selected: option.$2 == selected,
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
