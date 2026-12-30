import '../domain/schedule.dart';
import '../domain/work_occurrence_coworkers.dart';
import 'csv_schedule_import.dart';

enum CoworkerRosterMatchStatus { matched, unmatched, ambiguous }

class CoworkerRosterMatch {
  const CoworkerRosterMatch({
    required this.assignment,
    required this.status,
    this.existingShift,
    this.updatedShift,
    this.occurrenceDate,
    this.updatedCoworkersForOccurrence = const [],
  });

  final CoworkerRosterAssignment assignment;
  final CoworkerRosterMatchStatus status;
  final ScheduleItem? existingShift;
  final CivilDate? occurrenceDate;
  final ScheduleItem? updatedShift;
  final List<String> updatedCoworkersForOccurrence;

  List<String> get updatedCoworkers =>
      updatedShift?.coworkers ?? updatedCoworkersForOccurrence;
}

/// Matches coworker rows to a saved timed work occurrence by date and code.
/// It never creates an event; ambiguous rows are intentionally left untouched.
class CoworkerRosterMatcher {
  const CoworkerRosterMatcher();

  CoworkerRosterMatch match(
    CoworkerRosterAssignment assignment,
    Iterable<ScheduleItem> savedItems, {
    Iterable<WorkOccurrenceCoworkers> occurrenceAssignments = const [],
  }) {
    final code = _normalizeCode(assignment.code);
    final candidates = savedItems
        .where((item) {
          if (item.kind != ScheduleKind.work ||
              item.workCategory == WorkCategory.dayOff ||
              item.workCategory == WorkCategory.restDay ||
              item.workCategory == WorkCategory.leave ||
              item.hasNoTime ||
              !_isOccurrence(item, assignment.date) ||
              _normalizeCode(item.code ?? '') != code) {
            return false;
          }
          final employer = assignment.employer;
          return employer == null ||
              item.employerName?.trim().toLowerCase() ==
                  employer.trim().toLowerCase();
        })
        .toList(growable: false);

    if (candidates.isEmpty) {
      return CoworkerRosterMatch(
        assignment: assignment,
        status: CoworkerRosterMatchStatus.unmatched,
      );
    }
    if (candidates.length != 1) {
      return CoworkerRosterMatch(
        assignment: assignment,
        status: CoworkerRosterMatchStatus.ambiguous,
      );
    }
    final existing = candidates.single;
    final names = <String>[];
    // Legacy names on recurring series are not tied to a specific date. A
    // one-off event has exactly one scheduled occurrence, so retaining its
    // existing names on that occurrence remains unambiguous.
    if (existing.recurrence == null) names.addAll(existing.coworkers);
    for (final linked in occurrenceAssignments) {
      if (linked.shiftItemId != existing.id ||
          linked.occurrenceDate != assignment.date) {
        continue;
      }
      if (linked.matchesCurrentScope && linked.belongsTo(existing)) {
        names.addAll(linked.coworkers);
      }
    }
    for (final name in assignment.coworkers) {
      if (!names.any((stored) => stored.toLowerCase() == name.toLowerCase())) {
        names.add(name);
      }
    }
    return CoworkerRosterMatch(
      assignment: assignment,
      status: CoworkerRosterMatchStatus.matched,
      existingShift: existing,
      occurrenceDate: assignment.date,
      updatedShift: null,
      updatedCoworkersForOccurrence: List.unmodifiable(names),
    );
  }

  bool _isOccurrence(ScheduleItem item, CivilDate date) {
    final recurrence = item.recurrence;
    if (recurrence == null) return date == item.startDate;
    return date.compareTo(item.startDate) >= 0 &&
        (recurrence.until == null || date.compareTo(recurrence.until!) <= 0) &&
        recurrence.weekdays.contains(date.weekday) &&
        !recurrence.exceptionDates.contains(date);
  }

  static String _normalizeCode(String code) =>
      code.trim().replaceAll(RegExp(r'\s+'), '').toUpperCase();
}
