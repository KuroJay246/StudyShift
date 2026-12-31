import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../application/dependencies.dart';
import '../../domain/work_directory_preferences.dart';
import '../design/studyshift_spacing.dart';
import '../widgets/local_load_error.dart';

class WorkDirectorySettingsPage extends ConsumerWidget {
  const WorkDirectorySettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final preferences = ref.watch(appPreferencesProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Work directory')),
      body: preferences.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, _) => LocalLoadError(
          message: 'Work directory settings could not be loaded.',
          onRetry: () => ref.invalidate(appPreferencesProvider),
        ),
        data: (appPreferences) {
          final directory = appPreferences.workDirectory;
          return ListView(
            padding: const EdgeInsets.all(StudyShiftSpacing.pageMargin),
            children: [
              Text(
                'Choose the work details you use.',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              Text(
                'Hiding a section keeps its saved information. You can change these choices later.',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              const SizedBox(height: 20),
              for (final section in directory.sections) ...[
                Card(
                  child: SwitchListTile(
                    key: ValueKey('work-directory-${section.id.name}'),
                    value: section.enabled,
                    title: Text(section.label),
                    subtitle: Text(_description(section.id)),
                    onChanged: (enabled) => _save(
                      ref,
                      directory.update(section.id, enabled: enabled),
                    ),
                    secondary: Icon(_icon(section.id)),
                  ),
                ),
                if (section.enabled)
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      key: ValueKey('rename-work-directory-${section.id.name}'),
                      onPressed: () =>
                          _rename(context, ref, directory, section),
                      icon: const Icon(Icons.edit_outlined),
                      label: Text('Rename ${section.label}'),
                    ),
                  ),
                const SizedBox(height: 8),
              ],
            ],
          );
        },
      ),
    );
  }

  Future<void> _rename(
    BuildContext context,
    WidgetRef ref,
    WorkDirectoryPreferences directory,
    WorkDirectorySectionPreference section,
  ) async {
    final formKey = GlobalKey<FormState>();
    var updatedLabel = section.label;
    final label = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Rename ${section.label.toLowerCase()}'),
        content: Form(
          key: formKey,
          child: TextFormField(
            initialValue: section.label,
            autofocus: true,
            maxLength: 40,
            onChanged: (value) => updatedLabel = value,
            decoration: const InputDecoration(labelText: 'Section name'),
            validator: (value) {
              final text = value?.trim() ?? '';
              if (text.isEmpty || text.length > 40) {
                return 'Enter a name from 1 to 40 characters.';
              }
              return null;
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (formKey.currentState!.validate()) {
                Navigator.pop(context, updatedLabel.trim());
              }
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (label == null) return;
    await _save(ref, directory.update(section.id, label: label));
  }

  Future<void> _save(WidgetRef ref, WorkDirectoryPreferences value) async {
    await ref.read(preferencesRepositoryProvider).setWorkDirectory(value);
    ref.invalidate(appPreferencesProvider);
  }

  static String _description(WorkDirectorySectionId id) => switch (id) {
    WorkDirectorySectionId.codes => 'Shift codes, times and assignments',
    WorkDirectorySectionId.supervisors => 'People who supervise your work',
    WorkDirectorySectionId.coworkers => 'People linked to your work shifts',
  };

  static IconData _icon(WorkDirectorySectionId id) => switch (id) {
    WorkDirectorySectionId.codes => Icons.sell_outlined,
    WorkDirectorySectionId.supervisors => Icons.manage_accounts_outlined,
    WorkDirectorySectionId.coworkers => Icons.groups_outlined,
  };
}
