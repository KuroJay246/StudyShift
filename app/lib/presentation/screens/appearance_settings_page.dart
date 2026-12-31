import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../application/dependencies.dart';
import '../../data/preferences_repository.dart';
import '../../platform/startup_appearance_bridge.dart';
import '../schedule_format.dart';
import '../widgets/settings_list.dart';

class AppearanceSettingsPage extends ConsumerWidget {
  const AppearanceSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(appPreferencesProvider);
    final preferences = settings.hasError ? null : settings.value;
    if (preferences == null) {
      return SettingsReadStatus.page(
        title: 'Appearance',
        loading: settings.isLoading,
        onRetry: () => ref.invalidate(appPreferencesProvider),
      );
    }
    final use24Hour = preferenceUses24Hour(preferences, context);
    final start = formatMinute(9 * 60, use24Hour: use24Hour);
    final end = formatMinute(13 * 60, use24Hour: use24Hour);
    return Scaffold(
      appBar: AppBar(title: const Text('Appearance')),
      body: SettingsList(
        children: [
          SettingsSection(
            title: 'Theme',
            children: [
              SettingsValueRow(
                icon: Icons.brightness_6_outlined,
                title: 'App theme',
                value: appThemeLabel(preferences.theme),
                onTap: () => _selectTheme(context, ref, preferences.theme),
              ),
              SettingsValueRow(
                icon: Icons.palette_outlined,
                title: 'Color theme',
                value: accentThemeLabel(preferences.accentTheme),
                onTap: () =>
                    _selectAccent(context, ref, preferences.accentTheme),
              ),
            ],
          ),
          SettingsSection(
            title: 'Preview',
            children: [
              Card(
                key: const Key('appearance-theme-preview'),
                margin: EdgeInsets.zero,
                color: Theme.of(context).colorScheme.surfaceContainerLow,
                semanticContainer: true,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      OverflowBar(
                        spacing: 8,
                        overflowSpacing: 4,
                        alignment: MainAxisAlignment.spaceBetween,
                        overflowAlignment: OverflowBarAlignment.start,
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Good ${_greeting(DateTime.now())}',
                                style: Theme.of(context).textTheme.titleLarge
                                    ?.copyWith(fontWeight: FontWeight.w700),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                MaterialLocalizations.of(context)
                                    .formatMediumDate(DateTime.now()),
                                style: Theme.of(context).textTheme.bodyMedium
                                    ?.copyWith(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .onSurfaceVariant,
                                    ),
                              ),
                            ],
                          ),
                          Text(
                            '1 event',
                            style: Theme.of(context).textTheme.labelLarge
                                ?.copyWith(
                                  color: Theme.of(context).colorScheme.primary,
                                  fontWeight: FontWeight.w600,
                                ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              color: Theme.of(context)
                                  .colorScheme
                                  .secondaryContainer,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            alignment: Alignment.center,
                            child: Icon(
                              Icons.work_outline_rounded,
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSecondaryContainer,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Morning shift',
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleMedium,
                                ),
                                Text(
                                  '$start – $end · Work',
                                  style: Theme.of(context).textTheme.bodyMedium,
                                ),
                              ],
                            ),
                          ),
                          Icon(
                            Icons.chevron_right_rounded,
                            color: Theme.of(context)
                                .colorScheme
                                .onSurfaceVariant,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _selectTheme(
    BuildContext context,
    WidgetRef ref,
    ThemePreference? current,
  ) async {
    final choice = await _select<ThemePreference?>(context, 'App theme', const [
      ('Follow system', null),
      ('Light', ThemePreference.light),
      ('Dark', ThemePreference.dark),
    ], current == ThemePreference.system ? null : current);
    if (choice == null) return;
    final selected = choice.value;
    final repo = ref.read(preferencesRepositoryProvider);
    if (selected == null) {
      await repo.clear('theme');
    } else {
      await repo.setTheme(selected);
    }
    ref.invalidate(appPreferencesProvider);
    await StartupAppearanceBridge.sync(
      await ref.read(appPreferencesProvider.future),
    );
  }

  Future<void> _selectAccent(
    BuildContext context,
    WidgetRef ref,
    AccentTheme? current,
  ) async {
    final choice = await _select<AccentTheme?>(context, 'Color theme', const [
      ('Stylish Blue', null),
      ('Stylish Teal', AccentTheme.teal),
      ('Stylish Violet', AccentTheme.violet),
      ('Stylish Amber', AccentTheme.amber),
      ('Stylish Red', AccentTheme.red),
    ], current == AccentTheme.studyShiftBlue ? null : current);
    if (choice == null) return;
    final selected = choice.value;
    final repo = ref.read(preferencesRepositoryProvider);
    if (selected == null) {
      await repo.clear('accent_theme');
    } else {
      await repo.setAccentTheme(selected);
    }
    ref.invalidate(appPreferencesProvider);
    await StartupAppearanceBridge.sync(
      await ref.read(appPreferencesProvider.future),
    );
  }
}

String _greeting(DateTime dateTime) => switch (dateTime.hour) {
  < 12 => 'morning',
  < 17 => 'afternoon',
  _ => 'evening',
};

class _SettingChoice<T> {
  const _SettingChoice(this.value);
  final T value;
}

Future<_SettingChoice<T>?> _select<T>(
  BuildContext context,
  String title,
  List<(String, T)> options,
  T selected,
) => showModalBottomSheet<_SettingChoice<T>>(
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
              selected: option.$2 == selected,
              title: Text(option.$1),
              trailing: option.$2 == selected
                  ? const Icon(Icons.check_rounded)
                  : null,
              onTap: () => Navigator.pop(context, _SettingChoice(option.$2)),
            ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  ),
);

String appThemeLabel(ThemePreference? value) => switch (value) {
  null || ThemePreference.system => 'Follow system',
  ThemePreference.light => 'Light',
  ThemePreference.dark => 'Dark',
};

String accentThemeLabel(AccentTheme? value) => switch (value) {
  null || AccentTheme.studyShiftBlue => 'Stylish Blue',
  AccentTheme.teal => 'Stylish Teal',
  AccentTheme.violet => 'Stylish Violet',
  AccentTheme.amber => 'Stylish Amber',
  AccentTheme.red => 'Stylish Red',
};
