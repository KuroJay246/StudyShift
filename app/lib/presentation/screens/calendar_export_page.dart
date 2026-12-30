import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/ics_schedule_export.dart';
import '../../domain/schedule.dart';
import '../../domain/schedule_engine.dart';
import '../../application/dependencies.dart';
import '../../platform/schedule_export_file_bridge.dart';
import '../design/studyshift_spacing.dart';
import '../widgets/roster_team.dart';

class CalendarExportPage extends ConsumerStatefulWidget {
  const CalendarExportPage({super.key});

  @override
  ConsumerState<CalendarExportPage> createState() => _CalendarExportPageState();
}

class _CalendarExportPageState extends ConsumerState<CalendarExportPage> {
  bool _working = false;
  bool _reviewing = false;

  Future<List<ScheduleItem>?> _itemsForExport() async {
    final db = ref.read(scheduleDatabaseProvider);
    final schedule = ref.read(scheduleRepositoryProvider);
    final coworkers = ref.read(workOccurrenceCoworkerRepositoryProvider);
    final (items, links) = await db.transaction(
      () async => (await schedule.getItems(), await coworkers.getAll()),
    );
    if (!mounted) return null;

    // The .ics encoder writes item-level names. Never turn one occurrence's
    // roster into a list of people shared across an entire recurring series.
    String key(String name) =>
        name.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
    final byId = {for (final item in items) item.id: item};
    final linked = <(String, String)>{};
    final excluded = <(String, String)>{};
    for (final link in links) {
      final item = byId[link.shiftItemId];
      if (item == null || item.coworkers.isEmpty) continue;
      final stale = !link.matchesCurrentScope || !link.belongsTo(item);
      if (!stale && link.associations.isEmpty) {
        continue;
      }
      final names = item.coworkers.map(key).toSet();
      final eligible =
          item.recurrence == null &&
          RosterTeam.forShift(
            item,
            link.occurrenceDate,
            link,
          ).assignments.isNotEmpty;
      for (final value
          in stale
              ? link.coworkers
              : link.associations.map((row) => row.name)) {
        final name = key(value);
        if (!names.contains(name)) continue;
        linked.add((item.id, name));
        if (!eligible) excluded.add((item.id, name));
      }
    }
    if (linked.isEmpty) return items;
    final canShare = linked.length > excluded.length;
    var include = false;
    setState(() => _reviewing = true);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          scrollable: true,
          title: const Text('Roster names'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Anyone with this file can read the names it contains. Other saved coworker names stay in the file.',
              ),
              if (excluded.isNotEmpty)
                const Padding(
                  padding: EdgeInsets.only(top: StudyShiftSpacing.x3),
                  child: Text(
                    'Names from changed or repeating roster links are excluded.',
                  ),
                ),
              if (canShare)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: include,
                  onChanged: (value) => update(() => include = value ?? false),
                  title: const Text('Include current roster names'),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Continue'),
            ),
          ],
        ),
      ),
    );
    if (!mounted) return null;
    setState(() => _reviewing = false);
    if (confirmed != true) return null;
    final omitted = include ? excluded : linked;
    return [
      for (final item in items)
        if (item.coworkers.isEmpty)
          item
        else
          item.copyWith(
            coworkers: [
              for (final name in item.coworkers)
                if (!omitted.contains((item.id, key(name)))) name,
            ],
          ),
    ];
  }

  Future<void> _export() async {
    setState(() => _working = true);
    try {
      final items = await _itemsForExport();
      if (items == null || !mounted) return;
      final now = DateTime.now();
      final bytes = const IcsScheduleExport(ScheduleEngine())
          .encode(items, now: now);
      final saved = await const ScheduleExportFileBridge().save(
        bytes,
        fileName:
            'shift-study-${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}.ics',
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              saved ? 'Calendar file saved.' : 'Calendar export cancelled.',
            ),
          ),
        );
      }
    } on FormatException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.message.toString())));
      }
    } on Object {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Calendar export could not be completed.'),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _working = false;
          _reviewing = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Export calendar')),
    body: ListView(
      padding: const EdgeInsets.fromLTRB(
        StudyShiftSpacing.pageMargin,
        StudyShiftSpacing.pageMargin,
        StudyShiftSpacing.pageMargin,
        StudyShiftSpacing.x8,
      ),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(StudyShiftSpacing.cardPadding),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.event_available_outlined,
                  size: 32,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(height: 16),
                Text(
                  'Export your schedule',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 8),
                const Text(
                  'Save your events as a calendar file you can use in another app.',
                ),
                const SizedBox(height: 8),
                const ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  childrenPadding: EdgeInsets.only(bottom: 8),
                  title: Text('What’s included'),
                  children: [
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        'One-time events, split-shift intervals and weekly events for the next 12 months. Saved time-zone rules are kept.',
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: _working ? null : _export,
          icon: _working && !_reviewing
              ? const SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.file_download_outlined),
          label: Text(_working ? 'Preparing calendar…' : 'Save .ics file'),
        ),
      ],
    ),
  );
}
