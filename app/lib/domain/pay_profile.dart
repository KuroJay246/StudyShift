import 'package:timezone/timezone.dart' as tz;

import 'civil_time_resolver.dart';
import 'pay_period.dart';
import 'schedule.dart';

enum ProfileState {
  draft('Draft'),
  active('Active'),
  archived('Archived');

  const ProfileState(this.label);
  final String label;
}

enum RuleConfidence {
  confirmed('Source-confirmed'),
  reported('Owner-reported'),
  provisional('Provisional'),
  pending('Pending');

  const RuleConfidence(this.label);
  final String label;
}

enum PayRule {
  hourly('Hourly'),
  threshold('Threshold'),
  overtime('Overtime'),
  rounding('Rounding'),
  callOut('Call out'),
  minimum('Minimum'),
  extension('Extension'),
  special('Special'),
  precedence('Precedence'),
  differential('Differential'),
  allowance('Allowance'),
  cycle('Cycle'),
  breaks('Breaks');

  const PayRule(this.label);
  final String label;
}

enum ThresholdScope {
  unknown('Not configured'),
  disabled('No threshold'),
  assignment('Continuous assignment'),
  day('Work date');

  const ThresholdScope(this.label);
  final String label;
}

enum CreditScope {
  unknown('Not configured'),
  exact('Exact minutes'),
  combined('Combined extras'),
  perBlock('Each extra block');

  const CreditScope(this.label);
  final String label;
}

enum ExtensionRule {
  unknown('Not configured'),
  allAtCallRate('All at call rate'),
  fillThreshold('Ordinary until threshold, then overtime');

  const ExtensionRule(this.label);
  final String label;
}

enum SpecialRule {
  unknown('Not configured'),
  replaceCall('Special rate replaces call-out');

  const SpecialRule(this.label);
  final String label;
}

enum PremiumKind {
  percent('Percent of hourly rate'),
  fixed('Fixed per eligible hour');

  const PremiumKind(this.label);
  final String label;
}

enum AssignmentKind {
  ordinary('Ordinary'),
  single('Single event'),
  assigned('Assigned shift'),
  unknown('Not configured');

  const AssignmentKind(this.label);
  final String label;
}

enum BreakKind {
  unknown('Not configured'),
  net('Unpaid time already excluded'),
  paid('Paid break'),
  unpaid('Deduct unpaid minutes'),
  workedThrough('Worked through / no break');

  const BreakKind(this.label);
  final String label;
}

void _require(bool ok, String reason) {
  if (!ok) throw FormatException(reason);
}

CivilDate _date(String raw) {
  final result = CivilDate.fromDateTime(DateTime.parse(raw));
  _require(result.toString() == raw && result.isValid, 'Invalid date.');
  return result;
}

PayPeriod _cycle(String raw) {
  final period = PayPeriod.decode(raw);
  _require(period.encode() == raw, 'Check the pay period.');
  return period;
}

bool _text(String s) => s.trim() == s && s.isNotEmpty && s.length <= 256;
bool _minutes(int? v) => v != null && v >= 1 && v <= 99999;

class PayProfile {
  const PayProfile({
    required this.id,
    required this.revision,
    required this.state,
    required this.employer,
    required this.contract,
    required this.currency,
    required this.zone,
    required this.effective,
    required this.createdAt,
    required this.evidence,
    this.hourly = '',
    this.overtime = '',
    this.callOut = '',
    this.special = '',
    this.differential = '',
    this.premiumKind = PremiumKind.percent,
    this.thresholdMinutes,
    this.thresholdScope = ThresholdScope.unknown,
    this.creditScope = CreditScope.unknown,
    this.remainderMinutes,
    this.minimumMinutes,
    this.singleExtension = ExtensionRule.unknown,
    this.assignedExtension = ExtensionRule.unknown,
    this.precedence = SpecialRule.unknown,
    this.allowances = const {},
    this.cycle,
    this.lagDays,
    this.firstPayDay,
    this.secondPayDay,
    this.pausesPaid,
    this.note = '',
    this.precision = 2,
  });
  final String id;
  final int revision;
  final ProfileState state;
  final String employer;
  final String contract;
  final String currency;
  final String zone;
  final CivilDate effective;
  final DateTime createdAt;
  final Map<PayRule, RuleConfidence> evidence;
  final String hourly;
  final String overtime;
  final String callOut;
  final String special;
  final String differential;
  final PremiumKind premiumKind;
  final int? thresholdMinutes;
  final ThresholdScope thresholdScope;
  final CreditScope creditScope;
  final int? remainderMinutes;
  final int? minimumMinutes;
  final ExtensionRule singleExtension;
  final ExtensionRule assignedExtension;
  final SpecialRule precedence;
  final Map<String, String> allowances;
  final PayPeriod? cycle;
  final int? lagDays;
  final int? firstPayDay;
  final int? secondPayDay;
  final bool? pausesPaid;
  final String note;
  final int precision;
  Map<String, dynamic> toJson() => {
    'id': id,
    'revision': revision,
    'state': state.name,
    'employer': employer,
    'contract': contract,
    'currency': currency,
    'zone': zone,
    'effective': effective.toString(),
    'createdAt': createdAt.toIso8601String(),
    'evidence': evidence.map((k, v) => MapEntry(k.name, v.name)),
    'hourly': hourly,
    'overtime': overtime,
    'callOut': callOut,
    'special': special,
    'differential': differential,
    'premiumKind': premiumKind.name,
    'thresholdMinutes': thresholdMinutes,
    'thresholdScope': thresholdScope.name,
    'creditScope': creditScope.name,
    'remainderMinutes': remainderMinutes,
    'minimumMinutes': minimumMinutes,
    'singleExtension': singleExtension.name,
    'assignedExtension': assignedExtension.name,
    'precedence': precedence.name,
    'allowances': allowances,
    'cycle': cycle?.encode(),
    'lagDays': lagDays,
    'firstPayDay': firstPayDay,
    'secondPayDay': secondPayDay,
    'pausesPaid': pausesPaid,
    'note': note,
    'precision': precision,
  };
  factory PayProfile.fromJson(Map<String, dynamic> json) {
    try {
      return PayProfile(
        id: json['id'] as String,
        revision: json['revision'] as int,
        state: ProfileState.values.byName(json['state']),
        employer: json['employer'] as String,
        contract: json['contract'] as String,
        currency: json['currency'] as String,
        zone: json['zone'] as String,
        effective: _date(json['effective']),
        createdAt: DateTime.parse(json['createdAt']),
        evidence: (json['evidence'] as Map).map(
          (k, v) => MapEntry(
            PayRule.values.byName(k),
            RuleConfidence.values.byName(v),
          ),
        ),
        hourly: json['hourly'] as String,
        overtime: json['overtime'] as String,
        callOut: json['callOut'] as String,
        special: json['special'] as String,
        differential: json['differential'] as String,
        premiumKind: PremiumKind.values.byName(json['premiumKind']),
        thresholdMinutes: json['thresholdMinutes'] as int?,
        thresholdScope: ThresholdScope.values.byName(json['thresholdScope']),
        creditScope: CreditScope.values.byName(json['creditScope']),
        remainderMinutes: json['remainderMinutes'] as int?,
        minimumMinutes: json['minimumMinutes'] as int?,
        singleExtension: ExtensionRule.values.byName(json['singleExtension']),
        assignedExtension: ExtensionRule.values.byName(
          json['assignedExtension'],
        ),
        precedence: SpecialRule.values.byName(json['precedence']),
        allowances: Map<String, String>.from(json['allowances']),
        cycle: json['cycle'] == null ? null : _cycle(json['cycle']),
        lagDays: json['lagDays'] as int?,
        firstPayDay: json['firstPayDay'] as int?,
        secondPayDay: json['secondPayDay'] as int?,
        pausesPaid: json['pausesPaid'] as bool?,
        note: json['note'] as String,
        precision: json['precision'] as int,
      )..validate();
    } catch (_) {
      throw const FormatException('Invalid PayProfile record.');
    }
  }

  CivilDate localDate(DateTime utc) {
    CivilTimeResolver();
    try {
      return CivilDate.fromDateTime(
        tz.TZDateTime.from(utc, CivilTimeResolver.locationFor(zone)),
      );
    } catch (_) {
      throw const FormatException('Choose a valid time zone.');
    }
  }

  RuleConfidence confidence(PayRule rule) =>
      evidence[rule] ?? RuleConfidence.pending;
  bool known(PayRule rule) => confidence(rule) != RuleConfidence.pending;
  PayProfile transition(ProfileState next, DateTime now) {
    _require(
      next == ProfileState.archived && state != ProfileState.archived ||
          next == ProfileState.active && state == ProfileState.draft,
      'Check the profile revision.',
    );
    final today = localDate(now);
    if (next == ProfileState.active) {
      _require(
        effective.compareTo(today) >= 0,
        'Choose today or a future date before activation.',
      );
    }
    return PayProfile.fromJson({
      ...toJson(),
      'revision': revision + 1,
      'state': next.name,
      'createdAt': now.toUtc().toIso8601String(),
      if (next == ProfileState.archived)
        'effective': today.addDays(1).toString(),
    });
  }

  void validate() {
    _require(
      [id, contract, zone, employer].every(_text) &&
          revision > 0 &&
          note.length <= 2000,
      'Enter an employer and contract.',
    );
    _require(
      RegExp(r'^[A-Z]{3}$').hasMatch(currency) &&
          precision >= 0 &&
          precision <= 6,
      'Check the currency and display precision.',
    );
    _require(createdAt.isUtc && effective.isValid, 'Check the profile dates.');
    final today = localDate(createdAt);
    _require(
      state == ProfileState.draft || effective.compareTo(today) >= 0,
      'Historical activation is unavailable.',
    );
    _require(
      allowances.length <= 50 && allowances.keys.every(_text),
      'Check the allowance names.',
    );
    for (final rate in [
      hourly,
      overtime,
      callOut,
      special,
      differential,
      ...allowances.values,
    ]) {
      if (rate.isEmpty) continue;
      _require(
        RegExp(r'^\d{1,7}(\.\d{1,6})?$').hasMatch(rate) &&
            rate.contains(RegExp('[1-9]')),
        'Use a positive rate with up to six decimal places.',
      );
    }
    _require(!allowances.values.contains(''), 'Enter each allowance amount.');
    _require(
      minimumMinutes == null || _minutes(minimumMinutes),
      'Check the minimum minutes.',
    );
    final limit =
        thresholdScope == ThresholdScope.assignment ||
        thresholdScope == ThresholdScope.day;
    _require(
      limit ? _minutes(thresholdMinutes) : thresholdMinutes == null,
      'Check the threshold minutes.',
    );
    final rounding =
        creditScope == CreditScope.combined ||
        creditScope == CreditScope.perBlock;
    _require(
      rounding
          ? (remainderMinutes != null &&
                remainderMinutes! > 0 &&
                remainderMinutes! < 60)
          : remainderMinutes == null,
      'Choose a remainder between 1 and 59 minutes.',
    );
    if (cycle != null) _cycle(cycle!.encode());
    _require(
      lagDays == null || cycle != null && lagDays! >= 0 && lagDays! <= 365,
      'Check the delay in days.',
    );
    for (final day in [firstPayDay, secondPayDay]) {
      _require(
        day == null ||
            cycle?.cycle == PayCycle.twiceMonthly &&
                lagDays == null &&
                day >= 1 &&
                day <= 31,
        'Check each expected payment date.',
      );
    }
  }

  CivilDate? expectedPayment(CivilDate worked) {
    final period = cycle;
    if (period == null || !known(PayRule.cycle)) return null;
    final end = period.endFor(period.startFor(worked));
    if (lagDays != null) return end.addDays(lagDays!);
    final first = end.day == 15;
    final day = first ? firstPayDay : secondPayDay;
    if (day == null) return null;
    final month = first ? end : end.addDays(1);
    final result = CivilDate(month.year, month.month, day);
    return result.isValid && result.compareTo(end) >= 0 ? result : null;
  }
}

PayProfile? effectivePayProfile(
  Iterable<PayProfile> history,
  String id,
  CivilDate date,
) {
  PayProfile? selected;
  for (final p in history) {
    if (p.id == id &&
        p.state != ProfileState.draft &&
        p.effective.compareTo(date) <= 0 &&
        (selected == null || p.revision > selected.revision)) {
      selected = p;
    }
  }
  return selected?.state == ProfileState.active ? selected : null;
}

class PayAssignment {
  const PayAssignment({
    required this.link,
    required this.date,
    required this.employer,
    required this.profileId,
    required this.profileRevision,
    required this.revision,
    this.kind = AssignmentKind.unknown,
    this.breakKind = BreakKind.unknown,
    this.breakMinutes = 0,
    this.assignedMinutes,
    this.extras = const [],
    this.trackOutside = false,
    this.special = false,
    this.crossesSpecialBoundary = false,
    this.ambiguousRecall = false,
    this.premiumMinutes,
    this.approved = const {},
    this.note = '',
  });
  final String link;
  final CivilDate date;
  final String employer;
  final String profileId;
  final int profileRevision;
  final int revision;
  final AssignmentKind kind;
  final BreakKind breakKind;
  final int breakMinutes;
  final int? assignedMinutes;
  final List<int> extras;
  final bool trackOutside;
  final bool special;
  final bool crossesSpecialBoundary;
  final bool ambiguousRecall;
  final int? premiumMinutes;
  final Map<String, int> approved;
  final String note;
  Map<String, dynamic> toJson() => {
    'link': link,
    'date': date.toString(),
    'employer': employer,
    'profileId': profileId,
    'profileRevision': profileRevision,
    'revision': revision,
    'kind': kind.name,
    'breakKind': breakKind.name,
    'breakMinutes': breakMinutes,
    'assignedMinutes': assignedMinutes,
    'extras': extras,
    if (trackOutside) 'trackOutside': true,
    'special': special,
    'crossesSpecialBoundary': crossesSpecialBoundary,
    'ambiguousRecall': ambiguousRecall,
    'premiumMinutes': premiumMinutes,
    'approved': approved,
    'note': note,
  };
  factory PayAssignment.fromJson(Map<String, dynamic> json) {
    try {
      return PayAssignment(
        link: json['link'] as String,
        date: _date(json['date']),
        employer: json['employer'] as String,
        profileId: json['profileId'] as String,
        profileRevision: json['profileRevision'] as int,
        revision: json['revision'] as int,
        kind: AssignmentKind.values.byName(json['kind']),
        breakKind: BreakKind.values.byName(json['breakKind']),
        breakMinutes: json['breakMinutes'] as int,
        assignedMinutes: json['assignedMinutes'] as int?,
        extras: List<int>.from(json['extras']),
        trackOutside: json['trackOutside'] as bool? ?? false,
        special: json['special'] as bool,
        crossesSpecialBoundary: json['crossesSpecialBoundary'] as bool,
        ambiguousRecall: json['ambiguousRecall'] as bool,
        premiumMinutes: json['premiumMinutes'] as int?,
        approved: Map<String, int>.from(json['approved']),
        note: json['note'] as String,
      )..validate();
    } catch (_) {
      throw const FormatException('Invalid PayAssignment record.');
    }
  }

  void validate() {
    _require(
      _text(profileId) &&
          _text(employer) &&
          revision > 0 &&
          profileRevision > 0 &&
          date.isValid,
      'Invalid assignment scope.',
    );
    _require(
      link.length <= 512 &&
          ((link.startsWith('occ:$date:') &&
                  link.length > 'occ:$date:'.length) ||
              (link.startsWith('session:') && link.length > 8)),
      'Select a work record.',
    );
    _require(
      breakKind == BreakKind.unpaid
          ? _minutes(breakMinutes)
          : breakMinutes == 0 ||
                breakKind == BreakKind.paid && _minutes(breakMinutes),
      'Check the break minutes.',
    );
    _require(
      assignedMinutes == null ||
          kind == AssignmentKind.assigned && _minutes(assignedMinutes),
      'Check assigned minutes.',
    );
    _require(
      !trackOutside || (kind == AssignmentKind.ordinary && extras.isEmpty && link.startsWith('occ:')),
      'Choose tracked or entered extras for a regular shift.',
    );
    _require(
      extras.length <= 100 && extras.every(_minutes) && note.length <= 2000,
      'Check the additional minutes.',
    );
    _require(
      premiumMinutes == null ||
          premiumMinutes! >= 0 && premiumMinutes! <= 99999,
      'Check premium minutes.',
    );
    _require(
      approved.length <= 50 &&
          approved.keys.every(_text) &&
          approved.values.every((n) => n >= 0 && n <= 9999),
      'Check approved counts.',
    );
  }
}
