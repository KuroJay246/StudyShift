import '../domain/schedule.dart';

class ObservedWorkCodePattern {
  const ObservedWorkCodePattern({required this.intervals, required this.dates});

  final List<EventInterval> intervals;
  final List<CivilDate> dates;
}

/// A saved time window that cannot be reliably attributed to a complete
/// pattern because multiple work rows share the same employer, code and date.
class UnclassifiedWorkCodeWindow {
  const UnclassifiedWorkCodeWindow({
    required this.date,
    required this.interval,
    this.employerName,
  });

  final CivilDate date;
  final EventInterval interval;
  final String? employerName;
}

/// A normalized interval used only by the Work Directory presentation.
/// Offsets are measured from the roster occurrence's local date origin.
class PatternIntervalView {
  PatternIntervalView({
    required this.startOffsetMinutes,
    required this.endOffsetMinutes,
  }) {
    if (startOffsetMinutes < 0 || endOffsetMinutes <= startOffsetMinutes) {
      throw ArgumentError('Invalid normalized pattern interval.');
    }
  }

  final int startOffsetMinutes;
  final int endOffsetMinutes;

  int get durationMinutes => endOffsetMinutes - startOffsetMinutes;
}

/// Immutable display model for one complete observed roster pattern.
/// This is derived from existing occurrence intervals and dates; it is not
/// persisted as a separate record.
class ObservedPatternView {
  ObservedPatternView({
    required List<PatternIntervalView> intervals,
    required Set<String> observedDateKeys,
  }) : intervals = List.unmodifiable(
         [...intervals]..sort(
           (a, b) => a.startOffsetMinutes.compareTo(b.startOffsetMinutes),
         ),
       ),
       observedDateKeys = Set.unmodifiable(observedDateKeys) {
    if (this.intervals.isEmpty) {
      throw ArgumentError('An observed pattern requires an interval.');
    }
    for (var index = 1; index < this.intervals.length; index++) {
      if (this.intervals[index].startOffsetMinutes <
          this.intervals[index - 1].endOffsetMinutes) {
        throw ArgumentError('Overlapping blocks require review.');
      }
    }
  }

  factory ObservedPatternView.fromPattern(ObservedWorkCodePattern pattern) =>
      ObservedPatternView(
        intervals: [
          for (final interval in pattern.intervals)
            PatternIntervalView(
              startOffsetMinutes:
                  interval.startDayOffset * 1440 + interval.startMinute,
              endOffsetMinutes:
                  interval.endDayOffset * 1440 + interval.endMinute,
            ),
        ],
        observedDateKeys: {for (final date in pattern.dates) date.toString()},
      );

  final List<PatternIntervalView> intervals;
  final Set<String> observedDateKeys;

  int get scheduledMinutes =>
      intervals.fold(0, (sum, interval) => sum + interval.durationMinutes);

  bool get isSplit => intervals.length > 1;

  bool get crossesMidnight => intervals.any(
    (interval) =>
        interval.startOffsetMinutes >= 1440 || interval.endOffsetMinutes > 1440,
  );

  bool get endsAtNextDayBoundary =>
      intervals.any((interval) => interval.endOffsetMinutes == 1440);

  String get patternLabel => switch ((isSplit, crossesMidnight)) {
    (true, true) => 'Split overnight shift',
    (true, false) => 'Split shift',
    (false, true) => 'Overnight shift',
    (false, false) => 'Continuous shift',
  };

  String get intervalSignature => intervals
      .map(
        (interval) =>
            '${interval.startOffsetMinutes}-${interval.endOffsetMinutes}',
      )
      .join('|');
}

class ObservedWorkCodeReference {
  const ObservedWorkCodeReference({
    required this.employerName,
    required this.code,
    required this.assignmentDetails,
    this.assignmentDates = const {},
    required this.patterns,
    required this.rosterDates,
    required this.unclassifiedWindows,
  });

  final String? employerName;
  final String code;
  final List<String> assignmentDetails;
  final Map<String, List<CivilDate>> assignmentDates;
  final List<ObservedWorkCodePattern> patterns;
  final List<CivilDate> rosterDates;
  final List<UnclassifiedWorkCodeWindow> unclassifiedWindows;
}

/// Groups observations by employer and code. A saved row with multiple
/// intervals is a supported grouped pattern; separate rows on the same date
/// remain unclassified because their relationship cannot be inferred from code
/// and time alone.
List<ObservedWorkCodeReference> observedWorkCodeReferences(
  Iterable<ScheduleItem> items,
) {
  final byEmployerAndCode = <String, _MutableCodeReference>{};
  for (final item in items) {
    if (item.kind != ScheduleKind.work) continue;
    final code = item.code?.trim() ?? '';
    if (code.isEmpty) continue;
    final employerName = item.employerName?.trim() ?? '';
    final key = '${employerName.toLowerCase()}\u0000${code.toLowerCase()}';
    final reference = byEmployerAndCode.putIfAbsent(
      key,
      () => _MutableCodeReference(employerName, code),
    );
    final details = item.codeMeaning?.trim() ?? '';
    if (details.isNotEmpty) {
      reference.assignments.putIfAbsent(details, () => <CivilDate>{}).add(item.startDate);
    }
    reference.dates.add(item.startDate);
    reference.itemsByDate
        .putIfAbsent(item.startDate, () => <ScheduleItem>[])
        .add(item);
  }
  for (final reference in byEmployerAndCode.values) {
    reference.collectUnclassifiedWindows();
  }
  final result = [
    for (final reference in byEmployerAndCode.values)
      ObservedWorkCodeReference(
        employerName: reference.employerName.isEmpty
            ? null
            : reference.employerName,
        code: reference.code,
        assignmentDetails: List.unmodifiable(reference.assignments.keys),
        assignmentDates: Map.unmodifiable({
          for (final entry in reference.assignments.entries)
            entry.key: List<CivilDate>.unmodifiable(entry.value.toList()..sort()),
        }),
        patterns: List.unmodifiable([
          for (final pattern in reference.patternsBySignature.values)
            ObservedWorkCodePattern(
              intervals: pattern.intervals,
              dates: List.unmodifiable(pattern.dates.toList()..sort()),
            ),
        ]),
        rosterDates: List.unmodifiable(reference.dates.toList()..sort()),
        unclassifiedWindows: List.unmodifiable(reference.unclassifiedWindows),
      ),
  ];
  result.sort((left, right) {
    final byCode = left.code.toLowerCase().compareTo(right.code.toLowerCase());
    return byCode != 0
        ? byCode
        : (left.employerName ?? '').toLowerCase().compareTo(
            (right.employerName ?? '').toLowerCase(),
          );
  });
  return result;
}

class _MutableCodeReference {
  _MutableCodeReference(this.employerName, this.code);

  final String employerName;
  final String code;
  final assignments = <String, Set<CivilDate>>{};
  final dates = <CivilDate>{};
  final itemsByDate = <CivilDate, List<ScheduleItem>>{};
  final unclassifiedWindows = <UnclassifiedWorkCodeWindow>[];

  void collectUnclassifiedWindows() {
    unclassifiedWindows.clear();
    for (final entry in itemsByDate.entries) {
      if (entry.value.length == 1) continue;
      for (final row in entry.value) {
        for (final interval in row.intervals) {
          unclassifiedWindows.add(
            UnclassifiedWorkCodeWindow(
              date: entry.key,
              interval: interval,
              employerName: employerName.isEmpty ? null : employerName,
            ),
          );
        }
      }
    }
    unclassifiedWindows.sort((left, right) {
      final dateOrder = left.date.compareTo(right.date);
      if (dateOrder != 0) return dateOrder;
      final employerOrder = (left.employerName ?? '').toLowerCase().compareTo(
        (right.employerName ?? '').toLowerCase(),
      );
      if (employerOrder != 0) return employerOrder;
      final startOrder = left.interval.startMinute.compareTo(
        right.interval.startMinute,
      );
      return startOrder != 0
          ? startOrder
          : left.interval.startDayOffset.compareTo(
              right.interval.startDayOffset,
            );
    });
  }

  Map<String, _MutablePattern> get patternsBySignature {
    final patterns = <String, _MutablePattern>{};
    for (final entry in itemsByDate.entries) {
      final rows = entry.value;
      if (rows.length != 1) continue;
      final intervals = rows.single.intervals.toList()
        ..sort((left, right) {
          final start = left.startDayOffset.compareTo(right.startDayOffset);
          return start != 0
              ? start
              : left.startMinute.compareTo(right.startMinute);
        });
      if (intervals.isEmpty) continue;
      final signature = intervals
          .map(
            (interval) =>
                '${interval.startDayOffset}:${interval.startMinute}:${interval.endDayOffset}:${interval.endMinute}',
          )
          .join('|');
      patterns
          .putIfAbsent(
            signature,
            () => _MutablePattern(List<EventInterval>.unmodifiable(intervals)),
          )
          .dates
          .add(entry.key);
    }
    return patterns;
  }
}

class _MutablePattern {
  _MutablePattern(this.intervals);

  final List<EventInterval> intervals;
  final dates = <CivilDate>{};
}
