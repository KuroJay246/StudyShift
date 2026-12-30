import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../application/dependencies.dart';
import '../../application/pay_estimate.dart';
import '../../data/pay_profile_repository.dart';
import '../../domain/hour_evidence.dart';
import '../../domain/pay_profile.dart';
import '../design/studyshift_spacing.dart';
import 'pay_profile_editor.dart';

final payBookProvider = FutureProvider.autoDispose((ref) async {
  final repo = PayProfileRepository(ref.watch(scheduleDatabaseProvider));
  return (profiles: await repo.profiles(), pins: await repo.assignments());
});

const _margin = EdgeInsets.all(StudyShiftSpacing.pageMargin);
Widget _retry(WidgetRef ref) => TextButton.icon(
  onPressed: () => ref.invalidate(payBookProvider),
  icon: const Icon(Icons.refresh),
  label: const Text('Couldn’t load pay profiles. Retry'),
);

class PayProfilesPage extends ConsumerStatefulWidget {
  const PayProfilesPage({
    super.key,
    required this.clock,
    required this.employers,
  });
  final DateTime Function() clock;
  final List<String> employers;
  @override
  ConsumerState<PayProfilesPage> createState() => _ProfilesState();
}

class _ProfilesState extends ConsumerState<PayProfilesPage> {
  bool busy = false;
  PayProfileRepository get repo => PayProfileRepository(
    ref.read(scheduleDatabaseProvider),
    clock: widget.clock,
  );
  Future<void> edit([PayProfile? profile]) async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => PayProfileEditor(
          clock: widget.clock,
          onSave: repo.save,
          employers: widget.employers,
          existing: profile,
        ),
      ),
    );
    if (mounted && saved == true) ref.invalidate(payBookProvider);
  }

  Future<void> change(PayProfile p, ProfileState state) async {
    if (busy) return;
    final activate = state == ProfileState.active;
    setState(() => busy = true);
    try {
      final next = p.transition(state, widget.clock().toUtc());
      final yes = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          scrollable: true,
          title: Text(
            activate ? 'Activate this revision?' : 'Archive profile?',
          ),
          content: Text(
            activate
                ? '${p.employer} · ${p.contract}\n${p.currency} · ${p.zone}\nFrom ${p.effective}, only shifts you link will use revision ${next.revision}. Existing estimates keep their original rules.\n\n${previewPayProfile(p)}'
                : 'From ${next.effective} this profile won’t be offered for new work dates. Saved estimates and work remain.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(activate ? 'Confirm activation' : 'Confirm archive'),
            ),
          ],
        ),
      );
      if (!mounted || yes != true) return;
      await repo.save(next);
      if (mounted) ref.invalidate(payBookProvider);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              e is FormatException
                  ? e.message
                  : 'Unable to save. Check the revision and try again.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final book = ref.watch(payBookProvider);
    final rows = book.value?.profiles ?? <PayProfile>[];
    final latest = {for (final p in rows) p.id: p};
    return Scaffold(
      appBar: AppBar(title: const Text('Pay profiles')),
      body: SafeArea(
        child: ListView(
          padding: _margin,
          children: [
            const Text(
              'Optional estimates for work you choose. Your hours stay the same.',
            ),
            const SizedBox(height: 12),
            if (book.isLoading)
              const LinearProgressIndicator()
            else if (book.hasError)
              _retry(ref)
            else ...[
              for (final p in latest.values)
                Card(
                  child: Padding(
                    padding: _margin,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          p.contract,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        Text('${p.employer} · ${p.currency} · ${p.zone}'),
                        Text(
                          '${p.state.label} · Revision ${p.revision} · ${p.effective}',
                        ),
                        if (p.state == ProfileState.draft &&
                            rows.any(
                              (r) =>
                                  r.id == p.id &&
                                  r.state == ProfileState.active,
                            ))
                          const Text(
                            'Your saved draft won’t replace the active rules until activation.',
                          ),
                        ExpansionTile(
                          tilePadding: EdgeInsets.zero,
                          title: const Text('Rule history'),
                          children: [
                            for (final r in rows.reversed.where(
                              (r) => r.id == p.id,
                            ))
                              ListTile(
                                contentPadding: EdgeInsets.zero,
                                title: Text(
                                  'Revision ${r.revision} · ${r.state.label} · ${r.effective}',
                                ),
                                subtitle: Text(_rules(r)),
                              ),
                          ],
                        ),
                        if (p.state != ProfileState.archived)
                          Wrap(
                            spacing: 8,
                            children: [
                              if (p.state == ProfileState.draft)
                                FilledButton(
                                  onPressed: busy
                                      ? null
                                      : () => change(p, ProfileState.active),
                                  child: const Text('Activate'),
                                ),
                              TextButton(
                                onPressed: busy ? null : () => edit(p),
                                child: Text(
                                  p.state == ProfileState.draft
                                      ? 'Edit draft'
                                      : 'New revision',
                                ),
                              ),
                              TextButton(
                                onPressed: busy
                                    ? null
                                    : () => change(p, ProfileState.archived),
                                child: const Text('Archive'),
                              ),
                            ],
                          ),
                      ],
                    ),
                  ),
                ),
              OutlinedButton.icon(
                onPressed: busy ? null : () => edit(),
                icon: const Icon(Icons.add),
                label: const Text('New pay profile'),
              ),
              if (rows.isNotEmpty)
                const Text(
                  'To link a shift, open Work → Hours worked → Reconcile hours → Pay estimate.',
                ),
            ],
          ],
        ),
      ),
    );
  }
}

String _rules(PayProfile p) {
  final values = <PayRule, String>{
    PayRule.hourly: '${p.currency} ${p.hourly}',
    PayRule.threshold:
        '${p.thresholdScope.label} ${p.thresholdMinutes == null ? '' : '· ${p.thresholdMinutes} min'}',
    if (p.overtime.isNotEmpty) PayRule.overtime: '${p.overtime}×',
    if (p.callOut.isNotEmpty) PayRule.callOut: '${p.callOut}×',
    if (p.minimumMinutes != null) PayRule.minimum: '${p.minimumMinutes} min',
    if (p.special.isNotEmpty) PayRule.special: '${p.special}×',
    if (p.precedence != SpecialRule.unknown)
      PayRule.precedence: p.precedence.label,
    if (p.assignedExtension != ExtensionRule.unknown ||
        p.singleExtension != ExtensionRule.unknown)
      PayRule.extension:
          'Single · ${p.singleExtension.label}\nAssigned · ${p.assignedExtension.label}',
    if (p.creditScope != CreditScope.unknown)
      PayRule.rounding: '${p.creditScope.label} ${p.remainderMinutes ?? ''}',
    if (p.differential.isNotEmpty)
      PayRule.differential: '${p.differential} · ${p.premiumKind.label}',
    if (p.pausesPaid != null) PayRule.breaks: p.pausesPaid! ? 'Paid' : 'Unpaid',
    if (p.allowances.isNotEmpty)
      PayRule.allowance: p.allowances.entries
          .map((e) => '${e.key} ${e.value}')
          .join(', '),
    if (p.cycle != null) PayRule.cycle: p.cycle!.encode(),
  };
  return [
    for (final v in values.entries)
      '${v.key.label} · ${v.value} · ${p.confidence(v.key).label}',
    if (p.note.isNotEmpty) p.note,
  ].join('\n');
}

class PayEstimatePanel extends ConsumerWidget {
  const PayEstimatePanel({
    super.key,
    required this.facts,
    required this.visible,
    this.comparing = false,
    this.offerSetup = false,
    this.onCompare,
  });
  final List<HourFact> facts, visible;
  final bool comparing;
  final bool offerSetup;
  final ValueChanged<bool>? onCompare;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(payBookProvider);
    if (async.hasError) return _retry(ref);
    final book = async.value;
    if (book == null) return const SizedBox.shrink();
    final rows = projectPay(
      facts,
      book.profiles,
      book.pins,
    ).where((r) => visible.contains(r.fact)).toList();
    final links = {for (final row in rows) row.fact.link: row};
    final choices = <HourFact, List<PayProfile>>{};
    for (final f in visible) {
      final options = <PayProfile>[];
      for (final id in book.profiles.map((p) => p.id).toSet()) {
        final p = effectivePayProfile(book.profiles, id, f.date);
        if (p != null && p.employer == f.employer) options.add(p);
      }
      final pin = links[f.link];
      if (pin != null || options.isNotEmpty) {
        choices[f] = pin == null ? options : [pin.profile];
      }
    }
    if (choices.isEmpty) {
      final f = visible.singleOrNull;
      if (!offerSetup ||
          f == null ||
          f.employer.isEmpty ||
          (f.tracking?.outside ?? 0) == 0) {
        return const SizedBox.shrink();
      }
      return TextButton.icon(
        icon: const Icon(Icons.tune_rounded),
        label: const Text('Set up an optional pay profile'),
        onPressed: () => Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) =>
                PayProfilesPage(clock: DateTime.now, employers: [f.employer]),
          ),
        ),
      );
    }
    final groups = <(String, int), List<PayEstimate>>{};
    for (final row in rows) {
      (groups[(row.profile.id, row.profile.revision)] ??= []).add(row);
    }
    Future<void> setup(HourFact f, List<PayProfile> options) async {
      final repo = PayProfileRepository(ref.read(scheduleDatabaseProvider));
      final saved = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => _AssignmentPage(
            fact: f,
            options: options,
            old: links[f.link],
            preview: (a) => projectPay(facts, book.profiles, [
              ...book.pins,
              a,
            ]).firstWhere((r) => r.fact == f),
            save: repo.assign,
          ),
        ),
      );
      if (saved == true && context.mounted) ref.invalidate(payBookProvider);
    }

    return ExpansionTile(
      title: const Text('Pay estimate'),
      subtitle: Text(
        rows.isEmpty
            ? 'Optional · choose shifts'
            : '${rows.length} of ${visible.length} linked · estimates only',
      ),
      children: [
        const Padding(
          padding: _margin,
          child: Text(
            'Only linked shifts contribute. Daily limits use linked work on the same work date. No change to recorded time.',
          ),
        ),
        for (final group in groups.values)
          ListTile(
            title: Text(
              '${group.first.profile.contract} · Revision ${group.first.profile.revision}',
            ),
            subtitle: Text(
              '${group.first.profile.currency} ${combinedAmount(group) ?? '· Incomplete estimate'} · ${group.length} linked',
            ),
          ),
        if (rows.isNotEmpty && onCompare != null)
          SwitchListTile(
            title: const Text('Compare against these estimates'),
            subtitle: const Text(
              'Base and equivalent hours only. Mixed or unlinked scopes stay unresolved.',
            ),
            value: comparing,
            onChanged: onCompare,
          ),
        for (final e in choices.entries)
          Padding(
            padding: _margin,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '${e.key.date} · ${e.key.title}',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                Text(e.key.status),
                if (links[e.key.link] case final row?) _Breakdown(row),
                OutlinedButton(
                  onPressed: () => setup(e.key, e.value),
                  child: Text(
                    links[e.key.link] == null
                        ? 'Set up estimate'
                        : 'Review estimate',
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _Breakdown extends StatelessWidget {
  const _Breakdown(this.row);
  final PayEstimate row;
  @override
  Widget build(BuildContext context) {
    final p = row.profile;
    final payday = p.expectedPayment(row.fact.date);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('${p.contract} · Revision ${p.revision}'),
        Text(
          '${row.amount == null
              ? 'Incomplete · known subtotal'
              : p.evidence.containsValue(RuleConfidence.provisional)
              ? 'Provisional estimate'
              : 'Estimate'} · ${p.currency} ${row.subtotal}',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        if (p.evidence.containsValue(RuleConfidence.reported))
          const Text('Includes owner-reported rules'),
        if (row.fact.pending && row.assignment.trackOutside)
          const Text('Live estimate · excluded from confirmed totals'),
        if (row.worked != null)
          Text(
            '${row.fact.estimated ? 'Estimated work' : 'Worked'} · ${HourQuantity.fromMinutes(row.worked!).display}',
          ),
        if (row.base != null)
          Text('Payable base · ${HourQuantity.fromMinutes(row.base!).display}'),
        if (row.creditedOutside case final credit?)
          Text(
            'Outside roster · ${HourQuantity.fromMinutes(row.fact.tracking!.outside).display} worked · ${HourQuantity.fromMinutes(credit).display} credited',
          ),
        if (row.ordinaryTopUp case final ordinary?)
          Text(
            'Top-up · ${HourQuantity.fromMinutes(ordinary).display} · Overtime from extra · ${HourQuantity.fromMinutes(row.overtimeOutside!).display}',
          ),
        if (row.equivalentHours != 'Unavailable')
          Text('Equivalent hours ≈ ${row.equivalentHours}'),
        if (p.cycle case final period?)
          Text(
            'Work period · ${period.startFor(row.fact.date)} – ${period.endFor(period.startFor(row.fact.date))}\nExpected payment · ${payday ?? 'Not confirmed'}',
          ),
        for (final issue in row.issues) Text(issue),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: const Text('How estimated'),
          children: [
            Text([...row.trace, _rules(p)].join('\n')),
          ],
        ),
      ],
    );
  }
}

class _AssignmentPage extends StatefulWidget {
  const _AssignmentPage({
    required this.fact,
    required this.options,
    required this.old,
    required this.preview,
    required this.save,
  });
  final HourFact fact;
  final List<PayProfile> options;
  final PayEstimate? old;
  final PayEstimate Function(PayAssignment) preview;
  final Future<void> Function(PayAssignment) save;
  @override
  State<_AssignmentPage> createState() => _AssignmentState();
}

class _AssignmentState extends State<_AssignmentPage> {
  PayAssignment? get old => widget.old?.assignment;
  late PayProfile? profile = widget.options.singleOrNull;
  late AssignmentKind kind = old?.kind ?? AssignmentKind.unknown;
  late bool trackOutside = old?.trackOutside ?? false;
  late BreakKind breaks = old?.breakKind ?? BreakKind.unknown;
  late bool special = old?.special ?? widget.fact.doubleDay,
      crossing = old?.crossesSpecialBoundary ?? false,
      recall = old?.ambiguousRecall ?? false;
  late String unpaid = old?.breakKind == BreakKind.unpaid
          ? old!.breakMinutes.toString()
          : '',
      paid = old?.breakKind == BreakKind.paid
          ? old!.breakMinutes.toString()
          : '',
      assigned = old?.assignedMinutes?.toString() ?? '',
      extras = old?.extras.join(', ') ?? '',
      premium = old?.premiumMinutes?.toString() ?? '',
      note = old?.note ?? '';
  late final counts = <String, String>{
    if (old != null)
      for (final e in old!.approved.entries) e.key: e.value.toString(),
  };
  String? error;
  bool busy = false, dirty = false;
  void update(VoidCallback change) => setState(() {
    dirty = true;
    error = null;
    change();
  });
  Future<void> preview() async {
    final p = profile, f = widget.fact;
    if (p == null) {
      setState(() => error = 'Choose a contract.');
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      int number(String s) {
        if (!RegExp(r'^\d{1,5}$').hasMatch(s.trim())) {
          throw const FormatException('Enter whole minutes or counts only.');
        }
        return int.parse(s.trim());
      }

      final a = PayAssignment(
        link: f.link,
        date: f.date,
        employer: f.employer,
        profileId: p.id,
        profileRevision: p.revision,
        revision: (old?.revision ?? 0) + 1,
        kind: kind,
        breakKind: breaks,
        breakMinutes: breaks == BreakKind.unpaid
            ? number(unpaid)
            : breaks == BreakKind.paid && f.hasPause
            ? number(paid)
            : 0,
        assignedMinutes:
            kind == AssignmentKind.assigned && assigned.trim().isNotEmpty
            ? number(assigned)
            : null,
        trackOutside: trackOutside && kind == AssignmentKind.ordinary,
        extras:
            (trackOutside && kind == AssignmentKind.ordinary) ||
                extras.trim().isEmpty
            ? []
            : extras.split(',').map(number).toList(),
        special: special,
        crossesSpecialBoundary: crossing,
        ambiguousRecall: kind != AssignmentKind.ordinary && recall,
        premiumMinutes: p.differential.isEmpty || premium.trim().isEmpty
            ? null
            : number(premium),
        approved: {
          for (final name in p.allowances.keys)
            if ((counts[name] ?? '').trim().isNotEmpty)
              name: number(counts[name]!),
        },
        note: note.trim(),
      )..validate();
      final row = widget.preview(a);
      final confirm = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          scrollable: true,
          title: const Text('Preview estimate'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (widget.old case final prior?)
                Text('Previous · ${prior.profile.currency} ${prior.subtotal}'),
              _Breakdown(row),
              const Text(
                'This saves a separate estimate for this shift. Your recorded hours stay unchanged. The contract revision stays linked.',
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Back'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Save estimate'),
            ),
          ],
        ),
      );
      if (confirm != true || !mounted) return;
      await widget.save(a);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(
          () => error = e is FormatException
              ? e.message
              : 'Couldn’t save. Check this shift and try again.',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget field(
    String label,
    String text,
    ValueChanged<String> onChange, {
    bool numeric = true,
  }) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: TextFormField(
      key: ValueKey(label),
      initialValue: text,
      keyboardType: numeric ? TextInputType.number : TextInputType.text,
      decoration: InputDecoration(labelText: label),
      onChanged: (v) => update(() => onChange(v)),
    ),
  );
  Widget select<T>(
    String label,
    T? value,
    List<T> choices,
    String Function(T) name,
    ValueChanged<T> onChanged,
  ) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: DropdownButtonFormField<T>(
      isExpanded: true,
      itemHeight: null,
      decoration: InputDecoration(labelText: label),
      initialValue: value,
      items: [
        for (final v in choices)
          DropdownMenuItem(value: v, child: Text(name(v))),
      ],
      onChanged: (v) {
        if (v != null) update(() => onChanged(v));
      },
    ),
  );
  Widget toggle(String label, bool value, ValueChanged<bool> change) =>
      CheckboxListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(label),
        value: value,
        onChanged: (v) => update(() => change(v!)),
      );
  @override
  Widget build(BuildContext context) {
    final p = profile;
    return PopScope<bool>(
      canPop: !dirty && !busy,
      onPopInvokedWithResult: (popped, _) async {
        if (popped || busy) return;
        final leave = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Discard estimate changes?'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Keep editing'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Discard'),
              ),
            ],
          ),
        );
        if (context.mounted && leave == true) Navigator.pop(context, false);
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('Shift estimate')),
        body: SafeArea(
          child: ListView(
            padding: _margin,
            children: [
              Text('${widget.fact.employer} · ${widget.fact.date}'),
              Text(
                widget.fact.title,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              for (final line in widget.fact.explanation) Text(line),
              if (widget.options.length > 1)
                select<PayProfile>(
                  'Contract',
                  p,
                  widget.options,
                  (v) => '${v.contract} · ${v.currency} · v${v.revision}',
                  (v) {
                    profile = v;
                    counts.clear();
                    premium = '';
                  },
                ),
              if (p != null)
                KeyedSubtree(
                  key: ValueKey(p.id),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        '${p.contract} · ${p.zone} · Revision ${p.revision}',
                      ),
                      select<AssignmentKind>(
                        'Assignment type',
                        kind,
                        AssignmentKind.values,
                        (v) => v.label,
                        (v) => kind = v,
                      ),
                      if (kind == AssignmentKind.assigned)
                        field(
                          'Assigned call-out minutes',
                          assigned,
                          (v) => assigned = v,
                        ),
                      select<BreakKind>(
                        'Breaks',
                        breaks,
                        BreakKind.values,
                        (v) => v.label,
                        (v) => breaks = v,
                      ),
                      if (widget.fact.hasPause && breaks == BreakKind.paid)
                        field(
                          'Paid minutes in tracked pauses',
                          paid,
                          (v) => paid = v,
                        ),
                      if (breaks == BreakKind.unpaid)
                        field(
                          'Unpaid minutes still included',
                          unpaid,
                          (v) => unpaid = v,
                        ),
                      if (kind == AssignmentKind.ordinary &&
                          (widget.fact.tracking != null || trackOutside))
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text(
                            'Use tracked time outside the roster',
                          ),
                          subtitle: const Text(
                            'Estimate extra time from this shift, including worked split gaps. Logged minutes are kept separately. Only use this for authorized work.',
                          ),
                          value: trackOutside,
                          onChanged: (v) => update(() => trackOutside = v),
                        ),
                      if (!trackOutside || kind != AssignmentKind.ordinary) ...[
                      field(
                        'Authorized extra minutes',
                        extras,
                        (v) => extras = v,
                        numeric: false,
                      ),
                      const Text(
                        'Only enter minutes already included in this shift. Separate blocks with commas.',
                      ),
                      ],
                      if (widget.fact.doubleDay)
                        const Text('Double day on work record')
                      else
                        toggle(
                          'Special day for this assignment',
                          special,
                          (v) => special = v,
                        ),
                      toggle(
                        'Crosses a special-day boundary',
                        crossing,
                        (v) => crossing = v,
                      ),
                      if (kind == AssignmentKind.single ||
                          kind == AssignmentKind.assigned)
                        toggle(
                          'Separate recalls need checking',
                          recall,
                          (v) => recall = v,
                        ),
                      if (p.differential.isNotEmpty || p.allowances.isNotEmpty)
                        const Text(
                          'Leave unknown quantities blank. Enter zero only if none apply.',
                        ),
                      if (p.differential.isNotEmpty)
                        field(
                          'Premium-eligible minutes',
                          premium,
                          (v) => premium = v,
                        ),
                      for (final name in p.allowances.keys) ...[
                        Text(name),
                        field(
                          'Approved count · $name',
                          counts[name] ?? '',
                          (v) => counts[name] = v,
                        ),
                      ],
                      field(
                        'Note (optional)',
                        note,
                        (v) => note = v,
                        numeric: false,
                      ),
                    ],
                  ),
                ),
              if (error != null)
                Semantics(
                  liveRegion: true,
                  child: Text(
                    error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              FilledButton(
                onPressed: busy ? null : preview,
                child: const Text('Preview estimate'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
