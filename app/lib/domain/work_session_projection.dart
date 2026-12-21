import 'schedule.dart';
import 'work_overtime.dart';
import 'work_session.dart';

/// A read-only calculation of rostered, actually worked and explicitly logged
/// overtime for one occurrence. Actual time is evidence only; it never changes
/// the roster or creates an overtime adjustment.
class WorkOccurrenceHoursProjection {
  const WorkOccurrenceHoursProjection({
    required this.scheduledMinutes,
    required this.actualMinutes,
    required this.hasActualEvidence,
    required this.explicitOvertimeMinutes,
    required this.overtimeSummary,
  });

  final int scheduledMinutes;
  final int actualMinutes;
  final bool hasActualEvidence;
  final int explicitOvertimeMinutes;
  final WorkHoursSummary overtimeSummary;

  factory WorkOccurrenceHoursProjection.calculate({
    required ScheduleItem item,
    required CivilDate occurrenceDate,
    required Iterable<WorkSession> sessions,
    required int scheduledMinutes,
    required int explicitOvertimeMinutes,
    required DateTime now,
    int? standardDayMinutes,
  }) {
    if (scheduledMinutes < 0 || explicitOvertimeMinutes < 0) {
      throw ArgumentError('Projected work durations cannot be negative.');
    }
    final actual = actualMinutesForOccurrence(
      item: item,
      occurrenceDate: occurrenceDate,
      sessions: sessions,
      now: now,
    );
    return WorkOccurrenceHoursProjection(
      scheduledMinutes: scheduledMinutes,
      actualMinutes: actual ?? 0,
      hasActualEvidence: actual != null,
      explicitOvertimeMinutes: explicitOvertimeMinutes,
      overtimeSummary: WorkHoursSummary.fromMinutes(
        scheduledMinutes: scheduledMinutes,
        overtimeMinutes: explicitOvertimeMinutes,
        standardDayMinutes: standardDayMinutes,
      ),
    );
  }

  /// Returns session time when present. Older records can fall back to their
  /// persisted actual intervals. Planned intervals are never reported as actual.
  static int? actualMinutesForOccurrence({
    required ScheduleItem item,
    required CivilDate occurrenceDate,
    required Iterable<WorkSession> sessions,
    required DateTime now,
  }) {
    final matching = sessions
        .where(
          (session) =>
              session.scheduleItemId == item.id &&
              session.occurrenceDate == occurrenceDate,
        )
        .toList(growable: false);
    if (matching.isNotEmpty) {
      return matching.fold<int>(
        0,
        (total, session) =>
            total + session.workedDurationAt(now.toUtc()).inMinutes,
      );
    }
    // Legacy actual intervals belong to the original, non-recurring record.
    // Reusing them for a later recurring occurrence would invent actual time.
    if (item.recurrence == null &&
        item.startDate == occurrenceDate &&
        item.actualIntervals != null) {
      return WorkHoursSummary.sumIntervalMinutes(item.actualIntervals!);
    }
    return null;
  }
}

/// Separate aggregate for real tracked intervals in a period. Sessions linked
/// to schedule occurrences and unlinked sessions are reported independently.
class WorkSessionPeriodProjection {
  const WorkSessionPeriodProjection({
    required this.linkedActualMinutes,
    required this.unscheduledActualMinutes,
    required this.linkedSessionCount,
    required this.unscheduledSessionCount,
  });

  final int linkedActualMinutes;
  final int unscheduledActualMinutes;
  final int linkedSessionCount;
  final int unscheduledSessionCount;

  int get totalActualMinutes => linkedActualMinutes + unscheduledActualMinutes;

  factory WorkSessionPeriodProjection.calculate({
    required Iterable<WorkSession> sessions,
    required CivilDate fromDate,
    required CivilDate throughDate,
    required DateTime now,
  }) {
    if (!fromDate.isValid ||
        !throughDate.isValid ||
        throughDate.compareTo(fromDate) < 0) {
      throw ArgumentError('Work-session projection dates are invalid.');
    }
    var linkedMinutes = 0;
    var unscheduledMinutes = 0;
    var linkedCount = 0;
    var unscheduledCount = 0;
    for (final session in sessions) {
      if (session.occurrenceDate.compareTo(fromDate) < 0 ||
          session.occurrenceDate.compareTo(throughDate) > 0) {
        continue;
      }
      final minutes = session.workedDurationAt(now.toUtc()).inMinutes;
      if (session.scheduleItemId == null) {
        unscheduledMinutes += minutes;
        unscheduledCount++;
      } else {
        linkedMinutes += minutes;
        linkedCount++;
      }
    }
    return WorkSessionPeriodProjection(
      linkedActualMinutes: linkedMinutes,
      unscheduledActualMinutes: unscheduledMinutes,
      linkedSessionCount: linkedCount,
      unscheduledSessionCount: unscheduledCount,
    );
  }
}
