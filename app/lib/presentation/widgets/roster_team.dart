import 'package:flutter/material.dart';

import '../../domain/roster_association.dart';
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
  });

  final RosterAssociation assignment;
  final bool use24Hour;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: StudyShiftSpacing.x2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: StudyShiftSpacing.x1,
        children: [
          Text(assignment.name, style: text.titleMedium),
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
