import 'package:flutter/material.dart';

import '../../domain/schedule.dart';
import '../../domain/schedule_engine.dart';
import '../schedule_format.dart';

String _conflictCount(int count) =>
    '$count schedule conflict${count == 1 ? '' : 's'}';

// The month grid includes padding from adjacent months. Include an overnight
// carry-in, but never list a pair that belongs only to the surrounding grid.
List<ScheduleConflict> monthConflictSummary(
  List<ScheduleConflict> conflicts,
  CivilDate monthStart,
) {
  final nextMonth = monthStart.addDays(monthStart.daysInMonth);
  bool inMonth(EventOccurrence entry) => entry.item.intervals.any((part) {
    final start = entry.date.addDays(part.startDayOffset);
    final end = entry.date.addDays(part.endDayOffset);
    return start.compareTo(nextMonth) < 0 &&
        (end.compareTo(monthStart) > 0 ||
            (end == monthStart && part.endMinute > 0));
  });
  return conflicts
      .where((pair) => inMonth(pair.first) && inMonth(pair.second))
      .toList(growable: false);
}

class CalendarConflictButton extends StatelessWidget {
  const CalendarConflictButton({
    super.key,
    required this.conflicts,
    required this.onSelect,
  });

  final List<ScheduleConflict> conflicts;
  final ValueChanged<EventOccurrence> onSelect;

  @override
  Widget build(BuildContext context) {
    final label = _conflictCount(conflicts.length);
    return IconButton(
      tooltip: label,
      icon: Badge.count(
        count: conflicts.length,
        child: const Icon(Icons.warning_amber_rounded),
      ),
      onPressed: () async {
        final selected = await showModalBottomSheet<EventOccurrence>(
          context: context,
          showDragHandle: true,
          useSafeArea: true,
          isScrollControlled: true,
          builder: (sheet) => SafeArea(
            child: ListView.separated(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
              itemCount: conflicts.length + 1,
              separatorBuilder: (_, index) =>
                  index == 0 ? const SizedBox(height: 8) : const Divider(),
              itemBuilder: (context, index) => index == 0
                  ? Semantics(
                      header: true,
                      child: Text(
                        label,
                        style: Theme.of(sheet).textTheme.titleLarge,
                      ),
                    )
                  : _ConflictRow(
                      conflict: conflicts[index - 1],
                      onSelect: (entry) => Navigator.pop(sheet, entry),
                    ),
            ),
          ),
        );
        if (selected != null && context.mounted) onSelect(selected);
      },
    );
  }
}

class ConflictSummaryPanel extends StatelessWidget {
  const ConflictSummaryPanel({
    super.key,
    required this.conflicts,
    required this.onSelect,
  });

  final List<ScheduleConflict> conflicts;
  final ValueChanged<EventOccurrence> onSelect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Card(
      color: Color.alphaBlend(
        colors.error.withValues(alpha: .06),
        colors.surfaceContainerLow,
      ),
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        key: const PageStorageKey<String>('today-conflict-summary'),
        leading: Icon(Icons.warning_amber_rounded, color: colors.error),
        title: Text(
          _conflictCount(conflicts.length),
          style: theme.textTheme.titleSmall?.copyWith(
            color: colors.onSurface,
            fontWeight: FontWeight.w700,
          ),
        ),
        subtitle: Text(
          'View overlapping events',
          style: theme.textTheme.bodySmall?.copyWith(
            color: colors.onSurfaceVariant,
          ),
        ),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        children: [
          for (final conflict in conflicts)
            _ConflictRow(conflict: conflict, onSelect: onSelect),
        ],
      ),
    );
  }
}

class _ConflictRow extends StatelessWidget {
  const _ConflictRow({required this.conflict, required this.onSelect});

  final ScheduleConflict conflict;
  final ValueChanged<EventOccurrence> onSelect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final first = conflict.first;
    final second = conflict.second;
    final duration = conflict.overlapDuration;
    final localizations = MaterialLocalizations.of(context);
    String date(EventOccurrence event) =>
        localizations.formatShortMonthDay(event.date.toDateTime());
    final dates = first.date == second.date
        ? date(first)
        : '${date(first)} / ${date(second)}';
    final overlap = duration == null
        ? 'Check event times'
        : [
            if (duration.inHours > 0) '${duration.inHours}h',
            if (duration.inMinutes % 60 > 0) '${duration.inMinutes % 60}m',
            if (duration.inSeconds % 60 > 0) '${duration.inSeconds % 60}s',
            'overlap',
          ].join(' ');
    String actionLabel(EventOccurrence occurrence) {
      final title = 'Open ${occurrence.item.title}';
      if (first.item.title != second.item.title) return title;
      final category = scheduleItemContextLabel(occurrence.item);
      return '$title · $category · ${date(occurrence)}';
    }

    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$dates · $overlap',
            style: theme.textTheme.labelLarge?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '${first.item.title} overlaps with ${second.item.title}.',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurface,
            ),
          ),
          Wrap(
            spacing: 8,
            children: [
              for (final occurrence in [first, second])
                TextButton(
                  onPressed: () => onSelect(occurrence),
                  child: Text(actionLabel(occurrence)),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
