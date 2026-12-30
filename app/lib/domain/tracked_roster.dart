import 'schedule.dart';
import 'schedule_engine.dart';
import 'work_session.dart';

enum RosterSpanKind {
  planned,
  gap,
  upcoming,
  inside,
  outside,
  pause,
  untracked,
}

typedef RosterSpan = ({DateTime start, DateTime end, RosterSpanKind kind});

/// A partition of actual work. No elapsed time is inferred between sessions.
/// Both inputs have ordered, disjoint blocks. Resolve wall times before
/// intersecting them with UTC tracking instants, including overnight shifts.
class TrackedRoster {
  const TrackedRoster._(
    this.worked,
    this.remaining,
    this._outside,
    this.runningSpan, {
    required this.planned,
    required this.actual,
    required this.asOf,
    required this.live,
    required this.paused,
  });

  // Keep boundaries from this partition for the hours timeline. These rows
  // include non-working gaps and are never an input to credit calculations.
  final List<RosterSpan> planned, actual;
  final DateTime asOf;
  final bool live, paused;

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
    final plan = <RosterSpan>[];
    final work = <RosterSpan>[];
    void span(
      List<RosterSpan> layer,
      DateTime start,
      DateTime end,
      RosterSpanKind kind,
    ) {
      if (end.isAfter(start)) {
        layer.add((start: start.toUtc(), end: end.toUtc(), kind: kind));
      }
    }

    var remaining = Duration.zero;
    for (final part in roster.intervals) {
      if (plan.isNotEmpty) {
        span(plan, plan.last.end, part.start, RosterSpanKind.gap);
      }
      if (part.end.isAfter(now)) {
        final boundary = part.start.isAfter(now) ? part.start : now;
        remaining += part.end.difference(boundary);
        if (!session.isCompleted) {
          span(plan, part.start, boundary, RosterSpanKind.planned);
          span(plan, boundary, part.end, RosterSpanKind.upcoming);
          continue;
        }
      }
      span(plan, part.start, part.end, RosterSpanKind.planned);
    }
    final outside = <int>[];
    DateTime? lastEnd;
    void add(DateTime start, DateTime end) {
      if (!end.isAfter(start)) return;
      span(work, start, end, RosterSpanKind.outside);
      final micros = end.difference(start).inMicroseconds;
      if (lastEnd == start) {
        outside.last += micros;
      } else {
        outside.add(micros);
      }
      lastEnd = end;
    }

    DateTime? previousEnd;
    for (final actual in session.intervals) {
      if (previousEnd != null) {
        span(work, previousEnd, actual.startedAt, RosterSpanKind.pause);
      }
      var cursor = actual.startedAt;
      final end = actual.endedAt ?? now.toUtc();
      if (end.isBefore(cursor)) return null;
      for (final planned in roster.intervals) {
        if (!planned.end.isAfter(cursor)) continue;
        if (!planned.start.isBefore(end)) break;
        add(cursor, planned.start);
        span(
          work,
          cursor.isAfter(planned.start) ? cursor : planned.start,
          end.isBefore(planned.end) ? end : planned.end,
          RosterSpanKind.inside,
        );
        cursor = planned.end;
        if (!cursor.isBefore(end)) break;
      }
      add(cursor, end);
      previousEnd = end;
    }
    final cutoff = session.completedAt ?? now.toUtc();
    if (previousEnd != null && cutoff.isAfter(previousEnd)) {
      final paused =
          session.isPaused ||
          session.intervals.last.endReason ==
              WorkSessionIntervalEndReason.pause;
      span(
        work,
        previousEnd,
        cutoff,
        paused ? RosterSpanKind.pause : RosterSpanKind.untracked,
      );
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
      planned: List.unmodifiable(plan),
      actual: List.unmodifiable(work),
      asOf: cutoff,
      live: !session.isCompleted,
      paused: session.isPaused,
    );
  }
}
