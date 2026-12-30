import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/data/roster_grid_import.dart';
import 'package:shift_study/domain/roster_association.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/domain/work_code_legend.dart';

const parser = RosterGridImportParser();
const date = CivilDate(2034, 5, 12);
const company = 'Example team';
const morning = WorkCodeTimeWindow(startMinute: 360, endMinute: 600);
RosterGridCandidate grid(List<List<String>> rows) => RosterGridCandidate(
  page: 1,
  headerTop: 0,
  columns: [
    for (var i = 0; i < rows.first.length; i++)
      RosterGridColumn(dayNumber: 12 + i),
  ],
  rows: [
    for (final (i, codes) in rows.indexed)
      RosterGridRow(
        rowId: 'row-$i',
        label: 'Worker $i',
        cells: [
          for (final code in codes)
            RosterGridCell(text: code, isAmbiguous: false),
        ],
      ),
  ],
);
WorkCodeLegend definition(
  String code,
  List<String> refs, {
  String employer = company,
  List<WorkCodeTimeWindow> windows = const [morning],
  OperationalRole role = OperationalRole.unknown,
  bool explicit = false,
  String team = '',
  String type = '',
  String reportsTo = '',
}) => WorkCodeLegend(
  id: 'def-$code',
  code: code,
  employer: employer,
  timeWindows: windows,
  flightIds: refs,
  effectiveStartDate: date,
  effectiveEndDate: date.addDays(5),
  assignmentRole: AssignmentRole(
    role: role,
    team: team,
    referenceType: type,
    reportsTo: reportsTo,
    explicitAssignments: explicit,
  ),
);

void main() {
  final table = grid([
    ['A'],
    ['B'],
    ['C'],
    ['D'],
  ]);
  final definitions = [
    definition('A', ['Batch 1', 'Batch 2']),
    definition(
      'B',
      ['batch 2', 'Batch 3'],
      windows: const [WorkCodeTimeWindow(startMinute: 390, endMinute: 720)],
    ),
    definition('C', ['Batch 3']),
    definition('D', ['Batch 1']),
  ];
  RosterAssociationReview review(
    RosterGridCandidate t,
    List<WorkCodeLegend> defs, {
    int i = 0,
    String zone = 'UTC',
    String employer = company,
    Map<int, CivilDate> dates = const {},
  }) => parser.sharedAssignmentsForCell(
    t,
    selectedRow: i,
    columnIndex: 0,
    code: t.rows[i].cells.first.text,
    employer: employer,
    date: date,
    zone: zone,
    legends: defs,
    mappedDates: dates,
  );
  test('only direct shared operations across different codes', () {
    expect(
      parser.coworkersForCell(
        table,
        selectedRow: 0,
        columnIndex: 0,
        code: 'A',
        legends: definitions,
        date: date,
        zone: 'UTC',
        employer: company,
        coworkerScope: RosterCoworkerScope.sharedAssignments,
      ),
      ['Worker 1', 'Worker 3'],
    );
    final result = review(table, definitions);
    expect(result.links.first.shared, ['Batch 2']);
    expect(result.links.first.confidence, AssociationConfidence.probable);
    expect(result.links.first.intervals.single.startMinute, 390);
    expect(result.links.first.multiple, isTrue);
    expect(review(table, definitions, i: 1).names, ['Worker 0', 'Worker 2']);
    expect(review(table, definitions, i: 2).names, ['Worker 1']);
    expect(review(table, definitions.reversed.toList()).links, result.links);
    expect(review(table, definitions, employer: '').links, isEmpty);
    expect(review(table, definitions, zone: 'Invalid/Unknown').links, isEmpty);
    expect(
      parser.coworkersForCell(
        table,
        selectedRow: 0,
        columnIndex: 0,
        code: 'A',
        legends: definitions,
        date: date,
        coworkerScope: RosterCoworkerScope.overlappingShiftTimes,
      ),
      hasLength(3),
    );
  });
  test('direct references are independent of roles, people and staffing', () {
    final t = grid([
      ['P'],
      ['Q'],
      ['R'],
      ['S'],
      ['T'],
      ['U'],
      ['V'],
    ]);
    final d = [
      definition('P', ['HX101', 'HX202'], explicit: true, type: 'Movement'),
      definition(
        'Q',
        ['HX202', 'HX101', 'HX202'],
        role: OperationalRole.equipment,
        explicit: true,
        type: 'Movement',
      ),
      definition(
        'R',
        ['HX101', 'HX303'],
        role: OperationalRole.support,
        explicit: true,
        type: 'Movement',
      ),
      definition(
        'S',
        ['HX303'],
        role: OperationalRole.crew,
        explicit: true,
        type: 'Movement',
      ),
      definition(
        'T',
        ['HX101'],
        role: OperationalRole.supervisor,
        explicit: true,
        type: 'Movement',
      ),
      definition(
        'U',
        ['HX101'],
        role: OperationalRole.assistant,
        reportsTo: 'Lead',
        explicit: true,
        type: 'Movement',
      ),
      definition(
        'V',
        ['HX101'],
        role: OperationalRole.specialist,
        type: 'Ward',
      ),
    ];
    final r = review(t, d);
    expect(r.names, ['Worker 1', 'Worker 2', 'Worker 4', 'Worker 5']);
    expect(r.links.first.shared, ['HX101', 'HX202']);
    expect(r.links.map((e) => e.workerKey).toSet(), hasLength(4));
    expect(
      r.links.every((e) => e.confidence == AssociationConfidence.confirmed),
      isTrue,
    );
    expect(r.links.last.description, contains('Reports to Lead'));
    expect(r.links.first.role.role, OperationalRole.equipment);
    expect(review(t, d, i: 3).names, ['Worker 2']);
    for (final link in r.links) {
      expect(RosterAssociation.fromJson(link.toJson()), link);
    }
  });
  test(
    'split gaps, adjacent times and off-scope definitions never imply a match',
    () {
      const late = WorkCodeTimeWindow(startMinute: 800, endMinute: 1000);
      const gap = WorkCodeTimeWindow(startMinute: 600, endMinute: 800);
      final d = [
        definition('A', ['Unit 7'], windows: [morning, late], team: 'West'),
        definition('B', ['Unit 7'], windows: [gap]),
        definition('C', ['Unit 7'], team: 'East'),
        definition(
          'D',
          ['Unit 7'],
          windows: [late],
          employer: 'Different team',
        ),
      ];
      expect(review(table, d).links, isEmpty);
      expect(
        review(table, [
          ...d,
          definition('D', ['Unit 7'], windows: [late]),
        ]).names,
        ['Worker 3'],
      );
      final expired = definition('D', ['Unit 7']).copyWith(
        effectiveStartDate: date.addDays(-3),
        effectiveEndDate: date.addDays(-1),
      );
      expect(review(table, [...d, expired]).links, isEmpty);
      final ambiguous = [
        ...d,
        definition('D', ['Unit 7']),
        definition('D', ['Unit 8']),
      ];
      expect(review(table, ambiguous).links, isEmpty);
      expect(review(table, ambiguous).unresolved, greaterThan(0));
    },
  );
  test(
    'overnight requires explicitly mapped adjacent date and common instants',
    () {
      final t = grid([
        ['P', ''],
        ['', 'Q'],
        ['', 'R'],
      ]);
      final d = [
        definition(
          'P',
          ['Bay'],
          windows: const [
            WorkCodeTimeWindow(
              startMinute: 1250,
              endMinute: 125,
              endDayOffset: 1,
            ),
          ],
        ),
        definition(
          'Q',
          ['Bay'],
          windows: const [WorkCodeTimeWindow(startMinute: 50, endMinute: 200)],
        ),
        definition(
          'R',
          ['Bay'],
          windows: const [WorkCodeTimeWindow(startMinute: 125, endMinute: 225)],
        ),
      ];
      expect(review(t, d).links, isEmpty);
      final r = review(t, d, dates: {1: date.addDays(1)});
      expect(r.names, ['Worker 1']);
      expect(r.links.single.dayOffset, 1);
      expect(r.links.single.description, contains('Next day'));
    },
  );
  test('same-code evidence without references is unresolved and distinct namesakes retain row identities', () {
    final t = RosterGridCandidate(
      page: 1,
      headerTop: 0,
      columns: table.columns,
      rows: [
        table.rows.first,
        for (final id in ['one', 'two', 'two'])
          RosterGridRow(
            rowId: id,
            label: 'Shared label',
            cells: table.rows.first.cells,
          ),
        const RosterGridRow(
          rowId: 'unread',
          label: 'Unread',
          cells: [RosterGridCell(text: 'A', isAmbiguous: true)],
        ),
      ],
    );
    final r = review(t, [definition('A', [])]);
    expect(r.links, hasLength(2));
    expect(r.links.first.confidence, AssociationConfidence.unresolved);
    expect(r.names, ['Shared label']);
    expect(r.unresolved, 1);
  });
}
