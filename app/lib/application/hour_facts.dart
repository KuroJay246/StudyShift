import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../data/preferences_repository.dart';
import '../domain/clock_time.dart';
import '../domain/hour_evidence.dart';
import '../domain/schedule.dart';
import '../domain/schedule_engine.dart';
import '../domain/tracked_roster.dart';
import '../domain/work_details_text.dart';
import '../domain/work_overtime.dart';
import '../domain/work_session.dart';
import '../domain/work_session_projection.dart';

/// Read-only evidence for Work's hours scope. Use occurrence start dates, not
/// Calendar's visible overlap. Training remains in its separate report.
List<HourFact> buildHourFacts({
  required List<ScheduleItem> items,
  required List<WorkSession> sessions,
  required List<WorkOvertimeAdjustment> adjustments,
  required AppPreferences preferences,
  required CivilDate start,
  required CivilDate end,
  required DateTime now,
}) {
  final rows = const ScheduleEngine().expand(
    items.where(
      (item) =>
          item.kind == ScheduleKind.work &&
          (item.workCategory == WorkCategory.shift ||
              item.workCategory == WorkCategory.callOut ||
              item.workCategory == WorkCategory.overtime),
    ),
    start,
    end,
  );
  final byShift = {
    for (final session in sessions)
      if (session.scheduleItemId != null)
        (session.scheduleItemId!, session.occurrenceDate): session,
  };
  final byAdjustment = {
    for (final adjustment in adjustments)
      (adjustment.shiftItemId, adjustment.occurrenceDate): adjustment,
  };

  // Daily credits are not per-shift facts. Only attribute them to the sole
  // contributor. Never split a combined total or infer an employer from a title.
  (CivilDate, String) dayKey(EventOccurrence row) => (
    row.date,
    (row.item.employerName ?? '').trim().toLowerCase().replaceAll(
      RegExp(r'\s+'),
      ' ',
    ),
  );
  final contributors = <(CivilDate, String), int>{};
  for (final row in rows) {
    if (row.item.workCategory != WorkCategory.callOut) {
      contributors.update(dayKey(row), (count) => count + 1, ifAbsent: () => 1);
    }
  }

  return List.unmodifiable([
    for (final row in rows)
      _fact(
        occurrence: row,
        session: byShift[(row.item.id, row.date)],
        adjustment: byAdjustment[(row.item.id, row.date)],
        singleContributor: contributors[dayKey(row)] == 1,
        preferences: preferences,
        now: now,
      ),
    for (final session in sessions)
      if (session.scheduleItemId == null &&
          session.occurrenceDate.compareTo(start) >= 0 &&
          session.occurrenceDate.compareTo(end) <= 0 &&
          (session.category == WorkCategory.shift ||
              session.category == WorkCategory.callOut))
        _fact(session: session, preferences: preferences, now: now),
  ]);
}

HourFact _fact({
  EventOccurrence? occurrence,
  WorkSession? session,
  WorkOvertimeAdjustment? adjustment,
  bool singleContributor = false,
  required AppPreferences preferences,
  required DateTime now,
}) {
  final item = occurrence?.item;
  final date = occurrence?.date ?? session!.occurrenceDate;
  final category = item?.workCategory ?? session!.category;
  final employer =
      (item == null ? session!.employerName : item.employerName)?.trim() ?? '';
  final link = item == null
      ? sessionLink(session!.id)
      : occurrenceLink(item.id, date);
  final standalone = category == WorkCategory.overtime;
  final callOut = category == WorkCategory.callOut;
  final scheduled = item == null
      ? 0
      : WorkHoursSummary.sumIntervalMinutes(item.intervals);
  final extra = standalone ? 0 : adjustment?.minutes ?? 0;
  final actual = item == null
      ? session!.workedDurationAt(now.toUtc()).inMinutes
      : WorkOccurrenceHoursProjection.actualMinutesForOccurrence(
          item: item,
          occurrenceDate: date,
          sessions: [?session],
          now: now,
        );
  final confirmed =
      session?.isCompleted ??
      ((item!.isCompleted && item.startDate == date) ||
          adjustment?.isCompleted == true);
  final doubleDay = !standalone && adjustment?.doubleDay == true;
  final threshold = preferences.overtimeThresholdForEmployer(employer);
  final rate = callOut
      ? preferences.callOutMultiplierForEmployer(employer)
      : preferences.overtimeMultiplierForEmployer(employer);
  final values = <(HourCategory, HourUnit), int>{};
  final tracking = occurrence == null || session == null
      ? null
      : TrackedRoster.resolve(occurrence, session, now);
  final explanation = <String>[
    if (tracking != null &&
        (tracking.outside > 0 || item!.intervals.length > 1))
      '${_duration(tracking.inside)} within roster · ${_duration(tracking.outside)} worked outside roster',
    if (item == null)
      'Unscheduled work · no rostered hours'
    else ...[
      '${item.importProvenance == null ? "Saved schedule" : "Imported schedule"} · ${_duration(scheduled)} rostered',
      _ranges(item.intervals, preferences),
    ],
    if (session != null)
      ..._sessionLines(session, preferences)
    else if (item?.actualIntervals != null && actual != null)
      'Saved actual times · ${_ranges(item!.actualIntervals!, preferences)}',
    if (actual != null)
      '${session == null ? "Recorded" : "Tracked"} · ${_duration(actual)}',
    if (extra > 0)
      'Extra recorded · ${_duration(extra)}${actual == null ? "" : " · not added again"}',
    if (adjustment?.mealAllowanceReceived == true)
      'Meal allowance marked received',
    if (!confirmed) ...[
      if (doubleDay) 'Double day marked for review',
      'Awaiting completion · excluded from confirmed comparisons',
    ],
  ];

  if (confirmed) {
    final callHours = callOut
        ? CallOutHours(
            scheduledMinutes: scheduled,
            loggedExtraMinutes: extra,
            actualMinutes: actual,
            doubleDay: doubleDay,
          )
        : null;
    final worked =
        callHours?.totalMinutes ??
        actual ??
        WorkHoursSummary.fromMinutes(
          scheduledMinutes: scheduled,
          overtimeMinutes: extra,
        ).totalMinutes;
    final kind = callOut
        ? HourCategory.callOut
        : standalone
        ? HourCategory.overtime
        : HourCategory.regular;
    values[(kind, HourUnit.worked)] = worked;
    if (actual == null) {
      explanation.add(
        'Completed without tracking · ${_duration(worked)} estimated',
      );
    }
    if (doubleDay) {
      final base =
          callHours?.doubleDayMinutes ??
          doubleDayBaseMinutes(
            scheduledMinutes: scheduled,
            actualMinutes: actual,
          );
      final equivalent = doubleDayPayMinutes(base);
      values[(HourCategory.doubleDay, HourUnit.base)] = base;
      values[(HourCategory.doubleDay, HourUnit.equivalent)] = equivalent;
      explanation.add(
        'Double day · ${_duration(base)} at 2× · ${_duration(equivalent)} equivalent only',
      );
    }
    if (callHours != null) {
      final base = callHours.atCallOutRate;
      values[(HourCategory.callOut, HourUnit.base)] = base;
      explanation.add('Call-out base · ${_duration(base)} at $rate×');
    } else if (item != null && !standalone && employer.isNotEmpty) {
      if (singleContributor) {
        final summary = DailyShiftPreview.forOccurrence(
          item: item,
          date: date,
          rows: [occurrence!],
          employerFor: (candidate) => candidate.employerName,
          adjustments: [?adjustment],
          sessions: [?session],
          threshold: threshold,
          now: now,
        ).summary;
        if (extra > 0) {
          explanation.add(
            'Additional credit · ${_duration(summary.creditedAdditionalMinutes)}',
          );
        }
        if (threshold != null) {
          // Credited extra can span two rates. Only the top-up is ordinary.
          if (extra > 0) {
            values[(HourCategory.additional, HourUnit.credited)] =
                summary.standardRateTopUpMinutes;
          }
          values[(HourCategory.overtime, HourUnit.base)] =
              summary.premiumEligibleMinutes;
          explanation.add(
            'Daily threshold · ${_duration(threshold)} · standard top-up ${_duration(summary.standardRateTopUpMinutes)}',
          );
          explanation.add(
            'Overtime base · ${_duration(summary.premiumEligibleMinutes)} at $rate×',
          );
        }
      } else {
        explanation.add(
          'Multiple entries share this day. Daily credit is not allocated to this shift.',
        );
      }
    }
  }
  // Inapplicable categories (for example call-out time on an ordinary shift)
  // differ from a relevant daily classification we cannot safely allocate.
  const premium = (HourCategory.overtime, HourUnit.base);
  final unavailable = <(HourCategory, HourUnit)>{
    if (confirmed && !callOut && !values.containsKey(premium)) ...{
      premium,
      if (extra > 0 || standalone) (HourCategory.additional, HourUnit.credited),
    },
  };
  final status = session?.isActive == true
      ? 'Working'
      : session?.isPaused == true
      ? 'Paused'
      : !confirmed
      ? 'Pending'
      : session != null
      ? 'Tracked'
      : actual != null
      ? 'Recorded'
      : 'Completed · estimated';

  // Exclude presentation, notes and personal details. Interval corrections
  // matter even if elapsed minutes and the visible totals are unchanged.
  final fingerprint = sha256
      .convert(
        utf8.encode(
          jsonEncode([
            link,
            date.toString(),
            category.name,
            employer,
            status,
            item?.timeZoneId,
            item?.isCompleted,
            if (item != null) _timings(item.intervals),
            if (item?.actualIntervals != null) _timings(item!.actualIntervals!),
            session?.id,
            session?.completedAt?.microsecondsSinceEpoch,
            for (final interval
                in session?.intervals ?? const <WorkSessionInterval>[])
              [
                interval.startedAt.microsecondsSinceEpoch,
                interval.endedAt?.microsecondsSinceEpoch,
                interval.endReason?.name,
              ],
            adjustment?.isCompleted,
            adjustment?.mealAllowanceReceived,
            doubleDay,
            extra,
            if (!callOut && singleContributor && !standalone) threshold,
            if (callOut ||
                (singleContributor && !standalone && threshold != null))
              rate,
            for (final key in unavailable) [key.$1.name, key.$2.name],
            for (final entry in values.entries)
              [entry.key.$1.name, entry.key.$2.name, entry.value],
          ]),
        ),
      )
      .toString();
  return HourFact(
    tracking: tracking,
    zone: session?.timeZoneId ?? item?.timeZoneId,
    doubleDay: doubleDay,
    hasPause: (session?.intervals.length ?? 0) > 1,
    extraMinutes: extra,
    spans: [
      if (session != null)
        for (final block in session.intervals)
          if (block.endedAt != null)
            (
              block.startedAt.microsecondsSinceEpoch,
              block.endedAt!.microsecondsSinceEpoch,
            ),
    ],
    link: link,
    date: date,
    employer: employer,
    title: item == null ? session!.title : scheduleDisplayTitle(item),
    status: status,
    pending: !confirmed,
    estimated: confirmed && actual == null,
    scheduledMinutes: scheduled,
    values: Map.unmodifiable(values),
    unavailable: Set.unmodifiable(unavailable),
    explanation: List.unmodifiable(explanation),
    fingerprint: fingerprint,
  );
}

List<List<Object?>> _timings(List<EventInterval> intervals) => [
  for (final i in intervals)
    [
      i.startEpochMinute,
      i.endEpochMinute,
      i.startFoldChoice?.name,
      i.endFoldChoice?.name,
    ],
];

String _duration(int minutes) => HourQuantity.fromMinutes(minutes).display;

String _clock(int minutes, AppPreferences preferences) =>
    ClockTime(minutes).format(use24Hour: preferences.use24HourTime ?? true);

String _ranges(List<EventInterval> intervals, AppPreferences preferences) {
  String at(int minute, int offset) =>
      '${_clock(minute, preferences)}${offset == 0 ? "" : " +${offset}d"}';
  return intervals
      .map(
        (i) =>
            '${at(i.startMinute, i.startDayOffset)}–${at(i.endMinute, i.endDayOffset)}',
      )
      .join(' · ');
}

Iterable<String> _sessionLines(
  WorkSession session,
  AppPreferences preferences,
) sync* {
  String at(DateTime instant) {
    final local = instant.toLocal();
    return '${CivilDate.fromDateTime(local)} ${_clock(local.hour * 60 + local.minute, preferences)}';
  }

  DateTime? last;
  for (final interval in session.intervals) {
    if (last != null && interval.startedAt.isAfter(last)) {
      yield 'Pause · ${_duration(interval.startedAt.difference(last).inMinutes)} excluded';
    }
    final end = interval.endedAt;
    yield 'Device time · ${at(interval.startedAt)} – ${end == null ? "now" : at(end)}';
    last = end;
  }
  if (session.isPaused) yield 'Paused · timer stopped';
}
