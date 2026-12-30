import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/application/hour_facts.dart';
import 'package:shift_study/application/pay_estimate.dart';
import 'package:shift_study/data/preferences_repository.dart';
import 'package:shift_study/domain/hour_evidence.dart';
import 'package:shift_study/domain/pay_profile.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/domain/work_overtime.dart';
import 'package:shift_study/domain/work_session.dart';

const day = CivilDate(2034, 3, 8);
DateTime at(int minutes) => DateTime.utc(2034, 3, 8, 8, minutes);
final shift = ScheduleItem(
  id: 'split',
  title: 'Example split',
  kind: ScheduleKind.work,
  workCategory: WorkCategory.shift,
  employerName: 'Workshop',
  startDate: day,
  timeZoneId: 'UTC',
  intervals: [
    EventInterval.sameDay(startMinute: 480, endMinute: 660),
    EventInterval.sameDay(startMinute: 810, endMinute: 990),
  ],
);
final profile = PayProfile(
  id: 'job',
  revision: 2,
  state: ProfileState.active,
  employer: 'Workshop',
  contract: 'Workshop contract',
  currency: 'XAA',
  zone: 'UTC',
  effective: day,
  createdAt: at(-600),
  hourly: '12.345',
  thresholdScope: ThresholdScope.assignment,
  thresholdMinutes: 480,
  overtime: '1.5',
  creditScope: CreditScope.combined,
  remainderMinutes: 21,
  evidence: {for (final r in PayRule.values) r: RuleConfidence.provisional},
)..validate();
PayAssignment assignment({bool automatic = false, String? id}) => PayAssignment(
  link: occurrenceLink(id ?? shift.id, day),
  date: day,
  employer: profile.employer,
  profileId: profile.id,
  profileRevision: 2,
  revision: 1,
  kind: AssignmentKind.ordinary,
  breakKind: BreakKind.net,
  trackOutside: automatic,
);
WorkSession session(int? finish, {int start = 0, int? pause, int? resume}) =>
    WorkSession(
      id: 'session',
      scheduleItemId: shift.id,
      occurrenceDate: day,
      title: shift.title,
      category: WorkCategory.shift,
      employerName: profile.employer,
      timeZoneId: 'UTC',
      intervals: [
        if (pause != null)
          WorkSessionInterval(startedAt: at(start), endedAt: at(pause)),
        WorkSessionInterval(
          startedAt: at(resume ?? start),
          endedAt: finish == null ? null : at(finish),
        ),
      ],
      completedAt: finish == null ? null : at(finish),
    );
HourFact fact(
  int now, {
  bool closed = false,
  int? pause,
  int? resume,
  int start = 0,
  int logged = 0,
}) => buildHourFacts(
  items: [shift],
  sessions: [
    session(closed ? now : null, start: start, pause: pause, resume: resume),
  ],
  adjustments: [
    if (logged > 0)
      WorkOvertimeAdjustment(
        shiftItemId: shift.id,
        occurrenceDate: day,
        minutes: logged,
      ),
  ],
  preferences: const AppPreferences(),
  start: day,
  end: day,
  now: at(now),
).single;
PayEstimate project(HourFact value, {bool automatic = true}) =>
    projectPay([value], [profile], [assignment(automatic: automatic)]).single;

void main() {
  test('a resumed shift cannot credit live minutes already worked on another assignment', () {
    final other = ScheduleItem(
      id: 'overlap',
      title: 'Second job on contract',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.shift,
      employerName: profile.employer,
      startDate: day,
      timeZoneId: 'UTC',
      intervals: [EventInterval.sameDay(startMinute: 700, endMinute: 780)],
    );
    final second = buildHourFacts(
      items: [other],
      sessions: [session(300, start: 220).copyWith(scheduleItemId: other.id)],
      adjustments: [],
      preferences: const AppPreferences(),
      start: day,
      end: day,
      now: at(304),
    ).single;
    final rows = projectPay(
      [fact(304, pause: 180, resume: 210), second],
      [profile],
      [assignment(automatic: true), assignment(id: other.id)],
    );
    expect(rows, hasLength(2));
    for (final row in rows) {
      expect(row.issues, contains('Overlapping work intervals'));
      expect(row.base, isNull);
    }
  });

  test('legacy linked estimate still waits for completion, then uses unrounded worked time', () {
    final active = fact(304);
    expect(active.pending, isTrue);
    expect(active.values, isEmpty);
    expect(project(active, automatic: false).base, isNull);
    final done = project(fact(510, closed: true), automatic: false);
    expect(done.worked, 510);
    expect(done.base, 510);
    expect(done.minutes[HourCategory.overtime], 30);
  });
  test(
    'selected tracking credits outside roster once before and after completion',
    () {
      for (final (now, inside, outside, credited, base) in [
        (180, 180, 0, 0, 180),
        (304, 180, 124, 120, 300),
        (330, 180, 150, 180, 360),
        (510, 360, 150, 180, 540),
      ]) {
        final row = project(fact(now, closed: now == 510));
        expect(row.base, base, reason: 'At minute $now');
        final t = row.fact.tracking!;
        expect(
          [t.worked, t.inside, t.outside, t.remaining],
          [now, inside, outside, now < 510 ? 180 : 0],
        );
        expect(row.creditedOutside, credited);
        // At the second start only the first roster block has been worked.
        // All three credits still fit. Reallocate when the last block finishes.
        expect(row.ordinaryTopUp, now == 510 ? 120 : credited);
        expect(row.overtimeOutside, now == 510 ? 60 : 0);
        expect(row.minutes[HourCategory.regular], base.clamp(0, 480));
        expect(row.reference.pending, now < 510);
        if (now < 510) expect(combinedAmount([row]), isNull);
        if (now == 510) {
          expect(row.amount, '117.28');
          expect(row.additionalAmount, '43.21');
        }
      }
    },
  );
  test('unpaid, partial and multiple outside blocks are independent of entered minutes', () {
    final gap = project(fact(510, closed: true, pause: 180, resume: 330));
    expect([gap.worked, gap.creditedOutside, gap.base], [360, 0, 360]);
    final hourPaused = project(
      fact(510, closed: true, pause: 180, resume: 240),
    );
    expect(
      [
        hourPaused.fact.tracking!.inside,
        hourPaused.fact.tracking!.outside,
        hourPaused.worked,
        hourPaused.creditedOutside,
        hourPaused.base,
      ],
      [360, 90, 450, 120, 480],
    );
    final part = project(
      fact(510, closed: true, pause: 221, resume: 330, logged: 41),
    );
    expect(
      [
        part.worked,
        part.fact.tracking!.outside,
        part.creditedOutside,
        part.base,
      ],
      [401, 41, 60, 420],
    );
    final ends = project(
      fact(522, closed: true, pause: 180, resume: 330, start: -10),
    );
    expect(ends.fact.tracking!.blocks, [10, 12]);
    expect([ends.worked, ends.base], [382, 420]);
    final withLog = project(fact(510, closed: true, logged: 150));
    expect(
      [withLog.worked, withLog.base, withLog.overtimeOutside],
      [510, 540, 60],
    );
    expect(project(fact(304)).inputs, isNot(project(fact(305)).inputs));
  });
  test(
    'a changed employer or missing tracked source never confers a credit',
    () {
      final f = fact(304);
      expect(projectPay([f], [], [assignment(automatic: true)]), isEmpty);
      final different = PayAssignment.fromJson({
        ...assignment(automatic: true).toJson(),
        'employer': 'Other',
      });
      expect(projectPay([f], [profile], [different]), isEmpty);
      expect(
        () => PayAssignment.fromJson({
          ...assignment(automatic: true).toJson(),
          'extras': [25],
        }),
        throwsFormatException,
      );
    },
  );
}
