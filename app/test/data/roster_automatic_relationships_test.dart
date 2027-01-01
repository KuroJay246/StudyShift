import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/data/roster_grid_import.dart';
import 'package:shift_study/domain/roster_association.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/domain/work_code_legend.dart';

const _date = CivilDate(2036, 3, 8);
const _parser = RosterGridImportParser();

WorkCodeLegend _definition(
  String code, {
  String employer = 'Demo',
  int start = 480,
  int end = 720,
  String details = '',
  List<String> refs = const [],
  AssignmentRole? role,
}) => WorkCodeLegend(
  id: 'def-$code',
  employer: employer,
  code: code,
  assignmentDetails: details,
  effectiveStartDate: _date,
  effectiveEndDate: _date,
  flightIds: refs,
  assignmentRole: role,
  timeWindows: [WorkCodeTimeWindow(startMinute: start, endMinute: end)],
);

RosterGridRow _row(
  String id,
  String code, {
  String? name,
  bool visual = false,
  bool uncertain = false,
  bool needsNameReview = false,
  bool scanned = false,
}) => RosterGridRow(
  rowId: 'row-$id',
  staffId: id,
  label: name ?? 'Worker $id',
  labelNeedsReview: needsNameReview,
  cells: [
    RosterGridCell(
      text: code,
      isAmbiguous: uncertain,
      hasUncertainColumn: uncertain,
      requiresVisualReview: visual,
      visualFills: visual
          ? const [
              OcrVisualRegion(
                id: 'fill',
                page: 0,
                left: 0.4,
                top: 0.1,
                right: 0.5,
                bottom: 0.2,
                argb: 0xff888888,
                confidence: 1,
                source: 'pdfVectorFill',
              ),
            ]
          : const [],
      observations: [
        OcrTextToken(
          text: code,
          left: 0.41,
          top: 0.12,
          right: 0.49,
          bottom: 0.19,
          source: scanned
              ? RecognitionSource.fullPageOcr
              : RecognitionSource.pdfText,
          geometryOrigin: scanned
              ? RecognitionGeometryOrigin.ocrElementBounds
              : RecognitionGeometryOrigin.pdfCharacterBounds,
        ),
      ],
    ),
  ],
);

RosterAssociationReview _review(
  List<RosterGridRow> peers,
  List<WorkCodeLegend> definitions, {
  String employer = 'Demo',
}) => _parser.sharedAssignmentsForCell(
  RosterGridCandidate(
    page: 0,
    headerTop: 0,
    columns: const [RosterGridColumn(dayNumber: 8)],
    rows: [_row('0', 'R'), ...peers],
  ),
  selectedRow: 0,
  columnIndex: 0,
  code: 'R',
  employer: employer,
  date: _date,
  zone: 'UTC',
  legends: definitions,
  automatic: true,
  rosterVersion: 'review-1',
);

void main() {
  test(
    'native printed duty survives shading without resolving the personal cell',
    () {
      final printed = _row('1', 'R', visual: true);
      final review = _review(
        [
          printed,
          _row('2', 'R', visual: true, uncertain: true),
          _row('3', 'R', visual: true, needsNameReview: true),
          _row('4', 'R', visual: true, scanned: true),
        ],
        [_definition('R', employer: '')],
        employer: '',
      );
      expect(review.directNames('R'), ['Worker 1']);
      expect(review.links.single.reason, contains('shading'));
      expect(review.links.single.rosterVersion, 'review-1');
      expect(printed.cells.single.resolvedReading, isNull);
    },
  );

  test('crew, potential reference and available services are disjoint', () {
    const explicit = AssignmentRole(
      role: OperationalRole.crew,
      team: 'Main',
      explicitAssignments: true,
    );
    final defs = [
      _definition('R', refs: ['Dispatch 12', 'Carrier'], role: explicit),
      _definition('S', start: 510, refs: ['Dispatch 12'], role: explicit),
      _definition('T', refs: ['Dispatch 12']),
      _definition('U', refs: ['Carrier']),
      _definition('V'),
      _definition(
        'Z',
        refs: ['Dispatch 12'],
        role: const AssignmentRole(
          role: OperationalRole.crew,
          team: 'Separate',
          explicitAssignments: true,
        ),
      ),
      _definition('E1', details: 'Loader operation'),
      _definition('E2', details: 'Loader operation', start: 719, end: 850),
      _definition('E3', details: 'Loader operation', start: 720, end: 840),
      _definition('E4', details: 'Loader operation', employer: 'Other'),
    ];
    final rows = [
      for (final code in ['R', 'S', 'T', 'U', 'V', 'Z', 'E1', 'E2', 'E3', 'E4'])
        _row(code, code),
    ];
    final review = _review(rows, defs);
    expect(review.directNames('R'), ['Worker R', 'Worker S']);
    expect(review.links.where((l) => l.isService).map((l) => l.code), [
      'E1',
      'E2',
    ]);
    expect(review.links.map((l) => l.code), ['R', 'S', 'T', 'E1', 'E2']);
    expect(review.links[2].confidence, AssociationConfidence.probable);
    expect(review.links[2].shared, ['Dispatch 12']);
    expect(_review(rows, defs).links, review.links);
    final changed = _review([rows.first, _row('S', 'Z')], defs);
    expect(changed.directNames('R'), ['Worker R']);
    expect(changed.changedPeerAssignments(review.links), 1);
    expect(review.links.where(changed.supersedes).map((link)=>link.code), ['S']);
    expect(changed.supersedes(review.links[1].withDecision(CrewDecision.workedTogether)),isFalse);
    expect(_review([_row('S','Z',uncertain:true)],defs).supersedes(review.links[1]),isFalse);
    expect(_review([],defs).supersedes(review.links[1]),isFalse);
  });

  test('stable distinct staff identifiers preserve homonyms, not repeated identities', () {
    final review = _review(
      [
        _row('0', 'R'),
        _row('1', 'R', name: 'Alex Smith'),
        _row('2', 'R', name: 'Alex Smith'),
        _row('2', 'R', name: 'Alex Smith'),
      ],
      [_definition('R')],
    );
    expect(review.links.map((link) => link.workerKey).toSet(), hasLength(2));
    expect(review.links, hasLength(2));
  });
}
