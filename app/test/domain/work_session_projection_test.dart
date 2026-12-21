import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/domain/work_session.dart';
import 'package:shift_study/domain/work_session_projection.dart';

void main() {
  const day = CivilDate(2026, 12, 8);
  final now = DateTime.utc(2026, 12, 8, 18);

  test('keeps roster, actual work and explicit overtime separate', () {
    final shift = ScheduleItem(
      id: 'synthetic-shift',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.shift,
      title: 'Synthetic shift',
      startDate: day,
      intervals: [
        EventInterval.sameDay(startMinute: 8 * 60, endMinute: 16 * 60),
      ],
    );
    final session = WorkSession(
      id: 'synthetic-session',
      scheduleItemId: shift.id,
      occurrenceDate: day,
      title: shift.title,
      category: WorkCategory.shift,
      intervals: [
        WorkSessionInterval(
          startedAt: DateTime.utc(2026, 12, 8, 8),
          endedAt: DateTime.utc(2026, 12, 8, 17),
        ),
      ],
      completedAt: DateTime.utc(2026, 12, 8, 17),
    );

    final projection = WorkOccurrenceHoursProjection.calculate(
      item: shift,
      occurrenceDate: day,
      sessions: [session],
      scheduledMinutes: 8 * 60,
      explicitOvertimeMinutes: 30,
      now: now,
      standardDayMinutes: 8 * 60,
    );

    expect(projection.scheduledMinutes, 8 * 60);
    expect(projection.actualMinutes, 9 * 60);
    expect(projection.hasActualEvidence, isTrue);
    expect(projection.explicitOvertimeMinutes, 30);
    expect(projection.overtimeSummary.totalMinutes, 8 * 60 + 30);
    expect(projection.overtimeSummary.creditedAdditionalMinutes, 60);
    expect(projection.overtimeSummary.totalCreditedMinutes, 9 * 60);
  });

  test('sums paused intervals and an open resumed interval', () {
    final shift = ScheduleItem(
      id: 'synthetic-paused-shift',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.shift,
      title: 'Synthetic paused shift',
      startDate: day,
      intervals: [
        EventInterval.sameDay(startMinute: 8 * 60, endMinute: 17 * 60),
      ],
    );
    final session = WorkSession(
      id: 'synthetic-paused-session',
      scheduleItemId: shift.id,
      occurrenceDate: day,
      title: shift.title,
      category: WorkCategory.shift,
      intervals: [
        WorkSessionInterval(
          startedAt: DateTime.utc(2026, 12, 8, 9),
          endedAt: DateTime.utc(2026, 12, 8, 11),
        ),
        WorkSessionInterval(startedAt: DateTime.utc(2026, 12, 8, 13)),
      ],
    );

    expect(
      WorkOccurrenceHoursProjection.actualMinutesForOccurrence(
        item: shift,
        occurrenceDate: day,
        sessions: [session],
        now: DateTime.utc(2026, 12, 8, 14),
      ),
      3 * 60,
    );
  });

  test('keeps an unscheduled session in the actual-only period total', () {
    final unscheduled = WorkSession(
      id: 'synthetic-unscheduled-session',
      occurrenceDate: day,
      title: 'Extra work',
      category: WorkCategory.shift,
      intervals: [
        WorkSessionInterval(
          startedAt: DateTime.utc(2026, 12, 8, 10),
          endedAt: DateTime.utc(2026, 12, 8, 12),
        ),
      ],
      completedAt: DateTime.utc(2026, 12, 8, 12),
    );
    final projection = WorkSessionPeriodProjection.calculate(
      sessions: [unscheduled],
      fromDate: day,
      throughDate: day,
      now: now,
    );

    expect(projection.linkedActualMinutes, 0);
    expect(projection.unscheduledActualMinutes, 2 * 60);
    expect(projection.totalActualMinutes, 2 * 60);
    expect(projection.unscheduledSessionCount, 1);
  });

  test('session time takes precedence over legacy actual intervals', () {
    final shift = ScheduleItem(
      id: 'synthetic-legacy-shift',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.shift,
      title: 'Synthetic legacy shift',
      startDate: day,
      intervals: [
        EventInterval.sameDay(startMinute: 8 * 60, endMinute: 16 * 60),
      ],
      actualIntervals: [
        EventInterval.sameDay(startMinute: 8 * 60, endMinute: 17 * 60),
      ],
      isCompleted: true,
    );
    final session = WorkSession(
      id: 'synthetic-legacy-session',
      scheduleItemId: shift.id,
      occurrenceDate: day,
      title: shift.title,
      category: WorkCategory.shift,
      intervals: [
        WorkSessionInterval(
          startedAt: DateTime.utc(2026, 12, 8, 8),
          endedAt: DateTime.utc(2026, 12, 8, 15),
        ),
      ],
      completedAt: DateTime.utc(2026, 12, 8, 15),
    );

    expect(
      WorkOccurrenceHoursProjection.actualMinutesForOccurrence(
        item: shift,
        occurrenceDate: day,
        sessions: [session],
        now: now,
      ),
      7 * 60,
    );
    expect(
      WorkOccurrenceHoursProjection.actualMinutesForOccurrence(
        item: shift,
        occurrenceDate: day,
        sessions: const [],
        now: now,
      ),
      9 * 60,
    );
  });

}
