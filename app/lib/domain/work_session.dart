import 'schedule.dart';

enum WorkSessionIntervalEndReason { pause, finish }

/// One actual period of work. ScheduleItem intervals remain the roster plan;
/// these timestamps record what happened on the day.
class WorkSessionInterval {
  const WorkSessionInterval({
    required this.startedAt,
    this.endedAt,
    this.endReason,
  });

  final DateTime startedAt;
  final DateTime? endedAt;
  /// Null on older saved sessions, where pause and finish can be ambiguous.
  final WorkSessionIntervalEndReason? endReason;

  Duration durationAt(DateTime now) {
    final end = endedAt ?? now.toUtc();
    return end.isBefore(startedAt) ? Duration.zero : end.difference(startedAt);
  }

  WorkSessionInterval copyWith({
    DateTime? startedAt,
    Object? endedAt = _unchanged,
    Object? endReason = _unchanged,
  }) => WorkSessionInterval(
    startedAt: startedAt ?? this.startedAt,
    endedAt: identical(endedAt, _unchanged)
        ? this.endedAt
        : endedAt as DateTime?,
    endReason: identical(endReason, _unchanged)
        ? this.endReason
        : endReason as WorkSessionIntervalEndReason?,
  );

  @override
  bool operator ==(Object other) =>
      other is WorkSessionInterval &&
      other.startedAt == startedAt &&
      other.endedAt == endedAt &&
      other.endReason == endReason;

  @override
  int get hashCode => Object.hash(startedAt, endedAt, endReason);
}

const Object _unchanged = Object();

/// Actual work for one scheduled occurrence or an unscheduled work period.
/// A null scheduleItemId identifies work that was not on the roster.
class WorkSession {
  WorkSession({
    required this.id,
    required this.occurrenceDate,
    required this.title,
    required this.category,
    required List<WorkSessionInterval> intervals,
    this.scheduleItemId,
    this.employerName,
    this.code,
    this.timeZoneId,
    this.supervisorName,
    List<String> coworkers = const [],
    this.completedAt,
  }) : intervals = List.unmodifiable(intervals),
       coworkers = List.unmodifiable(_cleanNames(coworkers)) {
    if (id.trim().isEmpty || title.trim().isEmpty || !occurrenceDate.isValid) {
      throw ArgumentError('A work session needs an identity, title and date.');
    }
    if (scheduleItemId != null && scheduleItemId!.trim().isEmpty) {
      throw ArgumentError.value(scheduleItemId, 'scheduleItemId');
    }
    if (this.intervals.isEmpty || this.intervals.length > 100) {
      throw ArgumentError.value(intervals, 'intervals');
    }
    DateTime? previousEnd;
    var openCount = 0;
    for (var index = 0; index < this.intervals.length; index++) {
      final interval = this.intervals[index];
      if (!interval.startedAt.isUtc ||
          (interval.endedAt == null && interval.endReason != null) ||
          (interval.endedAt != null && !interval.endedAt!.isUtc) ||
          (interval.endedAt != null &&
              interval.endedAt!.isBefore(interval.startedAt)) ||
          (previousEnd != null && interval.startedAt.isBefore(previousEnd))) {
        throw ArgumentError(
          'Work session intervals must be ordered UTC times.',
        );
      }
      if (interval.endReason == WorkSessionIntervalEndReason.finish &&
          (index != this.intervals.length - 1 ||
              completedAt == null ||
              completedAt != interval.endedAt)) {
        throw ArgumentError(
          'Only the final completed work interval can end by finish.',
        );
      }
      if (interval.endedAt == null) {
        openCount++;
        if (index != this.intervals.length - 1) {
          throw ArgumentError('Only the final work interval can be active.');
        }
      } else {
        previousEnd = interval.endedAt;
      }
    }
    if (openCount > 1 || (completedAt != null && openCount != 0)) {
      throw ArgumentError(
        'Completed work sessions cannot have an open interval.',
      );
    }
    if (completedAt != null &&
        (!completedAt!.isUtc ||
            completedAt!.isBefore(this.intervals.last.endedAt!))) {
      throw ArgumentError.value(completedAt, 'completedAt');
    }
    for (final value in [employerName, code, timeZoneId, supervisorName]) {
      if (value != null && value.trim().isEmpty) {
        throw ArgumentError('Optional work session values cannot be blank.');
      }
    }
  }

  final String id;
  final String? scheduleItemId;
  final CivilDate occurrenceDate;
  final String title;
  final WorkCategory category;
  final String? employerName;
  final String? code;
  final String? timeZoneId;
  final String? supervisorName;
  final List<String> coworkers;
  final List<WorkSessionInterval> intervals;
  final DateTime? completedAt;

  bool get isCompleted => completedAt != null;
  bool get isActive => !isCompleted && intervals.last.endedAt == null;
  // A resumed session already has recorded work. Undoing its initial start
  // would also erase every completed interval.
  bool get canUndoScheduledStart =>
      scheduleItemId != null && isActive && intervals.length == 1;
  bool get isPaused => !isCompleted && intervals.last.endedAt != null;
  DateTime get startedAt => intervals.first.startedAt;

  Duration workedDurationAt(DateTime now) => intervals.fold(
    Duration.zero,
    (total, interval) => total + interval.durationAt(now),
  );

  WorkSession copyWith({
    Object? scheduleItemId = _unchanged,
    CivilDate? occurrenceDate,
    String? title,
    WorkCategory? category,
    Object? employerName = _unchanged,
    Object? code = _unchanged,
    Object? timeZoneId = _unchanged,
    Object? supervisorName = _unchanged,
    List<String>? coworkers,
    List<WorkSessionInterval>? intervals,
    Object? completedAt = _unchanged,
  }) => WorkSession(
    id: id,
    scheduleItemId: identical(scheduleItemId, _unchanged)
        ? this.scheduleItemId
        : scheduleItemId as String?,
    occurrenceDate: occurrenceDate ?? this.occurrenceDate,
    title: title ?? this.title,
    category: category ?? this.category,
    employerName: identical(employerName, _unchanged)
        ? this.employerName
        : employerName as String?,
    code: identical(code, _unchanged) ? this.code : code as String?,
    timeZoneId: identical(timeZoneId, _unchanged)
        ? this.timeZoneId
        : timeZoneId as String?,
    supervisorName: identical(supervisorName, _unchanged)
        ? this.supervisorName
        : supervisorName as String?,
    coworkers: coworkers ?? this.coworkers,
    intervals: intervals ?? this.intervals,
    completedAt: identical(completedAt, _unchanged)
        ? this.completedAt
        : completedAt as DateTime?,
  );

  static List<String> _cleanNames(List<String> values) {
    final seen = <String>{};
    return values
        .map((value) => value.trim())
        .where((value) => value.isNotEmpty && seen.add(value.toLowerCase()))
        .toList(growable: false);
  }

  @override
  bool operator ==(Object other) =>
      other is WorkSession &&
      other.id == id &&
      other.scheduleItemId == scheduleItemId &&
      other.occurrenceDate == occurrenceDate &&
      other.title == title &&
      other.category == category &&
      other.employerName == employerName &&
      other.code == code &&
      other.timeZoneId == timeZoneId &&
      other.supervisorName == supervisorName &&
      _listEquals(other.coworkers, coworkers) &&
      _listEquals(other.intervals, intervals) &&
      other.completedAt == completedAt;

  @override
  int get hashCode => Object.hash(
    id,
    scheduleItemId,
    occurrenceDate,
    title,
    category,
    employerName,
    code,
    timeZoneId,
    supervisorName,
    Object.hashAll(coworkers),
    Object.hashAll(intervals),
    completedAt,
  );

  static bool _listEquals<T>(List<T> left, List<T> right) {
    if (left.length != right.length) return false;
    for (var index = 0; index < left.length; index++) {
      if (left[index] != right[index]) return false;
    }
    return true;
  }
}
