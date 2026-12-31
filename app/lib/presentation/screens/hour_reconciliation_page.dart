import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../application/dependencies.dart';
import '../../application/hour_facts.dart';
import '../../data/hour_evidence_repository.dart';
import '../../domain/hour_comparison.dart';
import '../../domain/hour_evidence.dart';
import '../../domain/schedule.dart';
import '../design/studyshift_spacing.dart';
import '../widgets/local_load_error.dart';
import '../widgets/schedule_details_sheet.dart';
import 'hour_entry_page.dart';
import 'pay_profiles_page.dart';
import '../../application/pay_estimate.dart';

final _historyProvider = FutureProvider.autoDispose<List<HourDocument>>(
  (ref) =>
      HourEvidenceRepository(ref.watch(scheduleDatabaseProvider))
          .getAll(includeHistory: true),
);

String _period(CivilDate start, CivilDate end) =>
    start == end ? '$start' : '$start – $end';
String _duration(int? ticks, {bool signed = false}) => ticks == null
    ? 'Not entered'
    : HourQuantity.formatTicks(ticks, signed: signed);
String _name(HourDocument d) => d.isStatement
    ? '${d.provider} — user entered'
    : 'Manual · ${d.source.label}';
String _quantity(HourLine line) {
  final value = line.quantity;
  if (value == null) return 'Not entered';
  return value.isDecimal && value.original.contains('.')
      ? '${value.display} (${value.original} h)'
      : value.display;
}

class HourReconciliationPage extends ConsumerStatefulWidget {
  const HourReconciliationPage({
    super.key,
    required this.start,
    required this.end,
    this.initialLink,
    this.initialEmployer,
    this.clock,
  });
  final CivilDate start, end;
  final String? initialLink, initialEmployer;
  final DateTime Function()? clock;
  @override
  ConsumerState<HourReconciliationPage> createState() => _ReconciliationState();
}

class _ReconciliationState extends ConsumerState<HourReconciliationPage> {
  late CivilDate start = widget.start, end = widget.end;
  late String? employer = widget.initialEmployer, link = widget.initialLink;
  bool busy = false;
  final _estimateChoice = <String, bool>{};
  Timer? _timer;
  DateTime get now => widget.clock?.call() ?? DateTime.now();
  HourEvidenceRepository get repository =>
      HourEvidenceRepository(ref.read(scheduleDatabaseProvider));
  @override
  void initState() {
    super.initState();
    if (widget.clock == null) {
      _timer = Timer.periodic(const Duration(minutes: 1), (_) {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<bool> confirm(String title, String text, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          scrollable: true,
          title: Text(title),
          content: Text(text),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(action),
            ),
          ],
        ),
      ) ??
      false;

  void select(HourDocument doc) {
    setState(() {
      employer = doc.employer;
      start = doc.start;
      end = doc.end;
      link = null;
    });
  }

  Future<void> enter(
    bool statement,
    String selected,
    List<HourFact> facts, [
    HourDocument? doc,
  ]) async {
    HourDocument? saved;
    final result = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => HourEntryPage(
          statement: statement,
          employer: selected,
          start: start,
          end: end,
          facts: facts,
          factsForPeriod: (from, through) => buildHourFacts(
            items: ref.read(scheduleItemsProvider).requireValue,
            sessions: ref.read(workSessionsProvider).requireValue,
            adjustments: ref.read(workOvertimeAdjustmentsProvider).requireValue,
            preferences: ref.read(appPreferencesProvider).requireValue,
            start: from,
            end: through,
            now: now,
          ),
          existing: doc,
          initialLink: doc == null ? link : null,
          onSave: (record) async {
            try {
              await repository.save(record);
            } on StatementOverlapException {
              if (!mounted ||
                  !await confirm(
                    'Overlapping statements',
                    'Keep both periods as independent statements? Their totals will stay separate.',
                    'Keep separate',
                  )) {
                throw const FormatException(
                  'Overlap not saved. Check the dates or amend the existing statement.',
                );
              }
              if (!mounted) return;
              await repository.save(record, allowOverlap: true);
            }
            saved = record;
          },
        ),
      ),
    );
    if (!mounted || result != true || saved == null) return;
    ref.invalidate(_historyProvider);
    select(saved!);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Saved on this device. Work totals are unchanged.'),
      ),
    );
  }

  Future<void> change(Future<void> Function() operation) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await operation();
      if (mounted) ref.invalidate(_historyProvider);
    } catch (_) {
      if (mounted) {
        ref.invalidate(_historyProvider);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Could not update this record. Check the latest version and retry.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> review(HourDocument doc, HourComparison row) async {
    final previous = row.line.review;
    var status = previous?.status ?? ReviewStatus.reviewed;
    var note = previous?.note ?? '';
    var dated = true;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          scrollable: true,
          title: const Text('Local review'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${row.state.label} · ${row.line.category.label} · ${row.line.unit.label}',
              ),
              const Text(
                'This records your review only. It does not confirm payment.',
              ),
              for (final item in ReviewStatus.values)
                ChoiceChip(
                  label: Text(item.label),
                  selected: status == item,
                  onSelected: (_) => update(() => status = item),
                ),
              TextFormField(
                initialValue: note,
                maxLength: 500,
                maxLines: 3,
                decoration: const InputDecoration(labelText: 'Review note'),
                onChanged: (value) => note = value,
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: dated,
                title: const Text('Record today’s date'),
                onChanged: (value) => update(() => dated = value!),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Save review'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || accepted != true) return;
    await change(
      () => repository.save(
        doc.reviewLine(
          row.line.id,
          HourReview(
            status: status,
            snapshot: row.snapshot,
            note: note.trim(),
            date: dated ? CivilDate.fromDateTime(now) : null,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final history = ref.watch(_historyProvider);
    final items = ref.watch(scheduleItemsProvider);
    final sessions = ref.watch(workSessionsProvider);
    final adjustments = ref.watch(workOvertimeAdjustmentsProvider);
    final preferences = ref.watch(appPreferencesProvider);
    final sources = <AsyncValue<Object>>[
      history,
      items,
      sessions,
      adjustments,
      preferences,
    ];
    Widget body;
    if (sources.any((v) => v.hasError)) {
      body = LocalLoadError(
        message: 'Unable to load hours.',
        onRetry: () {
          if (history.hasError) ref.invalidate(_historyProvider);
          if (items.hasError) ref.invalidate(scheduleItemsProvider);
          if (sessions.hasError) ref.invalidate(workSessionsProvider);
          if (adjustments.hasError) {
            ref.invalidate(workOvertimeAdjustmentsProvider);
          }
          if (preferences.hasError) ref.invalidate(appPreferencesProvider);
        },
      );
    } else if (sources.any((v) => !v.hasValue)) {
      body = const Center(child: CircularProgressIndicator());
    } else {
      final all = history.requireValue;
      final current = {for (final d in all) d.id: d}.values.toList();
      final facts = buildHourFacts(
        items: items.requireValue,
        sessions: sessions.requireValue,
        adjustments: adjustments.requireValue,
        preferences: preferences.requireValue,
        start: start,
        end: end,
        now: now,
      );
      final book = ref.watch(payBookProvider).value;
      final estimates = book == null
          ? <String, HourFact>{}
          : {
              for (final e in projectPay(facts, book.profiles, book.pins))
                e.fact.link: e.reference,
            };
      final employers = {
        for (final f in facts) f.employer,
        for (final d in current)
          if (d.start == start && d.end == end) d.employer,
        ?employer,
      }.toList()..sort();
      final selected =
          employer ?? employers.where((s) => s.isNotEmpty).firstOrNull ?? '';
      final visible = facts
          .where(
            (f) => f.employer == selected && (link == null || f.link == link),
          )
          .toList();
      final docs = current
          .where(
            (d) =>
                d.employer == selected &&
                (link == null
                    ? d.start == start && d.end == end
                    : d.lines.any((l) => l.link == link)),
          )
          .toList();
      final scopeKey = '$selected/$start/$end/$link';
      final comparing =
          _estimateChoice[scopeKey] ??
          docs.any(
            (d) => d.lines.any(
              (l) => reviewData(l.review)['inputs']?['profileEstimate'] == true,
            ),
          );
      final comparisonFacts = comparing
          ? [for (final f in facts) estimates[f.link] ?? f]
          : facts;
      final theme = Theme.of(context);
      body = ListView(
        padding: const EdgeInsets.all(StudyShiftSpacing.pageMargin),
        children: [
          Text(_period(start, end), style: theme.textTheme.titleMedium),
          if (employers.length > 1 && link == null)
            Wrap(
              spacing: 8,
              children: [
                for (final e in employers)
                  ChoiceChip(
                    label: Text(e.isEmpty ? 'No employer' : e),
                    selected: selected == e,
                    onSelected: (_) => setState(() => employer = e),
                  ),
              ],
            )
          else
            Text(
              selected.isEmpty ? 'No employer selected' : selected,
              style: theme.textTheme.titleLarge,
            ),
          const SizedBox(height: 12),
          Card(
            child: ExpansionTile(
              leading: const Icon(Icons.calculate_outlined),
              title: const Text('Calculated hours'),
              subtitle: const Text('How this was calculated'),
              children: [
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 16),
                  child: Text(
                    'Based on current records and rules. Pending work is excluded from confirmed comparisons. Base, credits and equivalents can overlap.',
                  ),
                ),
                if (visible.isEmpty)
                  const ListTile(
                    title: Text('No calculated work in this scope'),
                  ),
                for (final f in visible)
                  ListTile(
                    title: Text(f.title),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${f.date} · ${f.status}'),
                        for (final message in f.explanation) Text(message),
                        for (final v in f.values.entries)
                          Text(
                            '${v.key.$1.label} · ${v.key.$2.label} · ${HourQuantity.fromMinutes(v.value).display}',
                          ),
                        for (final item in items.requireValue.where(
                          (i) => occurrenceLink(i.id, f.date) == f.link,
                        ))
                          TextButton(
                            onPressed: () => showScheduleDetails(
                              context,
                              ref,
                              item,
                              occurrenceDate: f.date,
                              clock: widget.clock,
                            ),
                            child: const Text('Open shift details'),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          PayEstimatePanel(
            facts: facts,
            visible: visible,
            comparing: comparing,
            onCompare: (v) => setState(() => _estimateChoice[scopeKey] = v),
          ),
          if (comparing)
            ListTile(
              title: const Text('Comparing profile estimates'),
              subtitle: const Text(
                'Only linked shifts with compatible hours can be compared.',
              ),
              trailing: TextButton(
                onPressed: () =>
                    setState(() => _estimateChoice[scopeKey] = false),
                child: const Text('Reset'),
              ),
            ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.tonalIcon(
                onPressed: () => enter(false, selected, facts),
                icon: const Icon(Icons.edit_note),
                label: const Text('Manual record'),
              ),
              FilledButton.tonalIcon(
                onPressed: () => enter(true, selected, facts),
                icon: const Icon(Icons.post_add),
                label: const Text('Enter statement'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          const Text(
            'Only you enter these values. Nothing is sent or added to worked hours. For time corrections, open the shift details.',
          ),
          if (current.isNotEmpty && link == null)
            ExpansionTile(
              title: Text('All saved records (${current.length})'),
              children: [
                for (final d in current)
                  ListTile(
                    title: Text(_name(d)),
                    subtitle: Text(
                      '${d.employer} · ${_period(d.start, d.end)} · ${d.status.label}',
                    ),
                    onTap: () => select(d),
                  ),
              ],
            ),
          if (docs.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Text('Manual record and statement · Not entered'),
            ),
          for (final d in docs)
            if (d.start != start ||
                d.end != end ||
                link != null && d.lines.length > 1)
              ListTile(
                title: Text(_name(d)),
                subtitle: Text(_period(d.start, d.end)),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => select(d),
              )
            else
              _DocumentCard(
                key: ValueKey(d.id),
                doc: d,
                rows: compareHours(
                  d,
                  comparisonFacts,
                  current,
                  profileEstimate: comparing,
                ),
                history: all
                    .where((v) => v.id == d.id && v.revision < d.revision)
                    .toList(),
                onReview: (r) => review(d, r),
                onEdit: () => enter(d.isStatement, selected, facts, d),
                onRemove: () async {
                  if (await confirm(
                        'Remove record?',
                        'This removes this record, its revisions and local reviews. Your shifts, overtime and other records stay unchanged.',
                        'Remove',
                      ) &&
                      mounted) {
                    await change(() => repository.remove(d.id, d.revision));
                  }
                },
              ),
        ],
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Reconcile hours')),
      body: SafeArea(
        child: AbsorbPointer(absorbing: busy, child: body),
      ),
    );
  }
}

class _DocumentCard extends StatefulWidget {
  const _DocumentCard({
    super.key,
    required this.doc,
    required this.rows,
    required this.history,
    required this.onReview,
    required this.onEdit,
    required this.onRemove,
  });
  final HourDocument doc;
  final List<HourComparison> rows;
  final List<HourDocument> history;
  final ValueChanged<HourComparison> onReview;
  final VoidCallback onEdit, onRemove;
  @override
  State<_DocumentCard> createState() => _DocumentCardState();
}

class _DocumentCardState extends State<_DocumentCard> {
  ComparisonState? filter;
  @override
  Widget build(BuildContext context) {
    final doc = widget.doc;
    final counts = <ComparisonState, int>{};
    for (final row in widget.rows) {
      counts.update(row.state, (v) => v + 1, ifAbsent: () => 1);
    }
    final selected = counts.containsKey(filter) ? filter : null;
    return Card(
      margin: const EdgeInsets.only(top: 16),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_name(doc), style: Theme.of(context).textTheme.titleMedium),
            Text(
              [
                doc.status.label,
                if (doc.partial) 'Partial statement',
                'Revision ${doc.revision}',
                if (doc.reference.isNotEmpty) doc.reference,
              ].join(' · '),
            ),
            if (doc.issued != null)
              Text(
                '${doc.isStatement ? 'Issued' : 'Instruction date'} · ${doc.issued}',
              ),
            if (doc.note.isNotEmpty) Text(doc.note),
            if (doc.isStatement) ...[
              const SizedBox(height: 8),
              const Text('Comparison rows · lines and totals are separate'),
              Wrap(
                spacing: 8,
                children: [
                  for (final entry in counts.entries)
                    FilterChip(
                      label: Text('${entry.key.label} (${entry.value})'),
                      selected: selected == entry.key,
                      onSelected: (v) =>
                          setState(() => filter = v ? entry.key : null),
                    ),
                ],
              ),
            ],
            for (final row in widget.rows.where(
              (r) => selected == null || selected == r.state,
            )) ...[const Divider(height: 24), _row(context, row)],
            if (widget.history.isNotEmpty)
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: const Text('Previous revisions'),
                children: [
                  for (final version in widget.history.reversed)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        'Revision ${version.revision} · ${_name(version)} · ${version.status.label}',
                      ),
                      subtitle: Text(
                        [
                          version.employer,
                          _period(version.start, version.end),
                          version.reference,
                          version.note,
                          for (final l in version.lines)
                            [
                              l.label,
                              l.category.label,
                              l.unit.label,
                              _quantity(l),
                              l.rate,
                              l.note,
                              l.review?.status.label ?? '',
                              l.review?.note ?? '',
                            ].where((s) => s.isNotEmpty).join(' · '),
                        ].where((s) => s.isNotEmpty).join('\n'),
                      ),
                    ),
                ],
              ),
            Wrap(
              spacing: 12,
              children: [
                TextButton(
                  onPressed: widget.onEdit,
                  child: Text(
                    doc.isStatement && doc.status != EvidenceStatus.draft
                        ? 'Amend statement'
                        : 'Edit record',
                  ),
                ),
                TextButton(
                  onPressed: widget.onRemove,
                  child: const Text('Remove'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(BuildContext context, HourComparison row) {
    final doc = widget.doc, line = row.line;
    final review = line.review;
    final source = doc.isStatement ? doc.provider : 'Manual';
    final missing = row.state == ComparisonState.missing;
    final old = reviewData(review);
    final before = old['inputs'];
    final state = row.state;
    Widget measure(String label, String value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Wrap(
        spacing: 12,
        children: [
          Text(label),
          Text(value, style: Theme.of(context).textTheme.titleSmall),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          [
            if (line.label.isNotEmpty) line.label,
            line.category.label,
            line.unit.label,
          ].join(' · '),
          style: Theme.of(context).textTheme.titleSmall,
        ),
        if (doc.isStatement || line.date != null)
          Text(
            [
              if (doc.isStatement) line.role.label,
              if (line.date != null) line.date.toString(),
            ].join(' · '),
          ),
        if (line.link != null && row.facts.isNotEmpty)
          Text('${row.facts.first.title} · ${row.facts.first.date}'),
        if (line.link == null)
          Text(line.date == null ? 'Period scope' : 'Unallocated · day scope'),
        const SizedBox(height: 8),
        measure(
          row.facts.any(
                    (f) =>
                        f.estimated &&
                        f.values.containsKey((line.category, line.unit)),
                  ) &&
                  row.calculated != null
              ? 'Calculated estimate'
              : 'Calculated',
          row.calculated == null
              ? (state == ComparisonState.rule
                    ? 'Rule not confirmed'
                    : 'Not comparable')
              : _duration(row.calculated),
        ),
        if (doc.isStatement && !missing)
          measure(
            'Manual',
            row.manual == null ? row.manualUnavailable : _duration(row.manual),
          ),
        if (!missing) measure(source, _quantity(line)),
        if (line.rate.isNotEmpty) Text('Supplied rate · ${line.rate}'),
        if (line.note.isNotEmpty) Text(line.note),
        if (row.vsCalculated != null)
          measure(
            '$source minus calculated',
            _duration(row.vsCalculated, signed: true),
          ),
        if (row.vsManual != null)
          measure(
            '$source minus manual',
            _duration(row.vsManual, signed: true),
          ),
        Text(state.label, style: Theme.of(context).textTheme.titleSmall),
        if (row.reason.isNotEmpty) Text(row.reason),
        if (row.facts.isNotEmpty)
          ExpansionTile(
            title: const Text('Calculation inputs'),
            tilePadding: EdgeInsets.zero,
            children: [
              for (final f in row.facts)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('${f.date} · ${f.title}'),
                  subtitle: Text(
                    [
                      f.status,
                      ...f.explanation,
                      for (final v in f.values.entries)
                        '${v.key.$1.label} · ${v.key.$2.label} · ${HourQuantity.fromMinutes(v.value).display}',
                    ].join('\n'),
                  ),
                ),
            ],
          ),
        if (review != null) ...[
          if (row.stale)
            Text(
              'Changed since review',
              style: Theme.of(context).textTheme.titleMedium,
            ),
          Text(
            [
              review.status.label,
              if (review.date != null) review.date.toString(),
              review.note,
            ].where((s) => s.isNotEmpty).join(' · '),
          ),
          if (row.stale) Text(changedInputs(row).join(' · ')),
          if (before is Map && before['line'] is Map)
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: Text('Reviewed inputs · revision ${old['revision']}'),
              children: [
                Builder(
                  builder: (_) {
                    final past = HourLine.fromJson(before['line']);
                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        '${past.category.label} · ${past.unit.label}',
                      ),
                      subtitle: Text(
                        [
                          before['employer'],
                          if (past.label.isNotEmpty) past.label,
                          if (past.rate.isNotEmpty) 'Rate · ${past.rate}',
                          (before['period'] as List).join(' – '),
                          if (before['profileEstimate'] == true)
                            'Profile estimate'
                          else if (before['estimate'] == true)
                            'Untracked estimate',
                          'Calculated · ${_duration(before['calculated'])}',
                          if (doc.isStatement)
                            'Manual · ${_duration(before['manual'])}',
                          '${doc.isStatement ? before['provider'] : 'Manual'} · ${_quantity(past)}',
                        ].join('\n'),
                      ),
                    );
                  },
                ),
              ],
            ),
        ],
        if (!missing && doc.status != EvidenceStatus.draft)
          TextButton(
            onPressed: () => widget.onReview(row),
            child: Text(
              row.stale
                  ? 'Review again'
                  : review == null
                  ? 'Review locally'
                  : 'Edit review',
            ),
          ),
      ],
    );
  }
}
