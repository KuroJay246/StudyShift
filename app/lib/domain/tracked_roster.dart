import 'schedule.dart';
import 'schedule_engine.dart';
import 'work_session.dart';

/// A partition of actual work. No elapsed time is inferred between sessions.
/// Both inputs have ordered, disjoint blocks. Resolve wall times before
/// intersecting them with UTC tracking instants, including overnight shifts.
class TrackedRoster {
  const TrackedRoster._(
    this.worked,
    this.remaining,
    this._outside,
    this.runningSpan,
  );

  // Use the same cutoff as the worked duration for live overlap checks.
  final (int, int)? runningSpan;
  final int worked;
  final int remaining;
  final List<int> _outside;
  int get outside =>
      Duration(microseconds: _outside.fold<int>(0, (a, b) => a + b)).inMinutes;
  int get inside => worked - outside;
  List<int> get blocks => [
    for (final micros in _outside) Duration(microseconds: micros).inMinutes,
  ];

  static TrackedRoster? resolve(
    EventOccurrence occurrence,
    WorkSession session,
    DateTime now,
  ) {
    final item = occurrence.item;
    if (item.workCategory != WorkCategory.shift ||
        session.category != WorkCategory.shift ||
        session.scheduleItemId != item.id ||
        session.occurrenceDate != occurrence.date ||
        (session.timeZoneId != null && session.timeZoneId != item.timeZoneId)) {
      return null;
    }
    final roster = const ScheduleEngine().resolveOccurrence(occurrence);
    if (roster.issues.isNotEmpty || roster.intervals.isEmpty) return null;
    var remaining = Duration.zero;
    for (final part in roster.intervals) {
      if (part.end.isAfter(now)) {
        remaining += part.end.difference(
          part.start.isAfter(now) ? part.start : now,
        );
      }
    }
    final outside = <int>[];
    DateTime? lastEnd;
    void add(DateTime start, DateTime end) {
      if (!end.isAfter(start)) return;
      final micros = end.difference(start).inMicroseconds;
      if (lastEnd == start) {
        outside.last += micros;
      } else {
        outside.add(micros);
      }
      lastEnd = end;
    }

    for (final actual in session.intervals) {
      var cursor = actual.startedAt;
      final end = actual.endedAt ?? now.toUtc();
      if (end.isBefore(cursor)) return null;
      for (final planned in roster.intervals) {
        if (!planned.end.isAfter(cursor)) continue;
        if (!planned.start.isBefore(end)) break;
        add(cursor, planned.start);
        cursor = planned.end;
        if (!cursor.isBefore(end)) break;
      }
      add(cursor, end);
    }
    return TrackedRoster._(
      session.workedDurationAt(now).inMinutes,
      remaining.inMinutes,
      outside,
      session.intervals.last.endedAt == null &&
              now.isAfter(session.intervals.last.startedAt)
          ? (
              session.intervals.last.startedAt.microsecondsSinceEpoch,
              now.microsecondsSinceEpoch,
            )
          : null,
    );
  }
}
