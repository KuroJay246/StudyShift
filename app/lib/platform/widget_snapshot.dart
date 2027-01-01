import 'dart:convert';

import '../application/schedule_queries.dart';
import '../domain/schedule.dart';
import '../domain/schedule_engine.dart';
import '../domain/work_details_text.dart';
import '../domain/work_overtime.dart';
import '../domain/work_session.dart';
import '../domain/work_session_projection.dart';

class WidgetMonthDay {
  const WidgetMonthDay({
    required this.date,
    required this.eventCounts,
    required this.isToday,
  });

  final CivilDate date;
  final Map<String, int> eventCounts;
  final bool isToday;

  int countForFilter(String filter) => switch (filter) {
    'personal' => eventCounts['personal'] ?? 0,
    'work' => eventCounts['work'] ?? 0,
    'study' =>
      (eventCounts['classSession'] ?? 0) + (eventCounts['deadline'] ?? 0),
    'class' => eventCounts['classSession'] ?? 0,
    'deadline' => eventCounts['deadline'] ?? 0,
    _ => eventCounts.values.fold(0, (total, count) => total + count),
  };

  Map<String, Object?> toJsonMap() => {
    'date': date.toString(),
    'eventCounts': eventCounts,
    'eventCount': eventCounts.values.fold<int>(0, (sum, value) => sum + value),
    'isToday': isToday,
  };
}

/// Week-scoped work totals for the widget, computed with the same daily
/// [WorkHoursSummary] rules used by Work. Actual session time is projected
/// separately from rostered and credited hours. Unconfirmed past work and
/// training are deliberately excluded from the accounting totals.
class WidgetWorkSummary {
  const WidgetWorkSummary({
    this.regularMinutes = 0,
    this.recordedMinutes = 0,
    this.actualAdditionalMinutes = 0,
    this.creditedAdditionalMinutes = 0,
    this.standardRateTopUpMinutes = 0,
    this.premiumEligibleMinutes = 0,
    this.workedShiftCount = 0,
    this.creditedTotalMinutes = 0,
    this.actualTrackedMinutes = 0,
    this.scheduledMinutes = 0,
    this.unscheduledActualMinutes = 0,
  });

  final int regularMinutes;
  final int recordedMinutes;
  final int actualAdditionalMinutes;
  final int creditedAdditionalMinutes;
  final int standardRateTopUpMinutes;
  final int premiumEligibleMinutes;
  final int workedShiftCount;
  final int creditedTotalMinutes;
  final int actualTrackedMinutes;
  final int scheduledMinutes;
  final int unscheduledActualMinutes;

  Map<String, Object> toJsonMap() => {
    'period': 'This week',
    'regularMinutes': regularMinutes,
    'recordedMinutes': recordedMinutes,
    'actualAdditionalMinutes': actualAdditionalMinutes,
    'creditedAdditionalMinutes': creditedAdditionalMinutes,
    'standardRateTopUpMinutes': standardRateTopUpMinutes,
    'premiumEligibleMinutes': premiumEligibleMinutes,
    'workedShiftCount': workedShiftCount,
    'creditedTotalMinutes': creditedTotalMinutes,
    'actualTrackedMinutes': actualTrackedMinutes,
    'scheduledMinutes': scheduledMinutes,
    'unscheduledActualMinutes': unscheduledActualMinutes,
  };
}

/// Versioned, privacy-local projection shared with native Android widgets.
/// The widget never opens the app's SQLite database directly.
class WidgetSnapshot {
  const WidgetSnapshot({
    required this.generatedAt,
    required this.today,
    required this.todayResolutions,
    required this.next,
    required this.nextByFilter,
    required this.nextAllDayByFilter,
    required this.upcoming,
    required this.week,
    required this.throughDate,
    required this.monthDays,
    required this.workSummary,
    this.completedOccurrenceKeys = const <String>{},
    this.workSessions = const <WorkSession>[],
  });

  final DateTime generatedAt;
  final List<EventOccurrence> today;
  final List<OccurrenceTimeResolution> todayResolutions;
  final UpcomingScheduleEntry? next;
  final Map<String, UpcomingScheduleEntry?> nextByFilter;
  final Map<
    String,
    ({EventOccurrence occurrence, OccurrenceTimeResolution resolution})?
  >
  nextAllDayByFilter;
  final List<
    ({EventOccurrence occurrence, OccurrenceTimeResolution resolution})
  >
  upcoming;
  final List<
    ({EventOccurrence occurrence, OccurrenceTimeResolution resolution})
  >
  week;
  final CivilDate throughDate;
  final List<WidgetMonthDay?> monthDays;
  final WidgetWorkSummary workSummary;
  final Set<String> completedOccurrenceKeys;
  final List<WorkSession> workSessions;

  factory WidgetSnapshot.forSchedule({
    required Iterable<ScheduleItem> items,
    required ScheduleQueries queries,
    required DateTime now,
    List<WorkOvertimeAdjustment> overtimeAdjustments = const [],
    List<WorkSession> workSessions = const [],
    String? Function(ScheduleItem item)? overtimeEmployerForItem,
    int? Function(ScheduleItem item)? overtimeThresholdForItem,
  }) {
    final stableItems = List<ScheduleItem>.unmodifiable(items);
    final completedOccurrenceKeys = <String>{
      for (final session in workSessions)
        if (session.isCompleted && session.scheduleItemId != null)
          '${session.scheduleItemId}|${session.occurrenceDate}',
      for (final adjustment in overtimeAdjustments)
        if (adjustment.isCompleted)
          '${adjustment.shiftItemId}|${adjustment.occurrenceDate}',
    };
    bool isCompletedOccurrence(EventOccurrence occurrence) =>
        occurrence.item.isCompleted ||
        completedOccurrenceKeys.contains(
          '${occurrence.item.id}|${occurrence.date}',
        );
    UpcomingScheduleEntry? nextUpcoming(Iterable<ScheduleItem> source) =>
        queries.nextUpcoming(
          source,
          now,
          includeOccurrence: (occurrence) => !isCompletedOccurrence(occurrence),
        );
    final today = CivilDate.fromDateTime(now);
    final through = today.addDays(30);
    final occurrences = [...queries.forDay(stableItems, today)];
    // A prior shift can still be tracked after its last roster interval.
    // Keep its original occurrence and leave all period projections alone.
    for (final session in workSessions) {
      final id = session.scheduleItemId;
      final date = session.occurrenceDate;
      if (session.isCompleted ||
          id == null ||
          date.compareTo(today) >= 0 ||
          occurrences.any((row) => row.item.id == id && row.date == date)) {
        continue;
      }
      final source = stableItems.where(
        (item) => item.id == id && item.kind == ScheduleKind.work,
      );
      occurrences.addAll(
        queries
            .forDay(source, date)
            .where((row) => row.date == date && !isCompletedOccurrence(row)),
      );
    }
    final allDayDeadlines =
        queries
            .forRange(
              stableItems.where(
                (item) => item.kind == ScheduleKind.deadline && item.hasNoTime,
              ),
              today,
              today.addDays(366),
            )
            .where((occurrence) {
              return !isCompletedOccurrence(occurrence) &&
                  queries.resolveOccurrence(occurrence).intervals.isEmpty;
            })
            .toList(growable: false)
          ..sort((left, right) {
            final dateOrder = left.date.compareTo(right.date);
            return dateOrder != 0
                ? dateOrder
                : left.item.title.compareTo(right.item.title);
          });
    final nextAllDayDeadline = allDayDeadlines.isEmpty
        ? null
        : allDayDeadlines.first;
    final upcoming = queries
        .forRange(stableItems, today, through)
        .where((occurrence) => !isCompletedOccurrence(occurrence))
        .map(
          (occurrence) => (
            occurrence: occurrence,
            resolution: queries.resolveOccurrence(occurrence),
          ),
        )
        .toList(growable: false);
    final weekStart = today.addDays(1 - today.weekday);
    final weekEnd = weekStart.addDays(6);
    final week = queries
        .forRange(stableItems, weekStart, weekEnd)
        .map(
          (occurrence) => (
            occurrence: occurrence,
            resolution: queries.resolveOccurrence(occurrence),
          ),
        )
        .toList(growable: false);
    final monthStart = CivilDate(today.year, today.month, 1);
    final monthEnd = CivilDate(
      today.year,
      today.month,
      DateTime(today.year, today.month + 1, 0).day,
    );
    final monthOccurrences = queries.forRange(
      stableItems,
      monthStart,
      monthEnd,
    );
    final monthByDate = <CivilDate, Map<String, Set<String>>>{};
    for (final occurrence in monthOccurrences) {
      final byKind = monthByDate.putIfAbsent(occurrence.date, () => {});
      byKind
          .putIfAbsent(occurrence.item.kind.name, () => {})
          .add(occurrence.item.id);
    }
    final leadingDays = monthStart.weekday - DateTime.monday;
    final monthCells = List<WidgetMonthDay?>.generate(42, (index) {
      final date = monthStart.addDays(index - leadingDays);
      if (date.year != today.year || date.month != today.month) return null;
      final counts = monthByDate[date] ?? const <String, Set<String>>{};
      return WidgetMonthDay(
        date: date,
        eventCounts: {
          for (final entry in counts.entries) entry.key: entry.value.length,
        },
        isToday: date == today,
      );
    }, growable: false);
    final workSummary = _workSummaryForWeek(
      items: stableItems,
      queries: queries,
      now: now,
      overtimeAdjustments: overtimeAdjustments,
      workSessions: workSessions,
      overtimeEmployerForItem: overtimeEmployerForItem,
      overtimeThresholdForItem: overtimeThresholdForItem,
    );
    final next = nextUpcoming(stableItems);
    return WidgetSnapshot(
      generatedAt: now,
      today: occurrences,
      todayResolutions: occurrences
          .map(queries.resolveOccurrence)
          .toList(growable: false),
      next: next,
      nextByFilter: {
        'all': next,
        'personal': nextUpcoming(
          stableItems.where((item) => item.kind == ScheduleKind.personal),
        ),
        'work': nextUpcoming(
          stableItems.where((item) => item.kind == ScheduleKind.work),
        ),
        'study': nextUpcoming(
          stableItems.where(
            (item) =>
                item.kind == ScheduleKind.classSession ||
                item.kind == ScheduleKind.deadline,
          ),
        ),
        'class': nextUpcoming(
          stableItems.where((item) => item.kind == ScheduleKind.classSession),
        ),
        'deadline': nextUpcoming(
          stableItems.where((item) => item.kind == ScheduleKind.deadline),
        ),
      },
      nextAllDayByFilter: {
        'deadline': nextAllDayDeadline == null
            ? null
            : (
                occurrence: nextAllDayDeadline,
                resolution: queries.resolveOccurrence(nextAllDayDeadline),
              ),
      },
      upcoming: upcoming,
      week: week,
      throughDate: through,
      monthDays: monthCells,
      workSummary: workSummary,
      completedOccurrenceKeys: Set<String>.unmodifiable(
        completedOccurrenceKeys,
      ),
      workSessions: List<WorkSession>.unmodifiable(workSessions),
    );
  }

  Map<String, Object?> toJsonMap() => {
    'schemaVersion': 8,
    'generatedAtUtc': generatedAt.toUtc().toIso8601String(),
    'localDate': CivilDate.fromDateTime(generatedAt).toString(),
    'throughDate': throughDate.toString(),
    'today': [
      for (var index = 0; index < today.length; index++)
        _occurrenceMap(today[index], todayResolutions[index]),
    ],
    ..._actualWorkData(),
    'next': next == null ? null : _upcomingMap(next!),
    'nextByFilter': {
      for (final entry in nextByFilter.entries)
        entry.key: entry.value == null ? null : _upcomingMap(entry.value!),
    },
    'nextAllDayByFilter': {
      for (final entry in nextAllDayByFilter.entries)
        entry.key: entry.value == null
            ? null
            : _occurrenceMap(entry.value!.occurrence, entry.value!.resolution),
    },
    'upcoming': [
      for (final entry in upcoming)
        _occurrenceMap(entry.occurrence, entry.resolution),
    ],
    'week': [
      for (final entry in week)
        _occurrenceMap(entry.occurrence, entry.resolution),
      ..._unscheduledWeekHistory(),
    ],
    'month':
        '${generatedAt.year}-${generatedAt.month.toString().padLeft(2, '0')}',
    'monthDays': [for (final day in monthDays) day?.toJsonMap()],
    'workSummary': workSummary.toJsonMap(),
  };

  Map<String, Object> _actualWorkData() {
    final day = CivilDate.fromDateTime(generatedAt);
    final rows = <Map<String, Object?>>[];
    final dates = <String, String>{};
    for (final session in workSessions) {
      final openStandalone =
          session.scheduleItemId == null && !session.isCompleted;
      if (session.occurrenceDate != day &&
          !(openStandalone && session.occurrenceDate.compareTo(day) < 0)) {
        continue;
      }
      // Keyed only within this snapshot. Older launchers still read the same
      // rows, and no session ID, personal title or clock interval is added.
      if (openStandalone) {
        dates[rows.length.toString()] = session.occurrenceDate.toString();
      }
      rows.add(_workSessionMap(session));
    }
    return {
      'actualWorkSessions': rows,
      if (dates.isNotEmpty) 'openSessionDates': dates,
    };
  }

  String encode({int? maxCodeUnits, String? deviceTimeZoneId}) {
    final data = toJsonMap();
    if (deviceTimeZoneId != null) data['deviceTimeZoneId'] = deviceTimeZoneId;
    final full = jsonEncode(data);
    if (maxCodeUnits == null || full.length <= maxCodeUnits) return full;

    // ScheduleQueries returns occurrences in civil-date order. Shorten only
    // the rolling agenda, never a day in progress or an overnight carry-in.
    // Android checks throughDate before projecting later dates from this list.
    final today = CivilDate.fromDateTime(generatedAt);
    final rows = data['upcoming']! as List<Map<String, Object?>>;
    var length = full.length;
    while (length > maxCodeUnits && rows.isNotEmpty) {
      final day = upcoming[rows.length - 1].occurrence.date;
      if (day.compareTo(today) <= 0) break;
      do {
        length -= jsonEncode(rows.removeLast()).length;
        if (rows.isNotEmpty) length--; // JSON separator.
      } while (rows.isNotEmpty &&
          upcoming[rows.length - 1].occurrence.date == day);
      data['throughDate'] = day.addDays(-1).toString();
    }
    if (length > maxCodeUnits) {
      // Never truncate individual shifts or present partial work as a total.
      return jsonEncode({
        'coverageIncomplete': true,
        'generatedAtUtc': data['generatedAtUtc'],
        'localDate': data['localDate'],
        'deviceTimeZoneId': ?deviceTimeZoneId,
      });
    }
    return jsonEncode(data);
  }

  // Week can show actual sessions without turning them into roster entries.
  // Keep personal titles, employer details and session intervals out of it.
  Iterable<Map<String, Object>> _unscheduledWeekHistory() sync* {
    final day = CivilDate.fromDateTime(generatedAt);
    final monday = day.addDays(1 - day.weekday);
    for (final session in workSessions) {
      if (session.scheduleItemId != null ||
          session.occurrenceDate.compareTo(monday) < 0 ||
          session.occurrenceDate.compareTo(day) > 0) {
        continue;
      }
      yield {
        'id': session.id,
        'localDate': session.occurrenceDate.toString(),
        'kind': 'work',
        'title': 'Unscheduled work',
        'intervals': const [],
        'isCompleted': session.isCompleted,
        'actualWork': _workSessionMap(session),
      };
    }
  }

  Map<String, Object?> _occurrenceMap(
    EventOccurrence occurrence,
    OccurrenceTimeResolution resolution,
  ) => {
    'localDate': occurrence.date.toString(),
    'id': occurrence.item.id,
    'kind': occurrence.item.kind.name,
    'title': scheduleDisplayTitle(occurrence.item),
    'timeZoneId': occurrence.item.timeZoneId,
    'isCompleted':
        occurrence.item.isCompleted ||
        completedOccurrenceKeys.contains(
          '${occurrence.item.id}|${occurrence.date}',
        ),
    'code': occurrence.item.code,
    'location': occurrence.item.location,
    'isDayOff': occurrence.item.isDayOff,
    'workCategory': occurrence.item.workCategory?.name,
    'intervals': resolution.intervals.map(_intervalMap).toList(growable: false),
    'timeIssues': resolution.issues
        .map((issue) => issue.kind.name)
        .toList(growable: false),
    if (_sessionFor(occurrence) case final session?)
      'actualWork': _workSessionMap(session),
  };

  WorkSession? _sessionFor(EventOccurrence occurrence) {
    for (final session in workSessions) {
      if (session.scheduleItemId == occurrence.item.id &&
          session.occurrenceDate == occurrence.date) {
        return session;
      }
    }
    return null;
  }

  Map<String, Object?> _workSessionMap(WorkSession session) => {
    'actualMinutes': session.workedDurationAt(generatedAt.toUtc()).inMinutes,
    'state': session.isCompleted
        ? 'completed'
        : session.isPaused
        ? 'paused'
        : 'active',
    'unscheduled': session.scheduleItemId == null,
  };

  Map<String, Object?> _upcomingMap(UpcomingScheduleEntry entry) => {
    ..._occurrenceMap(
      entry.occurrence,
      OccurrenceTimeResolution(intervals: [entry.interval], issues: const []),
    ),
    'nextStartEpochMillis': entry.interval.start.millisecondsSinceEpoch,
  };

  Map<String, int> _intervalMap(ResolvedInterval interval) => {
    'startEpochMillis': interval.start.millisecondsSinceEpoch,
    'endEpochMillis': interval.end.millisecondsSinceEpoch,
  };
}

WidgetWorkSummary _workSummaryForWeek({
  required List<ScheduleItem> items,
  required ScheduleQueries queries,
  required DateTime now,
  required List<WorkOvertimeAdjustment> overtimeAdjustments,
  required List<WorkSession> workSessions,
  required String? Function(ScheduleItem item)? overtimeEmployerForItem,
  required int? Function(ScheduleItem item)? overtimeThresholdForItem,
}) {
  final today = CivilDate.fromDateTime(now);
  final weekStart = today.addDays(1 - today.weekday);
  final weekEnd = weekStart.addDays(6);
  final adjustmentByOccurrence = {
    for (final adjustment in overtimeAdjustments)
      '${adjustment.shiftItemId}|${adjustment.occurrenceDate}': adjustment,
  };
  final openTrackedShifts = {
    for (final session in workSessions)
      if (!session.isCompleted &&
          session.category == WorkCategory.shift &&
          session.scheduleItemId != null)
        (session.scheduleItemId, session.occurrenceDate),
  };
  final totalsByDayAndEmployer = <String, List<int>>{};
  final thresholdsByDayAndEmployer = <String, int?>{};
  void addWorkMinutes({
    required EventOccurrence occurrence,
    required int scheduledMinutes,
    required int additionalMinutes,
  }) {
    final item = occurrence.item;
    final employer =
        (overtimeEmployerForItem?.call(item) ?? item.employerName)
            ?.trim()
            .toLowerCase() ??
        'unscoped:${item.id}';
    final key = '${occurrence.date}|$employer';
    final totals = totalsByDayAndEmployer.putIfAbsent(key, () => [0, 0, 0]);
    totals[0] += scheduledMinutes;
    totals[1] += additionalMinutes;
    if (scheduledMinutes > 0) totals[2]++;
    thresholdsByDayAndEmployer[key] ??= overtimeThresholdForItem?.call(item);
  }

  var rosterMinutes = 0;
  final occurrences = queries.forRange(
    items.where(
      (item) =>
          item.kind == ScheduleKind.work &&
          (item.workCategory == WorkCategory.shift ||
              item.workCategory == WorkCategory.overtime),
    ),
    weekStart,
    weekEnd,
  );
  for (final occurrence in occurrences) {
    // Keep overnight carryovers on the agenda, but attribute this report
    // to the rostered start date, just like Work and the tracked total.
    if (occurrence.date.compareTo(weekStart) < 0) continue;
    final item = occurrence.item;
    if (item.workCategory == WorkCategory.shift) {
      rosterMinutes += WorkHoursSummary.sumIntervalMinutes(item.intervals);
    }
    final key = '${item.id}|${occurrence.date}';
    final adjustment = adjustmentByOccurrence[key];
    final resolution = queries.resolveOccurrence(occurrence);
    final completed =
        adjustment?.isCompleted == true ||
        (item.recurrence == null && item.isCompleted);
    // Open sessions already contribute to actualTrackedMinutes. A later
    // roster block must not add estimated work during a pause or resume.
    if (!completed && openTrackedShifts.contains((item.id, occurrence.date))) {
      continue;
    }
    final active =
        !completed &&
        resolution.intervals.any(
          (interval) =>
              !now.isBefore(interval.start) && now.isBefore(interval.end),
        );
    if (!active && !completed) continue;

    var actualScheduledMinutes = 0;
    if (active) {
      for (final interval in resolution.intervals) {
        if (!now.isAfter(interval.start)) continue;
        final end = now.isBefore(interval.end) ? now : interval.end;
        if (end.isAfter(interval.start)) {
          actualScheduledMinutes += end.difference(interval.start).inMinutes;
        }
      }
    } else if (item.workCategory == WorkCategory.shift) {
      actualScheduledMinutes = WorkHoursSummary.sumIntervalMinutes(
        item.actualIntervals ?? item.intervals,
      );
    }

    if (item.workCategory == WorkCategory.shift) {
      addWorkMinutes(
        occurrence: occurrence,
        scheduledMinutes: actualScheduledMinutes,
        additionalMinutes: adjustment?.minutes ?? 0,
      );
    } else {
      final additionalMinutes = active
          ? actualScheduledMinutes
          : WorkHoursSummary.sumIntervalMinutes(
              item.actualIntervals ?? item.intervals,
            );
      addWorkMinutes(
        occurrence: occurrence,
        scheduledMinutes: 0,
        additionalMinutes: additionalMinutes,
      );
    }
  }

  var recordedMinutes = 0;
  var regularMinutes = 0;
  var actualAdditionalMinutes = 0;
  var creditedAdditionalMinutes = 0;
  var standardRateTopUpMinutes = 0;
  var premiumEligibleMinutes = 0;
  var workedShiftCount = 0;
  var creditedTotalMinutes = 0;
  for (final entry in totalsByDayAndEmployer.entries) {
    final scheduledMinutes = entry.value[0];
    final overtimeMinutes = entry.value[1];
    final summary = WorkHoursSummary.fromMinutes(
      scheduledMinutes: scheduledMinutes,
      overtimeMinutes: overtimeMinutes,
      standardDayMinutes: thresholdsByDayAndEmployer[entry.key],
    );
    recordedMinutes += summary.totalMinutes;
    regularMinutes += summary.scheduledMinutes;
    actualAdditionalMinutes += overtimeMinutes;
    creditedAdditionalMinutes += summary.creditedAdditionalMinutes;
    standardRateTopUpMinutes += summary.standardRateTopUpMinutes;
    premiumEligibleMinutes += summary.premiumEligibleMinutes;
    creditedTotalMinutes += summary.totalCreditedMinutes;
    workedShiftCount += entry.value[2];
  }
  final tracked = WorkSessionPeriodProjection.calculate(
    sessions: workSessions,
    fromDate: weekStart,
    throughDate: weekEnd,
    now: now,
  );
  return WidgetWorkSummary(
    regularMinutes: regularMinutes,
    recordedMinutes: recordedMinutes,
    actualAdditionalMinutes: actualAdditionalMinutes,
    creditedAdditionalMinutes: creditedAdditionalMinutes,
    standardRateTopUpMinutes: standardRateTopUpMinutes,
    premiumEligibleMinutes: premiumEligibleMinutes,
    workedShiftCount: workedShiftCount,
    creditedTotalMinutes: creditedTotalMinutes,
    scheduledMinutes: rosterMinutes,
    actualTrackedMinutes: tracked.totalActualMinutes,
    unscheduledActualMinutes: tracked.unscheduledActualMinutes,
  );
}
