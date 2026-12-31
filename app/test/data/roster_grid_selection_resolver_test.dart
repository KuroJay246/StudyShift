import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/data/roster_grid_import.dart';
import 'package:shift_study/data/roster_grid_selection_resolver.dart';

void main() {
  const resolver = RosterGridSelectionResolver();

  RosterGridRow person(String? id, {String label = 'Alex Example'}) =>
      RosterGridRow(
        staffId: id,
        label: label,
        cells: const [
          RosterGridCell(text: 'R', isAmbiguous: false),
          RosterGridCell(text: 'S', isAmbiguous: false),
        ],
      );

  List<RosterGridPageSelection>? join(
    List<RosterGridRow> first,
    List<RosterGridRow> next,
  ) => resolver.resolveContiguousPagesForPerson(
    detection: RosterGridDetection([
      for (final (page, rows) in [first, next].indexed)
        RosterGridCandidate(
          page: page,
          headerTop: .1,
          rows: rows,
          columns: [
            for (final day in [1, 2])
              RosterGridColumn(dayNumber: day + 2 * page, month: 12, year: 2026),
          ],
        ),
    ]),
    candidateIndex: 0,
    selectedRowIndex: 0,
    firstDate: DateTime(2026, 12, 1),
  );

  test('staff ID disambiguates reordered namesakes across pages', () {
    final selected = person('010-2');
    final peer = person('10-2');
    final pages = join([selected, peer], [peer, selected]);
    expect(pages?.map((page) => page.rowIndex), [0, 1]);
  });

  test('conflicting or incomplete staff ID evidence blocks automatic join', () {
    final selected = person('010-2');
    final renamed = person('010-2', label: 'Blair Sample');
    expect(join([selected], [person('10-2')]), isNull);
    expect(join([selected], [person(null)]), isNull);
    expect(join([person(null)], [selected]), isNull);
    expect(join([selected], [renamed]), isNull);
    expect(join([selected], [selected, renamed]), isNull);
  });

  test('combines consecutive pages only for the uniquely matched person', () {
    const detection = RosterGridDetection([
      RosterGridCandidate(
        page: 0,
        headerTop: .1,
        columns: [
          RosterGridColumn(dayNumber: 1, month: 12, year: 2026),
          RosterGridColumn(dayNumber: 2, month: 12, year: 2026),
        ],
        rows: [
          RosterGridRow(label: 'Alex Example', cells: [
            RosterGridCell(text: 'DA', isAmbiguous: false),
            RosterGridCell(text: 'FS', isAmbiguous: false),
          ]),
          RosterGridRow(label: 'Jordan Sample', cells: [
            RosterGridCell(text: 'X', isAmbiguous: false),
            RosterGridCell(text: 'PM', isAmbiguous: false),
          ]),
        ],
      ),
      RosterGridCandidate(
        page: 1,
        headerTop: .1,
        columns: [
          RosterGridColumn(dayNumber: 3, month: 12, year: 2026),
          RosterGridColumn(dayNumber: 4, month: 12, year: 2026),
        ],
        rows: [
          RosterGridRow(label: 'Jordan Sample', cells: [
            RosterGridCell(text: 'PM', isAmbiguous: false),
            RosterGridCell(text: 'X', isAmbiguous: false),
          ]),
          RosterGridRow(label: 'alex  example', cells: [
            RosterGridCell(text: 'AA', isAmbiguous: false),
            RosterGridCell(text: 'VA', isAmbiguous: false),
          ]),
        ],
      ),
    ]);
    final pages = resolver.resolveContiguousPagesForPerson(
      detection: detection,
      candidateIndex: 0,
      selectedRowIndex: 0,
      firstDate: DateTime(2026, 12, 1),
    );
    expect(pages, hasLength(2));
    expect(pages!.map((page) => page.rowIndex), [0, 1]);
    expect(
      pages.expand((page) => page.selection.cells).map((cell) => cell.rawCode),
      ['DA', 'FS', 'AA', 'VA'],
    );
    expect(
      pages.expand((page) => page.selection.cells).map((cell) => cell.date),
      [
        DateTime(2026, 12, 1),
        DateTime(2026, 12, 2),
        DateTime(2026, 12, 3),
        DateTime(2026, 12, 4),
      ],
    );
  });

  test('does not join a page with an ambiguous person or date gap', () {
    RosterGridDetection detection({
      required int secondDay,
      required bool duplicateName,
    }) => RosterGridDetection([
      const RosterGridCandidate(
        page: 0,
        headerTop: .1,
        columns: [RosterGridColumn(dayNumber: 1, month: 12, year: 2026)],
        rows: [RosterGridRow(label: 'Alex Example', cells: [
          RosterGridCell(text: 'DA', isAmbiguous: false),
        ])],
      ),
      RosterGridCandidate(
        page: 1,
        headerTop: .1,
        columns: [RosterGridColumn(
          dayNumber: secondDay,
          month: 12,
          year: 2026,
        )],
        rows: [
          const RosterGridRow(label: 'Alex Example', cells: [
            RosterGridCell(text: 'FS', isAmbiguous: false),
          ]),
          if (duplicateName)
            const RosterGridRow(label: 'Alex Example', cells: [
              RosterGridCell(text: 'PM', isAmbiguous: false),
            ]),
        ],
      ),
    ]);
    for (final source in [
      detection(secondDay: 3, duplicateName: false),
      detection(secondDay: 2, duplicateName: true),
    ]) {
      expect(
        resolver.resolveContiguousPagesForPerson(
          detection: source,
          candidateIndex: 0,
          selectedRowIndex: 0,
          firstDate: DateTime(2026, 12, 1),
        ),
        isNull,
      );
    }
  });

  test('resolves the reviewer-selected person row and preserves raw codes', () {
    const table = RosterGridCandidate(
      page: 2,
      headerTop: .12,
      columns: [
        RosterGridColumn(dayNumber: 16, weekday: DateTime.monday),
        RosterGridColumn(dayNumber: 17, weekday: DateTime.tuesday),
        RosterGridColumn(dayNumber: 18, weekday: DateTime.wednesday),
      ],
      rows: [
        RosterGridRow(
          label: 'Person A',
          cells: [
            RosterGridCell(text: ' A1 ', isAmbiguous: false),
            RosterGridCell(text: '???', isAmbiguous: true),
            RosterGridCell(text: '', isAmbiguous: false),
          ],
        ),
        RosterGridRow(
          label: 'Person B',
          cells: [
            RosterGridCell(text: 'VS', isAmbiguous: false),
            RosterGridCell(text: 'OFF', isAmbiguous: false),
            RosterGridCell(text: 'A2', isAmbiguous: false),
          ],
        ),
      ],
    );
    const detection = RosterGridDetection([table]);

    final result = resolver.resolve(
      detection: detection,
      candidateIndex: 0,
      selectedRowIndex: 0,
      firstDate: DateTime(2026, 11, 16),
    );

    expect(result.page, 2);
    expect(result.personLabel, 'Person A');
    expect(result.cells.map((cell) => cell.date), [
      DateTime(2026, 11, 16),
      DateTime(2026, 11, 17),
      DateTime(2026, 11, 18),
    ]);
    expect(result.cells.map((cell) => cell.rawCode), ['A1', '???', '']);
    expect(result.cells.map((cell) => cell.needsReview), [false, true, true]);
  });

  test('an explicitly keyed no-schedule fill is not a missing cell', () {
    const detection = RosterGridDetection([
      RosterGridCandidate(
        page: 0,
        headerTop: .1,
        columns: [RosterGridColumn(dayNumber: 7)],
        rows: [
          RosterGridRow(
            label: 'Synthetic Worker',
            cells: [
              RosterGridCell(
                text: '',
                isAmbiguous: false,
                visualMeaning: 'contract break (no schedule item)',
              ),
            ],
          ),
        ],
      ),
    ]);

    final cell = resolver
        .resolve(
          detection: detection,
          candidateIndex: 0,
          selectedRowIndex: 0,
          firstDate: DateTime(2026, 12, 7),
        )
        .cells
        .single;

    expect(cell.needsReview, isFalse);
    expect(isExplicitNoScheduleItemMeaning(cell.visualMeaning), isTrue);
  });

  test(
    'requires explicit table and person choices when choices are invalid',
    () {
      const detection = RosterGridDetection([
        RosterGridCandidate(
          page: 0,
          headerTop: .1,
          columns: [RosterGridColumn(dayNumber: 16)],
          rows: [RosterGridRow(label: 'Person A', cells: [])],
        ),
      ]);

      expect(
        () => resolver.resolve(
          detection: detection,
          candidateIndex: 1,
          selectedRowIndex: 0,
          firstDate: DateTime(2026, 11, 16),
        ),
        throwsFormatException,
      );
      expect(
        () => resolver.resolve(
          detection: detection,
          candidateIndex: 0,
          selectedRowIndex: 1,
          firstDate: DateTime(2026, 11, 16),
        ),
        throwsFormatException,
      );
    },
  );

  test('requires an inferred physical column date to be confirmed', () {
    const detection = RosterGridDetection([
      RosterGridCandidate(
        page: 0,
        headerTop: .1,
        columns: [
          RosterGridColumn(dayNumber: 16),
          RosterGridColumn(dayNumber: 17, needsDateConfirmation: true),
          RosterGridColumn(dayNumber: 18),
        ],
        rows: [
          RosterGridRow(
            label: 'Synthetic Person',
            cells: [
              RosterGridCell(text: 'A1', isAmbiguous: false),
              RosterGridCell(text: 'B1', isAmbiguous: false),
              RosterGridCell(text: 'C1', isAmbiguous: false),
            ],
          ),
        ],
      ),
    ]);

    expect(
      () => resolver.resolve(
        detection: detection,
        candidateIndex: 0,
        selectedRowIndex: 0,
        firstDate: DateTime(2026, 11, 16),
      ),
      throwsFormatException,
    );

    final confirmed = resolver.resolve(
      detection: detection,
      candidateIndex: 0,
      selectedRowIndex: 0,
      firstDate: DateTime(2026, 11, 16),
      dateOverrides: {1: DateTime(2026, 11, 17)},
    );
    expect(confirmed.cells.map((cell) => cell.rawCode), ['A1', 'B1', 'C1']);
    expect(confirmed.cells[1].needsReview, isFalse);
  });

  test('a known code cannot resolve an uncertain physical date column', () {
    const detection = RosterGridDetection([
      RosterGridCandidate(
        page: 0,
        headerTop: .1,
        columns: [RosterGridColumn(dayNumber: 2)],
        rows: [
          RosterGridRow(
            label: 'Synthetic Person',
            cells: [
              RosterGridCell(
                text: 'VA',
                isAmbiguous: true,
                hasUncertainColumn: true,
              ),
            ],
          ),
        ],
      ),
    ]);
    final cell = resolver
        .resolve(
          detection: detection,
          candidateIndex: 0,
          selectedRowIndex: 0,
          firstDate: DateTime(2026, 12, 2),
        )
        .cells
        .single;
    expect(cell.needsReview, isTrue);
    expect(canAutomaticallyResolveRosterCodeCell(cell), isFalse);
  });

  test('a clear code with an unmapped visual fill still needs review', () {
    const detection = RosterGridDetection([
      RosterGridCandidate(
        page: 0,
        headerTop: .1,
        columns: [RosterGridColumn(dayNumber: 2)],
        rows: [
          RosterGridRow(
            label: 'Synthetic Person',
            cells: [
              RosterGridCell(
                text: 'A1',
                isAmbiguous: false,
                visualFills: [
                  OcrVisualRegion(
                    id: 'unmapped-fill',
                    page: 0,
                    left: .2,
                    top: .2,
                    right: .3,
                    bottom: .25,
                    argb: 0xFF606060,
                    confidence: .5,
                    source: 'synthetic-test',
                  ),
                ],
                requiresVisualReview: true,
              ),
            ],
          ),
        ],
      ),
    ]);

    final cell = resolver
        .resolve(
          detection: detection,
          candidateIndex: 0,
          selectedRowIndex: 0,
          firstDate: DateTime(2026, 12, 2),
        )
        .cells
        .single;

    expect(cell.rawCode, 'A1');
    expect(cell.needsReview, isTrue);
    expect(cell.requiresVisualReview, isTrue);
    expect(canAutomaticallyResolveRosterCodeCell(cell), isFalse);
    expect(
      canAutomaticallyResolveRosterCodeCell(
        RosterGridSelectionCell(
          date: DateTime(2026, 12, 2),
          rawCode: 'A1',
          needsReview: false,
          requiresVisualReview: true,
        ),
      ),
      isFalse,
    );
  });

  test('correcting a code does not resolve an unknown fill by itself', () {
    expect(
      canResolveRosterCellReview(
        correctedCode: 'A1',
        excluded: false,
        requiresVisualReview: true,
        visualReviewConfirmed: false,
      ),
      isFalse,
    );
    expect(
      canResolveRosterCellReview(
        correctedCode: 'A1',
        excluded: false,
        requiresVisualReview: true,
        visualReviewConfirmed: true,
      ),
      isTrue,
    );
  });

  test('keeps embedded names and multi-code cells for manual review', () {
    const detection = RosterGridDetection([
      RosterGridCandidate(
        page: 0,
        headerTop: .1,
        columns: [
          RosterGridColumn(dayNumber: 2),
          RosterGridColumn(dayNumber: 3),
        ],
        rows: [
          RosterGridRow(
            label: 'Synthetic Person',
            cells: [
              RosterGridCell(
                text: 'VA',
                isAmbiguous: true,
                hasEmbeddedStaffLabel: true,
              ),
              RosterGridCell(
                text: 'A1/VA',
                isAmbiguous: true,
                hasMultipleCodeText: true,
                hasUncertainColumn: true,
              ),
            ],
          ),
        ],
      ),
    ]);
    final cells = resolver
        .resolve(
          detection: detection,
          candidateIndex: 0,
          selectedRowIndex: 0,
          firstDate: DateTime(2026, 12, 2),
        )
        .cells;
    expect(
      cells.every((cell) => !canAutomaticallyResolveRosterCodeCell(cell)),
      isTrue,
    );
  });
}
