import 'package:flutter/material.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../application/pay_estimate.dart';
import '../../domain/civil_time_resolver.dart';
import '../../domain/hour_evidence.dart';
import '../../domain/pay_period.dart';
import '../../domain/pay_profile.dart';
import '../../domain/schedule.dart';
import '../design/studyshift_spacing.dart';
import '../widgets/pay_period_picker.dart' show payLabels;

typedef _Space = StudyShiftSpacing;

class PayProfileEditor extends StatefulWidget {
  const PayProfileEditor({
    super.key,
    required this.clock,
    required this.onSave,
    required this.employers,
    this.existing,
  });

  final DateTime Function() clock;
  final Future<void> Function(PayProfile) onSave;
  final List<String> employers;
  final PayProfile? existing;

  @override
  State<PayProfileEditor> createState() => _PayProfileEditorState();
}

class _Allowance {
  _Allowance([this.name = '', this.amount = '']);
  String name, amount;
}

class _PayProfileEditorState extends State<PayProfileEditor> {
  PayProfile? get _old => widget.existing;
  late final _id = _old?.id ?? newEvidenceId();
  late final _evidence = {...?_old?.evidence};
  late final _allowances = [
    for (final entry
        in _old?.allowances.entries ?? const <MapEntry<String, String>>[])
      _Allowance(entry.key, entry.value),
  ];

  late String _employer = _old?.employer ?? '';
  late String _contract = _old?.contract ?? '';
  late String _currency = _old?.currency ?? '';
  late String _zone = _old?.zone ?? '';
  late CivilDate? _effective = _old?.state == ProfileState.draft
      ? _old?.effective
      : null;
  late String _hourly = _old?.hourly ?? '';
  late int _precision = _old?.precision ?? 2;
  late String _note = _old?.note ?? '';
  late ThresholdScope _thresholdScope =
      _old?.thresholdScope ?? ThresholdScope.unknown;
  late String _thresholdHours = _hours(_old?.thresholdMinutes);
  late String _thresholdMinutes = _minutes(_old?.thresholdMinutes);
  late String _overtime = _old?.overtime ?? '';
  late bool? _pausesPaid = _old?.pausesPaid;
  late CreditScope _credit = _old?.creditScope ?? CreditScope.unknown;
  late String _remainder = _old?.remainderMinutes?.toString() ?? '';
  late String _callOut = _old?.callOut ?? '';
  late String _minimumHours = _hours(_old?.minimumMinutes);
  late String _minimumMinutes = _minutes(_old?.minimumMinutes);
  late ExtensionRule _single = _old?.singleExtension ?? ExtensionRule.unknown;
  late ExtensionRule _assigned =
      _old?.assignedExtension ?? ExtensionRule.unknown;
  late String _special = _old?.special ?? '';
  late SpecialRule _precedence = _old?.precedence ?? SpecialRule.unknown;
  late PremiumKind? _kind = _differential.isEmpty ? null : _old?.premiumKind;
  late String _differential = _old?.differential ?? '';
  late PayCycle? _cycle = _old?.cycle?.cycle;
  late CivilDate? _anchor = _old?.cycle?.anchor;
  late String _lag = _old?.lagDays?.toString() ?? '';
  late String _first = _old?.firstPayDay?.toString() ?? '';
  late String _second = _old?.secondPayDay?.toString() ?? '';

  bool _dirty = false, _busy = false;
  String? _error;
  bool get _hasThreshold =>
      _thresholdScope == ThresholdScope.assignment ||
      _thresholdScope == ThresholdScope.day;
  bool get _round =>
      _credit == CreditScope.combined || _credit == CreditScope.perBlock;
  bool get _needAnchor =>
      _cycle == PayCycle.weekly || _cycle == PayCycle.biweekly;
  bool get _twice => _cycle == PayCycle.twiceMonthly;

  String _hours(int? minutes) =>
      minutes == null ? '' : (minutes ~/ 60).toString();
  String _minutes(int? minutes) =>
      minutes == null ? '' : (minutes % 60).toString();

  void _change(VoidCallback change) {
    setState(() {
      _error = null;
      _dirty = true;
      change();
    });
  }

  int? _whole(String raw, String label) {
    if (raw.trim().isEmpty) return null;
    final parsed = int.tryParse(raw.trim());
    if (parsed == null || parsed < 0) {
      throw FormatException('Enter a whole number for $label.');
    }
    return parsed;
  }

  int? _duration(String hours, String minutes, String label) {
    if (hours.trim().isEmpty && minutes.trim().isEmpty) return null;
    try {
      return HourQuantity.hm(hours, minutes).ticks ~/ HourQuantity.perMinute;
    } on FormatException catch (e) {
      throw FormatException('$label · ${e.message}');
    }
  }

  PayProfile _draft() {
    final day = _effective;
    if (_employer.trim().isEmpty) {
      throw const FormatException('Enter the employer.');
    }
    if (_contract.trim().isEmpty) {
      throw const FormatException('Enter your job or contract.');
    }
    if (_zone.isEmpty) {
      throw const FormatException('Choose the work time zone.');
    }
    if (day == null) throw const FormatException('Choose an effective date.');
    if (_needAnchor && _anchor == null) {
      throw const FormatException('Choose a pay period start date.');
    }

    final amounts = <String, String>{};
    final names = <String>{};
    for (final row in _allowances) {
      final name = row.name.trim();
      if (name.isEmpty || row.amount.trim().isEmpty) {
        throw const FormatException(
          'Enter a name and amount for each allowance or remove the row.',
        );
      }
      if (!names.add(name.toLowerCase())) {
        throw const FormatException('Use a distinct name for each allowance.');
      }
      amounts[name] = row.amount.trim();
    }
    final cycle = _cycle;
    return PayProfile(
      id: _id,
      revision: (_old?.revision ?? 0) + 1,
      state: ProfileState.draft,
      employer: _employer.trim(),
      contract: _contract.trim(),
      currency: _currency.trim().toUpperCase(),
      zone: _zone,
      effective: day,
      createdAt: widget.clock().toUtc(),
      evidence: {
        for (final rule in _configured)
          rule: _evidence[rule] ?? RuleConfidence.pending,
      },
      hourly: _hourly.trim(),
      precision: _precision,
      thresholdScope: _thresholdScope,
      thresholdMinutes: _hasThreshold
          ? _duration(_thresholdHours, _thresholdMinutes, 'Overtime threshold')
          : null,
      overtime: _overtime.trim(),
      pausesPaid: _pausesPaid,
      creditScope: _credit,
      remainderMinutes: _round ? _whole(_remainder, 'extra minutes') : null,
      callOut: _callOut.trim(),
      minimumMinutes: _duration(
        _minimumHours,
        _minimumMinutes,
        'Call-out minimum',
      ),
      singleExtension: _single,
      assignedExtension: _assigned,
      special: _special.trim(),
      precedence: _precedence,
      differential: _differential.trim(),
      premiumKind: _kind ?? PremiumKind.percent,
      allowances: amounts,
      cycle: cycle == null
          ? null
          : PayPeriod(cycle, _needAnchor ? _anchor : null),
      lagDays:
          cycle != null &&
              (!_twice || _first.trim().isEmpty && _second.trim().isEmpty)
          ? _whole(_lag, 'days after period')
          : null,
      firstPayDay: _twice ? _whole(_first, 'first payday') : null,
      secondPayDay: _twice ? _whole(_second, 'second payday') : null,
      note: _note.trim(),
    )..validate();
  }

  Future<void> _leave(bool popped, bool? result) async {
    if (popped || _busy || !_dirty) return;
    final discard = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('Discard profile changes?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep editing'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Discard'),
          ),
        ],
      ),
    );
    if (discard == true && mounted) Navigator.pop(context);
  }

  Future<void> _preview() async {
    if (_busy) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final draft = _draft();
      final sample = previewPayProfile(draft);
      final save = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          insetPadding: const EdgeInsets.all(_Space.pageMargin),
          title: const Text('Preview draft'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: _Space.x2,
            children: [
              Text('${draft.employer} · ${draft.contract}'),
              Text('${draft.currency} · ${draft.zone}'),
              Text('Revision ${draft.revision} · From ${draft.effective}'),
              if (draft.effective.compareTo(draft.localDate(draft.createdAt)) <
                  0)
                const Text(
                  'This date has passed. Choose today or a future date before activation.',
                ),
              if (_old case final prior?
                  when prior.state == ProfileState.active) ...[
                const Divider(),
                Text('Active revision ${prior.revision}'),
                Text(previewPayProfile(prior)),
              ],
              const Divider(),
              const Text('Sample estimate'),
              Text(sample),
              for (final rule in _configured)
                Text('${rule.label} · ${draft.confidence(rule).label}'),
              const Divider(),
              const Text(
                'Saving a draft leaves current estimates and recorded hours unchanged. Activate it separately.',
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Keep editing'),
            ),
            FilledButton(
              key: const ValueKey('profile-save'),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Save draft'),
            ),
          ],
        ),
      );
      if (save != true || !mounted) return;
      await widget.onSave(draft);
      if (mounted) Navigator.pop(context, true);
    } on FormatException catch (e) {
      _error = e.message;
    } catch (_) {
      _error =
          'Could not save this profile. Your edits are still here. Try again.';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Set<PayRule> get _configured => {
    if (_hourly.trim().isNotEmpty) PayRule.hourly,
    if (_thresholdScope != ThresholdScope.unknown) PayRule.threshold,
    if (_overtime.trim().isNotEmpty) PayRule.overtime,
    if (_pausesPaid != null) PayRule.breaks,
    if (_credit != CreditScope.unknown) PayRule.rounding,
    if (_callOut.trim().isNotEmpty) PayRule.callOut,
    if (_minimumHours.trim().isNotEmpty || _minimumMinutes.trim().isNotEmpty)
      PayRule.minimum,
    if (_single != ExtensionRule.unknown || _assigned != ExtensionRule.unknown)
      PayRule.extension,
    if (_special.trim().isNotEmpty) PayRule.special,
    if (_precedence != SpecialRule.unknown) PayRule.precedence,
    if (_differential.trim().isNotEmpty) PayRule.differential,
    if (_allowances.isNotEmpty) PayRule.allowance,
    if (_cycle != null) PayRule.cycle,
  };

  Widget _field(
    String label,
    String value,
    ValueChanged<String> set, {
    TextInputType keyboard = const TextInputType.numberWithOptions(
      decimal: true,
    ),
    int lines = 1,
    PayRule? rule,
  }) => Column(
    key: ValueKey(label),
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ExcludeSemantics(child: Text(label)),
      const SizedBox(height: _Space.x1),
      Semantics(
        label: label,
        child: TextFormField(
          initialValue: value,
          maxLines: lines,
          keyboardType: keyboard,
          onChanged: (text) => _change(() {
            set(text);
            if (rule != null) _evidence.remove(rule);
          }),
        ),
      ),
    ],
  );

  Widget _row(String title, String value, VoidCallback? onTap) => ListTile(
    key: ValueKey(title),
    contentPadding: EdgeInsets.zero,
    title: Text(title),
    subtitle: Text(value),
    trailing: onTap == null ? null : const Icon(Icons.chevron_right),
    onTap: onTap,
  );

  // Wrapped list tiles keep long role names and choices readable at 200% text.
  Widget _choice<T>(
    String title,
    T current,
    Map<T, String> choices,
    ValueChanged<T> set, {
    PayRule? rule,
    bool searchable = false,
  }) => _row(title, choices[current] ?? 'Choose', () async {
    FocusManager.instance.primaryFocus?.unfocus();
    var filter = '';
    final selected = await showModalBottomSheet<MapEntry<T, String>>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (sheet) => StatefulBuilder(
        builder: (sheet, refresh) {
          final rows = choices.entries
              .where((entry) => entry.value.toLowerCase().contains(filter))
              .toList();
          return Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.viewInsetsOf(sheet).bottom,
            ),
            child: SafeArea(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: ListView.builder(
                      shrinkWrap: true,
                      padding: const EdgeInsets.all(_Space.pageMargin),
                      itemCount: rows.isEmpty ? 2 : rows.length + 1,
                      itemBuilder: (context, index) {
                        if (index == 0) {
                          return searchable
                              ? TextField(
                                  decoration: InputDecoration(
                                    labelText: title,
                                    prefixIcon: const Icon(Icons.search),
                                  ),
                                  onChanged: (v) => refresh(
                                    () => filter = v.trim().toLowerCase(),
                                  ),
                                )
                              : Text(
                                  title,
                                  style: Theme.of(context).textTheme.titleLarge,
                                );
                        }
                        if (rows.isEmpty) {
                          return const ListTile(title: Text('No matches'));
                        }
                        final row = rows[index - 1];
                        final active = row.key == current;
                        return ListTile(
                          title: Text(row.value),
                          selected: active,
                          trailing: active ? const Icon(Icons.check) : null,
                          onTap: () => Navigator.pop(sheet, row),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    if (selected != null && mounted && selected.key != current) {
      _change(() {
        set(selected.key);
        if (rule != null) _evidence.remove(rule);
      });
    }
  });

  Widget _source(PayRule rule) => _choice(
    '${rule.label} evidence',
    _evidence[rule] ?? RuleConfidence.pending,
    {for (final entry in RuleConfidence.values) entry: entry.label},
    (value) => _evidence[rule] = value,
  );

  Widget _date(
    String label,
    CivilDate? selected,
    ValueChanged<CivilDate> set,
  ) => _row(
    label,
    selected == null
        ? 'Choose date'
        : MaterialLocalizations.of(context)
              .formatFullDate(selected.toDateTime()),
    () async {
      CivilTimeResolver();
      final instant = widget.clock();
      final today = _zone.isEmpty
          ? instant.toLocal()
          : tz.TZDateTime.from(instant, CivilTimeResolver.locationFor(_zone));
      final day = await showDatePicker(
        context: context,
        firstDate: DateTime(1),
        lastDate: DateTime(9999, 12, 31),
        currentDate: today,
        initialDate: selected?.toDateTime() ?? today,
        helpText: label,
      );
      if (day != null && mounted) {
        _change(() => set(CivilDate.fromDateTime(day)));
      }
    },
  );

  Widget _section(String title, List<Widget> fields) => ExpansionTile(
    tilePadding: EdgeInsets.zero,
    title: Text(title),
    childrenPadding: const EdgeInsets.only(bottom: _Space.x4),
    children: [
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: _Space.x3,
        children: fields,
      ),
    ],
  );

  late final _zones = () {
    CivilTimeResolver();
    return {
      'UTC': 'UTC',
      for (final z in tz.timeZoneDatabase.locations.keys) z: z,
    };
  }();

  Widget _durationInput(
    String label,
    String hours,
    String minutes,
    void Function(String, String) set,
    PayRule rule,
  ) => Column(
    spacing: _Space.x2,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(label, style: Theme.of(context).textTheme.titleMedium),
      _field(
        'Hours',
        hours,
        (v) => set(v, minutes),
        keyboard: TextInputType.number,
        rule: rule,
      ),
      _field(
        'Minutes',
        minutes,
        (v) => set(hours, v),
        keyboard: TextInputType.number,
        rule: rule,
      ),
    ],
  );

  Widget _overtimeSection() => _section('Overtime and breaks', [
    const Text(
      'Choose “No threshold” for a flat hourly rate. Leave the threshold unconfigured if you are unsure. Ordinary estimates will stay pending.',
    ),
    _choice(
      'Overtime threshold',
      _thresholdScope,
      {for (final v in ThresholdScope.values) v: v.label},
      (v) => _thresholdScope = v,
      rule: PayRule.threshold,
    ),
    if (_hasThreshold)
      _durationInput(
        'Time before overtime',
        _thresholdHours,
        _thresholdMinutes,
        (h, m) {
          _thresholdHours = h;
          _thresholdMinutes = m;
        },
        PayRule.threshold,
      ),
    if (_configured.contains(PayRule.threshold)) _source(PayRule.threshold),
    _field(
      'Overtime multiplier',
      _overtime,
      (v) => _overtime = v,
      rule: PayRule.overtime,
    ),
    if (_configured.contains(PayRule.overtime)) _source(PayRule.overtime),
    _choice<bool?>(
      'Tracked pauses',
      _pausesPaid,
      const {null: 'Ask per shift', false: 'Unpaid', true: 'Paid'},
      (v) => _pausesPaid = v,
      rule: PayRule.breaks,
    ),
    if (_pausesPaid != null) _source(PayRule.breaks),
    _choice(
      'Extra time credit',
      _credit,
      {for (final v in CreditScope.values) v: v.label},
      (v) => _credit = v,
      rule: PayRule.rounding,
    ),
    if (_round) ...[
      const Text(
        'For each full hour, credit one hour. Choose how many remaining minutes count as another hour. Recorded time stays exact.',
      ),
      _field(
        'Remaining minutes (1–59)',
        _remainder,
        (v) => _remainder = v,
        keyboard: TextInputType.number,
        rule: PayRule.rounding,
      ),
    ],
    if (_configured.contains(PayRule.rounding)) _source(PayRule.rounding),
  ]);

  Widget _callOutSection() => _section('Call-outs', [
    _field(
      'Call-out multiplier',
      _callOut,
      (v) => _callOut = v,
      rule: PayRule.callOut,
    ),
    if (_configured.contains(PayRule.callOut)) _source(PayRule.callOut),
    _durationInput(
      'Minimum for a single event',
      _minimumHours,
      _minimumMinutes,
      (h, m) {
        _minimumHours = h;
        _minimumMinutes = m;
      },
      PayRule.minimum,
    ),
    if (_configured.contains(PayRule.minimum)) _source(PayRule.minimum),
    _choice(
      'Beyond the minimum',
      _single,
      {for (final v in ExtensionRule.values) v: v.label},
      (v) => _single = v,
      rule: PayRule.extension,
    ),
    _choice(
      'Beyond the assigned shift',
      _assigned,
      {for (final v in ExtensionRule.values) v: v.label},
      (v) => _assigned = v,
      rule: PayRule.extension,
    ),
    if (_configured.contains(PayRule.extension)) _source(PayRule.extension),
  ]);

  Widget _supplements() => _section('Special days and extras', [
    _field(
      'Special day multiplier',
      _special,
      (v) => _special = v,
      rule: PayRule.special,
    ),
    if (_configured.contains(PayRule.special)) _source(PayRule.special),
    _choice(
      'Special day with a call-out',
      _precedence,
      {for (final v in SpecialRule.values) v: v.label},
      (v) => _precedence = v,
      rule: PayRule.precedence,
    ),
    if (_configured.contains(PayRule.precedence)) _source(PayRule.precedence),
    _choice<PremiumKind?>(
      'Shift premium',
      _kind,
      {null: 'Not configured', for (final v in PremiumKind.values) v: v.label},
      (v) {
        _kind = v;
        _differential = '';
      },
      rule: PayRule.differential,
    ),
    if (_kind != null)
      _field(
        _kind == PremiumKind.percent
            ? 'Premium percent'
            : 'Amount per eligible hour',
        _differential,
        (v) => _differential = v,
        rule: PayRule.differential,
      ),
    if (_configured.contains(PayRule.differential))
      _source(PayRule.differential),
    for (final row in _allowances)
      Column(
        key: ObjectKey(row),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: _Space.x2,
        children: [
          _field(
            'Allowance name',
            row.name,
            (v) => row.name = v,
            keyboard: TextInputType.text,
            rule: PayRule.allowance,
          ),
          _field(
            'Amount per approval',
            row.amount,
            (v) => row.amount = v,
            rule: PayRule.allowance,
          ),
          TextButton(
            onPressed: () => _change(() {
              _allowances.remove(row);
              _evidence.remove(PayRule.allowance);
            }),
            child: const Text('Remove allowance'),
          ),
        ],
      ),
    OutlinedButton(
      onPressed: () => _change(() => _allowances.add(_Allowance())),
      child: const Text('Add allowance'),
    ),
    if (_allowances.isNotEmpty) _source(PayRule.allowance),
  ]);

  Widget _periodSection() => _section('Pay period', [
    _choice<PayCycle?>(
      'Cycle',
      _cycle,
      {null: 'Not configured', ...payLabels},
      (v) {
        _cycle = v;
        _anchor = null;
        _lag = _first = _second = '';
      },
      rule: PayRule.cycle,
    ),
    if (_needAnchor)
      _date('Period start', _anchor, (v) {
        _anchor = v;
        _evidence.remove(PayRule.cycle);
      }),
    if (_twice) ...[
      const Text(
        'Work from the 1st to 15th is the first half. The second half runs from the 16th to month end. Leave uncertain paydays blank.',
      ),
      _field(
        'First half payday this month (1–31)',
        _first,
        (v) => _first = v,
        keyboard: TextInputType.number,
        rule: PayRule.cycle,
      ),
      _field(
        'Second half payday next month (1–31)',
        _second,
        (v) => _second = v,
        keyboard: TextInputType.number,
        rule: PayRule.cycle,
      ),
    ],
    if (_cycle != null &&
        (!_twice || _first.trim().isEmpty && _second.trim().isEmpty))
      KeyedSubtree(
        key: ValueKey(_cycle),
        child: _field(
          'Days after period end (optional)',
          _lag,
          (v) => _lag = v,
          keyboard: TextInputType.number,
          rule: PayRule.cycle,
        ),
      ),
    if (_cycle != null) _source(PayRule.cycle),
  ]);

  @override
  Widget build(BuildContext context) {
    final old = _old;
    return PopScope<bool>(
      canPop: !_dirty && !_busy,
      onPopInvokedWithResult: _leave,
      child: Scaffold(
        appBar: AppBar(title: const Text('Pay profile')),
        body: SafeArea(
          child: AbsorbPointer(
            absorbing: _busy,
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(_Space.pageMargin),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: _Space.x3,
                children: [
                  if (old == null) ...[
                    if (widget.employers.isNotEmpty)
                      _choice(
                        'Choose an employer',
                        _employer,
                        {for (final v in widget.employers) v: v},
                        (v) {
                          _employer = v;
                          _employerKey = UniqueKey();
                        },
                        searchable: true,
                      ),
                    KeyedSubtree(
                      key: _employerKey,
                      child: _field(
                        'Employer',
                        _employer,
                        (v) => _employer = v,
                        keyboard: TextInputType.text,
                      ),
                    ),
                    _field(
                      'Job or contract',
                      _contract,
                      (v) => _contract = v,
                      keyboard: TextInputType.text,
                    ),
                    _choice(
                      'Work time zone',
                      _zone,
                      _zones,
                      (v) => _zone = v,
                      searchable: true,
                    ),
                  ] else ...[
                    Text(
                      '${old.employer} · ${old.contract}',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    Text(
                      '${old.zone} · ${old.state.label} · Revision ${old.revision}',
                    ),
                  ],
                  _date('Effective date', _effective, (v) => _effective = v),
                  _field('Currency code (3 letters)', _currency, (v) {
                    _currency = v;
                    _evidence.remove(PayRule.hourly);
                    _evidence.remove(PayRule.allowance);
                    if (_kind == PremiumKind.fixed) {
                      _evidence.remove(PayRule.differential);
                    }
                  }, keyboard: TextInputType.text),
                  _field(
                    'Hourly rate',
                    _hourly,
                    (v) => _hourly = v,
                    rule: PayRule.hourly,
                  ),
                  if (_configured.contains(PayRule.hourly))
                    _source(PayRule.hourly),
                  const Text(
                    'Add only the rules you use. Editing a rule resets its evidence to Pending until you choose a source.',
                  ),
                  _overtimeSection(),
                  _callOutSection(),
                  _supplements(),
                  _periodSection(),
                  _section('Notes and display', [
                    _field(
                      'Source notes (optional)',
                      _note,
                      (v) => _note = v,
                      keyboard: TextInputType.multiline,
                      lines: 3,
                    ),
                    _choice('Currency display decimals', _precision, {
                      for (int i = 0; i <= 6; i++) i: '$i',
                    }, (v) => _precision = v),
                  ]),
                  if (_error case final error?)
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        error,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                  FilledButton(
                    key: const ValueKey('profile-preview'),
                    onPressed: _busy ? null : _preview,
                    child: const Text('Preview draft'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Key _employerKey = UniqueKey();
}
