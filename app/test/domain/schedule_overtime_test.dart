import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/domain/schedule.dart';

void main() {
  test('split work intervals reject overlapping blocks but allow touching', () {
    expect(
      hasOverlappingIntervals([
        EventInterval.sameDay(startMinute: 540, endMinute: 1020),
        EventInterval.sameDay(startMinute: 960, endMinute: 1320),
      ]),
      isTrue,
    );
    expect(
      hasOverlappingIntervals([
        EventInterval.sameDay(startMinute: 540, endMinute: 1020),
        EventInterval.sameDay(startMinute: 1020, endMinute: 1320),
      ]),
      isFalse,
    );
  });

  test('training sessions can record confirmed attendance', () {
    final session = ScheduleItem(
      id: 'synthetic-confirmed-training',
      kind: ScheduleKind.work,
      title: 'Synthetic ramp training',
      workCategory: WorkCategory.training,
      startDate: CivilDate(2026, 11, 6),
      isCompleted: true,
      intervals: [EventInterval.sameDay(startMinute: 600, endMinute: 1020)],
    );

    expect(session.supportsCompletionTracking, isTrue);
    expect(session.isCompleted, isTrue);
  });

  test('overtime extends only the final interval of a split shift', () {
    final planned = [
      EventInterval.sameDay(startMinute: 360, endMinute: 720),
      EventInterval.sameDay(startMinute: 900, endMinute: 1020),
    ];

    final actual = intervalsWithOvertimeEnd(planned, 1140);

    expect(actual, hasLength(2));
    expect(actual.first, planned.first);
    expect(actual.last.startMinute, 900);
    expect(actual.last.endMinute, 1140);
    expect(planned.last.endMinute, 1020);
  });

  test(
    'a finish time before the planned clock time rolls into the next day',
    () {
      final actual = intervalsWithOvertimeEnd([
        EventInterval.overnight(startMinute: 1320, endMinute: 360),
      ], 300);

      expect(actual.single.endDayOffset, 2);
      expect(actual.single.endMinute, 300);
    },
  );
}
