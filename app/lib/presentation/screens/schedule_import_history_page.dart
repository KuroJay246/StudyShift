import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../application/dependencies.dart';
import '../../data/schedule_import_history_repository.dart';
import '../design/studyshift_spacing.dart';
import '../schedule_format.dart';
import '../widgets/local_load_error.dart';

class ScheduleImportHistoryPage extends ConsumerWidget {
  const ScheduleImportHistoryPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final history = ref.watch(scheduleImportHistoryProvider);
    final use24Hour = history.asData?.value.isNotEmpty == true &&
        preferenceUses24Hour(ref.watch(appPreferencesProvider).value, context);
    return Scaffold(
      appBar: AppBar(title: const Text('Import history')),
      body: history.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, _) => LocalLoadError(
          message: 'Import history is unavailable.',
          onRetry: () => ref.invalidate(scheduleImportHistoryProvider),
        ),
        data: (entries) => ListView(
          padding: const EdgeInsets.all(StudyShiftSpacing.pageMargin),
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(StudyShiftSpacing.cardPadding),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.lock_outline_rounded,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                    const SizedBox(width: StudyShiftSpacing.x3),
                    Expanded(
                      child: Text(
                        'History excludes file names, paths and contents. Only the ${ScheduleImportHistoryRepository.retainedEntryLimit} most recent summaries are kept.',
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: StudyShiftSpacing.x3),
            if (entries.isEmpty)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(StudyShiftSpacing.x6),
                  child: Column(
                    children: [
                      Icon(
                        Icons.history_rounded,
                        size: 38,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                      const SizedBox(height: StudyShiftSpacing.x3),
                      Text(
                        'No accepted imports yet',
                        style: Theme.of(context).textTheme.titleMedium,
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: StudyShiftSpacing.x1),
                      Text(
                        'After you review and confirm an import, its summary will appear here.',
                        style: Theme.of(context).textTheme.bodyMedium,
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ),
                ),
              )
            else ...[
              Text(
                '${entries.length} recent ${entries.length == 1 ? 'import' : 'imports'}',
                style: Theme.of(context).textTheme.titleSmall,
              ),
              const SizedBox(height: StudyShiftSpacing.x2),
              for (final entry in entries) ...[
                _ImportHistoryCard(entry: entry, use24Hour: use24Hour),
                const SizedBox(height: StudyShiftSpacing.x2),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

class _ImportHistoryCard extends StatelessWidget {
  const _ImportHistoryCard({required this.entry, required this.use24Hour});

  final ScheduleImportHistoryEntry entry;
  final bool use24Hour;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final local = entry.importedAt.toLocal();
    final localizations = MaterialLocalizations.of(context);
    final date = localizations.formatShortDate(local);
    final time = localizations.formatTimeOfDay(
      TimeOfDay.fromDateTime(local),
      alwaysUse24HourFormat: use24Hour,
    );
    return Card(
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        key: PageStorageKey(entry.id),
        leading: Icon(Icons.file_present_outlined, color: colors.primary),
        title: Text(entry.sourceType.label),
        subtitle: Text(
          '$date · $time · ${entry.acceptedCount} accepted '
          '${entry.acceptedCount == 1 ? 'change' : 'changes'}',
        ),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        children: [
          Text(
            '${entry.proposedCount} proposed · ${entry.rejectedCount} rejected · '
            '${entry.skippedCount} skipped · ${entry.warningsCount} warnings',
          ),
          const SizedBox(height: StudyShiftSpacing.x1),
          Text(
            'Parser ${entry.parserVersion}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}
