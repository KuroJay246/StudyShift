import 'schedule.dart';

/// Default call-out multiplier; a saved employer rule can override this.
const double callOutOvertimeMultiplier = 1.5;

/// Work hours credited for a call-out entry, without changing the actual
/// duration recorded for the shift.
double callOutCreditedHours(
  int workedMinutes, {
  double multiplier = callOutOvertimeMultiplier,
}) {
  if (workedMinutes < 0 || !multiplier.isFinite || multiplier < 0) {
    throw ArgumentError(
      'Worked minutes and call-out multiplier must be valid.',
    );
  }
  return workedMinutes / 60 * multiplier;
}

/// A manually logged extra duration extends a call-out only when there is no
/// independent actual-time record. A tracked session or saved actual interval
/// already includes the time worked, so adding the adjustment again would
/// count the same minutes twice.
int callOutRecordedWorkedMinutes({
  required int scheduledMinutes,
  required int loggedExtraMinutes,
  int? actualMinutes,
}) {
  if (scheduledMinutes < 0 ||
      loggedExtraMinutes < 0 ||
      (actualMinutes != null && actualMinutes < 0)) {
    throw ArgumentError('Call-out durations cannot be negative.');
  }
  return actualMinutes ?? scheduledMinutes + loggedExtraMinutes;
}

/// A call-out starts at its own rate, without filling the normal day.
/// Double-day base minutes and call-out minutes are mutually exclusive.
class CallOutHours {
  CallOutHours({
    required this.scheduledMinutes,
    required int loggedExtraMinutes,
    required int? actualMinutes,
    required this.doubleDay,
  }) : totalMinutes = callOutRecordedWorkedMinutes(
         scheduledMinutes: scheduledMinutes,
         loggedExtraMinutes: loggedExtraMinutes,
         actualMinutes: actualMinutes,
       );

  final int scheduledMinutes;
  final int totalMinutes;
  final bool doubleDay;

  int get doubleDayMinutes => doubleDay
      ? doubleDayBaseMinutes(
          scheduledMinutes: scheduledMinutes,
          actualMinutes: totalMinutes,
        )
      : 0;
  int get atCallOutRate => totalMinutes - doubleDayMinutes;
}

enum WorkOvertimeSubmissionStatus { draft, submitted }

/// Parses the user's whole-hour and minute fields without decimal rounding.
/// Returns null when the duration is empty, malformed, or outside 1–1440 min.
int? parseAdditionalDurationMinutes({
  required String hoursText,
  required String minutesText,
}) {
  final hoursInput = hoursText.trim();
  final minutesInput = minutesText.trim();
  final hours = hoursInput.isEmpty ? 0 : int.tryParse(hoursInput);
  final minutes = minutesInput.isEmpty ? 0 : int.tryParse(minutesInput);
  if (hours == null || minutes == null || hours < 0 || minutes < 0) {
    return null;
  }
  if (minutes > 59 || hours > 24 || (hours == 24 && minutes != 0)) {
    return null;
  }
  final total = hours * 60 + minutes;
  return total > 0 && total <= 24 * 60 ? total : null;
}

/// Double day changes the rate on the base shift only. A shorter actual
/// session reduces the base. Extra time has its own classification.
int doubleDayBaseMinutes({required int scheduledMinutes, int? actualMinutes}) {
  if (scheduledMinutes < 0 || (actualMinutes != null && actualMinutes < 0)) {
    throw ArgumentError('Shift minutes cannot be negative.');
  }
  return actualMinutes == null || actualMinutes > scheduledMinutes
      ? scheduledMinutes
      : actualMinutes;
}

/// Straight-rate pay equivalent, never added to elapsed or overtime minutes.
int doubleDayPayMinutes(int baseMinutes) {
  if (baseMinutes < 0) throw ArgumentError.value(baseMinutes);
  return baseMinutes * 2;
}

/// Extra time and optional details for one occurrence of a scheduled shift.
///
/// This is deliberately separate from the shift's planned intervals: overtime
/// can happen during a split-shift gap or after the final scheduled interval.
class WorkOvertimeAdjustment {
  WorkOvertimeAdjustment({
    required this.shiftItemId,
    required this.occurrenceDate,
    required this.minutes,
    this.isCompleted = false,
    this.completedAt,
    this.mealAllowanceReceived = false,
    this.doubleDay = false,
    this.actualWorkingTimes,
    this.flightAssignment,
    this.supervisorName,
    this.submissionStatus = WorkOvertimeSubmissionStatus.draft,
    this.notes,
  }) {
    if (shiftItemId.trim().isEmpty) {
      throw ArgumentError.value(shiftItemId, 'shiftItemId');
    }
    if (!occurrenceDate.isValid) {
      throw ArgumentError.value(occurrenceDate, 'occurrenceDate');
    }
    if (minutes < 0 ||
        minutes > 24 * 60 ||
        (minutes == 0 &&
            !isCompleted &&
            !doubleDay &&
            !mealAllowanceReceived)) {
      throw ArgumentError.value(
        minutes,
        'minutes',
        'Enter up to 24 hours of overtime or record a completion, double day or meal receipt.',
      );
    }
    if ((actualWorkingTimes?.length ?? 0) > 512 ||
        (flightAssignment?.length ?? 0) > 256 ||
        (supervisorName?.length ?? 0) > 256 ||
        (notes?.length ?? 0) > 2000) {
      throw ArgumentError('Overtime submission details are too long.');
    }
  }

  final String shiftItemId;
  final CivilDate occurrenceDate;
  final int minutes;
  final bool isCompleted;

  /// UTC time when this shift occurrence was marked complete.
  final DateTime? completedAt;

  /// Human-readable actual intervals, retained separately from extra duration.
  final String? actualWorkingTimes;
  final bool mealAllowanceReceived;
  final bool doubleDay;
  final String? flightAssignment;
  final String? supervisorName;
  final WorkOvertimeSubmissionStatus submissionStatus;
  final String? notes;

  /// Completing a shift alone does not create an overtime entry.
  bool get hasOvertimeDetails =>
      minutes > 0 || doubleDay || mealAllowanceReceived;

  @override
  bool operator ==(Object other) =>
      other is WorkOvertimeAdjustment &&
      other.shiftItemId == shiftItemId &&
      other.occurrenceDate == occurrenceDate &&
      other.minutes == minutes &&
      other.isCompleted == isCompleted &&
      other.completedAt == completedAt &&
      other.mealAllowanceReceived == mealAllowanceReceived &&
      other.doubleDay == doubleDay &&
      other.actualWorkingTimes == actualWorkingTimes &&
      other.flightAssignment == flightAssignment &&
      other.supervisorName == supervisorName &&
      other.submissionStatus == submissionStatus &&
      other.notes == notes;

  @override
  int get hashCode => Object.hash(
    shiftItemId,
    occurrenceDate,
    minutes,
    isCompleted,
    completedAt,
    mealAllowanceReceived,
    doubleDay,
    actualWorkingTimes,
    flightAssignment,
    supervisorName,
    submissionStatus,
    notes,
  );
}

/// Audit entry for a user correction to an already-recorded shift finish.
/// All instants are stored in UTC so a correction remains unambiguous across
/// time-zone and daylight-saving changes.
class WorkFinishTimeCorrection {
  WorkFinishTimeCorrection({
    required this.id,
    required this.shiftItemId,
    required this.occurrenceDate,
    required this.previousCompletedAt,
    required this.correctedCompletedAt,
    required this.correctedAt,
  }) {
    if (id.trim().isEmpty || shiftItemId.trim().isEmpty) {
      throw ArgumentError('A finish-time correction needs stable identities.');
    }
    if (!occurrenceDate.isValid ||
        !previousCompletedAt.isUtc ||
        !correctedCompletedAt.isUtc ||
        !correctedAt.isUtc) {
      throw ArgumentError('Finish-time correction values are invalid.');
    }
    if (previousCompletedAt == correctedCompletedAt) {
      throw ArgumentError('A correction must change the recorded finish time.');
    }
  }

  final String id;
  final String shiftItemId;
  final CivilDate occurrenceDate;
  final DateTime previousCompletedAt;
  final DateTime correctedCompletedAt;
  final DateTime correctedAt;

  @override
  bool operator ==(Object other) =>
      other is WorkFinishTimeCorrection &&
      other.id == id &&
      other.shiftItemId == shiftItemId &&
      other.occurrenceDate == occurrenceDate &&
      other.previousCompletedAt == previousCompletedAt &&
      other.correctedCompletedAt == correctedCompletedAt &&
      other.correctedAt == correctedAt;

  @override
  int get hashCode => Object.hash(
    id,
    shiftItemId,
    occurrenceDate,
    previousCompletedAt,
    correctedCompletedAt,
    correctedAt,
  );
}

/// Worked-time totals for a single shift occurrence.
class WorkHoursSummary {
  const WorkHoursSummary({
    required this.scheduledMinutes,
    required this.overtimeMinutes,
    required this.regularMinutes,
    required this.premiumEligibleMinutes,
    required this.standardDayMinutes,
  });

  factory WorkHoursSummary.fromMinutes({
    required int scheduledMinutes,
    required int overtimeMinutes,
    int? standardDayMinutes,
  }) {
    if (scheduledMinutes < 0 ||
        overtimeMinutes < 0 ||
        (standardDayMinutes != null &&
            (standardDayMinutes <= 0 || standardDayMinutes > 24 * 60))) {
      throw ArgumentError('Work durations and daily thresholds are invalid.');
    }
    final total = scheduledMinutes + overtimeMinutes;
    final creditedAdditional = creditAdditionalMinutes(overtimeMinutes);
    final totalCredited = scheduledMinutes + creditedAdditional;
    final topUp =
        standardDayMinutes == null || scheduledMinutes >= standardDayMinutes
        ? 0
        : (creditedAdditional < standardDayMinutes - scheduledMinutes
              ? creditedAdditional
              : standardDayMinutes - scheduledMinutes);
    final regular = standardDayMinutes == null
        ? total
        : (scheduledMinutes + topUp < standardDayMinutes
              ? scheduledMinutes + topUp
              : standardDayMinutes);
    return WorkHoursSummary(
      scheduledMinutes: scheduledMinutes,
      overtimeMinutes: overtimeMinutes,
      regularMinutes: regular,
      premiumEligibleMinutes: standardDayMinutes == null
          ? 0
          : (totalCredited > standardDayMinutes
                ? totalCredited - standardDayMinutes
                : 0),
      standardDayMinutes: standardDayMinutes,
    );
  }

  factory WorkHoursSummary.forIntervals({
    required List<EventInterval> intervals,
    int overtimeMinutes = 0,
    int? standardDayMinutes,
  }) => WorkHoursSummary.fromMinutes(
    scheduledMinutes: sumIntervalMinutes(intervals),
    overtimeMinutes: overtimeMinutes,
    standardDayMinutes: standardDayMinutes,
  );

  final int scheduledMinutes;
  final int overtimeMinutes;
  final int regularMinutes;
  final int premiumEligibleMinutes;
  final int? standardDayMinutes;

  /// Additional time credited for overtime classification, rounded by the
  /// configured 20-minute threshold. [overtimeMinutes] remains the exact
  /// recorded time and is used for actual-hours totals.
  int get creditedAdditionalMinutes => creditAdditionalMinutes(overtimeMinutes);

  static int creditAdditionalMinutes(int actualMinutes) {
    if (actualMinutes < 0) {
      throw ArgumentError.value(actualMinutes, 'actualMinutes');
    }
    final completedHours = actualMinutes ~/ 60;
    final remainder = actualMinutes % 60;
    return (completedHours + (remainder >= 20 ? 1 : 0)) * 60;
  }

  int get standardRateTopUpMinutes {
    final threshold = standardDayMinutes;
    if (threshold == null || scheduledMinutes >= threshold) return 0;
    final remaining = threshold - scheduledMinutes;
    final credited = creditedAdditionalMinutes;
    return credited < remaining ? credited : remaining;
  }

  int get totalMinutes => scheduledMinutes + overtimeMinutes;

  /// Rostered minutes plus the additional hours credited by the employer rule.
  /// This is distinct from [totalMinutes], which preserves the exact time.
  int get totalCreditedMinutes => scheduledMinutes + creditedAdditionalMinutes;

  static int sumIntervalMinutes(List<EventInterval> intervals) =>
      intervals.fold(
        0,
        (total, interval) =>
            total +
            (interval.endDayOffset - interval.startDayOffset) * 1440 +
            interval.endMinute -
            interval.startMinute,
      );
}
