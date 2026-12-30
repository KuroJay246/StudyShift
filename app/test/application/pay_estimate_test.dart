import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/application/pay_estimate.dart';
import 'package:shift_study/domain/hour_evidence.dart';
import 'package:shift_study/domain/pay_profile.dart';
import 'package:shift_study/domain/pay_period.dart';
import 'package:shift_study/domain/schedule.dart';

const _date = CivilDate(2033, 5, 6);

PayProfile _profile({
  bool second = false,
  ProfileState state = ProfileState.active,
  int revision = 2,
  CivilDate effective = _date,
  CreditScope credit = CreditScope.exact,
  int? remainder,
  ThresholdScope threshold = ThresholdScope.assignment,
  SpecialRule precedence = SpecialRule.unknown,
  PayRule? pending,
  bool premium = false,
}) => PayProfile(
  id: second ? 'contract-b' : 'contract-a',
  revision: revision,
  state: state,
  employer: second ? 'Workshop B' : 'Workshop A',
  contract: 'Synthetic hourly contract',
  currency: second ? 'XBB' : 'XAA',
  zone: second ? 'Europe/Paris' : 'UTC',
  effective: effective,
  createdAt: DateTime.utc(2033, 5, 1),
  hourly: second ? '19' : '13.347',
  thresholdScope: threshold,
  thresholdMinutes: second ? 300 : 420,
  overtime: '1.25',
  creditScope: credit,
  remainderMinutes: remainder,
  callOut: '1.75',
  minimumMinutes: 180,
  singleExtension: ExtensionRule.allAtCallRate,
  assignedExtension: ExtensionRule.fillThreshold,
  special: '2',
  precedence: precedence,
  differential: premium ? '8' : '',
  allowances: premium ? const {'Workshop visit': '7.25'} : const {},
  evidence: {
    for (final rule in PayRule.values)
      rule: rule == pending
          ? RuleConfidence.pending
          : rule == PayRule.rounding
          ? RuleConfidence.provisional
          : RuleConfidence.reported,
  },
)..validate();

(int, int) _span(int startMinute, int endMinute) {
  int instant(int minute) =>
      DateTime.utc(2033, 5, 6, 0, minute).microsecondsSinceEpoch;
  return (instant(startMinute), instant(endMinute));
}

HourFact _fact(
  PayProfile profile,
  int worked, {
  String? id,
  bool call = false,
  bool special = false,
  int extra = 0,
  List<(int, int)>? spans,
}) => HourFact(
  link: occurrenceLink(id ?? profile.id, _date),
  date: _date,
  employer: profile.employer,
  zone: profile.zone,
  title: 'Example shift',
  status: 'Tracked',
  pending: false,
  doubleDay: special,
  hasPause: (spans?.length ?? 0) > 1,
  extraMinutes: extra,
  scheduledMinutes: worked - extra,
  spans: spans ?? [_span(600, 600 + worked)],
  values: {
    (call ? HourCategory.callOut : HourCategory.regular, HourUnit.worked):
        worked,
  },
  explanation: const [],
  fingerprint: 'synthetic-${id ?? profile.id}-$worked',
);

PayAssignment _pin(
  PayProfile profile,
  HourFact fact, {
  AssignmentKind kind = AssignmentKind.ordinary,
  BreakKind breaks = BreakKind.net,
  int unpaid = 0,
  int? assigned,
  List<int> extras = const [],
  bool boundary = false,
  bool ambiguous = false,
  int? eligible,
  Map<String, int> approved = const {},
}) => PayAssignment(
  link: fact.link,
  date: fact.date,
  employer: fact.employer,
  profileId: profile.id,
  profileRevision: profile.revision,
  revision: 1,
  kind: kind,
  breakKind: breaks,
  breakMinutes: unpaid,
  assignedMinutes: assigned,
  extras: extras,
  special: fact.doubleDay,
  crossesSpecialBoundary: boundary,
  ambiguousRecall: ambiguous,
  premiumMinutes: eligible,
  approved: approved,
)..validate();

void main() {
  test('an explicit paid portion of a tracked gap adds credit only', () {
    final p = PayProfile.fromJson({..._profile().toJson(), 'pausesPaid': true});
    final f = _fact(p, 240, spans: [_span(400, 520), _span(545, 665)]);
    PayEstimate estimate(int minutes) {
      final pin = PayAssignment.fromJson({
        ..._pin(p, f).toJson(),
        'breakKind': 'paid',
        'breakMinutes': minutes,
      });
      return projectPay([f], [p], [pin]).single;
    }

    final result = estimate(15);
    expect(result.worked, 240);
    expect(result.base, 255);
    expect(result.amount, '56.72');
    expect(estimate(26).amount, isNull);
    expect(estimate(0).amount, isNull);
  });

  test('cycle lag and expected days do not invent missing paydays', () {
    PayProfile withCycle(PayPeriod period, {int? lag}) => PayProfile.fromJson({
      ..._profile().toJson(),
      'cycle': period.encode(),
      'lagDays': lag,
      if (lag == null) 'firstPayDay': 31,
      if (lag == null) 'secondPayDay': 12,
    });
    final semi = withCycle(const PayPeriod(PayCycle.twiceMonthly));
    for (final month in [
      const CivilDate(2035, 2, 1),
      const CivilDate(2036, 2, 1),
      const CivilDate(2036, 4, 1),
    ]) {
      expect(semi.expectedPayment(month), isNull);
      expect(
        semi.expectedPayment(month.addDays(month.daysInMonth - 1)),
        CivilDate(month.year, month.month + 1, 12),
      );
    }
    expect(
      semi.expectedPayment(const CivilDate(2035, 12, 5)),
      const CivilDate(2035, 12, 31),
    );
    expect(
      semi.expectedPayment(const CivilDate(2035, 12, 20)),
      const CivilDate(2036, 1, 12),
    );
    expect(
      withCycle(
        const PayPeriod(PayCycle.biweekly, _date),
        lag: 2,
      ).expectedPayment(_date),
      _date.addDays(15),
    );
    expect(
      withCycle(
        const PayPeriod(PayCycle.weekly, _date),
        lag: 3,
      ).expectedPayment(_date),
      _date.addDays(9),
    );
    expect(
      withCycle(
        const PayPeriod(PayCycle.monthly),
        lag: 1,
      ).expectedPayment(_date),
      const CivilDate(2033, 6, 1),
    );
  });

  test(
    'overlap across work dates cannot silently inflate a combined amount',
    () {
      final p = _profile();
      final first = _fact(p, 120, spans: [_span(1380, 1500)]);
      final next = _date.addDays(1);
      final second = HourFact(
        link: occurrenceLink('next', next),
        date: next,
        employer: p.employer,
        zone: p.zone,
        title: 'Example next shift',
        status: 'Tracked',
        pending: false,
        scheduledMinutes: 120,
        values: first.values,
        explanation: const [],
        fingerprint: 'next',
        spans: [_span(1470, 1590)],
      );
      final rows = projectPay([first, second], [p], [
        _pin(p, first),
        _pin(p, second),
      ]);
      expect(rows.length, 2);
      expect(combinedAmount(rows), isNull);
      expect(rows.every((r) => r.worked == 120 && r.issues.isNotEmpty), isTrue);
    },
  );
  test(
    'only an explicit, effective, correctly scoped revision can estimate',
    () {
      final active = _profile();
      final row = _fact(active, 120);
      final pin = _pin(active, row);
      expect(projectPay([row], [active], []), isEmpty);
      for (final other in [
        _profile(state: ProfileState.draft),
        _profile(effective: _date.addDays(1)),
        _profile(revision: 3),
      ]) {
        expect(projectPay([row], [other], [pin]), isEmpty);
      }
      final wrongEmployer = _fact(_profile(second: true), 120, id: active.id);
      expect(projectPay([wrongEmployer], [active], [pin]), isEmpty);
      final future = _profile(revision: 3, effective: _date.addDays(1));
      expect(
        projectPay([row], [future, active], [pin]).single.profile.revision,
        2,
      );
    },
  );

  test(
    'independent employers preserve actuals, currencies and exact rates',
    () {
      final a = _profile();
      final b = _profile(second: true);
      final first = _fact(a, 480);
      final second = _fact(b, 480);
      final rows = projectPay([second, first], [a, b], [
        _pin(a, first),
        _pin(b, second),
      ]);
      expect(rows, hasLength(2));
      final left = rows.singleWhere((row) => row.fact.link == first.link);
      final right = rows.singleWhere((row) => row.fact.link == second.link);
      expect([left.profile.currency, right.profile.currency], ['XAA', 'XBB']);
      expect(
        [left.worked, right.worked, left.base, right.base],
        [480, 480, 480, 480],
      );
      expect(left.minutes[HourCategory.overtime], 60);
      expect(right.minutes[HourCategory.overtime], 180);
      expect([left.equivalentHours, right.equivalentHours], ['8.25', '8.75']);
      // 13.347 × 8.25 = 110.11275. Rounding the hourly rate first gives 110.14.
      expect([left.amount, right.amount], ['110.11', '166.25']);
      expect(left.reference.values[(HourCategory.overtime, HourUnit.base)], 60);
      expect(first.values, {(HourCategory.regular, HourUnit.worked): 480});
    },
  );

  test('remainder credit applies once per selected unit and never changes worked minutes', () {
    final combined = _profile(credit: CreditScope.combined, remainder: 21);
    final perBlock = _profile(credit: CreditScope.perBlock, remainder: 21);
    const cases = {
      0: 0,
      20: 0,
      21: 60,
      42: 60,
      59: 60,
      60: 60,
      80: 60,
      81: 120,
      141: 180,
    };
    for (final entry in cases.entries) {
      expect(
        creditExtra(combined, [entry.key]),
        entry.value,
        reason: '${entry.key} extra minutes',
      );
    }
    expect(creditExtra(perBlock, [11, 12]), 0);
    expect(creditExtra(combined, [11, 12]), 60);
    expect(creditExtra(_profile(), [11, 12]), 23);
    final fact = _fact(combined, 383, extra: 23);
    final result = projectPay([fact], [combined], [
      _pin(combined, fact, extras: [11, 12]),
    ]).single;
    expect(result.worked, 383);
    expect(result.base, 420);
    expect(result.minutes[HourCategory.overtime] ?? 0, 0);
  });

  test('a single minimum replaces a smaller quantity while a longer event keeps all time', () {
    final profile = _profile();
    PayEstimate run(int worked, {bool ambiguous = false}) {
      final fact = _fact(profile, worked, call: true);
      return projectPay([fact], [profile], [
        _pin(profile, fact, kind: AssignmentKind.single, ambiguous: ambiguous),
      ]).single;
    }

    final result = run(90);
    expect(
      [result.worked, result.base, result.minutes[HourCategory.callOut]],
      [90, 180, 180],
    );
    expect(result.equivalentHours, '5.25');
    expect(result.amount, '70.07');
    expect(run(240).minutes[HourCategory.callOut], 240);
    expect(run(90, ambiguous: true).amount, isNull);
  });

  test(
    'assigned coverage and credited extension form a disjoint rate partition',
    () {
      final p = _profile();
      final f = _fact(p, 540, call: true, extra: 240);
      final assigned = _pin(
        p,
        f,
        kind: AssignmentKind.assigned,
        assigned: 300,
        extras: [240],
      );
      final result = projectPay([f], [p], [assigned]).single;
      expect(result.worked, 540);
      expect(result.base, 540);
      expect(result.minutes[HourCategory.callOut], 300);
      expect(result.minutes[HourCategory.overtime], 120);
      expect(
        result.minutes.values.fold<int>(0, (sum, value) => sum + value),
        540,
      );
      // Five call hours, two ordinary and two overtime hours.
      expect(result.equivalentHours, '13.25');
      expect(result.amount, '176.85');
      final unassigned = _pin(
        p,
        f,
        kind: AssignmentKind.assigned,
        extras: [240],
      );
      expect(projectPay([f], [p], [unassigned]).single.amount, isNull);
    },
  );

  test(
    'a daily threshold uses chronological, distinct, non-overlapping work',
    () {
      final p = _profile(threshold: ThresholdScope.day);
      final morning = _fact(p, 240, id: 'morning', spans: [_span(360, 600)]);
      final later = _fact(p, 240, id: 'later');
      final pins = [_pin(p, later), _pin(p, morning)];
      final rows = projectPay([later, morning, morning], [p], pins);
      expect(rows, hasLength(2));
      expect(rows.first.minutes[HourCategory.regular], 240);
      expect(rows.last.minutes[HourCategory.regular], 180);
      expect(rows.last.minutes[HourCategory.overtime], 60);
      final overlap = _fact(p, 240, id: 'later', spans: [_span(599, 839)]);
      final conflicted = projectPay([morning, overlap], [p], pins);
      expect(conflicted, hasLength(2));
      for (final row in conflicted) {
        expect(row.amount, isNull);
        expect(row.issues, isNotEmpty);
      }
    },
  );

  test(
    'a split crossing midnight keeps one threshold and excludes the pause',
    () {
      final p = _profile();
      final f = _fact(p, 450, spans: [_span(840, 1020), _span(1230, 1500)]);
      final net = projectPay([f], [p], [_pin(p, f)]).single;
      expect(net.base, 450);
      expect(net.minutes[HourCategory.overtime], 30);
      final deductAgain = _pin(p, f, breaks: BreakKind.unpaid, unpaid: 30);
      expect(projectPay([f], [p], [deductAgain]).single.amount, isNull);
    },
  );

  test('an explicit unpaid break affects payable minutes only', () {
    final p = _profile();
    final f = _fact(p, 450);
    PayEstimate run(BreakKind breaks, [int unpaid = 0]) => projectPay(
      [f],
      [p],
      [_pin(p, f, breaks: breaks, unpaid: unpaid)],
    ).single;
    final reduced = run(BreakKind.unpaid, 30);
    expect(reduced.worked, 450);
    expect(reduced.base, 420);
    expect(reduced.minutes[HourCategory.overtime] ?? 0, 0);
    for (final kind in [BreakKind.net, BreakKind.workedThrough]) {
      expect(run(kind).minutes[HourCategory.overtime], 30);
    }
    final unknown = run(BreakKind.unknown);
    expect(unknown.worked, 450);
    expect(unknown.amount, isNull);
    expect(unknown.issues, isNotEmpty);
  });

  test(
    'a special rate preserves duration and needs explicit collision handling',
    () {
      final p = _profile();
      final ordinary = _fact(p, 300, special: true);
      final special = projectPay([ordinary], [p], [_pin(p, ordinary)]).single;
      expect(
        [special.worked, special.base, special.equivalentHours],
        [300, 300, '10'],
      );
      expect(special.amount, '133.47');
      final call = _fact(p, 180, special: true, call: true);
      final link = _pin(p, call, kind: AssignmentKind.single);
      expect(projectPay([call], [p], [link]).single.amount, isNull);
      final replace = _profile(precedence: SpecialRule.replaceCall);
      final result = projectPay([call], [replace], [link]).single;
      expect(result.equivalentHours, '6');
      expect(result.amount, '80.08');
      final crossed = _pin(p, ordinary, boundary: true);
      expect(projectPay([ordinary], [p], [crossed]).single.amount, isNull);
    },
  );

  test(
    'approved amounts and eligible hours are separate from base and actuals',
    () {
      final p = _profile(premium: true);
      final f = _fact(p, 240);
      final link = _pin(p, f, eligible: 120, approved: {'Workshop visit': 3});
      final result = projectPay([f], [p], [link]).single;
      // 4 × 13.347 + 2 × 13.347 × 8% + 3 × 7.25 = 77.27352.
      expect(result.amount, '77.27');
      expect([result.worked, result.base], [240, 240]);
      final partial = _profile(premium: true, pending: PayRule.differential);
      final unresolved = projectPay([f], [partial], [link]).single;
      expect(unresolved.amount, isNull);
      expect(unresolved.subtotal, '75.14');
      expect(unresolved.issues, isNotEmpty);
      expect(unresolved.worked, 240);
    },
  );

  test('a changed profile revision invalidates reviewed comparison inputs', () {
    final p = _profile();
    final next = _profile(revision: 3);
    final fact = _fact(p, 421);
    final prior = projectPay([fact], [p], [_pin(p, fact)]).single.reference;
    final changed = projectPay([fact], [next], [
      _pin(next, fact),
    ]).single.reference;
    expect(prior.fingerprint, isNot(changed.fingerprint));
    expect(prior.values[(HourCategory.overtime, HourUnit.base)], 1);
    // One minute × 1.25 cannot be represented as whole equivalent minutes.
    expect(
      prior.unavailable,
      contains((HourCategory.overtime, HourUnit.equivalent)),
    );
    expect(
      prior.values.containsKey((HourCategory.overtime, HourUnit.equivalent)),
      isFalse,
    );
    expect(prior.values[(HourCategory.regular, HourUnit.worked)], 421);
  });
}
