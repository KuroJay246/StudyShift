import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/domain/schedule_engine.dart';
import 'package:shift_study/platform/local_reminders.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

void main() {
  const planner = ReminderPlanner(ScheduleEngine());
  const workDate = CivilDate(2032, 12, 31);
  final event = ScheduleItem(
    id: 'travel',
    title: 'Synthetic appointment',
    kind: ScheduleKind.personal,
    startDate: workDate,
    timeZoneId: 'Pacific/Pago_Pago',
    intervals: [EventInterval.sameDay(startMinute: 1425, endMinute: 1435)],
    reminderMinutesBefore: 30,
  );

  test(
    'a refill across the date line preserves future alarms and their keys',
    () {
      tzdata.initializeTimeZones();
      final instant = DateTime.utc(2033, 1, 1, 10);
      final original = tz.TZDateTime.from(
        instant,
        tz.getLocation(event.timeZoneId!),
      );
      final target = tz.TZDateTime.from(
        instant,
        tz.getLocation('Pacific/Kiritimati'),
      );
      expect(CivilDate.fromDateTime(original), workDate);
      expect(CivilDate.fromDateTime(target), workDate.addDays(2));

      final before = planner.plan([event], original).single;
      final after = planner.window([event], target);
      expect(after.entries, hasLength(1));
      expect(after.entries.single.key, before.key);
      expect(after.entries.single.occurrenceDate, workDate);
      expect(
        after.entries.single.triggerAt.toUtc(),
        DateTime.utc(2033, 1, 1, 10, 15),
      );
      expect(after.refillAfter, isNull);
      expect(
        planner.plan([event], target, started: {(event.id, workDate)}),
        isEmpty,
      );
      expect(
        planner.plan([event], target.add(const Duration(minutes: 15))),
        isEmpty,
      );
    },
  );
}
