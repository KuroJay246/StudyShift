import 'package:flutter/material.dart';

import '../../domain/roster_association.dart';
import '../../domain/roster_service.dart';
import '../../domain/schedule.dart';
import '../../domain/schedule_engine.dart';
import '../../domain/work_occurrence_coworkers.dart';
import '../design/studyshift_spacing.dart';
import '../schedule_format.dart';

/// Read only the saved roster evidence. Never recompute a historical role
/// from a current directory entry or attach a contact by display name.
class RosterTeam {
  const RosterTeam._(this.names, this.assignments);

  final List<String> names;
  final List<RosterAssociation> assignments;

  static String _nameKey(String value) =>
      value.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

  /// Search remains item-based. Use visible roster names across that item's
  /// dated occurrences, excluding obsolete copies kept on the original item.
  static Iterable<String> searchNames(
    ScheduleItem shift,
    List<WorkOccurrenceCoworkers> links,
  ) sync* {
    final copied = <String>{};
    final corrected = WorkOccurrenceCoworkers.isCorrectedCell(shift);
    var hasDatedRecord = false;
    for (final link in links) {
      if (link.shiftItemId != shift.id) continue;
      hasDatedRecord = true;
      if (link.associations.isNotEmpty ||
          !link.matchesCurrentScope ||
          !link.belongsTo(shift)) {
        copied.addAll(link.coworkers.map(_nameKey));
      }
      final team = RosterTeam.forShift(shift, link.occurrenceDate, link);
      yield* team.names;
      for (final a in team.assignments) {
        yield a.name;
      }
    }
    if (corrected && hasDatedRecord) return;
    for (final name in shift.coworkers) {
      if (!copied.contains(_nameKey(name))) yield name;
    }
  }

  factory RosterTeam.forShift(
    ScheduleItem shift,
    CivilDate date,
    WorkOccurrenceCoworkers? link, {
    List<String> legacy = const [],
  }) {
    if (link == null ||
        link.shiftItemId != shift.id ||
        link.occurrenceDate != date) {
      return RosterTeam._(legacy, const []);
    }

    final evidence = link.associations;
    // The compatibility names include the assignment labels. Suppress those
    // copies even if an edit has made the source association stale. Distinct
    // assignments with the same printed name keep their own rows.
    final scoped =
        link.matchesCurrentScope &&
        link.belongsTo(shift) &&
        (evidence.isEmpty ||
            shift.kind == ScheduleKind.work &&
                !shift.hasNoTime &&
                shift.employerName?.trim() == link.employerName?.trim() &&
                shift.code?.trim().toUpperCase() ==
                    link.rosterCode.trim().toUpperCase() &&
                evidence.every(
                  (a) => a.zone.isNotEmpty && a.zone == shift.timeZoneId,
                ) &&
                const ScheduleEngine().expand([shift], date, date).isNotEmpty);
    final printed = {
      for (final a in evidence) _nameKey(a.name),
      if (!scoped)
        for (final name in link.coworkers) _nameKey(name),
    };
    final names = <String, String>{};
    for (final name in [
      if (!WorkOccurrenceCoworkers.isCorrectedCell(shift)) ...legacy,
      if (scoped) ...link.coworkers,
    ]) {
      final normalized = _nameKey(name);
      if (!printed.contains(normalized)) {
        names.putIfAbsent(normalized, () => name);
      }
    }
    return RosterTeam._(names.values.toList(), scoped ? evidence : const []);
  }

  bool get isEmpty => names.isEmpty && assignments.isEmpty;
  String get summary {
    if (assignments.isEmpty) {
      return '${names.length} ${names.length == 1 ? 'coworker' : 'coworkers'}';
    }
    final rows = assignments.length + names.length;
    return '$rows roster ${rows == 1 ? 'entry' : 'entries'}';
  }
}

class RosterAssignmentRow extends StatelessWidget {
  const RosterAssignmentRow(
    this.assignment, {
    super.key,
    required this.use24Hour,
    this.showName = true,
  });

  final RosterAssociation assignment;
  final bool use24Hour;
  final bool showName;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: StudyShiftSpacing.x2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: StudyShiftSpacing.x1,
        children: [
          if (showName) Text(assignment.name, style: text.titleMedium),
          for (final interval in assignment.intervals)
            Text(
              formatInterval(interval, use24Hour: use24Hour),
              style: text.bodyMedium,
            ),
          Text(assignment.description, style: text.bodyMedium),
        ],
      ),
    );
  }
}

typedef RosterWorkerGroups = Map<String, List<RosterAssociation>>;

/// Keep separate people with the same printed name. Count each identity once
/// within a group even if it has multiple duties. Never infer old codes from
/// the current directory or count an operator as a line worker.
class RosterGroups {
  RosterGroups(RosterTeam team, String code) : saved = team.names {
    for (final link in team.assignments) {
      final service = rosterServiceLabel(link.role);
      final workers = switch (link.decision) {
        CrewDecision.separateCrew => separate,
        _ when service != null => services.putIfAbsent(service, () => {}),
        _ when link.isDirectFor(code) => crew,
        _ => possible,
      };
      (workers[link.workerKey] ??= []).add(link);
    }
    for (final key in crew.keys) {
      final other = possible.remove(key);
      if (other != null) crew[key]!.addAll(other);
    }
  }

  final List<String> saved;
  final RosterWorkerGroups crew = {}, possible = {}, separate = {};
  final services = <String, RosterWorkerGroups>{};

  String get summary {
    final people = saved.length + crew.length;
    final operators = services.values.expand((g) => g.keys).toSet().length;
    return [
      if (people > 0) '$people ${people == 1 ? 'coworker' : 'coworkers'}',
      if (possible.isNotEmpty) '${possible.length} possible',
      if (operators > 0) '$operators in services',
      if (separate.isNotEmpty) '${separate.length} separate',
    ].join(' · ');
  }
}

class RosterTeamDialog extends StatefulWidget {
  const RosterTeamDialog({
    super.key,
    required this.groups,
    required this.shiftLabel,
    required this.use24Hour,
    this.supervisorLabel,
    this.onCrewDecision,
  });

  final RosterGroups groups;
  final String shiftLabel;
  final bool use24Hour;
  final String? Function(String name)? supervisorLabel;
  final Future<void> Function(RosterAssociation, CrewDecision)? onCrewDecision;

  @override
  State<RosterTeamDialog> createState() => _RosterTeamDialogState();
}

class _RosterTeamDialogState extends State<RosterTeamDialog> {
  bool _saving = false;
  RosterAssociation? _failed;

  Future<void> _save(RosterAssociation link, CrewDecision decision) async {
    final save = widget.onCrewDecision;
    if (_saving || save == null) return;
    setState(() {
      _saving = true;
      _failed = null;
    });
    try {
      await save(link, decision);
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.pop(context);
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _failed = link;
        });
      }
    }
  }

  Widget _evidence(RosterAssociation link, {bool showName = false}) {
    final confirmed = link.decision == CrewDecision.workedTogether;
    final separate = link.decision == CrewDecision.separateCrew;
    Widget choice(String label, CrewDecision value) => TextButton(
      onPressed: _saving ? null : () => _save(link, value),
      child: Text(label),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (showName)
          Text(
            '${link.name} (${link.code})${confirmed ? " · Confirmed by you" : ""}',
            style: Theme.of(context).textTheme.titleSmall,
          ),
        for (final interval in link.intervals)
          Text(
            formatInterval(interval, use24Hour: widget.use24Hour),
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        if (widget.onCrewDecision != null) ...[
          if (_failed == link)
            Text(
              'Could not save. Reopen this shift to check the latest roster.',
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          Wrap(
            children: [
              if (!confirmed)
                choice('Worked together', CrewDecision.workedTogether),
              if (!separate) choice('Separate crew', CrewDecision.separateCrew),
              if (confirmed || separate)
                choice('Clear decision', CrewDecision.unreviewed),
            ],
          ),
        ],
      ],
    );
  }

  String _codes(List<RosterAssociation> links) =>
      links.map((link) => link.code).toSet().join(' / ');

  Widget _person(List<RosterAssociation> links) {
    final name = links.first.name;
    final initials = name
        .trim()
        .split(RegExp(r'\s+'))
        .take(2)
        .map((part) => part.characters.first)
        .join()
        .toUpperCase();
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      title: Row(
        children: [
          if (MediaQuery.textScalerOf(context).scale(16) <= 21) ...[
            ExcludeSemantics(
              child: CircleAvatar(
                radius: 16,
                child: Text(
                  initials,
                  style: Theme.of(context).textTheme.labelMedium,
                ),
              ),
            ),
            const SizedBox(width: StudyShiftSpacing.x2),
          ],
          Expanded(
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: StudyShiftSpacing.x2,
              children: [
                Text(name),
                Text(
                  _codes(links),
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      subtitle: links.any((l) => l.decision == CrewDecision.workedTogether)
          ? const Text('Confirmed by you')
          : null,
      children: [
        for (final link in links) _evidence(link, showName: links.length > 1),
      ],
    );
  }

  final _expandedServices = <String>{};

  Widget _service(String label, RosterWorkerGroups workers) {
    final names = [
      for (final links in workers.values)
        '${links.first.name} (${_codes(links)})'
            "${links.any((l) => l.decision == CrewDecision.workedTogether) ? ' · Confirmed by you' : ''}",
    ];
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      title: Text(label),
      subtitle: _expandedServices.contains(label)
          ? null
          : Text(names.join(' / ')),
      onExpansionChanged: (open) => setState(() {
        if (open) {
          _expandedServices.add(label);
        } else {
          _expandedServices.remove(label);
        }
      }),
      children: [
        for (final links in workers.values)
          for (final link in links) _evidence(link, showName: true),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final group = widget.groups;
    final text = Theme.of(context).textTheme;
    return AlertDialog(
      scrollable: true,
      insetPadding: const EdgeInsets.all(StudyShiftSpacing.x4),
      title: const Text('Coworkers'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.shiftLabel, style: text.bodyMedium),
            const SizedBox(height: StudyShiftSpacing.x3),
            for (final links in group.crew.values) _person(links),
            for (final name in group.saved)
              Padding(
                padding: const EdgeInsets.symmetric(
                  vertical: StudyShiftSpacing.x2,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name),
                    if (widget.supervisorLabel?.call(name) case final role?)
                      Row(
                        children: [
                          const Icon(Icons.star_rounded, size: 16),
                          const SizedBox(width: StudyShiftSpacing.x1),
                          Flexible(child: Text(role)),
                        ],
                      ),
                  ],
                ),
              ),
            if (group.possible.isNotEmpty) ...[
              Text('Possible matches', style: text.titleSmall),
              for (final links in group.possible.values) _person(links),
            ],
            if (group.services.isNotEmpty) ...[
              const Divider(),
              Text('Services', style: text.titleMedium),
              for (final entry in group.services.entries)
                _service(entry.key, entry.value),
            ],
            if (group.separate.isNotEmpty)
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: const Text('Separate crews'),
                children: [
                  for (final links in group.separate.values)
                    for (final link in links) _evidence(link, showName: true),
                ],
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    );
  }
}
