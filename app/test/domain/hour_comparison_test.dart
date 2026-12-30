import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/domain/hour_comparison.dart';
import 'package:shift_study/domain/hour_evidence.dart';
import 'package:shift_study/domain/schedule.dart';

const day = CivilDate(2028, 2, 29);
const ot = HourCategory.overtime;
const base = HourUnit.base;
HourFact fact(
  String id, {
  String employer = 'A',
  bool pending = false,
  String version = 'v1',
  String? scope,
}) => HourFact(
  link: id,
  date: day,
  employer: employer,
  title: 'Shift',
  status: 'Tracked',
  pending: pending,
  scheduledMinutes: 360,
  values: const {(ot, base): 120, (HourCategory.regular, HourUnit.worked): 360},
  explanation: const [],
  fingerprint: version,
  payScope: scope,
);
HourLine line(
  String? h, {
  String? link = 'a',
  String id = 'L',
  HourUnit unit = base,
  LineRole role = LineRole.detail,
  HourCategory category = ot,
  CivilDate? date,
}) => HourLine(
  id: id,
  category: category,
  unit: unit,
  quantity: h == null ? null : HourQuantity.decimal(h),
  link: link,
  role: role,
  date: date,
);
HourDocument doc(
  List<HourLine> lines, {
  bool manual = false,
  bool partial = false,
  int revision = 1,
}) => HourDocument(
  id: manual ? 'M' : 'S',
  revision: revision,
  employer: 'A',
  start: day,
  end: day.addDays(1),
  source: manual ? EvidenceSource.instruction : EvidenceSource.statement,
  status: EvidenceStatus.recorded,
  provider: manual ? '' : 'TimeForce',
  partial: partial,
  lines: lines,
);
void main() {
  test(
    'explicit estimates never pool unrelated jobs and keep reviewed revisions',
    () {
      final single = doc([line('2')]);
      final linked = fact('a', scope: 'job-a');
      final summary = doc([line('4', link: null, role: LineRole.subtotal)]);
      HourComparison compare(List<HourFact> rows) =>
          compareHours(summary, rows, [], profileEstimate: true).first;
      expect(compare([linked, fact('b', scope: 'job-a')]).vsCalculated, 0);
      for (final other in [fact('b'), fact('b', scope: 'job-b')]) {
        expect(compare([linked, other]).calculated, isNull);
        expect(compare([linked, other]).state, ComparisonState.rule);
      }
      final prior = compareHours(
        single,
        [linked],
        [],
        profileEstimate: true,
      ).first;
      final reviewed = single.reviewLine(
        'L',
        HourReview(status: ReviewStatus.reviewed, snapshot: prior.snapshot),
      );
      expect(
        compareHours(reviewed, [linked], [], profileEstimate: true).first.stale,
        isFalse,
      );
      expect(
        compareHours(
          reviewed,
          [fact('a', scope: 'job-a', version: 'v2')],
          [],
          profileEstimate: true,
        ).first.stale,
        isTrue,
      );
      expect(compareHours(reviewed, [linked], []).first.stale, isTrue);
    },
  );
  final manual = doc([line('3')], manual: true);
  final facts = [fact('a'), fact('b', employer: 'B')];
  HourComparison compare(HourLine input) =>
      compareHours(doc([input]), facts, [manual]).first;
  test(
    'R1–3 independent signed differences, explicit zero and absent values',
    () {
      expect(compare(line('2')).vsCalculated, 0);
      expect(compare(line('2')).vsManual, -60000000);
      expect(compare(line('0')).vsCalculated, -120000000);
      expect(compare(line(null)).vsManual, isNull);
      expect(compare(line('2.000001')).vsCalculated, 60);
      expect(compareHours(manual, facts, []).single.vsCalculated, 60000000);
      expect(
        compareHours(doc([line('2')]), facts, []).single.state,
        ComparisonState.match,
      );
      expect(compareHours(doc([line('3')]), facts, []).single.vsManual, isNull);
      expect(
        compareHours(doc([line('2')]), [
          fact('a', pending: true),
        ], []).single.vsCalculated,
        isNull,
      );
    },
  );
  test('R4–6 incompatible and unknown dimensions, ambiguous, missing and foreign IDs', () {
    expect(
      compare(line('6', unit: HourUnit.equivalent)).state,
      ComparisonState.incompatible,
    );
    expect(
      compare(line('4', category: HourCategory.unknown)).state,
      ComparisonState.rule,
    );
    expect(compare(line('4', link: 'b')).state, ComparisonState.unmatched);
    expect(
      compareHours(doc([line('4', link: null, date: day)]), [
        fact('a'),
        fact('c'),
      ], []).first.state,
      ComparisonState.ambiguous,
    );
    expect(compare(line('2', link: null)).vsCalculated, 0);
  });
  test('R7–8 exact review snapshot tracks manual, statement and relevant underlying edits only', () {
    final saved = doc([line('2')]).reviewLine(
      'L',
      HourReview(
        status: ReviewStatus.reviewed,
        snapshot: compare(line('2')).snapshot,
      ),
    );
    bool stale(List<HourFact> values, List<HourDocument> manuals) =>
        compareHours(saved, values, manuals).first.stale;
    expect(stale(facts.reversed.toList(), [manual]), isFalse);
    expect(stale([fact('a', version: 'v2')], [manual]), isTrue);
    expect(stale(facts, []), isTrue);
    expect(
      stale(facts, [
        doc([line('4')], manual: true, revision: 2),
      ]),
      isTrue,
    );
    expect(
      compareHours(
        doc([line('3').withReview(saved.lines.first.review!)], revision: 3),
        facts,
        [manual],
      ).first.stale,
      isTrue,
    );
  });
  test('R9–10 one result per line, no parent plus child sum or false missing on partial', () {
    final rows = [
      line('2'),
      line('4', link: null, id: 'T', role: LineRole.total),
    ];
    final two = [fact('a'), fact('c')];
    final result = compareHours(doc(rows), two, []);
    expect(result.map((r) => r.vsCalculated), [0, 0]);
    expect(
      compareHours(doc([line('2')]), two, []).last.state,
      ComparisonState.missing,
    );
    expect(compareHours(doc([line('2')], partial: true), two, []).length, 1);
    expect(
      compareHours(
        doc([line('2', link: null), line('2', link: null, id: 'B')]),
        two,
        [],
      ).every((r) => r.vsCalculated == null),
      isTrue,
    );
  });

  test('A2 R3 R4 R6 scope blocks inferred links and missing allocations', () {
    final unlinked = compare(line('2', link: null, date: day));
    expect(unlinked.state, ComparisonState.ambiguous);
    expect(unlinked.vsCalculated, isNull);
    expect(
      compare(line('4', unit: HourUnit.equivalent)).manualUnavailable,
      'Not comparable',
    );
    final grouped = HourFact(
      link: 'c',
      date: day,
      employer: 'A',
      title: 'Other',
      status: 'Completed',
      pending: false,
      scheduledMinutes: 60,
      values: const {},
      unavailable: const {(ot, base)},
      explanation: const [],
      fingerprint: 'c',
    );
    final subtotal = doc([line('2', link: null, role: LineRole.subtotal)]);
    final row = compareHours(subtotal, [fact('a'), grouped], []).single;
    expect(row.state, ComparisonState.rule);
    expect(row.vsCalculated, isNull);
    expect(
      compareHours(subtotal, [fact('a'), fact('a')], []).single.vsCalculated,
      0,
    );
  });
}
