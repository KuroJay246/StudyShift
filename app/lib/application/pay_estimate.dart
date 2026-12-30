import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../domain/hour_evidence.dart';
import '../domain/pay_profile.dart';
import '../domain/schedule.dart';

final _scale = BigInt.from(1000000);
final _moneyScale = _scale * _scale * BigInt.from(6000);
BigInt _exact(String input) {
  final parts = input.split('.');
  return BigInt.parse(
    parts.first + (parts.length == 2 ? parts.last : '').padRight(6, '0'),
  );
}

/// Round only when presenting a currency amount. Weighted hours may recur.
String _display(
  BigInt number,
  BigInt denominator,
  int places, {
  bool trim = false,
}) {
  final factor = BigInt.from(10).pow(places);
  final rounded =
      (number * factor + (denominator ~/ BigInt.two)) ~/ denominator;
  final fraction = (rounded % factor).toString().padLeft(places, '0');
  final tail = trim ? fraction.replaceFirst(RegExp(r'0+$'), '') : fraction;
  return '${rounded ~/ factor}${places == 0 || tail.isEmpty ? '' : '.$tail'}';
}

int? creditExtra(PayProfile p, List<int> blocks) {
  if (blocks.isEmpty) return 0;
  if (!p.known(PayRule.rounding)) return null;
  int round(int raw) =>
      60 * (raw ~/ 60 + (raw % 60 >= p.remainderMinutes! ? 1 : 0));
  final total = blocks.fold<int>(0, (a, b) => a + b);
  return switch (p.creditScope) {
    CreditScope.unknown => null,
    CreditScope.exact => total,
    CreditScope.combined => round(total),
    CreditScope.perBlock => blocks.fold<int>(0, (a, b) => a + round(b)),
  };
}

class PayEstimate {
  PayEstimate(this.fact, this.profile, this.assignment, this.inputs);
  final HourFact fact;
  final PayProfile profile;
  final PayAssignment assignment;
  final String inputs;
  final minutes = <HourCategory, int>{};
  final issues = <String>[];
  final trace = <String>[];
  final weights = <HourCategory, BigInt>{};
  BigInt _value = BigInt.zero;
  bool _hasValue = false;
  int? base;
  int? creditedOutside, ordinaryTopUp, overtimeOutside;
  String? get additionalAmount {
    final regular = ordinaryTopUp, overtime = overtimeOutside;
    final p = profile;
    if (regular == null ||
        overtime == null ||
        !p.known(PayRule.hourly) ||
        p.hourly.isEmpty ||
        overtime > 0 && (p.overtime.isEmpty || !p.known(PayRule.overtime))) {
      return null;
    }
    final weighted =
        BigInt.from(regular) * _scale +
        (overtime == 0
            ? BigInt.zero
            : BigInt.from(overtime) * _exact(p.overtime));
    return _display(
      weighted * _exact(p.hourly) * BigInt.from(100),
      _moneyScale,
      p.precision,
    );
  }

  int? get worked => assignment.trackOutside
      ? fact.tracking?.worked
      : fact.pending
      ? null
      : fact.values.entries
            .where((v) => v.key.$2 == HourUnit.worked)
            .singleOrNull
            ?.value;
  String get subtotal => _hasValue
      ? _display(_value, _moneyScale, profile.precision)
      : 'Unavailable';
  String? get amount => issues.isEmpty && _hasValue ? subtotal : null;
  bool get classified =>
      base != null &&
      minutes.isNotEmpty &&
      minutes.values.fold<int>(0, (a, b) => a + b) == base;
  String get equivalentHours => !classified || weights.length != minutes.length
      ? 'Unavailable'
      : _display(
          weights.values.fold(BigInt.zero, (a, b) => a + b),
          _scale * BigInt.from(60),
          6,
          trim: true,
        );
  void _add(BigInt value) {
    _value += value;
    _hasValue = true;
  }

  /// Use this reference only when the user explicitly compares estimates.
  /// No inferred conversion to whole minutes for a fractional rate product.
  HourFact get reference {
    final values = {
      for (final e in fact.values.entries)
        if (e.key.$2 == HourUnit.worked) e.key: e.value,
    };
    final unknown = <(HourCategory, HourUnit)>{};
    for (final c in [
      HourCategory.regular,
      HourCategory.overtime,
      HourCategory.doubleDay,
      HourCategory.callOut,
      HourCategory.additional,
    ]) {
      final weighted = weights[c];
      if (!classified) {
        unknown.add((c, HourUnit.base));
        unknown.add((c, HourUnit.equivalent));
      } else if (minutes.containsKey(c)) {
        values[(c, HourUnit.base)] = minutes[c]!;
        if (weighted != null && weighted % _scale == BigInt.zero) {
          values[(c, HourUnit.equivalent)] = (weighted ~/ _scale).toInt();
        } else {
          unknown.add((c, HourUnit.equivalent));
        }
      }
    }
    return HourFact(
      link: fact.link,
      date: fact.date,
      employer: fact.employer,
      title: fact.title,
      status: 'Profile estimate · ${fact.status}',
      pending: fact.pending,
      estimated: true,
      scheduledMinutes: fact.scheduledMinutes,
      values: values,
      unavailable: unknown,
      explanation: [...fact.explanation, ...trace, ...issues],
      fingerprint: inputs,
      payScope: profile.id,
    );
  }
}

String? combinedAmount(List<PayEstimate> rows) {
  if (rows.isEmpty ||
      rows.any(
        (r) =>
            r.fact.pending ||
            r.amount == null ||
            r.profile.id != rows.first.profile.id ||
            r.profile.revision != rows.first.profile.revision,
      )) {
    return null;
  }
  return _display(
    rows.fold(BigInt.zero, (v, e) => v + e._value),
    _moneyScale,
    rows.first.profile.precision,
  );
}

List<PayEstimate> projectPay(
  List<HourFact> facts,
  List<PayProfile> profiles,
  List<PayAssignment> assignments,
) {
  final versions = {
    for (final p in profiles)
      if (p.state == ProfileState.active) (p.id, p.revision): p,
  };
  final pins = <String, PayAssignment>{};
  for (final a in assignments) {
    if ((pins[a.link]?.revision ?? 0) < a.revision) pins[a.link] = a;
  }
  final groups =
      <(String, CivilDate), List<(HourFact, PayProfile, PayAssignment)>>{};
  final seen = <String>{};
  for (final f in facts) {
    final a = pins[f.link];
    if (a == null ||
        a.date != f.date ||
        a.employer != f.employer ||
        !seen.add(f.link)) {
      continue;
    }
    final p = versions[(a.profileId, a.profileRevision)];
    if (p == null ||
        p.employer != f.employer ||
        p.effective.compareTo(f.date) > 0) {
      continue;
    }
    (groups[(p.id, f.date)] ??= []).add((f, p, a));
  }
  // Compare actual instants across reporting dates too. Never merge separate
  // occurrence IDs or pool hours across contracts to resolve a collision.
  final byProfile = <String, List<(int, int, CivilDate)>>{};
  for (final MapEntry(key: (id, date), value: members) in groups.entries) {
    final spans = byProfile[id] ??= [];
    for (final (f, _, assignment) in members) {
      if (assignment.trackOutside && f.tracking?.runningSpan != null) {
        final (start, end) = f.tracking!.runningSpan!;
        spans.add((start, end, date));
      }
      for (final (start, end) in f.spans) {
        spans.add((start, end, date));
      }
    }
  }
  final conflicts = <(String, CivilDate)>{};
  for (final MapEntry(key: id, value: spans) in byProfile.entries) {
    spans.sort((a, b) => a.$1.compareTo(b.$1));
    (int, int, CivilDate)? furthest;
    for (final span in spans) {
      if (span.$1 >= span.$2) conflicts.add((id, span.$3));
      if (furthest != null && span.$1 < furthest.$2) {
        conflicts
          ..add((id, span.$3))
          ..add((id, furthest.$3));
      }
      if (furthest == null || span.$2 > furthest.$2) furthest = span;
    }
  }
  final rows = <PayEstimate>[];
  for (final group in groups.values) {
    group.sort((x, y) {
      final byTime = (x.$1.spans.firstOrNull?.$1 ?? 0).compareTo(
        y.$1.spans.firstOrNull?.$1 ?? 0,
      );
      return byTime == 0 ? x.$1.link.compareTo(y.$1.link) : byTime;
    });
    final day = group.any((v) => v.$2.thresholdScope == ThresholdScope.day);
    final mixed = group.any((v) => v.$2.revision != group.first.$2.revision);
    final calls = group
        .where(
          (v) =>
              v.$3.kind == AssignmentKind.single ||
              v.$3.kind == AssignmentKind.assigned,
        )
        .length;
    final overlap = conflicts.contains((
      group.first.$2.id,
      group.first.$1.date,
    ));
    final uncertain =
        group.length > 1 &&
        (group.any((v) => v.$1.spans.isEmpty) ||
            day &&
                group.any(
                  (v) =>
                      v.$1.pending ||
                      v.$3.kind != AssignmentKind.ordinary ||
                      v.$3.special ||
                      v.$1.doubleDay ||
                      v.$1.spans.length != 1 ||
                      v.$1.zone != v.$2.zone,
                ));
    int? prior = 0;
    final digest = sha256
        .convert(
          utf8.encode(
            jsonEncode([
              overlap,
              for (final v in group)
                [
                  v.$1.fingerprint,
                  v.$2.toJson(),
                  v.$3.toJson(),
                  if (v.$3.trackOutside) ...[
                    v.$1.tracking?.worked,
                    v.$1.tracking?.outside,
                    v.$1.tracking?.blocks,
                  ],
                ],
            ]),
          ),
        )
        .toString();
    for (final (f, p, a) in group) {
      final row = PayEstimate(f, p, a, digest);
      rows.add(row);
      if (overlap || uncertain || mixed || calls > 1) {
        row.issues.add(
          overlap
              ? 'Overlapping work intervals'
              : 'Check assignment order, scope or multiple calls.',
        );
        continue;
      }
      _classify(row, day ? prior : 0);
      _valueOf(row);
      prior = prior != null && row.classified ? prior + row.base! : null;
    }
  }
  return rows;
}

void _classify(PayEstimate row, int? prior) {
  final p = row.profile, a = row.assignment, f = row.fact;
  void pending(String reason) {
    row.issues.add(reason);
  }

  final worked = row.worked;
  if (worked == null) {
    return pending(
      a.trackOutside
          ? 'Check shift tracking and time zone.'
          : 'Waiting for completed work.',
    );
  }
  if (f.zone != null && p.zone != f.zone) return pending('Time zones differ.');
  if (a.kind == AssignmentKind.unknown || a.ambiguousRecall) {
    return pending('Assignment type or recall unresolved.');
  }
  if (a.breakKind == BreakKind.unknown) return pending('Check breaks.');
  if (f.hasPause && p.pausesPaid != null && !p.known(PayRule.breaks)) {
    return pending('Paid pause policy not confirmed.');
  }
  if (f.hasPause && a.breakKind == BreakKind.unpaid) {
    return pending('Pauses already excluded. Check unpaid minutes.');
  }
  final unpaid = a.breakKind == BreakKind.unpaid ? a.breakMinutes : 0;
  final paidGap = a.breakKind == BreakKind.paid ? a.breakMinutes : 0;
  if (f.hasPause && p.pausesPaid == true && paidGap == 0) {
    return pending('Confirm the paid part of the tracked gap.');
  }
  if (paidGap > 0 || f.hasPause && a.breakKind == BreakKind.paid) {
    if (!f.hasPause || p.pausesPaid == false || paidGap == 0) {
      return pending('Check paid minutes against the tracked pauses and rule.');
    }
    var gaps = 0;
    for (var i = 1; i < f.spans.length; i++) {
      gaps += f.spans[i].$1 - f.spans[i - 1].$2;
    }
    if (paidGap > Duration(microseconds: gaps).inMinutes) {
      return pending('Paid minutes exceed the excluded pauses.');
    }
    row.trace.add('Paid pause · $paidGap min credited separately');
  }
  if (f.values.containsKey((HourCategory.callOut, HourUnit.worked)) &&
      a.kind == AssignmentKind.ordinary) {
    return pending('Choose a call-out assignment type for this record.');
  }
  final tracking = a.trackOutside ? f.tracking : null;
  if (tracking != null &&
      (a.kind != AssignmentKind.ordinary ||
          a.extras.isNotEmpty ||
          unpaid > 0 ||
          paidGap > 0)) {
    return pending('Check breaks or use entered extra minutes.');
  }
  final raw = tracking?.outside ?? a.extras.fold<int>(0, (x, y) => x + y);
  if (tracking != null && f.extraMinutes > 0) {
    row.trace.add(
      'Logged extra is shown separately. Only tracked time outside the roster is used.',
    );
  }
  if (raw + unpaid > worked) {
    return pending('Break and extra minutes exceed the recorded duration.');
  }
  if (tracking == null && f.extraMinutes > 0 && raw == 0) {
    return pending('Identify authorized extra minutes.');
  }
  final blocks = tracking == null
      ? a.extras
      : p.creditScope == CreditScope.perBlock
      ? tracking.blocks
      : [if (raw > 0) raw];
  final credit = creditExtra(p, blocks);
  if (credit == null) return pending('Extra credit rule not confirmed.');
  if (raw > 0) {
    row.trace.add(
      'Additional time · ${p.creditScope.label} · ${p.confidence(PayRule.rounding).label}',
    );
  }
  if (tracking != null) row.creditedOutside = credit;
  final net = worked - unpaid - raw + credit + paidGap;
  row.trace.add(
    '$worked min recorded − $unpaid unpaid − $raw additional + $credit credited',
  );
  final single = a.kind == AssignmentKind.single;
  final call = single || a.kind == AssignmentKind.assigned;
  final minimum = single ? p.minimumMinutes : null;
  if (minimum != null && !p.known(PayRule.minimum)) {
    return pending('Minimum not confirmed.');
  }
  final base = minimum != null && net < minimum ? minimum : net;
  row.base = base;
  if (minimum != null && net < minimum) {
    row.trace.add(
      'Total minimum · $minimum min · ${p.confidence(PayRule.minimum).label}',
    );
  }
  if (p.thresholdScope == ThresholdScope.day && prior != null) {
    row.trace.add('Earlier linked work · $prior base min');
  }
  if (a.crossesSpecialBoundary) {
    return pending('Special-day boundary unresolved.');
  }
  if (prior == null) {
    return pending('Earlier work has an unresolved classification.');
  }
  void part(HourCategory category, int minutes) {
    if (minutes > 0 || base == 0) row.minutes[category] = minutes;
  }

  final threshold = p.thresholdScope == ThresholdScope.disabled
      ? null
      : p.thresholdMinutes;
  void regular(int start, int duration) {
    if (p.thresholdScope == ThresholdScope.unknown ||
        !p.known(PayRule.threshold)) {
      return pending('Threshold not configured.');
    }
    final ordinary = threshold == null
        ? duration
        : (threshold - start).clamp(0, duration);
    part(HourCategory.regular, ordinary);
    if (duration > ordinary) part(HourCategory.overtime, duration - ordinary);
  }

  if (f.doubleDay || a.special) {
    if (call &&
        (p.precedence != SpecialRule.replaceCall ||
            !p.known(PayRule.precedence))) {
      return pending('Special day and call-out overlap.');
    }
    if (!p.known(PayRule.threshold) ||
        p.thresholdScope == ThresholdScope.unknown ||
        threshold != null && prior + base > threshold) {
      return pending('Special day and overtime overlap.');
    }
    part(HourCategory.doubleDay, base);
  } else if (!call) {
    regular(prior, base);
    if (tracking != null && row.classified) {
      // Allocate the ordinary part of the credit after already worked roster
      // time. Never add a top-up to the elapsed or the credited total again.
      final ordinary = row.minutes[HourCategory.regular] ?? 0;
      row.ordinaryTopUp = (ordinary - tracking.inside).clamp(0, credit);
      row.overtimeOutside = credit - row.ordinaryTopUp!;
    }
  } else {
    final initial = single ? minimum ?? base : a.assignedMinutes;
    if (initial == null || initial > base) {
      return pending('Check authorized assignment minutes.');
    }
    final rule = single ? p.singleExtension : p.assignedExtension;
    if (base > initial &&
        (!p.known(PayRule.extension) || rule == ExtensionRule.unknown)) {
      return pending('Call-out extension not configured.');
    }
    final callBase = rule == ExtensionRule.allAtCallRate ? base : initial;
    part(HourCategory.callOut, callBase);
    if (base > callBase) regular(prior + callBase, base - callBase);
  }
}

void _valueOf(PayEstimate row) {
  final p = row.profile, a = row.assignment;
  if (row.fact.pending && !a.trackOutside) return;
  final hourly = p.hourly.isNotEmpty && p.known(PayRule.hourly)
      ? _exact(p.hourly)
      : null;
  if (hourly == null) row.issues.add('Hourly rate not confirmed.');
  final hundred = BigInt.from(100);
  for (final e in row.minutes.entries) {
    final (rate, rule) = switch (e.key) {
      HourCategory.overtime => (p.overtime, PayRule.overtime),
      HourCategory.doubleDay => (p.special, PayRule.special),
      HourCategory.callOut => (p.callOut, PayRule.callOut),
      _ => ('1', null),
    };
    if (rate.isEmpty || rule != null && !p.known(rule)) {
      row.issues.add('${e.key.label} rate pending.');
      continue;
    }
    final weighted = _exact(rate) * BigInt.from(e.value);
    row.weights[e.key] = weighted;
    final value = hourly == null ? null : weighted * hourly * hundred;
    if (value != null) row._add(value);
    row.trace.add(
      '${e.key.label} · ${e.value} base min × $rate${rule == null ? '' : ' · ${p.confidence(rule).label}'}${value == null ? '' : ' · ${p.currency} ${_display(value, _moneyScale, p.precision)}'}',
    );
  }
  if (p.differential.isNotEmpty) {
    final n = a.premiumMinutes;
    if (n == null ||
        !p.known(PayRule.differential) ||
        row.base == null ||
        n > row.base!) {
      row.issues.add('Check premium eligibility.');
    } else if (p.premiumKind == PremiumKind.fixed || hourly != null) {
      final amount =
          _exact(p.differential) *
          BigInt.from(n) *
          (p.premiumKind == PremiumKind.fixed ? _scale * hundred : hourly!);
      row._add(amount);
      row.trace.add(
        'Premium · $n eligible min · ${p.currency} ${_display(amount, _moneyScale, p.precision)}',
      );
    }
  }
  for (final e in p.allowances.entries) {
    final n = a.approved[e.key];
    if (n == null || !p.known(PayRule.allowance)) {
      row.issues.add('${e.key} approval pending.');
      continue;
    }
    final amount = _exact(e.value) * BigInt.from(n) * (_moneyScale ~/ _scale);
    row._add(amount);
    row.trace.add(
      '${e.key} · $n × ${e.value} · ${p.currency} ${_display(amount, _moneyScale, p.precision)}',
    );
  }
}

String previewPayProfile(PayProfile profile) {
  final fact = HourFact(
    link: occurrenceLink('sample', profile.effective),
    date: profile.effective,
    employer: profile.employer,
    title: 'Sample',
    status: 'Completed',
    pending: false,
    scheduledMinutes: 360,
    values: const {(HourCategory.regular, HourUnit.worked): 360},
    explanation: const [],
    fingerprint: 'sample',
    zone: profile.zone,
  );
  final row = PayEstimate(
    fact,
    profile,
    PayAssignment(
      link: fact.link,
      date: fact.date,
      employer: fact.employer,
      profileId: profile.id,
      profileRevision: profile.revision,
      revision: 1,
      kind: AssignmentKind.ordinary,
      breakKind: BreakKind.net,
    ),
    'preview',
  );
  _classify(row, 0);
  _valueOf(row);
  return [
    'Example · 6 hours worked, breaks excluded',
    ...row.trace,
    ...row.issues,
    '${row.amount == null ? 'Known subtotal' : 'Estimate'} · ${profile.currency} ${row.subtotal}',
  ].join('\n');
}
