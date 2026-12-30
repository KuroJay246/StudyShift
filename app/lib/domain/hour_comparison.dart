import 'dart:convert';

import 'hour_evidence.dart';

enum ComparisonState {
  match('Matched'),
  different('Different'),
  missing('Missing statement entry'),
  unmatched('Unmatched'),
  ambiguous('Needs matching'),
  incomplete('Incomplete'),
  incompatible('Not comparable'),
  rule('Rule not confirmed');

  const ComparisonState(this.label);
  final String label;
}

/// Rows are independent comparisons. They are never additive, even within
/// one statement (a line, subtotal and grand total can describe the same work).
class HourComparison {
  const HourComparison({
    required this.line,
    required this.state,
    required this.snapshot,
    required this.calculated,
    required this.manual,
    required this.facts,
    this.stale = false,
    this.manualUnavailable = 'Not entered',
    this.reason = '',
  });
  final HourLine line;
  final ComparisonState state;
  final String snapshot, reason, manualUnavailable;
  final int? calculated, manual;
  final List<HourFact> facts;
  final bool stale;
  int? _delta(int? ticks) => ticks == null || line.quantity == null
      ? null
      : line.quantity!.ticks - ticks;
  int? get vsCalculated => _delta(calculated);
  int? get vsManual => _delta(manual);
}

bool _unknown(HourLine line) =>
    line.category == HourCategory.unknown ||
    line.category == HourCategory.other ||
    line.category == HourCategory.allowance ||
    line.unit == HourUnit.unspecified;

bool _sameScope(HourDocument left, HourLine a, HourDocument right, HourLine b) {
  if (left.employer.trim() != right.employer.trim() || a.link != b.link) {
    return false;
  }
  if (a.link != null) {
    return a.date == null || b.date == null || a.date == b.date;
  }
  return (a.date ?? left.start) == (b.date ?? right.start) &&
      (a.date ?? left.end) == (b.date ?? right.end);
}

List<HourComparison> compareHours(
  HourDocument doc,
  List<HourFact> facts,
  List<HourDocument> records, {
  bool profileEstimate = false,
}) {
  final scoped = {
    for (final f in facts)
      if (f.employer == doc.employer.trim() && doc.covers(f.date)) f.link: f,
  }.values.toList()..sort((a, b) => a.link.compareTo(b.link));
  final rows = <HourComparison>[];
  for (final line in doc.lines) {
    final key = (line.category, line.unit);
    final candidates = scoped
        .where(
          (f) =>
              (line.link == null || f.link == line.link) &&
              (line.date == null || f.date == line.date),
        )
        .toList();
    final matching = candidates
        .where((f) => f.values.containsKey(key))
        .toList();
    final unresolved = candidates.any((f) => f.pending);
    final incompatibleScope =
        profileEstimate &&
        line.unit != HourUnit.worked &&
        (candidates.any((f) => f.payScope == null) ||
            candidates.map((f) => f.payScope).toSet().length > 1 ||
            line.unit != HourUnit.base && line.unit != HourUnit.equivalent);
    final unsupported =
        incompatibleScope || candidates.any((f) => f.unavailable.contains(key));
    final repeated = doc.lines.any(
      (other) =>
          other.id != line.id &&
          other.role == line.role &&
          other.category == line.category &&
          other.unit == line.unit &&
          _sameScope(doc, line, doc, other),
    );
    final ambiguous =
        repeated ||
        (line.link == null &&
            line.date != null &&
            line.role == LineRole.detail &&
            candidates.isNotEmpty);
    final dangling = line.link != null && candidates.isEmpty;
    final unknown = _unknown(line);
    final manualScope = [
      if (doc.isStatement)
        for (final m in records)
          if (!m.isStatement &&
              _sameScope(doc, line, m, m.lines.single) &&
              (line.link == null ||
                  candidates.isNotEmpty &&
                      m.covers(candidates.first.date) &&
                      (m.lines.single.date == null ||
                          m.lines.single.date == candidates.first.date)))
            m,
    ]..sort((a, b) => a.id.compareTo(b.id));
    final manuals = manualScope
        .where(
          (m) =>
              m.lines.single.category == line.category &&
              m.lines.single.unit == line.unit,
        )
        .toList();
    final blocked = unknown || ambiguous || dangling;
    final chosen = manuals.length == 1 ? manuals.single : null;
    final manual =
        blocked || chosen == null || chosen.status == EvidenceStatus.draft
        ? null
        : chosen.lines.single.quantity?.ticks;
    // Never turn a missing category into an implicit zero. Do not present a
    // partially confirmed aggregate as the final amount.
    final calculated = blocked || matching.isEmpty || unresolved || unsupported
        ? null
        : matching.fold<int>(0, (sum, f) => sum + f.values[key]!) *
              HourQuantity.perMinute;
    final input = line.quantity?.ticks;
    final different =
        input != null &&
        (calculated != null && calculated != input ||
            manual != null && manual != input);
    final (state, reason) = switch (true) {
      _ when dangling => (
        ComparisonState.unmatched,
        'Source no longer linked. Choose a record or leave unallocated.',
      ),
      _ when unknown => (
        ComparisonState.rule,
        'Select a known category and unit to compare.',
      ),
      _ when ambiguous => (
        ComparisonState.ambiguous,
        'Link individual entries or use a distinct subtotal.',
      ),
      _ when input == null => (ComparisonState.incomplete, 'Not entered'),
      _ when doc.status == EvidenceStatus.draft => (
        ComparisonState.incomplete,
        'Draft comparison only',
      ),
      _ when manuals.length > 1 => (
        ComparisonState.ambiguous,
        'Multiple manual records in scope. No manual total assumed.',
      ),
      _ when unresolved => (
        ComparisonState.incomplete,
        'Pending work excluded. Calculated comparison awaits completion.',
      ),
      _ when unsupported => (
        ComparisonState.rule,
        'No confirmed allocation for all contributing records.',
      ),
      _ when different => (
        ComparisonState.different,
        'Check the difference against your records.',
      ),
      _ when calculated != null || manual != null => (
        ComparisonState.match,
        '',
      ),
      _ when candidates.isEmpty => (
        ComparisonState.unmatched,
        'No calculated record in this scope.',
      ),
      _ => (
        ComparisonState.incompatible,
        'No supported calculation in this category and unit.',
      ),
    };
    final baseline = <String, dynamic>{
      if (profileEstimate) 'profileEstimate': true,
      'document': doc.id,
      'employer': doc.employer,
      'period': [doc.start.toString(), doc.end.toString()],
      'provider': doc.provider,
      'source': doc.source.name,
      'status': doc.status.name,
      'partial': doc.partial,
      'reference': doc.reference,
      'issued': doc.issued?.toString(),
      'note': doc.note,
      'line': line.toJson()..remove('review'),
      'calculated': calculated,
      'manual': manual,
      'manuals': [
        for (final m in manuals)
          [m.id, m.revision, m.status.name, m.lines.single.quantity?.toJson()],
      ],
      'facts': [
        for (final f in candidates) [f.link, f.fingerprint],
      ],
      'state': state.name,
      if (matching.any((f) => f.estimated)) 'estimate': true,
    };
    final previous = reviewData(line.review);
    final stale =
        line.review != null &&
        (jsonEncode(previous['inputs']) != jsonEncode(baseline));
    rows.add(
      HourComparison(
        line: line,
        state: state,
        reason: reason,
        calculated: calculated,
        manual: manual,
        manualUnavailable: manualScope.isEmpty
            ? 'Not entered'
            : manuals.length > 1 || ambiguous
            ? 'Needs matching'
            : chosen?.status == EvidenceStatus.draft
            ? 'Draft'
            : 'Not comparable',
        facts: candidates,
        stale: stale,
        snapshot: jsonEncode({'revision': doc.revision, 'inputs': baseline}),
      ),
    );
  }
  // Only a complete, linked breakdown establishes that individual rows were
  // expected. A period total or partial transcription cannot establish omissions.
  if (doc.isStatement && !doc.partial && doc.status != EvidenceStatus.draft) {
    final dimensions = {
      for (final l in doc.lines)
        if (l.link != null && !_unknown(l) && l.role == LineRole.detail)
          (l.category, l.unit),
    };
    for (final k in dimensions) {
      final group = doc.lines.where((l) => (l.category, l.unit) == k);
      if (group.any((l) => l.link == null || l.role != LineRole.detail)) {
        continue;
      }
      for (final f in scoped) {
        if (f.pending ||
            (f.values[k] ?? 0) == 0 ||
            group.any((l) => l.link == f.link)) {
          continue;
        }
        rows.add(
          HourComparison(
            line: HourLine(
              id: 'missing:${f.link}:$k',
              category: k.$1,
              unit: k.$2,
              link: f.link,
              date: f.date,
            ),
            state: ComparisonState.missing,
            reason: 'No statement line linked to this record.',
            calculated: f.values[k]! * HourQuantity.perMinute,
            manual: null,
            facts: [f],
            snapshot: '',
          ),
        );
      }
    }
  }
  return rows;
}

Map<String, dynamic> reviewData(HourReview? review) {
  if (review != null) {
    try {
      final value = jsonDecode(review.snapshot);
      if (value is Map<String, dynamic> && value['revision'] is int) {
        final inputs = value['inputs'];
        if (inputs is! Map<String, dynamic> ||
            inputs['period'] is! List ||
            inputs['employer'] is! String ||
            inputs['provider'] is! String ||
            inputs['calculated'] != null && inputs['calculated'] is! int ||
            inputs['manual'] != null && inputs['manual'] is! int) {
          return {};
        }
        HourLine.fromJson(inputs['line']);
        return value;
      }
    } on Object {
      return {};
    }
  }
  return {};
}

/// Describe what moved without displaying internal keys or fingerprints.
List<String> changedInputs(HourComparison row) {
  final previous = reviewData(row.line.review)['inputs'];
  final current = jsonDecode(row.snapshot)['inputs'] as Map;
  if (previous is! Map) return ['Earlier inputs unavailable'];
  bool changed(String key) =>
      jsonEncode(previous[key]) != jsonEncode(current[key]);
  final changes = [
    if (changed('facts')) 'Work records or calculation inputs',
    if (changed('calculated')) 'Calculated hours',
    if (changed('manuals')) 'Manual reference',
    if (changed('line')) 'Entry details',
    if ([
      'period',
      'employer',
      'status',
      'source',
      'partial',
      'provider',
      'reference',
      'issued',
      'note',
    ].any(changed))
      'Record details',
  ];
  return changes.isEmpty ? ['Comparison status'] : changes;
}
