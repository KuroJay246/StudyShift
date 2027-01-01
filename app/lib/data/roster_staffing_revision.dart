import '../domain/schedule.dart';
import 'roster_grid_selection_resolver.dart';

typedef StaffDay = ({String personId, CivilDate date});
typedef StaffingGroup = ({CivilDate date, String code});
typedef StaffingReading = ({String code, bool staffed});
typedef StaffingChange = ({StaffingReading before, StaffingReading after});
typedef StaffingCount = ({int before, int after});

/// Only pass confirmed cross-document person IDs, never display names or
/// row positions. Resolve codes using each document's own reviewed legend.
/// Return false for an explicit non-working status, null for an unknown code.
class RosterStaffingSnapshot {
  const RosterStaffingSnapshot({
    required this.employer,
    required this.department,
    required this.rows,
    required this.isStaffed,
  });

  final String employer, department;
  final Map<String, List<RosterGridSelectionCell>> rows;
  final bool? Function(CivilDate date, String code) isStaffed;

  Map<StaffDay, StaffingReading?> _readings() {
    final result = <StaffDay, StaffingReading?>{};
    for (final entry in rows.entries) {
      if (entry.key.trim().isEmpty || entry.key != entry.key.trim()) {
        throw const FormatException(
          'Confirm staff identities before comparison.',
        );
      }
      for (final cell in entry.value) {
        final date = CivilDate.fromDateTime(cell.date);
        final key = (personId: entry.key, date: date);
        final code = cell.rawCode.trim();
        final staffed =
            canAutomaticallyResolveRosterCodeCell(cell) &&
                code.isNotEmpty &&
                !isExplicitNoScheduleItemMeaning(cell.visualMeaning)
            ? isStaffed(date, code)
            : null;
        final reading = staffed == null ? null : (code: code, staffed: staffed);
        // Repeated page rows count once. Contradictions stay unresolved
        // even when another copy later repeats one of the alternatives.
        result.update(
          key,
          (old) => old == reading ? old : null,
          ifAbsent: () => reading,
        );
      }
    }
    return result;
  }
}

/// Counts are for comparable staff-days only. Missing rows or unreadable
/// values never imply a departure, cancellation or staffing loss.
class RosterStaffingRevision {
  RosterStaffingRevision._(this.changes, this.counts, this.unresolved);

  final Map<StaffDay, StaffingChange> changes;
  final Map<StaffingGroup, StaffingCount> counts;
  final Set<StaffDay> unresolved;
}

RosterStaffingRevision compareRosterStaffing({
  required RosterStaffingSnapshot previous,
  required RosterStaffingSnapshot revised,
}) {
  if (previous.employer.trim().isEmpty ||
      previous.employer != revised.employer ||
      previous.department != revised.department) {
    throw const FormatException(
      'Choose rosters for the same employer and department.',
    );
  }
  final old = previous._readings();
  final next = revised._readings();
  final changes = <StaffDay, StaffingChange>{};
  final counts = <StaffingGroup, StaffingCount>{};
  final unresolved = <StaffDay>{};
  for (final key in {...old.keys, ...next.keys}) {
    final before = old[key];
    final after = next[key];
    if (before == null || after == null) {
      unresolved.add(key);
      continue;
    }
    if (before != after) changes[key] = (before: before, after: after);
    for (final code in {
      if (before.staffed) before.code,
      if (after.staffed) after.code,
    }) {
      final group = (date: key.date, code: code);
      final count = counts[group] ?? (before: 0, after: 0);
      counts[group] = (
        before: count.before + (before.staffed && before.code == code ? 1 : 0),
        after: count.after + (after.staffed && after.code == code ? 1 : 0),
      );
    }
  }
  return RosterStaffingRevision._(
    Map.unmodifiable(changes),
    Map.unmodifiable(counts),
    Set.unmodifiable(unresolved),
  );
}
