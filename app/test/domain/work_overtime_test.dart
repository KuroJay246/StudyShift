import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/domain/work_overtime.dart';

void main() {
  test(
    'call-out logged extra time is not added again to tracked actual time',
    () {
      expect(
        callOutRecordedWorkedMinutes(
          scheduledMinutes: 240,
          loggedExtraMinutes: 60,
        ),
        300,
      );
      expect(
        callOutRecordedWorkedMinutes(
          scheduledMinutes: 240,
          loggedExtraMinutes: 60,
          actualMinutes: 300,
        ),
        300,
      );
    },
  );
  test('additional duration accepts bounded whole hours and minutes', () {
    expect(
      parseAdditionalDurationMinutes(hoursText: '1', minutesText: '20'),
      80,
    );
    expect(
      parseAdditionalDurationMinutes(hoursText: '0', minutesText: '20'),
      20,
    );
    expect(
      parseAdditionalDurationMinutes(hoursText: '', minutesText: '20'),
      20,
    );
    expect(
      parseAdditionalDurationMinutes(hoursText: '24', minutesText: '0'),
      1440,
    );
  });

  test('additional duration rejects malformed and out-of-range input', () {
    for (final (hours, minutes) in <(String, String)>[
      ('NaN', '0'),
      ('Infinity', '0'),
      ('-1', '0'),
      ('1.5', '0'),
      ('0', '60'),
      ('24', '1'),
      ('0', '0'),
      ('', ''),
    ]) {
      expect(
        parseAdditionalDurationMinutes(hoursText: hours, minutesText: minutes),
        isNull,
        reason: 'hours=$hours minutes=$minutes',
      );
    }
  });

  test(
    'split scheduled intervals sum worked time without counting the gap',
    () {
      final scheduledMinutes = WorkHoursSummary.sumIntervalMinutes([
        EventInterval.sameDay(startMinute: 360, endMinute: 540),
        EventInterval.sameDay(startMinute: 780, endMinute: 960),
      ]);

      final summary = WorkHoursSummary.fromMinutes(
        scheduledMinutes: scheduledMinutes,
        overtimeMinutes: 120,
      );

      expect(scheduledMinutes, 360);
      expect(summary.scheduledMinutes, 360);
      expect(summary.overtimeMinutes, 120);
      expect(summary.totalMinutes, 480);
      expect(summary.regularMinutes, 480);
      expect(summary.premiumEligibleMinutes, 0);
    },
  );

  test('call-out entry converts worked time at the time-and-a-half rule', () {
    expect(callOutCreditedHours(4 * 60), 6);
    expect(callOutCreditedHours(4 * 60, multiplier: 1.25), 5);
    expect(callOutCreditedHours(90), 2.25);
    expect(callOutCreditedHours(0), 0);
    expect(() => callOutCreditedHours(-1), throwsArgumentError);
  });

  test('configured eight-hour daily rule classifies time after threshold', () {
    final summary = WorkHoursSummary.fromMinutes(
      scheduledMinutes: 420,
      overtimeMinutes: 150,
      standardDayMinutes: 8 * 60,
    );

    expect(summary.totalMinutes, 570);
    expect(summary.creditedAdditionalMinutes, 180);
    expect(summary.regularMinutes, 480);
    expect(summary.premiumEligibleMinutes, 120);
    expect(summary.standardRateTopUpMinutes, 60);
  });

  test('credits additional hours after each 20-minute remainder', () {
    const cases = <(int, int)>[
      (0, 0),
      (15, 0),
      (20, 60),
      (45, 60),
      (59, 60),
      (60, 60),
      (75, 60),
      (80, 120),
      (140, 180),
    ];

    for (final (actualMinutes, creditedMinutes) in cases) {
      final summary = WorkHoursSummary.fromMinutes(
        scheduledMinutes: 7 * 60,
        overtimeMinutes: actualMinutes,
        standardDayMinutes: 8 * 60,
      );

      expect(
        summary.creditedAdditionalMinutes,
        creditedMinutes,
        reason: '$actualMinutes actual minutes',
      );
      expect(
        summary.totalMinutes,
        7 * 60 + actualMinutes,
        reason: 'actual time is retained for $actualMinutes minutes',
      );
    }
  });

  test('classifies the credited extra after the standard-rate top-up', () {
    final summary = WorkHoursSummary.fromMinutes(
      scheduledMinutes: 7 * 60,
      overtimeMinutes: 2 * 60 + 20,
      standardDayMinutes: 8 * 60,
    );

    expect(summary.scheduledMinutes, 7 * 60);
    expect(summary.overtimeMinutes, 2 * 60 + 20);
    expect(summary.creditedAdditionalMinutes, 3 * 60);
    expect(summary.totalCreditedMinutes, 10 * 60);
    expect(summary.regularMinutes, 8 * 60);
    expect(summary.standardRateTopUpMinutes, 60);
    expect(summary.premiumEligibleMinutes, 2 * 60);
    expect(summary.totalMinutes, 9 * 60 + 20);
  });

  test('applies the eight-hour rule to rostered time plus credited extra', () {
    const cases = <(int, int, int, int)>[
      (6, 1, 1, 0),
      (6, 2, 2, 0),
      (6, 3, 2, 1),
      (7, 1, 1, 0),
      (7, 2, 1, 1),
      (8, 1, 0, 1),
      (8, 2, 0, 2),
    ];

    for (final (rosteredHours, extraHours, topUpHours, overtimeHours)
        in cases) {
      final summary = WorkHoursSummary.fromMinutes(
        scheduledMinutes: rosteredHours * 60,
        overtimeMinutes: extraHours * 60,
        standardDayMinutes: 8 * 60,
      );

      expect(summary.standardRateTopUpMinutes, topUpHours * 60);
      expect(summary.premiumEligibleMinutes, overtimeHours * 60);
    }
  });

  test('Employer reference examples classify top-up before premium hours', () {
    const examples = <(int, int, int, int, int)>[
      // Rostered, extra, standard top-up, premium, actual total hours.
      (8, 1, 0, 1, 9), // Nov 12
      (7, 1, 1, 0, 8), // Nov 18
      (7, 3, 1, 2, 10), // Nov 21
      (7, 4, 1, 3, 11), // Nov 22
      (7, 2, 1, 1, 9), // Nov 25
      (6, 1, 1, 0, 7), // Dec 13
    ];

    for (final (rostered, extra, topUp, premium, total) in examples) {
      final summary = WorkHoursSummary.fromMinutes(
        scheduledMinutes: rostered * 60,
        overtimeMinutes: extra * 60,
        standardDayMinutes: 8 * 60,
      );
      expect(summary.standardRateTopUpMinutes, topUp * 60);
      expect(summary.premiumEligibleMinutes, premium * 60);
      expect(summary.totalMinutes, total * 60);
    }
  });

  test(
    'scheduled hours beyond the standard threshold are premium eligible',
    () {
      final summary = WorkHoursSummary.fromMinutes(
        scheduledMinutes: 10 * 60,
        overtimeMinutes: 0,
        standardDayMinutes: 8 * 60,
      );

      expect(summary.regularMinutes, 8 * 60);
      expect(summary.standardRateTopUpMinutes, 0);
      expect(summary.premiumEligibleMinutes, 2 * 60);
      expect(summary.totalMinutes, 10 * 60);
      expect(summary.totalCreditedMinutes, 10 * 60);
    },
  );

  test(
    'split intervals exclude unworked breaks before overtime is classified',
    () {
      final scheduledMinutes = WorkHoursSummary.sumIntervalMinutes([
        EventInterval.sameDay(startMinute: 360, endMinute: 600),
        EventInterval.sameDay(startMinute: 780, endMinute: 960),
      ]);
      final summary = WorkHoursSummary.fromMinutes(
        scheduledMinutes: scheduledMinutes,
        overtimeMinutes: 3 * 60,
        standardDayMinutes: 8 * 60,
      );

      expect(scheduledMinutes, 7 * 60);
      expect(summary.creditedAdditionalMinutes, 3 * 60);
      expect(summary.standardRateTopUpMinutes, 60);
      expect(summary.premiumEligibleMinutes, 2 * 60);
      expect(summary.totalMinutes, 10 * 60);
    },
  );

  test('overnight shift applies the daily threshold to start-date hours', () {
    final summary = WorkHoursSummary.forIntervals(
      intervals: [
        EventInterval.overnight(
          startMinute: 22 * 60 + 30,
          endMinute: 5 * 60 + 30,
        ),
      ],
      overtimeMinutes: 80,
      standardDayMinutes: 8 * 60,
    );

    expect(summary.scheduledMinutes, 7 * 60);
    expect(summary.overtimeMinutes, 80);
    expect(summary.creditedAdditionalMinutes, 2 * 60);
    expect(summary.standardRateTopUpMinutes, 60);
    expect(summary.regularMinutes, 8 * 60);
    expect(summary.premiumEligibleMinutes, 60);
    expect(summary.totalMinutes, 8 * 60 + 20);
    expect(summary.totalCreditedMinutes, 9 * 60);
  });

  test(
    'does not assume a premium threshold when no employer policy exists',
    () {
      final summary = WorkHoursSummary.fromMinutes(
        scheduledMinutes: 7 * 60,
        overtimeMinutes: 3 * 60,
      );

      expect(summary.totalMinutes, 10 * 60);
      expect(summary.regularMinutes, 10 * 60);
      expect(summary.premiumEligibleMinutes, 0);
    },
  );

  test('rejects negative work and overtime durations', () {
    expect(
      () => WorkHoursSummary.fromMinutes(
        scheduledMinutes: -1,
        overtimeMinutes: 0,
      ),
      throwsArgumentError,
    );
    expect(
      () => WorkHoursSummary.fromMinutes(
        scheduledMinutes: 1,
        overtimeMinutes: -1,
      ),
      throwsArgumentError,
    );
    expect(
      () => WorkHoursSummary.fromMinutes(
        scheduledMinutes: 1,
        overtimeMinutes: 0,
        standardDayMinutes: 0,
      ),
      throwsArgumentError,
    );
  });
}
