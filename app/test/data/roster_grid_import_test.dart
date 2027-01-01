import 'dart:collection';

import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/data/roster_grid_import.dart';
import 'package:shift_study/data/roster_legend_import.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/domain/supervisor_profile.dart';
import 'package:shift_study/domain/supervisor_roster_parser.dart';
import 'package:shift_study/domain/work_code_legend.dart';

List<OcrTextToken> _gridWithMissedHeaders(Set<int> missingIndexes) {
  final centers = List.generate(15, (index) => .15 + index * .028);
  return [
    for (var index = 0; index < centers.length; index++)
      if (!missingIndexes.contains(index))
        OcrTextToken(
          text: '${index + 1}',
          left: centers[index] - .005,
          top: .08,
          right: centers[index] + .005,
          bottom: .095,
        ),
    for (var rowIndex = 0; rowIndex < 2; rowIndex++) ...[
      OcrTextToken(
        text: 'Synthetic Staff ${rowIndex + 1}',
        left: .01,
        top: .14 + rowIndex * .04,
        right: .09,
        bottom: .155 + rowIndex * .04,
      ),
      for (var index = 0; index < centers.length; index++)
        OcrTextToken(
          text: 'D${(index + 1).toString().padLeft(2, '0')}',
          left: centers[index] - .005,
          top: .14 + rowIndex * .04,
          right: centers[index] + .005,
          bottom: .155 + rowIndex * .04,
        ),
    ],
  ];
}

class _DocumentTokens extends ListBase<OcrTextToken> {
  final items = <OcrTextToken>[];
  int reads = 0;

  @override
  int get length => items.length;

  @override
  OcrTextToken operator [](int index) {
    reads++;
    return items[index];
  }

  @override
  set length(int value) => throw UnsupportedError('Read only');

  @override
  void operator []=(int index, OcrTextToken token) =>
      throw UnsupportedError('Read only');
}

class _MeasuredFill extends OcrVisualRegion {
  _MeasuredFill(int page, int row, int column)
    : super(
        id: 'fill-$page-$row-$column',
        page: page,
        left: .14 + column * .028,
        right: .16 + column * .028,
        top: .14 + row * .04,
        bottom: .155 + row * .04,
        confidence: .95,
        source: 'synthetic',
        argb: 0xFF000000,
      );

  int reads = 0;

  @override
  double get left {
    reads++;
    return super.left;
  }
}

void main() {
  test('printed axis recovery keeps conflicting scan in its original cell', () {
    final printed = _gridWithMissedHeaders({}).map((t) => OcrTextToken(
      text: t.text, left: t.left, right: t.right,
      top: t.left == .01 ? t.top + .008 : t.top,
      bottom: t.left == .01 ? t.bottom + .008 : t.bottom,
      source: RecognitionSource.pdfText,
      geometryOrigin: RecognitionGeometryOrigin.pdfCharacterBounds,
    )).toList();
    final result = const RosterGridImportParser().detectPrintedAxis(printed, [
      ...printed,
      const OcrTextToken(
        text: 'Q77', left: .145, right: .155, top: .14, bottom: .155,
        source: RecognitionSource.fullPageOcr,
      ),
    ]).candidates.single;
    expect(result.columns, hasLength(15));
    expect(result.isManualRecovery, isTrue);
    expect(result.rows.first.cells.first.observations.map((t) => t.text),
        containsAll(['D01', 'Q77']));
    expect(result.rows.first.cells[1].text, 'D02');
  });


  group('positioned staff ID', () {
    List<RosterGridRow> scan({
      String heading = 'ID',
      String? second = '001-A',
      double score = .99,
      bool separate = false,
    }) {
      OcrTextToken word(String text, double x, double y, {String? other}) =>
          OcrTextToken(
            text: text,
            left: x,
            right: x + .03,
            top: y,
            bottom: y + .01,
            source: RecognitionSource.fullPageOcr,
            geometryOrigin: RecognitionGeometryOrigin.ocrElementBounds,
            confidence: .99,
            corroboratingObservations: [
              if (other != null)
                RecognitionObservationEvidence(
                  text: other,
                  left: x + .001,
                  right: x + .031,
                  top: y,
                  bottom: y + .01,
                  page: 0,
                  source: RecognitionSource.regionOcr,
                  geometryOrigin: RecognitionGeometryOrigin.ocrElementBounds,
                  confidence: score,
                ),
            ],
          );
      return const RosterGridImportParser()
          .detect([
            word('Staff', .01, .09),
            word(heading, .05, .09),
            word('Name', .14, .09),
            for (var i = 0; i < 5; i++) word('${i + 1}', .3 + i * .12, .09),
            for (var j = 0; j < 3; j++) ...[
              word(
                j == 0 ? '001-A' : '00${j + 1}-A',
                .02,
                .14 + .02 * j,
                other: j == 0 ? (separate ? null : second) : '00${j + 1}-A',
              ),
              if (separate && j == 0 && second != null)
                OcrTextToken(
                  text: second,
                  left: .021,
                  right: .051,
                  top: .14,
                  bottom: .15,
                  source: RecognitionSource.regionOcr,
                  geometryOrigin: RecognitionGeometryOrigin.ocrElementBounds,
                  confidence: score,
                ),
              word('Taylor', .14, .14 + .02 * j),
              word('Sample', .19, .14 + .02 * j),
              for (var i = 0; i < 5; i++)
                word('R$i', .3 + i * .12, .14 + .02 * j),
            ],
          ])
          .candidates
          .single
          .rows;
    }

    test('preserves literal corroborated identifiers for same names', () {
      final rows = scan();
      expect(rows.map((r) => r.staffId), ['001-A', '002-A', '003-A']);
      expect(rows.map((r) => r.label), everyElement('Taylor Sample'));
      expect(scan(heading: 'Rank').first.staffId, isNull);
    });

    test('uses independently positioned regional observations', () {
      expect(scan(separate: true).first.staffId, '001-A');
      final conflict = scan(separate: true, second: '001-B').first;
      expect(conflict.staffId, isNull);
      expect(conflict.staffIdReadings, unorderedEquals(['001-A', '001-B']));
      expect(conflict.labelNeedsReview, isTrue);
    });
    test('withholds conflicting, weak and uncorroborated readings', () {
      expect(scan(second: '01-A').first.staffIdReadings, ['001-A', '01-A']);
      for (final row in [
        scan(second: '01-A').first,
        scan(score: .3).first,
        scan(second: null).first,
      ]) {
        expect(row.staffId, isNull);
        expect(row.labelNeedsReview, isTrue);
        expect(row.label, 'Taylor Sample');
      }
    });
  });

  test('roster date coverage across clock changes counts calendar days', () {
    tzdata.initializeTimeZones();
    final zone = tz.getLocation('America/Halifax');
    for (final month in [3, 11]) {
      final dates = [
        for (var day = 1; day <= 21; day++)
          tz.TZDateTime(zone, 2033, month, day),
      ];
      expect(dates.last.difference(dates.first).inHours, month == 3 ? 479 : 481);
      final complete = rosterDateCoverage(dates);
      expect(complete.span, 21);
      expect(complete.missing, isEmpty);
      dates.removeAt(13);
      final partial = rosterDateCoverage(dates.reversed.toList());
      expect(partial.span, 21);
      expect(partial.missing, {13: CivilDate(2033, month, 14)});
    }
  });

  test('multi-page color grid bounds document and fill scans', () {
    final tokens = _DocumentTokens();
    final fills = <_MeasuredFill>[];
    const pages = [5, 2, 7, 1, 4, 3, 6, 0];
    for (final page in pages) {
      final colors = [
        for (var row = 0; row < 2; row++)
          for (var col = 0; col < 15; col++) _MeasuredFill(page, row, col),
      ];
      fills.addAll(colors);
      final grid = _gridWithMissedHeaders({});
      for (final token in grid) {
        tokens.items.add(
          OcrTextToken(
            page: page,
            text: token.text
                .replaceAll('Staff 1', 'River')
                .replaceAll('Staff 2', 'Lake'),
            top: token.top,
            bottom: token.bottom,
            left: token.left,
            right: token.right,
            visualRegions: token == grid.first ? colors : const [],
          ),
        );
      }
    }
    // The only key is on a later page without a staff table.
    tokens.items.add(
      const OcrTextToken(
        page: 8,
        text: 'Black-filled cell = Training',
        left: .10,
        top: .50,
        right: .70,
        bottom: .54,
        visualRegions: [
          OcrVisualRegion(
            id: 'swatch',
            page: 8,
            left: .05,
            top: .50,
            right: .09,
            bottom: .54,
            argb: 0xFF000000,
            confidence: .99,
            source: 'synthetic',
          ),
        ],
      ),
    );
    final tables = const RosterGridImportParser().detect(tokens).candidates;
    expect(tables.map((table) => table.page), pages);
    for (final table in tables) {
      expect(table.rows, hasLength(2));
      for (final (row, person) in table.rows.indexed) {
        expect(person.label, row == 0 ? 'Synthetic River' : 'Synthetic Lake');
        expect(person.cells, hasLength(15));
        for (final (col, cell) in person.cells.indexed) {
          expect(cell.text, 'D${(col + 1).toString().padLeft(2, '0')}');
          expect(cell.visualFills.single.id, 'fill-${table.page}-$row-$col');
          expect(cell.visualMeaning, 'Training');
          expect(cell.requiresVisualReview, isFalse);
        }
      }
    }
    final horizontalReads = fills.fold(0, (n, fill) => n + fill.reads);
    expect((tokens.reads, horizontalReads), (tokens.length, fills.length * 15));
  });

  test(
    'PDF suggestion rejects conflicting headings, years and missing weekdays',
    () {
      const parser = RosterGridImportParser();
      const title = 'June 2nd till 6th 2031.pdf';
      DateTime? suggest({
        String file = title,
        String header = 'Roster JUN',
        int firstDay = 2,
        bool missingWeekday = false,
        bool recovered = false,
        bool printedYear = false,
      }) => parser.suggestedStartFromPdf(
        RosterGridCandidate(
          page: 0,
          headerTop: .15,
          columns: [
            for (var i = 0; i < 5; i++)
              RosterGridColumn(
                dayNumber: i + firstDay,
                weekday: missingWeekday && i == 3 ? null : i + 1,
                needsDateConfirmation: recovered && i == 3,
                year: printedYear ? 2025 : null,
              ),
          ],
          rows: const [],
        ),
        [
          OcrTextToken(
            text: header,
            left: .1,
            right: .4,
            top: .01,
            bottom: .03,
          ),
        ],
        file,
      );
      expect(suggest(), DateTime(2031, 6, 2));
      expect(suggest(file: 'June 2nd till 6th 2032.pdf'), isNull);
      expect(suggest(file: 'June 2nd till 7th 2031.pdf'), isNull);
      expect(suggest(file: 'J 2 till 6 2031.pdf'), isNull);
      expect(suggest(file: 'June 2 till 6 2031 2037.pdf'), isNull);
      expect(suggest(header: 'Roster July'), isNull);
      expect(suggest(header: 'Roster June July'), isNull);
      expect(suggest(header: 'Roster June 2025'), isNull);
      expect(suggest(missingWeekday: true), isNull);
      expect(suggest(recovered: true), isNull);
      expect(suggest(printedYear: true), isNull);
      DateTime? firstWeek(String header) => suggest(
        file: 'March 1st till 5th 2032.pdf',
        firstDay: 1,
        header: header,
      );
      expect(firstWeek('MAR'), DateTime(2032, 3));
      expect(firstWeek('March 1st till 5th'), DateTime(2032, 3));
      expect(firstWeek('March 8th till 12th'), isNull);
      expect(firstWeek('March 1st till April5th'), isNull);
      expect(firstWeek('Mar 1 to 5 / Mar 1 to 6'), isNull);
    },
  );

  test(
    'a detached scan over one printed cell stays with the cell for review',
    () {
      OcrTextToken printed(String text, double x, double y) => OcrTextToken(
        text: text,
        left: x,
        right: x + .02,
        top: y,
        bottom: y + .008,
        source: RecognitionSource.pdfText,
        geometryOrigin: RecognitionGeometryOrigin.pdfCharacterBounds,
      );
      final source = [
        for (var i = 0; i < 5; i++) printed('${i + 1}', .3 + i * .12, .09),
        for (var j = 0; j < 2; j++) ...[
          printed('Worker$j', .02, .14 + .04 * j),
          for (var i = 0; i < 5; i++)
            printed('R$i', .3 + i * .12, .14 + .04 * j),
        ],
      ];
      RosterGridCandidate table(double bottom) => const RosterGridImportParser()
          .detect([
            ...source,
            OcrTextToken(
              text: '“RQ',
              left: .29,
              right: .33,
              top: .12,
              bottom: bottom,
              source: RecognitionSource.fullPageOcr,
              geometryOrigin: RecognitionGeometryOrigin.ocrElementBounds,
            ),
          ])
          .candidates
          .single;
      final result = table(.152);
      expect(result.rows.map((r) => r.label), ['Worker0', 'Worker1']);
      final cell = result.rows.first.cells.first;
      expect(cell.resolvedReading, isNull);
      expect(
        cell.observations.map((o) => o.text),
        unorderedEquals(['R0', '“RQ']),
      );
      expect(result.rows.last.cells.first.resolvedReading, 'R0');
      // A tall observation spanning two workers is not safe to attach.
      expect(table(.19).rows.where((r) => r.labelNeedsReview), isNotEmpty);
    },
  );

  test('dense PDF rows stay selectable when scan noise looks like prose', () {
    OcrTextToken token(String text, double x, double y, {bool scan = false}) =>
        OcrTextToken(
          text: text,
          left: x,
          right: x + .03,
          top: y,
          bottom: y + .01,
          source: scan
              ? RecognitionSource.fullPageOcr
              : RecognitionSource.pdfText,
          geometryOrigin: scan
              ? RecognitionGeometryOrigin.ocrElementBounds
              : RecognitionGeometryOrigin.pdfCharacterBounds,
        );
    final rows = [
      for (var i = 0; i < 5; i++) token('${i + 1}', .3 + i * .12, .09),
      for (var j = 0; j < 3; j++) ...[
        token('Example', .02, .14 + .02 * j),
        token('Person$j', .08, .14 + .02 * j),
        token('blurry repeated text', .02, .14 + .02 * j, scan: true),
        for (var i = 0; i < 5; i++) ...[
          token('R$i', .3 + i * .12, .14 + .02 * j),
          token('other text!', .3 + i * .12, .14 + .02 * j, scan: true),
        ],
      ],
    ];
    const parser = RosterGridImportParser();
    final table = parser.detect(rows).candidates.single;
    expect(table.rows.map((r) => r.label), [
      'Example Person0',
      'Example Person1',
      'Example Person2',
    ]);
    expect(table.unmatchedTextRows, isEmpty);
    for (final row in table.rows) {
      expect(row.labelNeedsReview, isTrue);
      expect(row.nameObservations, hasLength(3));
      expect(row.cells, hasLength(5));
      for (final cell in row.cells) {
        expect(cell.resolvedReading, isNull);
        expect(cell.observations, hasLength(2));
        expect(cell.alternatives, hasLength(2));
      }
    }
    final withAdjacentLine = [
      ...rows,
      for (var i = 0; i < 5; i++) token('K$i', .3 + i * .12, .197),
    ];
    final last = parser.detect(withAdjacentLine).candidates.single.rows.last;
    expect(last.label, 'Example Person2');
    expect(last.labelNeedsReview, isTrue);
    expect(last.cells.every((cell) => cell.resolvedReading == null), isTrue);
    final partial = withAdjacentLine.where((t) => t.text != 'R4').toList();
    expect(parser.detect(partial).candidates, isEmpty);
  });

  test('tall scan fragments cannot join separate printed staff baselines', () {
    OcrTextToken token(String text, double x, double y, {bool scan = false}) =>
        OcrTextToken(
          text: text,
          left: x,
          right: x + .03,
          top: y - (scan ? .009 : .005),
          bottom: y + (scan ? .009 : .005),
          source: scan
              ? RecognitionSource.fullPageOcr
              : RecognitionSource.pdfText,
          geometryOrigin: scan
              ? RecognitionGeometryOrigin.ocrElementBounds
              : RecognitionGeometryOrigin.pdfCharacterBounds,
        );
    final rows = [
      for (var i = 0; i < 5; i++) token('${i + 1}', .3 + i * .12, .09),
      for (var j = 0; j < 4; j++) ...[
        token('Sample', .02, .14 + .012 * j),
        token('Worker$j', .08, .14 + .012 * j),
        token('Sample Worker${j + 1} smudge', .02, .14 + .012 * j, scan: true),
        for (var i = 0; i < 5; i++) ...[
          token('R$j', .3 + i * .12, .14 + .012 * j),
          token('K$i', .3 + i * .12, .14 + .012 * j, scan: true),
        ],
      ],
    ];
    final table = const RosterGridImportParser().detect(rows).candidates.single;
    expect(table.rows.map((row) => row.label), [
      for (var i = 0; i < 4; i++) 'Sample Worker$i',
    ]);
    for (final (i, row) in table.rows.indexed) {
      expect(row.labelNeedsReview, isTrue);
      for (final cell in row.cells) {
        expect(cell.observations, hasLength(2));
        expect(cell.observations.map((t) => t.text), contains('R$i'));
        expect(cell.resolvedReading, isNull);
      }
    }
  });

  test('side legend strips require complete headings and no other text', () {
    expect(isRosterLegendStrip('SHI FT LEGEND WORK CODE LEGEND'), isTrue);
    expect(isRosterLegendStrip('SEE SHIFT LEGEND BELOW'), isFalse);
    expect(isRosterLegendStrip('SHIFT LEGEND 17'), isFalse);
    expect(isRosterLegendStrip('SHIFT LEGEND SHIFT'), isFalse);
    expect(isRosterLegendStrip(''), isFalse);
  });

  for (final heading in [
    'SHIFT LEGEND',
    'SHIFT DEFINITIONS',
    'WORK CODE LEGEND',
    'SHIET LEGEND',
    'SHIFT LEGEND | SHIFT DEFINITIONS',
  ]) {
    test('a side legend cannot split one staff name across two rows ($heading)', () {
      final tokens = _gridWithMissedHeaders({})
        ..removeWhere((word) => word.text.startsWith('Synthetic Staff'));
      tokens.addAll([
        OcrTextToken(
          text: 'Jordan Sample',
          left: .01,
          right: .11,
          top: .18,
          bottom: .195,
        ),
        OcrTextToken(
          text: heading.split(' ').first,
          left: .65,
          right: .71,
          top: .08,
          bottom: .095,
        ),
        OcrTextToken(
          text: heading.split(' | ').first.split(' ').skip(1).join(' '),
          left: .73,
          right: .8,
          top: .08,
          bottom: .095,
        ),
        if (heading.contains(' | '))
          OcrTextToken(
            text: heading.split(' | ').last,
            left: .82,
            right: .98,
            top: .08,
            bottom: .095,
          ),
        OcrTextToken(text: 'DA', left: .65, right: .69, top: .129, bottom: .144),
        OcrTextToken(text: 'Alex', left: .01, right: .04, top: .14, bottom: .155),
        OcrTextToken(
          text: 'Example',
          left: .05,
          right: .11,
          top: .14,
          bottom: .159,
        ),
      ]);
      final table = const RosterGridImportParser()
          .detect(tokens)
          .candidates
          .single;
      expect(table.rows.map((row) => row.label), [
        'Alex Example',
        'Jordan Sample',
      ]);
    });
  }

  test('mapped visual fills resolve only through explicit legend evidence', () {
    const fill = OcrVisualRegion(
      id: 'synthetic-page-0-fill-1',
      page: 0,
      left: .155,
      top: .195,
      right: .245,
      bottom: .225,
      argb: 0xFF000000,
      confidence: .98,
      source: 'renderedPdfPixels',
    );
    const tokens = [
      OcrTextToken(text: 'Mon', left: .17, top: .10, right: .23, bottom: .12),
      OcrTextToken(text: 'Tue', left: .29, top: .10, right: .35, bottom: .12),
      OcrTextToken(text: 'Wed', left: .41, top: .10, right: .48, bottom: .12),
      OcrTextToken(text: '16th', left: .17, top: .13, right: .23, bottom: .15),
      OcrTextToken(text: '17th', left: .29, top: .13, right: .35, bottom: .15),
      OcrTextToken(text: '18th', left: .41, top: .13, right: .48, bottom: .15),
      OcrTextToken(
        text: 'Person One',
        left: .02,
        top: .20,
        right: .13,
        bottom: .22,
        visualRegions: [fill],
      ),
      OcrTextToken(text: 'A1', left: .18, top: .20, right: .22, bottom: .22),
      OcrTextToken(text: 'OFF', left: .30, top: .20, right: .34, bottom: .22),
      OcrTextToken(text: 'VS', left: .42, top: .20, right: .46, bottom: .22),
    ];

    final detection = RosterGridImportParser(
      visualLegendMappings: const {0xFF000000: 'Contract break'},
    ).detect(tokens);

    expect(detection.candidates, hasLength(1));
    final cell = detection.candidates.single.rows.first.cells.first;
    expect(cell.visualFills, hasLength(1));
    expect(cell.visualMeaning, 'Contract break');
    expect(cell.requiresVisualReview, isFalse);
  });

  test('unmapped visual fills remain explicit and unresolved', () {
    const fill = OcrVisualRegion(
      id: 'synthetic-page-0-fill-2',
      page: 0,
      left: .155,
      top: .195,
      right: .245,
      bottom: .225,
      argb: 0xFF00AA44,
      confidence: .98,
      source: 'renderedImagePixels',
    );
    final tokens = [
      ..._sampleGrid().take(6),
      _sampleGrid()[6].copyWith(visualRegions: const [fill]),
      ..._sampleGrid().skip(7),
    ];

    final detection = const RosterGridImportParser().detect(tokens);

    expect(detection.candidates, hasLength(1));
    final cell = detection.candidates.single.rows.first.cells.first;
    expect(cell.visualFills, hasLength(1));
    expect(cell.visualMeaning, isNull);
    expect(cell.requiresVisualReview, isTrue);
    expect(cell.resolvedReading, isNull);
  });

  test('a small color variance resolves to one explicit legend meaning', () {
    final cell = _firstCellWithVisualLegend(
      fillArgb: 0xFF00A500,
      mappings: const {0xFF00A600: 'Training'},
    );

    expect(cell.visualMeaning, 'Training');
    expect(cell.requiresVisualReview, isFalse);
  });

  test('a clearly different color does not match a legend meaning', () {
    final cell = _firstCellWithVisualLegend(
      fillArgb: 0xFF00A500,
      mappings: const {0xFF00B600: 'Training'},
    );

    expect(cell.visualMeaning, isNull);
    expect(cell.requiresVisualReview, isTrue);
  });

  test('nearby legend colors with different meanings remain unresolved', () {
    final cell = _firstCellWithVisualLegend(
      fillArgb: 0xFF00A500,
      mappings: const {0xFF00A600: 'Training', 0xFF00A400: 'Contract break'},
    );

    expect(cell.visualMeaning, isNull);
    expect(cell.requiresVisualReview, isTrue);
  });

  for (final separator in ['=', '==']) {
    test('parses an explicit legend relationship with "$separator"', () {
      final cell = _firstCellWithLegendSeparator(separator);

      expect(cell.visualMeaning, 'Training');
      expect(cell.requiresVisualReview, isFalse);
    });
  }

  test('maps a fill only when a same-document key names it explicitly', () {
    const blackCell = OcrVisualRegion(
      id: 'synthetic-black-cell',
      page: 0,
      left: .16,
      top: .20,
      right: .25,
      bottom: .24,
      argb: 0xFF000000,
      confidence: .99,
      source: 'synthetic-test',
    );
    const blackKeySwatch = OcrVisualRegion(
      id: 'synthetic-black-key-swatch',
      page: 0,
      left: .05,
      top: .50,
      right: .09,
      bottom: .54,
      argb: 0xFF000000,
      confidence: .99,
      source: 'synthetic-test',
    );
    final tokens = [
      OcrTextToken(text: '1', left: .19, top: .10, right: .21, bottom: .12),
      OcrTextToken(text: '2', left: .29, top: .10, right: .31, bottom: .12),
      OcrTextToken(text: '3', left: .39, top: .10, right: .41, bottom: .12),
      OcrTextToken(
        text: 'Synthetic Worker',
        left: .01,
        top: .20,
        right: .14,
        bottom: .24,
      ),
      OcrTextToken(text: 'A1', left: .285, top: .20, right: .315, bottom: .24),
      OcrTextToken(text: 'A1', left: .385, top: .20, right: .415, bottom: .24),
      OcrTextToken(
        text: 'COLOR KEY',
        left: .05,
        top: .45,
        right: .20,
        bottom: .48,
      ),
      OcrTextToken(
        text: 'Black-filled cell = contract break (no schedule item)',
        left: .10,
        top: .50,
        right: .70,
        bottom: .54,
        visualRegions: [blackCell, blackKeySwatch],
      ),
    ];

    final detection = const RosterGridImportParser().detect(tokens);

    expect(detection.candidates, hasLength(1));
    final cell = detection.candidates.single.rows.first.cells.first;
    expect(cell.text, isEmpty);
    expect(cell.visualMeaning, 'contract break (no schedule item)');
    expect(cell.requiresVisualReview, isFalse);
  });

  const parser = RosterGridImportParser();

  test(
    'keeps vertically offset cell readings on their physical staff rows',
    () {
      const names = [
        'Alex Example',
        'Jamie Sample',
        'Morgan Taylor',
        'Riley Jordan',
      ];
      const codes = [
        ['A1', 'PM', 'OFF'],
        ['AM', 'VA', 'A1'],
        ['FS', 'OFF', 'PM'],
        ['VA', 'A1', 'AM'],
      ];
      const centers = [.22, .46, .70];
      final tokens = <OcrTextToken>[
        for (var index = 0; index < centers.length; index++)
          OcrTextToken(
            text: 'Nov ${23 + index}',
            left: centers[index] - .04,
            top: .08,
            right: centers[index] + .04,
            bottom: .10,
          ),
        for (var row = 0; row < names.length; row++) ...[
          OcrTextToken(
            text: names[row],
            left: .01,
            top: .20 + row * .10,
            right: .09,
            bottom: .22 + row * .10,
          ),
          for (var column = 0; column < centers.length; column++)
            OcrTextToken(
              text: codes[row][column],
              left: centers[column] - .02,
              top: .225 + row * .10,
              right: centers[column] + .02,
              bottom: .245 + row * .10,
            ),
        ],
      ];

      final detection = parser.detect(tokens);

      expect(detection.candidates, hasLength(1));
      final rows = detection.candidates.single.rows;
      expect(rows, hasLength(4));
      for (var index = 0; index < names.length; index++) {
        expect(rows[index].label, names[index]);
        expect(rows[index].cells.map((cell) => cell.text), codes[index]);
      }
    },
  );

  test('does not treat a roster footer caption as a staff row', () {
    const centers = [.22, .46, .70];
    final tokens = <OcrTextToken>[
      for (var index = 0; index < centers.length; index++)
        OcrTextToken(
          text: 'Nov ${23 + index}',
          left: centers[index] - .04,
          top: .08,
          right: centers[index] + .04,
          bottom: .10,
        ),
      for (final (row, name, codes) in [
        (0, 'Alex Example', ['A1', 'PM', 'OFF']),
        (1, 'Jamie Sample', ['AM', 'VA', 'A1']),
      ]) ...[
        OcrTextToken(
          text: name,
          left: .01,
          top: .20 + row * .10,
          right: .09,
          bottom: .22 + row * .10,
        ),
        for (var column = 0; column < centers.length; column++)
          OcrTextToken(
            text: codes[column],
            left: centers[column] - .02,
            top: .225 + row * .10,
            right: centers[column] + .02,
            bottom: .245 + row * .10,
          ),
      ],
      const OcrTextToken(
        text: 'Four staff rows',
        left: .01,
        top: .60,
        right: .09,
        bottom: .62,
      ),
      const OcrTextToken(
        text: 'fifteen',
        left: .20,
        top: .60,
        right: .24,
        bottom: .62,
      ),
      const OcrTextToken(
        text: 'date columns',
        left: .43,
        top: .60,
        right: .49,
        bottom: .62,
      ),
      const OcrTextToken(
        text: 'one code per scheduled day',
        left: .67,
        top: .60,
        right: .76,
        bottom: .62,
      ),
    ];

    final detection = parser.detect(tokens);

    expect(detection.candidates, hasLength(1));
    expect(detection.candidates.single.rows.map((row) => row.label), [
      'Alex Example',
      'Jamie Sample',
    ]);
    expect(
      detection.candidates.single.unmatchedTextRows,
      contains(startsWith('Four staff rows')),
    );
  });

  test('finds coworkers only for the same unambiguous code and date cell', () {
    const table = RosterGridCandidate(
      page: 0,
      headerTop: .1,
      columns: [RosterGridColumn(dayNumber: 18)],
      rows: [
        RosterGridRow(
          label: 'Selected person',
          cells: [RosterGridCell(text: 'A1', isAmbiguous: false)],
        ),
        RosterGridRow(
          label: 'Coworker One',
          cells: [RosterGridCell(text: 'A1', isAmbiguous: false)],
        ),
        RosterGridRow(
          label: ' coworker   one ',
          cells: [RosterGridCell(text: 'A1', isAmbiguous: false)],
        ),
        RosterGridRow(
          label: 'Other shift',
          cells: [RosterGridCell(text: 'VS', isAmbiguous: false)],
        ),
        RosterGridRow(
          label: 'Off today',
          cells: [RosterGridCell(text: 'OFF', isAmbiguous: false)],
        ),
        RosterGridRow(
          label: 'Unclear cell',
          cells: [RosterGridCell(text: 'A1', isAmbiguous: true)],
        ),
        RosterGridRow(
          label: 'Unconfirmed visual cell',
          cells: [
            RosterGridCell(
              text: 'A1',
              isAmbiguous: false,
              requiresVisualReview: true,
            ),
          ],
        ),
      ],
    );

    expect(
      parser.coworkersForCell(
        table,
        selectedRow: 0,
        columnIndex: 0,
        code: ' a1 ',
      ),
      ['Coworker One'],
    );
    expect(
      parser.coworkersForCell(
        table,
        selectedRow: 0,
        columnIndex: 0,
        code: 'A1',
        legends: const [],
      ),
      ['Coworker One'],
    );
  });

  test('defaults to coworkers with the same roster code', () {
    const table = RosterGridCandidate(
      page: 0,
      headerTop: .1,
      columns: [RosterGridColumn(dayNumber: 18)],
      rows: [
        RosterGridRow(
          label: 'Selected person',
          cells: [RosterGridCell(text: 'A1', isAmbiguous: false)],
        ),
        RosterGridRow(
          label: 'Same code coworker',
          cells: [RosterGridCell(text: 'A1', isAmbiguous: false)],
        ),
        RosterGridRow(
          label: 'Overlapping coworker',
          cells: [RosterGridCell(text: 'B1', isAmbiguous: false)],
        ),
        RosterGridRow(
          label: 'Later coworker',
          cells: [RosterGridCell(text: 'C1', isAmbiguous: false)],
        ),
        RosterGridRow(
          label: 'Unknown code',
          cells: [RosterGridCell(text: 'Z9', isAmbiguous: false)],
        ),
      ],
    );
    const legends = [
      WorkCodeLegend(
        id: 'a1',
        code: 'A1',
        timeWindows: [WorkCodeTimeWindow(startMinute: 360, endMinute: 540)],
      ),
      WorkCodeLegend(
        id: 'b1',
        code: 'B1',
        timeWindows: [WorkCodeTimeWindow(startMinute: 510, endMinute: 720)],
      ),
      WorkCodeLegend(
        id: 'c1',
        code: 'C1',
        timeWindows: [WorkCodeTimeWindow(startMinute: 600, endMinute: 720)],
      ),
    ];

    expect(
      parser.coworkersForCell(
        table,
        selectedRow: 0,
        columnIndex: 0,
        code: 'A1',
        legends: legends,
      ),
      ['Same code coworker'],
    );
  });

  test(
    'a confirmed corrected code can match coworkers in its source column',
    () {
      const table = RosterGridCandidate(
        page: 1,
        headerTop: .1,
        columns: [RosterGridColumn(dayNumber: 16, month: 1, year: 2027)],
        rows: [
          RosterGridRow(
            label: 'Alex Example',
            cells: [RosterGridCell(text: 'ZZ', isAmbiguous: false)],
          ),
          RosterGridRow(
            label: 'Jordan Sample',
            cells: [RosterGridCell(text: 'DA', isAmbiguous: false)],
          ),
        ],
      );
      expect(
        parser.coworkersForCell(
          table,
          selectedRow: 0,
          columnIndex: 0,
          code: 'DA',
        ),
        isEmpty,
      );
      expect(
        parser.coworkersForCell(
          table,
          selectedRow: 0,
          columnIndex: 0,
          code: 'DA',
          selectedCodeConfirmed: true,
        ),
        ['Jordan Sample'],
      );
    },
  );

  test('preserves all matrix sections alongside a detected roster grid', () {
    const matrix = [
      ['Employee', 'Nov 23 2026', 'Nov 24 2026', 'Nov 25 2026'],
      ['Selected person', 'A1', 'OFF', 'VC'],
      ['Synthetic coworker', 'A1', 'VC', 'A1'],
      ['Unclassified roster staff', '', '', ''],
      ['SHIFT LEGEND', '', '', ''],
      ['A1', '6:00 AM-9:00 AM / 12:00 PM-4:00 PM', 'Split shift', 'B6361'],
      ['Permanent Supervisors', '', '', ''],
      ['Synthetic Supervisor', '', '', ''],
      ['Acting Supervisors', '', '', ''],
      ['Synthetic Acting Supervisor', '', '', ''],
    ];

    final detection = parser.detectMatrix(matrix);

    expect(detection.candidates, hasLength(1));
    expect(detection.candidates.single.rows.map((row) => row.label), [
      'Selected person',
      'Synthetic coworker',
      'Unclassified roster staff',
    ], reason: 'Named blank roster rows stay visible for manual review.');
    expect(
      parser.coworkersForCell(
        detection.candidates.single,
        selectedRow: 0,
        columnIndex: 0,
        code: 'A1',
        date: CivilDate(2026, 11, 23),
      ),
      ['Synthetic coworker'],
    );
    expect(
      parser.coworkersForCell(
        detection.candidates.single,
        selectedRow: 0,
        columnIndex: 2,
        code: 'VC',
        date: CivilDate(2026, 11, 25),
      ),
      isEmpty,
      reason: 'Coworkers on another code are not linked to this date cell.',
    );
    expect(detection.sourceMatrix, matrix);
    expect(detection.sourceText, contains('SHIFT LEGEND'));
    expect(detection.sourceText, contains('Synthetic Acting Supervisor'));
    expect(
      detection.sourceTokens.map((token) => token.text),
      containsAll(['SHIFT LEGEND', 'A1', 'Permanent Supervisors']),
    );
    expect(
      const RosterLegendImportParser()
          .detect(detection.sourceTokens)
          .definitions
          .map((definition) => definition.code),
      contains('A1'),
    );
    expect(
      const SupervisorRosterParser()
          .parse(detection.sourceText)
          .map((entry) => (entry.name, entry.type))
          .toList(),
      [
        ('Synthetic Supervisor', SupervisorType.permanent),
        ('Synthetic Acting Supervisor', SupervisorType.acting),
      ],
    );
  });

  test('automatic matching excludes overlap alone and retains same code', () {
    const table = RosterGridCandidate(
      page: 0,
      headerTop: .1,
      columns: [RosterGridColumn(dayNumber: 18)],
      rows: [
        RosterGridRow(
          label: 'Selected person',
          cells: [RosterGridCell(text: 'A1', isAmbiguous: false)],
        ),
        RosterGridRow(
          label: 'Same code coworker',
          cells: [RosterGridCell(text: 'A1', isAmbiguous: false)],
        ),
        RosterGridRow(
          label: 'Overlapping coworker',
          cells: [RosterGridCell(text: 'B1', isAmbiguous: false)],
        ),
        RosterGridRow(
          label: 'Different time coworker',
          cells: [RosterGridCell(text: 'C1', isAmbiguous: false)],
        ),
      ],
    );
    const legends = [
      WorkCodeLegend(
        id: 'a1',
        code: 'A1',
        timeWindows: [WorkCodeTimeWindow(startMinute: 360, endMinute: 540)],
      ),
      WorkCodeLegend(
        id: 'b1',
        code: 'B1',
        timeWindows: [WorkCodeTimeWindow(startMinute: 510, endMinute: 720)],
      ),
      WorkCodeLegend(
        id: 'c1',
        code: 'C1',
        timeWindows: [WorkCodeTimeWindow(startMinute: 780, endMinute: 960)],
      ),
    ];

    expect(
      parser.sharedAssignmentsForCell(
        table,
        selectedRow: 0,
        columnIndex: 0,
        code: 'A1',
        date: const CivilDate(2026, 12, 18),
        legends: legends,
        employer: '',
        zone: 'UTC',
        automatic: true,
      ).directNames('A1'),
      ['Same code coworker'],
    );
  });

  test('automatic matching excludes expired overlap-only definitions', () {
    const table = RosterGridCandidate(
      page: 0,
      headerTop: .1,
      columns: [RosterGridColumn(dayNumber: 16)],
      rows: [
        RosterGridRow(
          label: 'Selected person',
          cells: [RosterGridCell(text: 'DA', isAmbiguous: false)],
        ),
        RosterGridRow(
          label: 'Earlier-time coworker',
          cells: [RosterGridCell(text: 'B1', isAmbiguous: false)],
        ),
      ],
    );
    const legends = [
      WorkCodeLegend(
        id: 'da-prior',
        code: 'DA',
        effectiveStartDate: CivilDate(2026, 12, 1),
        effectiveEndDate: CivilDate(2026, 12, 15),
        timeWindows: [WorkCodeTimeWindow(startMinute: 540, endMinute: 1020)],
      ),
      WorkCodeLegend(
        id: 'b1-prior',
        code: 'B1',
        effectiveStartDate: CivilDate(2026, 12, 1),
        effectiveEndDate: CivilDate(2026, 12, 15),
        timeWindows: [WorkCodeTimeWindow(startMinute: 600, endMinute: 900)],
      ),
    ];
    expect(
      parser.sharedAssignmentsForCell(
        table,
        selectedRow: 0,
        columnIndex: 0,
        code: 'DA',
        date: const CivilDate(2026, 12, 16),
        legends: legends,
        employer: '',
        zone: 'UTC',
        automatic: true,
      ).links,
      isEmpty,
    );
  });

  test('automatic matching excludes overlap alone on overnight shifts', () {
    const table = RosterGridCandidate(
      page: 0,
      headerTop: .1,
      columns: [RosterGridColumn(dayNumber: 18)],
      rows: [
        RosterGridRow(
          label: 'Selected person',
          cells: [RosterGridCell(text: 'N1', isAmbiguous: false)],
        ),
        RosterGridRow(
          label: 'Earlier same-day shift',
          cells: [RosterGridCell(text: 'M1', isAmbiguous: false)],
        ),
        RosterGridRow(
          label: 'Overlapping night shift',
          cells: [RosterGridCell(text: 'N2', isAmbiguous: false)],
        ),
      ],
    );
    const legends = [
      WorkCodeLegend(
        id: 'n1',
        code: 'N1',
        timeWindows: [
          WorkCodeTimeWindow(
            startMinute: 1320,
            endMinute: 360,
            endDayOffset: 1,
          ),
        ],
      ),
      WorkCodeLegend(
        id: 'm1',
        code: 'M1',
        timeWindows: [WorkCodeTimeWindow(startMinute: 300, endMinute: 600)],
      ),
      WorkCodeLegend(
        id: 'n2',
        code: 'N2',
        timeWindows: [
          WorkCodeTimeWindow(
            startMinute: 1380,
            endMinute: 120,
            endDayOffset: 1,
          ),
        ],
      ),
    ];

    expect(
      parser.sharedAssignmentsForCell(
        table,
        selectedRow: 0,
        columnIndex: 0,
        code: 'N1',
        date: const CivilDate(2026, 12, 18),
        legends: legends,
        employer: '',
        zone: 'UTC',
        automatic: true,
      ).links,
      isEmpty,
    );
  });

  test('uses the code definition effective on the roster occurrence date', () {
    const table = RosterGridCandidate(
      page: 0,
      headerTop: .1,
      columns: [RosterGridColumn(dayNumber: 20)],
      rows: [
        RosterGridRow(
          label: 'Selected person',
          cells: [RosterGridCell(text: 'A1', isAmbiguous: false)],
        ),
        RosterGridRow(
          label: 'Coworker on matching winter interval',
          cells: [RosterGridCell(text: 'B1', isAmbiguous: false)],
        ),
      ],
    );
    const legends = [
      WorkCodeLegend(
        id: 'a1-old',
        code: 'A1',
        effectiveStartDate: CivilDate(2026, 11, 1),
        effectiveEndDate: CivilDate(2026, 11, 15),
        startMinute: 360,
        endMinute: 540,
      ),
      WorkCodeLegend(
        id: 'a1-current',
        code: 'A1',
        effectiveStartDate: CivilDate(2026, 11, 16),
        effectiveEndDate: CivilDate(2026, 11, 30),
        startMinute: 720,
        endMinute: 960,
      ),
      WorkCodeLegend(
        id: 'b1-old',
        code: 'B1',
        effectiveStartDate: CivilDate(2026, 11, 1),
        effectiveEndDate: CivilDate(2026, 11, 15),
        startMinute: 720,
        endMinute: 960,
      ),
      WorkCodeLegend(
        id: 'b1-current',
        code: 'B1',
        effectiveStartDate: CivilDate(2026, 11, 16),
        effectiveEndDate: CivilDate(2026, 11, 30),
        startMinute: 720,
        endMinute: 960,
      ),
    ];

    expect(
      parser.coworkersForCell(
        table,
        selectedRow: 0,
        columnIndex: 0,
        code: 'A1',
        date: const CivilDate(2026, 11, 20),
        legends: legends,
      ),
      isEmpty,
    );
    expect(
      parser.coworkersForCell(
        table,
        selectedRow: 0,
        columnIndex: 0,
        code: 'A1',
        date: const CivilDate(2026, 11, 10),
        legends: legends,
      ),
      isEmpty,
    );
  });

  test('detects weekday and numbered date columns in a roster grid', () {
    final result = parser.detect(_sampleGrid());

    expect(result.candidates, hasLength(1));
    final table = result.candidates.single;
    expect(table.columns.map((column) => column.dayNumber), [16, 17, 18]);
    expect(table.columns.map((column) => column.weekday), [
      DateTime.monday,
      DateTime.tuesday,
      DateTime.wednesday,
    ]);
    expect(table.rows.map((row) => row.label), ['Person One', 'Person Two']);
    expect(table.rows.first.cells.map((cell) => cell.text), [
      'A1',
      'OFF',
      'VS',
    ]);
  });

  test('collapses identical overlapping observations in a roster cell', () {
    final result = parser.detect([
      ..._sampleGrid(),
      const OcrTextToken(
        text: 'A1',
        left: .18,
        top: .20,
        right: .22,
        bottom: .22,
      ),
    ]);

    final cell = result.candidates.single.rows.first.cells.first;
    expect(cell.text, 'A1');
    expect(cell.isAmbiguous, isFalse);
  });

  test('keeps conflicting overlapping roster observations for review', () {
    final result = parser.detect([
      ..._sampleGrid(),
      const OcrTextToken(
        text: 'A',
        left: .18,
        top: .20,
        right: .205,
        bottom: .22,
      ),
    ]);

    final cell = result.candidates.single.rows.first.cells.first;
    expect(cell.isAmbiguous, isTrue);
    expect(cell.text, contains('A1'));
    expect(cell.text, contains('A'));
  });

  test('keeps source observations attached to parsed roster cells', () {
    const centers = [.15, .18, .21, .24];
    final tokens = <OcrTextToken>[
      for (var index = 0; index < centers.length; index++)
        OcrTextToken(
          text: '${index + 1}',
          left: centers[index] - .005,
          top: .08,
          right: centers[index] + .005,
          bottom: .095,
        ),
      const OcrTextToken(
        text: 'Synthetic Person',
        left: .01,
        top: .14,
        right: .11,
        bottom: .155,
        source: RecognitionSource.pdfText,
      ),
      OcrTextToken(
        text: 'PM',
        left: centers[0] - .005,
        top: .14,
        right: centers[0] + .005,
        bottom: .155,
        source: RecognitionSource.pdfText,
      ),
      OcrTextToken(
        text: 'PM',
        left: centers[0] - .005,
        top: .14,
        right: centers[0] + .005,
        bottom: .155,
        source: RecognitionSource.fullPageOcr,
      ),
      for (var index = 1; index < centers.length; index++)
        OcrTextToken(
          text: 'D${index + 1}',
          left: centers[index] - .005,
          top: .14,
          right: centers[index] + .005,
          bottom: .155,
        ),
    ];

    final row = parser.detect(tokens).candidates.single.rows.single;

    expect(row.nameObservations.single.source, RecognitionSource.pdfText);
    expect(row.cells.first.observations.map((token) => token.source), [
      RecognitionSource.pdfText,
      RecognitionSource.fullPageOcr,
    ]);
  });

  test('detects date-across-columns CSV and spreadsheet matrices', () {
    final result = parser.detectMatrix(const [
      ['Employee', 'Nov 23 2026', 'Nov 24 2026', 'Nov 25 2026'],
      ['Synthetic owner', 'A1', 'OFF', 'VC'],
      ['Synthetic coworker', 'A1', 'B1', 'OFF'],
    ]);

    expect(result.candidates, hasLength(1));
    final grid = result.candidates.single;
    expect(grid.columns.map((column) => column.dayNumber), [23, 24, 25]);
    expect(grid.columns.every((column) => column.month == 11), isTrue);
    expect(grid.columns.every((column) => column.year == 2026), isTrue);
    expect(grid.rows.map((row) => row.label), [
      'Synthetic owner',
      'Synthetic coworker',
    ]);
    expect(grid.rows.first.cells.map((cell) => cell.text), ['A1', 'OFF', 'VC']);
    expect(grid.rows.last.cells.map((cell) => cell.text), ['A1', 'B1', 'OFF']);
  });

  test('detects two-date structured matrices in date-down form', () {
    const matrix = [
      ['Date', 'Synthetic owner', 'Synthetic coworker'],
      ['Dec 20 2026', 'Y8', 'Y8'],
      ['Dec 21 2026', 'OFF', 'OFF'],
    ];

    final result = parser.detectMatrix(matrix);

    expect(result.candidates, hasLength(1));
    expect(result.candidates.single.columns.map((column) => column.dayNumber), [
      20,
      21,
    ]);
    expect(result.candidates.single.rows, hasLength(2));
    expect(result.sourceMatrix, matrix);
  });

  test(
    'detects date-down matrices without changing their source structure',
    () {
      const matrix = [
        ['Date', 'Synthetic owner', 'Synthetic coworker'],
        ['Nov 23 2026', 'A1', 'A1'],
        ['Nov 24 2026', 'OFF', 'B1'],
        ['Nov 25 2026', 'VC', 'OFF'],
      ];

      final result = parser.detectMatrix(matrix);

      expect(result.candidates, hasLength(1));
      final grid = result.candidates.single;
      expect(grid.columns.map((column) => column.dayNumber), [23, 24, 25]);
      expect(grid.columns.every((column) => column.month == 11), isTrue);
      expect(grid.columns.every((column) => column.year == 2026), isTrue);
      expect(grid.rows.map((row) => row.label), [
        'Synthetic owner',
        'Synthetic coworker',
      ]);
      expect(grid.rows.first.cells.map((cell) => cell.text), [
        'A1',
        'OFF',
        'VC',
      ]);
      expect(grid.rows.last.cells.map((cell) => cell.text), [
        'A1',
        'B1',
        'OFF',
      ]);
      expect(result.sourceMatrix, matrix);
      expect(result.sourceText, matrix.map((row) => row.join('\t')).join('\n'));
    },
  );

  test('keeps final date cells when roster columns are unevenly spaced', () {
    const tokens = [
      OcrTextToken(
        text: 'Mon 16',
        left: .22,
        top: .10,
        right: .28,
        bottom: .12,
      ),
      OcrTextToken(
        text: 'Tue 17',
        left: .29,
        top: .10,
        right: .35,
        bottom: .12,
      ),
      OcrTextToken(
        text: 'Wed 18',
        left: .36,
        top: .10,
        right: .42,
        bottom: .12,
      ),
      OcrTextToken(
        text: 'Thu 19',
        left: .47,
        top: .10,
        right: .53,
        bottom: .12,
      ),
      OcrTextToken(
        text: 'Person One',
        left: .02,
        top: .20,
        right: .13,
        bottom: .22,
      ),
      OcrTextToken(text: 'A1', left: .24, top: .20, right: .26, bottom: .22),
      OcrTextToken(text: 'OFF', left: .31, top: .20, right: .34, bottom: .22),
      OcrTextToken(text: 'VS', left: .38, top: .20, right: .40, bottom: .22),
      OcrTextToken(text: 'LO1', left: .53, top: .20, right: .55, bottom: .22),
    ];

    final table = parser.detect(tokens).candidates.single;

    expect(table.columns.map((column) => column.dayNumber), [16, 17, 18, 19]);
    expect(table.rows.single.label, 'Person One');
    expect(table.rows.single.cells.map((cell) => cell.text), [
      'A1',
      'OFF',
      'VS',
      'LO1',
    ]);
  });

  test('detects weekdays merged into numbered date header tokens', () {
    const tokens = [
      OcrTextToken(
        text: 'Mon 16',
        left: .17,
        top: .10,
        right: .23,
        bottom: .12,
      ),
      OcrTextToken(
        text: 'Tue 17',
        left: .29,
        top: .10,
        right: .35,
        bottom: .12,
      ),
      OcrTextToken(
        text: 'Wed 18',
        left: .41,
        top: .10,
        right: .48,
        bottom: .12,
      ),
      OcrTextToken(
        text: 'Person One',
        left: .02,
        top: .20,
        right: .13,
        bottom: .22,
      ),
      OcrTextToken(text: 'A1', left: .18, top: .20, right: .22, bottom: .22),
      OcrTextToken(text: 'OFF', left: .30, top: .20, right: .34, bottom: .22),
      OcrTextToken(text: 'VS', left: .42, top: .20, right: .46, bottom: .22),
    ];

    final detection = parser.detect(tokens);

    expect(detection.candidates, hasLength(1));
    final table = detection.candidates.single;
    expect(table.columns.map((column) => column.dayNumber), [16, 17, 18]);
    expect(table.columns.map((column) => column.weekday), [
      DateTime.monday,
      DateTime.tuesday,
      DateTime.wednesday,
    ]);
    expect(parser.mapDates(table, DateTime(2026, 11, 16)), [
      DateTime(2026, 11, 16),
      DateTime(2026, 11, 17),
      DateTime(2026, 11, 18),
    ]);
  });

  test('applies a separate month and year header to numbered date columns', () {
    const tokens = [
      OcrTextToken(
        text: 'November',
        left: .25,
        top: .06,
        right: .38,
        bottom: .08,
      ),
      OcrTextToken(text: '2026', left: .39, top: .06, right: .44, bottom: .08),
      OcrTextToken(text: '16', left: .17, top: .10, right: .23, bottom: .12),
      OcrTextToken(text: '17', left: .29, top: .10, right: .35, bottom: .12),
      OcrTextToken(text: '18', left: .41, top: .10, right: .48, bottom: .12),
      OcrTextToken(
        text: 'Person One',
        left: .02,
        top: .20,
        right: .13,
        bottom: .22,
      ),
      OcrTextToken(text: 'A1', left: .18, top: .20, right: .22, bottom: .22),
      OcrTextToken(text: 'OFF', left: .30, top: .20, right: .34, bottom: .22),
      OcrTextToken(text: 'VS', left: .42, top: .20, right: .46, bottom: .22),
    ];

    final table = parser.detect(tokens).candidates.single;

    expect(table.columns.map((column) => column.month), [11, null, null]);
    expect(table.columns.map((column) => column.year), [2026, null, null]);
    expect(parser.mapDates(table, DateTime(2026, 11, 16)), [
      DateTime(2026, 11, 16),
      DateTime(2026, 11, 17),
      DateTime(2026, 11, 18),
    ]);
  });

  test('detects month-name date headers split across OCR word tokens', () {
    const tokens = [
      OcrTextToken(text: 'Nov', left: .15, top: .10, right: .19, bottom: .12),
      OcrTextToken(text: '16', left: .20, top: .10, right: .23, bottom: .12),
      OcrTextToken(text: 'Nov', left: .27, top: .10, right: .31, bottom: .12),
      OcrTextToken(text: '17', left: .32, top: .10, right: .35, bottom: .12),
      OcrTextToken(text: 'Nov', left: .39, top: .10, right: .43, bottom: .12),
      OcrTextToken(text: '18', left: .44, top: .10, right: .48, bottom: .12),
      OcrTextToken(
        text: 'Person One',
        left: .02,
        top: .20,
        right: .13,
        bottom: .22,
      ),
      OcrTextToken(text: 'A1', left: .18, top: .20, right: .22, bottom: .22),
      OcrTextToken(text: 'OFF', left: .30, top: .20, right: .34, bottom: .22),
      OcrTextToken(text: 'VS', left: .42, top: .20, right: .46, bottom: .22),
    ];

    final table = parser.detect(tokens).candidates.single;

    expect(table.columns.map((column) => column.month), [11, 11, 11]);
    expect(table.columns.map((column) => column.dayNumber), [16, 17, 18]);
    expect(parser.mapDates(table, DateTime(2026, 11, 16)), [
      DateTime(2026, 11, 16),
      DateTime(2026, 11, 17),
      DateTime(2026, 11, 18),
    ]);
  });

  test('does not treat the month and day prefix as a second date when year is a separate token', () {
    const tokens = [
      OcrTextToken(
        text: 'Employee',
        left: .08,
        top: .10,
        right: .18,
        bottom: .12,
      ),
      OcrTextToken(text: 'Dec', left: .45, top: .10, right: .48, bottom: .12),
      OcrTextToken(text: '1', left: .49, top: .10, right: .50, bottom: .12),
      OcrTextToken(text: '2026', left: .51, top: .10, right: .54, bottom: .12),
      OcrTextToken(text: 'Dec', left: .69, top: .10, right: .72, bottom: .12),
      OcrTextToken(text: '2', left: .73, top: .10, right: .74, bottom: .12),
      OcrTextToken(text: '2026', left: .75, top: .10, right: .78, bottom: .12),
      OcrTextToken(
        text: 'Avery West',
        left: .08,
        top: .20,
        right: .18,
        bottom: .22,
      ),
      OcrTextToken(text: 'AM', left: .45, top: .20, right: .48, bottom: .22),
      OcrTextToken(text: 'PM', left: .69, top: .20, right: .72, bottom: .22),
      OcrTextToken(
        text: 'Taylor Quinn',
        left: .08,
        top: .30,
        right: .18,
        bottom: .32,
      ),
      OcrTextToken(text: 'X', left: .45, top: .30, right: .48, bottom: .32),
      OcrTextToken(text: 'D1', left: .69, top: .30, right: .72, bottom: .32),
    ];

    final detection = parser.detectManualRecovery(tokens);

    expect(detection.candidates, hasLength(1));
    expect(detection.candidates.single.columns, hasLength(2));
    expect(
      detection.candidates.single.columns.map((column) => column.dayNumber),
      [1, 2],
    );
    expect(detection.candidates.single.columns.map((column) => column.year), [
      2026,
      2026,
    ]);
    expect(detection.candidates.single.rows.map((row) => row.label), [
      'Avery West',
      'Taylor Quinn',
    ]);
  });

  test('maps month-name date headers that include an explicit year', () {
    const tokens = [
      OcrTextToken(
        text: '16 November 2026',
        left: .17,
        top: .10,
        right: .23,
        bottom: .12,
      ),
      OcrTextToken(
        text: '17 November 2026',
        left: .29,
        top: .10,
        right: .35,
        bottom: .12,
      ),
      OcrTextToken(
        text: '18 November 2026',
        left: .41,
        top: .10,
        right: .48,
        bottom: .12,
      ),
      OcrTextToken(
        text: 'Person One',
        left: .02,
        top: .20,
        right: .13,
        bottom: .22,
      ),
      OcrTextToken(text: 'A1', left: .18, top: .20, right: .22, bottom: .22),
      OcrTextToken(text: 'OFF', left: .30, top: .20, right: .34, bottom: .22),
      OcrTextToken(text: 'VS', left: .42, top: .20, right: .46, bottom: .22),
    ];

    final table = parser.detect(tokens).candidates.single;

    expect(table.columns.map((column) => column.year), [2026, 2026, 2026]);
    expect(parser.mapDates(table, DateTime(2026, 11, 16)), [
      DateTime(2026, 11, 16),
      DateTime(2026, 11, 17),
      DateTime(2026, 11, 18),
    ]);
  });

  test('rejects an impossible day in a month-name date header', () {
    const tokens = [
      OcrTextToken(
        text: '30 February 2026',
        left: .17,
        top: .10,
        right: .23,
        bottom: .12,
      ),
      OcrTextToken(
        text: '2 March 2026',
        left: .29,
        top: .10,
        right: .35,
        bottom: .12,
      ),
      OcrTextToken(
        text: '3 March 2026',
        left: .41,
        top: .10,
        right: .48,
        bottom: .12,
      ),
      OcrTextToken(
        text: 'Person One',
        left: .02,
        top: .20,
        right: .13,
        bottom: .22,
      ),
      OcrTextToken(text: 'A1', left: .18, top: .20, right: .22, bottom: .22),
      OcrTextToken(text: 'OFF', left: .30, top: .20, right: .34, bottom: .22),
      OcrTextToken(text: 'VS', left: .42, top: .20, right: .46, bottom: .22),
    ];

    final table = parser.detect(tokens).candidates.single;

    expect(
      () => parser.mapDates(table, DateTime(2026, 2, 28)),
      throwsFormatException,
    );
  });

  test('requires manual confirmation to match an explicit header year', () {
    const tokens = [
      OcrTextToken(
        text: '16 November 2026',
        left: .17,
        top: .10,
        right: .23,
        bottom: .12,
      ),
      OcrTextToken(
        text: '17 November 2026',
        left: .29,
        top: .10,
        right: .35,
        bottom: .12,
      ),
      OcrTextToken(
        text: '18 November 2026',
        left: .41,
        top: .10,
        right: .48,
        bottom: .12,
      ),
      OcrTextToken(
        text: 'Person One',
        left: .02,
        top: .20,
        right: .13,
        bottom: .22,
      ),
      OcrTextToken(text: 'A1', left: .18, top: .20, right: .22, bottom: .22),
      OcrTextToken(text: 'OFF', left: .30, top: .20, right: .34, bottom: .22),
      OcrTextToken(text: 'VS', left: .42, top: .20, right: .46, bottom: .22),
    ];

    final table = parser.detect(tokens).candidates.single;

    expect(
      () => parser.mapDates(table, DateTime(2025, 11, 16)),
      throwsFormatException,
    );
  });

  test('detects numbered dates merged before their weekday headers', () {
    const tokens = [
      OcrTextToken(
        text: '16 Mon',
        left: .17,
        top: .10,
        right: .23,
        bottom: .12,
      ),
      OcrTextToken(
        text: '17 Tue',
        left: .29,
        top: .10,
        right: .35,
        bottom: .12,
      ),
      OcrTextToken(
        text: '18 Wed',
        left: .41,
        top: .10,
        right: .48,
        bottom: .12,
      ),
      OcrTextToken(
        text: 'Person One',
        left: .02,
        top: .20,
        right: .13,
        bottom: .22,
      ),
      OcrTextToken(text: 'A1', left: .18, top: .20, right: .22, bottom: .22),
      OcrTextToken(text: 'OFF', left: .30, top: .20, right: .34, bottom: .22),
      OcrTextToken(text: 'VS', left: .42, top: .20, right: .46, bottom: .22),
    ];

    final detection = parser.detect(tokens);

    expect(detection.candidates, hasLength(1));
    expect(
      detection.candidates.single.columns.map((column) => column.weekday),
      [DateTime.monday, DateTime.tuesday, DateTime.wednesday],
    );
  });

  test('matches weekdays to their own columns in a dense roster header', () {
    const tokens = [
      OcrTextToken(text: 'Mon', left: .16, top: .10, right: .19, bottom: .12),
      OcrTextToken(text: 'Tue', left: .195, top: .10, right: .225, bottom: .12),
      OcrTextToken(text: 'Wed', left: .230, top: .10, right: .260, bottom: .12),
      OcrTextToken(text: 'Thu', left: .265, top: .10, right: .295, bottom: .12),
      OcrTextToken(text: '16', left: .16, top: .13, right: .19, bottom: .15),
      OcrTextToken(text: '17', left: .195, top: .13, right: .225, bottom: .15),
      OcrTextToken(text: '18', left: .230, top: .13, right: .260, bottom: .15),
      OcrTextToken(text: '19', left: .265, top: .13, right: .295, bottom: .15),
      OcrTextToken(
        text: 'Person One',
        left: .02,
        top: .21,
        right: .13,
        bottom: .23,
      ),
      OcrTextToken(text: 'A1', left: .16, top: .21, right: .19, bottom: .23),
      OcrTextToken(text: 'A2', left: .195, top: .21, right: .225, bottom: .23),
      OcrTextToken(text: 'VS', left: .230, top: .21, right: .260, bottom: .23),
      OcrTextToken(text: 'OFF', left: .265, top: .21, right: .295, bottom: .23),
    ];

    final table = parser.detect(tokens).candidates.single;

    expect(table.columns.map((column) => column.weekday), [
      DateTime.monday,
      DateTime.tuesday,
      DateTime.wednesday,
      DateTime.thursday,
    ]);
    expect(parser.mapDates(table, DateTime(2026, 11, 16)), [
      DateTime(2026, 11, 16),
      DateTime(2026, 11, 17),
      DateTime(2026, 11, 18),
      DateTime(2026, 11, 19),
    ]);
  });

  test(
    'detects full ISO date headers and maps their actual month and year',
    () {
      const tokens = [
        OcrTextToken(
          text: '2026-11-30',
          left: .16,
          top: .10,
          right: .24,
          bottom: .12,
        ),
        OcrTextToken(
          text: '2026-12-01',
          left: .41,
          top: .10,
          right: .49,
          bottom: .12,
        ),
        OcrTextToken(
          text: '2026-12-02',
          left: .66,
          top: .10,
          right: .74,
          bottom: .12,
        ),
        OcrTextToken(
          text: 'Person One',
          left: .02,
          top: .20,
          right: .13,
          bottom: .22,
        ),
        OcrTextToken(text: 'A1', left: .18, top: .20, right: .22, bottom: .22),
        OcrTextToken(text: 'VS', left: .44, top: .20, right: .48, bottom: .22),
        OcrTextToken(text: 'OFF', left: .70, top: .20, right: .74, bottom: .22),
      ];

      final table = parser.detect(tokens).candidates.single;

      expect(table.columns.map((column) => column.dayNumber), [30, 1, 2]);
      expect(parser.mapDates(table, DateTime(2026, 11, 30)), [
        DateTime(2026, 11, 30),
        DateTime(2026, 12, 1),
        DateTime(2026, 12, 2),
      ]);
    },
  );

  test('keeps vertically close staff rows separate using OCR text height', () {
    const tokens = [
      OcrTextToken(text: '16', left: .20, top: .10, right: .23, bottom: .11),
      OcrTextToken(text: '17', left: .30, top: .10, right: .33, bottom: .11),
      OcrTextToken(text: '18', left: .40, top: .10, right: .43, bottom: .11),
      OcrTextToken(
        text: 'Person One',
        left: .02,
        top: .20,
        right: .16,
        bottom: .208,
      ),
      OcrTextToken(text: 'A1', left: .20, top: .20, right: .23, bottom: .208),
      OcrTextToken(
        text: 'Person Two',
        left: .02,
        top: .211,
        right: .16,
        bottom: .219,
      ),
      OcrTextToken(text: 'VS', left: .30, top: .211, right: .33, bottom: .219),
    ];

    final table = parser.detect(tokens).candidates.single;

    expect(table.rows.map((row) => row.label), ['Person One', 'Person Two']);
    expect(table.rows.first.cells.first.text, 'A1');
    expect(table.rows.last.cells[1].text, 'VS');
  });

  test('preserves repeated name parts and flags them for review', () {
    final tokens = [
      ..._sampleGrid(),
      const OcrTextToken(
        text: 'Person',
        left: .02,
        top: .35,
        right: .05,
        bottom: .37,
      ),
      const OcrTextToken(
        text: 'Person',
        left: .022,
        top: .351,
        right: .052,
        bottom: .371,
      ),
      const OcrTextToken(
        text: 'Person',
        left: .055,
        top: .35,
        right: .085,
        bottom: .37,
      ),
      const OcrTextToken(
        text: 'Worker!',
        left: .09,
        top: .35,
        right: .12,
        bottom: .37,
      ),
      const OcrTextToken(
        text: r'$',
        left: .125,
        top: .35,
        right: .13,
        bottom: .37,
      ),
      const OcrTextToken(
        text: 'A1',
        left: .18,
        top: .35,
        right: .22,
        bottom: .37,
      ),
    ];

    final table = parser.detect(tokens).candidates.single;

    expect(table.rows.last.label, 'Person Person Worker');
    expect(table.rows.last.labelNeedsReview, isTrue);
    expect(table.rows.last.markers, ['!', r'$']);
  });

  test(
    'flags low-confidence OCR staff names for review without dropping row',
    () {
      final tokens = [
        ..._sampleGrid(),
        const OcrTextToken(
          text: 'Marrvin',
          left: .02,
          top: .35,
          right: .11,
          bottom: .37,
          source: RecognitionSource.fullPageOcr,
          confidence: .42,
        ),
        const OcrTextToken(
          text: 'A1',
          left: .18,
          top: .35,
          right: .22,
          bottom: .37,
        ),
      ];

      final table = parser.detect(tokens).candidates.single;

      expect(table.rows.last.label, 'Marrvin');
      expect(table.rows.last.labelNeedsReview, isTrue);
      expect(table.rows.last.cells.first.text, 'A1');
    },
  );

  test('retains non-Latin staff labels on the original review row', () {
    const name = '测试 员工';
    final table = parser
        .detect([
          ..._sampleGrid(),
          const OcrTextToken(
            text: name,
            left: .02,
            top: .35,
            right: .11,
            bottom: .37,
            source: RecognitionSource.fullPageOcr,
            confidence: .42,
          ),
          const OcrTextToken(
            text: 'Q7',
            left: .18,
            top: .35,
            right: .22,
            bottom: .37,
          ),
        ])
        .candidates
        .single;
    expect(table.rows.last.label, name);
    expect(table.rows.last.labelNeedsReview, isTrue);
    expect(table.rows.last.cells.first.text, 'Q7');
  });

  test('keeps OCR names with unavailable confidence for review', () {
    final tokens = [
      ..._sampleGrid(),
      const OcrTextToken(
        text: 'Marrvin',
        left: .02,
        top: .35,
        right: .11,
        bottom: .37,
        source: RecognitionSource.fullPageOcr,
      ),
      const OcrTextToken(
        text: 'A1',
        left: .18,
        top: .35,
        right: .22,
        bottom: .37,
      ),
    ];

    final table = parser.detect(tokens).candidates.single;

    expect(table.rows.last.label, 'Marrvin');
    expect(table.rows.last.labelNeedsReview, isTrue);
    expect(table.rows.last.cells.first.text, 'A1');
  });

  test('a PDF name with low-confidence OCR corroboration needs review', () {
    final tokens = [
      ..._sampleGrid(),
      const OcrTextToken(
        text: 'Marrvin',
        left: .02,
        top: .35,
        right: .11,
        bottom: .37,
        source: RecognitionSource.pdfText,
        corroboratingObservations: [
          RecognitionObservationEvidence(
            text: 'Marrvin',
            left: .021,
            top: .351,
            right: .111,
            bottom: .371,
            page: 0,
            source: RecognitionSource.regionOcr,
            observationId: 'synthetic-ocr-name',
            recognitionPassId: 'synthetic-region-pass',
            geometryOrigin: RecognitionGeometryOrigin.ocrElementBounds,
            confidence: .42,
          ),
        ],
      ),
      const OcrTextToken(
        text: 'A1',
        left: .18,
        top: .35,
        right: .22,
        bottom: .37,
      ),
    ];

    final table = parser.detect(tokens).candidates.single;

    expect(table.rows.last.label, 'Marrvin');
    expect(table.rows.last.labelNeedsReview, isTrue);
    expect(table.rows.last.cells.first.text, 'A1');
    expect(
      table.rows.last.nameObservations.single.source,
      RecognitionSource.pdfText,
    );
    expect(
      table
          .rows
          .last
          .nameObservations
          .single
          .corroboratingObservations
          .single
          .confidence,
      .42,
    );
  });

  test('a PDF name with unavailable OCR confidence needs review', () {
    final tokens = [
      ..._sampleGrid(),
      const OcrTextToken(
        text: 'Marrvin',
        left: .02,
        top: .35,
        right: .11,
        bottom: .37,
        source: RecognitionSource.pdfText,
        corroboratingObservations: [
          RecognitionObservationEvidence(
            text: 'Marrvin',
            left: .021,
            top: .351,
            right: .111,
            bottom: .371,
            page: 0,
            source: RecognitionSource.regionOcr,
            observationId: 'synthetic-ocr-name',
            recognitionPassId: 'synthetic-region-pass',
            geometryOrigin: RecognitionGeometryOrigin.ocrElementBounds,
          ),
        ],
      ),
      const OcrTextToken(
        text: 'A1',
        left: .18,
        top: .35,
        right: .22,
        bottom: .37,
      ),
    ];

    final table = parser.detect(tokens).candidates.single;

    expect(table.rows.last.label, 'Marrvin');
    expect(table.rows.last.labelNeedsReview, isTrue);
    expect(table.rows.last.cells.first.text, 'A1');
    expect(
      table.rows.last.nameObservations.single.hasUncertainOcrEvidence,
      isTrue,
    );
  });

  test('corroborating OCR evidence survives token JSON round trip', () {
    const token = OcrTextToken(
      text: 'Person Example',
      left: .02,
      top: .35,
      right: .12,
      bottom: .37,
      page: 0,
      source: RecognitionSource.pdfText,
      observationId: 'pdf-observation',
      corroboratingObservations: [
        RecognitionObservationEvidence(
          text: 'Person Example',
          left: .021,
          top: .351,
          right: .121,
          bottom: .371,
          page: 0,
          source: RecognitionSource.fullPageOcr,
          observationId: 'ocr-observation',
          recognitionPassId: 'ocr-pass',
          geometryOrigin: RecognitionGeometryOrigin.ocrElementBounds,
          confidence: .93,
        ),
      ],
    );

    final restored = OcrTextToken.fromJson(token.toJson());

    expect(restored.source, RecognitionSource.pdfText);
    expect(restored.confidence, isNull);
    expect(restored.observationId, 'pdf-observation');
    expect(
      restored.corroboratingObservations.single.source,
      RecognitionSource.fullPageOcr,
    );
    expect(
      restored.corroboratingObservations.single.observationId,
      'ocr-observation',
    );
    expect(restored.corroboratingObservations.single.confidence, .93);
  });

  test('malformed corroborating evidence survives as a review marker', () {
    final restored = OcrTextToken.fromJson({
      'text': 'Synthetic Person',
      'left': .02,
      'top': .35,
      'right': .12,
      'bottom': .37,
      'page': 0,
      'source': RecognitionSource.pdfText.name,
      'corroboratingObservations': [
        {
          'text': 'Synthetic Person',
          'left': .021,
          'top': .351,
          'right': .121,
          'bottom': .371,
          'page': 0,
          'source': RecognitionSource.regionOcr.name,
          'observationId': 'valid-synthetic-ocr',
          'recognitionPassId': 'valid-synthetic-pass',
          'geometryOrigin': RecognitionGeometryOrigin.ocrElementBounds.name,
          'confidence': .91,
        },
        {
          'text': 'Synthetic Person',
          'source': RecognitionSource.regionOcr.name,
          // Missing bounds and page make this corroborating observation invalid.
          'confidence': .42,
        },
      ],
    });

    expect(restored.source, RecognitionSource.pdfText);
    expect(restored.confidence, isNull);
    expect(restored.corroboratingObservations, hasLength(1));
    expect(
      restored.corroboratingObservations.single.source,
      RecognitionSource.regionOcr,
    );
    expect(restored.corroboratingObservations.single.confidence, .91);
    expect(restored.hasUndecodableCorroboratingEvidence, isTrue);
    expect(restored.hasUncertainOcrEvidence, isTrue);

    final roundTripped = OcrTextToken.fromJson(restored.toJson());
    expect(roundTripped.hasUndecodableCorroboratingEvidence, isTrue);
    expect(roundTripped.hasUncertainOcrEvidence, isTrue);
  });

  test('invalid OCR geometry or page keeps a PDF staff name under review', () {
    final invalidEvidence = <Map<String, Object?>>[
      {
        'text': 'Synthetic Person',
        'left': -.1,
        'top': .351,
        'right': 1.1,
        'bottom': .371,
        'page': 0,
        'source': RecognitionSource.regionOcr.name,
        'confidence': .91,
      },
      {
        'text': 'Synthetic Person',
        'left': .021,
        'top': .371,
        'right': .121,
        'bottom': .351,
        'page': 0,
        'source': RecognitionSource.regionOcr.name,
        'confidence': .91,
      },
      {
        'text': 'Synthetic Person',
        'left': .021,
        'top': .351,
        'right': .121,
        'bottom': .371,
        'page': -1,
        'source': RecognitionSource.regionOcr.name,
        'confidence': .91,
      },
      {
        'text': 'Synthetic Person',
        'left': .021,
        'top': .351,
        'right': .121,
        'bottom': .371,
        'page': 12,
        'source': RecognitionSource.regionOcr.name,
        'confidence': .91,
      },
    ];

    for (final evidence in invalidEvidence) {
      final name = OcrTextToken.fromJson({
        'text': 'Synthetic Person',
        'left': .02,
        'top': .35,
        'right': .12,
        'bottom': .37,
        'page': 0,
        'source': RecognitionSource.pdfText.name,
        'corroboratingObservations': [evidence],
      });
      final table = parser
          .detect([
            ..._sampleGrid(),
            name,
            const OcrTextToken(
              text: 'A1',
              left: .18,
              top: .35,
              right: .22,
              bottom: .37,
            ),
          ])
          .candidates
          .single;

      expect(name.corroboratingObservations, isEmpty);
      expect(name.hasUndecodableCorroboratingEvidence, isTrue);
      expect(name.hasUncertainOcrEvidence, isTrue);
      expect(table.rows.last.label, 'Synthetic Person');
      expect(table.rows.last.labelNeedsReview, isTrue);
      expect(table.rows.last.cells.first.text, 'A1');
    }
  });

  test(
    'keeps populated physical rows when the staff name was not recognized',
    () {
      final tokens = [
        ..._sampleGrid(),
        const OcrTextToken(
          text: 'A1',
          left: .18,
          top: .36,
          right: .22,
          bottom: .38,
        ),
      ];

      final table = parser.detect(tokens).candidates.single;

      expect(table.rows, hasLength(3));
      expect(table.rows.last.label, 'Unclear staff row 1');
      expect(table.rows.last.labelNeedsReview, isTrue);
      expect(table.rows.last.cells.first.text, 'A1');
      expect(
        parser.coworkersForCell(
          table,
          selectedRow: 0,
          columnIndex: 0,
          code: 'A1',
        ),
        isEmpty,
      );
    },
  );

  test('keeps a named staff row when no schedule cells were recognized', () {
    final tokens = [
      ..._sampleGrid(),
      const OcrTextToken(
        text: 'Synthetic Blank Staff',
        left: .02,
        top: .36,
        right: .15,
        bottom: .38,
      ),
    ];

    final table = parser.detect(tokens).candidates.single;
    final blankRow = table.rows.last;

    expect(table.rows, hasLength(3));
    expect(blankRow.label, 'Synthetic Blank Staff');
    expect(blankRow.cells.map((cell) => cell.text), ['', '', '']);
  });

  test('keeps a sparse footer sentence outside staff identities', () {
    final tokens = [
      ..._sampleGrid(),
      const OcrTextToken(
        text: 'Synthetic fixture only. Q7 has no definition on this page.',
        left: .02,
        top: .42,
        right: .16,
        bottom: .44,
      ),
    ];

    final table = parser.detect(tokens).candidates.single;

    expect(table.rows, hasLength(2));
    expect(table.unmatchedTextRows, contains(contains('fixture only')));
  });

  test('does not duplicate a surname when OCR attaches a roster marker', () {
    final tokens = [
      ..._sampleGrid(),
      const OcrTextToken(
        text: 'Sample',
        left: .01,
        top: .35,
        right: .06,
        bottom: .37,
      ),
      const OcrTextToken(
        text: 'Worker',
        left: .065,
        top: .35,
        right: .11,
        bottom: .37,
      ),
      const OcrTextToken(
        text: 'Worker***',
        left: .105,
        top: .35,
        right: .16,
        bottom: .37,
      ),
      const OcrTextToken(
        text: 'A1',
        left: .18,
        top: .35,
        right: .22,
        bottom: .37,
      ),
    ];

    final table = parser.detect(tokens).candidates.single;

    expect(table.rows.last.label, 'Sample Worker');
  });

  test('preserves a near-touching similar surname for user review', () {
    final tokens = [
      ..._sampleGrid(),
      const OcrTextToken(
        text: 'Christopher',
        left: .01,
        top: .35,
        right: .07,
        bottom: .37,
      ),
      const OcrTextToken(
        text: 'Chandle',
        left: .071,
        top: .35,
        right: .112,
        bottom: .37,
      ),
      const OcrTextToken(
        text: 'Chandler',
        left: .113,
        top: .35,
        right: .16,
        bottom: .37,
      ),
      const OcrTextToken(
        text: 'A1',
        left: .18,
        top: .35,
        right: .22,
        bottom: .37,
      ),
    ];

    final table = parser.detect(tokens).candidates.single;

    expect(table.rows.last.label, 'Christopher Chandle Chandler');
    expect(table.rows.last.labelNeedsReview, isTrue);
  });

  test('preserves numeric suffixes that distinguish roster staff rows', () {
    final tokens = [
      ..._sampleGrid(),
      const OcrTextToken(
        text: 'Synthetic Person',
        left: .02,
        top: .36,
        right: .105,
        bottom: .38,
      ),
      const OcrTextToken(
        text: '01',
        left: .108,
        top: .36,
        right: .13,
        bottom: .38,
      ),
      const OcrTextToken(
        text: 'A1',
        left: .18,
        top: .36,
        right: .22,
        bottom: .38,
      ),
    ];

    final table = parser.detect(tokens).candidates.single;

    expect(table.rows.last.label, 'Synthetic Person 01');
  });

  test('cleans duplicate OCR words and marker tokens in any token order', () {
    final tokens = [
      ..._sampleGrid(),
      const OcrTextToken(
        text: 'Cedar',
        left: .01,
        top: .35,
        right: .04,
        bottom: .37,
      ),
      const OcrTextToken(
        text: 'Cedar',
        left: .035,
        top: .35,
        right: .065,
        bottom: .37,
      ),
      const OcrTextToken(
        text: 'Quill',
        left: .11,
        top: .35,
        right: .135,
        bottom: .37,
      ),
      const OcrTextToken(
        text: 'Is',
        left: .10,
        top: .35,
        right: .12,
        bottom: .37,
      ),
      const OcrTextToken(
        text: 'ls',
        left: .132,
        top: .35,
        right: .138,
        bottom: .37,
      ),
      const OcrTextToken(
        text: 'A1',
        left: .18,
        top: .35,
        right: .22,
        bottom: .37,
      ),
      const OcrTextToken(
        text: 'Haskel',
        left: .01,
        top: .40,
        right: .06,
        bottom: .42,
      ),
      const OcrTextToken(
        text: 'Haskell',
        left: .07,
        top: .40,
        right: .13,
        bottom: .42,
      ),
      const OcrTextToken(
        text: 'A1',
        left: .18,
        top: .40,
        right: .22,
        bottom: .42,
      ),
    ];

    final table = parser.detect(tokens).candidates.single;

    expect(table.rows[table.rows.length - 2].label, 'Cedar Quill');
    expect(table.rows.last.label, 'Haskel Haskell');
  });

  test('preserves repeated name words when OCR boxes do not overlap', () {
    final tokens = [
      ..._sampleGrid(),
      const OcrTextToken(
        text: 'Cedar',
        left: .01,
        top: .35,
        right: .04,
        bottom: .37,
      ),
      const OcrTextToken(
        text: 'Cedar',
        left: .09,
        top: .35,
        right: .12,
        bottom: .37,
      ),
      const OcrTextToken(
        text: 'A1',
        left: .18,
        top: .35,
        right: .22,
        bottom: .37,
      ),
    ];

    final table = parser.detect(tokens).candidates.single;

    expect(table.rows.last.label, 'Cedar Cedar');
  });

  test('preserves repeated name words emitted in one OCR token', () {
    final tokens = [
      ..._sampleGrid(),
      const OcrTextToken(
        text: 'Cedar Cedar',
        left: .01,
        top: .35,
        right: .12,
        bottom: .37,
      ),
      const OcrTextToken(
        text: 'A1',
        left: .18,
        top: .35,
        right: .22,
        bottom: .37,
      ),
    ];

    final table = parser.detect(tokens).candidates.single;

    expect(table.rows.last.label, 'Cedar Cedar');
  });

  test(
    'preserves repeated name parts within one OCR token for user review',
    () {
      final tokens = [
        ..._sampleGrid(),
        const OcrTextToken(
          text: 'Cedar Quill Quill',
          left: .01,
          top: .35,
          right: .16,
          bottom: .37,
        ),
        const OcrTextToken(
          text: 'A1',
          left: .18,
          top: .35,
          right: .22,
          bottom: .37,
        ),
      ];

      final table = parser.detect(tokens).candidates.single;

      expect(table.rows.last.label, 'Cedar Quill Quill');
      expect(table.rows.last.labelNeedsReview, isTrue);
    },
  );

  test('preserves similar name parts emitted in one OCR token', () {
    final tokens = [
      ..._sampleGrid(),
      const OcrTextToken(
        text: 'Smith Smyth',
        left: .01,
        top: .35,
        right: .12,
        bottom: .37,
      ),
      const OcrTextToken(
        text: 'A1',
        left: .18,
        top: .35,
        right: .22,
        bottom: .37,
      ),
    ];

    final table = parser.detect(tokens).candidates.single;

    expect(table.rows.last.label, 'Smith Smyth');
  });

  test('keeps conflicting overlapping name spellings for review', () {
    final tokens = [
      ..._sampleGrid(),
      const OcrTextToken(
        text: 'Harbor',
        left: .01,
        top: .35,
        right: .065,
        bottom: .37,
      ),
      const OcrTextToken(
        text: 'Harbr',
        left: .012,
        top: .35,
        right: .063,
        bottom: .37,
      ),
      const OcrTextToken(
        text: 'A1',
        left: .18,
        top: .35,
        right: .22,
        bottom: .37,
      ),
    ];

    final table = parser.detect(tokens).candidates.single;

    expect(table.rows.last.label, 'Harbor / Harbr');
    expect(table.rows.last.labelNeedsReview, isTrue);
    expect(table.rows.last.rowId, isNotEmpty);
    expect(table.rows.last.nameConflicts, hasLength(1));
    expect(
      table.rows.last.nameConflicts.single.alternatives.map(
        (alternative) => alternative.text,
      ),
      ['Harbor', 'Harbr'],
    );
    expect(
      table.rows.last.nameConflicts.single.alternatives.map(
        (alternative) => alternative.observationIds,
      ),
      [[], []],
    );
  });

  test(
    'preserves conflicting name spellings regardless of recognition order',
    () {
      final tokens = [
        ..._sampleGrid(),
        const OcrTextToken(
          text: 'Harbr',
          left: .01,
          top: .35,
          right: .063,
          bottom: .37,
        ),
        const OcrTextToken(
          text: 'Harbor',
          left: .012,
          top: .35,
          right: .065,
          bottom: .37,
        ),
        const OcrTextToken(
          text: 'A1',
          left: .18,
          top: .35,
          right: .22,
          bottom: .37,
        ),
      ];
      final table = parser.detect(tokens).candidates.single;
      expect(table.rows.last.label, 'Harbr / Harbor');
      expect(table.rows.last.labelNeedsReview, isTrue);
      expect(table.rows.last.rowId, isNotEmpty);
      final reordered = parser
          .detect(tokens.reversed.toList())
          .candidates
          .single;
      expect(reordered.rows.last.rowId, table.rows.last.rowId);
      expect(
        table.rows.last.nameConflicts.single.alternatives.map(
          (alternative) => alternative.text,
        ),
        ['Harbr', 'Harbor'],
      );
    },
  );

  test('preserves uncertain words split from one OCR line token', () {
    final tokens = [
      ..._sampleGrid(),
      const OcrTextToken(
        text: 'Ricardo rdo Bracey',
        left: .02,
        top: .35,
        right: .16,
        bottom: .37,
      ),
      const OcrTextToken(
        text: 'A1',
        left: .18,
        top: .35,
        right: .22,
        bottom: .37,
      ),
      const OcrTextToken(
        text: 'Hakim Alleyne Aleyne',
        left: .02,
        top: .43,
        right: .16,
        bottom: .45,
      ),
      const OcrTextToken(
        text: 'A1',
        left: .18,
        top: .43,
        right: .22,
        bottom: .45,
      ),
    ];
    final table = parser.detect(tokens).candidates.single;
    expect(table.rows.map((row) => row.label), [
      'Person One',
      'Person Two',
      'Ricardo rdo Bracey',
      'Hakim Alleyne Aleyne',
    ]);
  });

  test('preserves similar adjacent OCR words for user review', () {
    final tokens = [
      ..._sampleGrid(),
      const OcrTextToken(
        text: 'Ricardo',
        left: .02,
        top: .35,
        right: .073,
        bottom: .37,
      ),
      const OcrTextToken(
        text: 'rdo',
        left: .074,
        top: .35,
        right: .096,
        bottom: .37,
      ),
      const OcrTextToken(
        text: 'Bracey',
        left: .10,
        top: .35,
        right: .15,
        bottom: .37,
      ),
      const OcrTextToken(
        text: 'A1',
        left: .18,
        top: .35,
        right: .22,
        bottom: .37,
      ),
      const OcrTextToken(
        text: 'Hakim',
        left: .02,
        top: .43,
        right: .058,
        bottom: .45,
      ),
      const OcrTextToken(
        text: 'Alleyne',
        left: .060,
        top: .43,
        right: .104,
        bottom: .45,
      ),
      const OcrTextToken(
        text: 'Aleyne',
        left: .105,
        top: .43,
        right: .146,
        bottom: .45,
      ),
      const OcrTextToken(
        text: 'A1',
        left: .18,
        top: .43,
        right: .22,
        bottom: .45,
      ),
    ];
    final table = parser.detect(tokens).candidates.single;
    expect(table.rows.map((row) => row.label), [
      'Person One',
      'Person Two',
      'Ricardo rdo Bracey',
      'Hakim Alleyne Aleyne',
    ]);
    expect(table.rows[2].labelNeedsReview, isTrue);
    expect(table.rows[3].labelNeedsReview, isTrue);
  });
  test('preserves a touching possible name fragment for review', () {
    final tokens = [
      ..._sampleGrid(),
      const OcrTextToken(
        text: 'Anthony',
        left: .02,
        top: .35,
        right: .08,
        bottom: .37,
      ),
      const OcrTextToken(
        text: 'ny',
        left: .081,
        top: .35,
        right: .098,
        bottom: .37,
      ),
      const OcrTextToken(
        text: 'A1',
        left: .18,
        top: .35,
        right: .22,
        bottom: .37,
      ),
      const OcrTextToken(
        text: 'Anthony',
        left: .02,
        top: .43,
        right: .08,
        bottom: .45,
      ),
      const OcrTextToken(
        text: 'Ny',
        left: .095,
        top: .43,
        right: .115,
        bottom: .45,
      ),
      const OcrTextToken(
        text: 'A1',
        left: .20,
        top: .43,
        right: .24,
        bottom: .45,
      ),
    ];
    final table = parser.detect(tokens).candidates.single;
    expect(table.rows[2].label, 'Anthony ny');
    expect(table.rows[2].labelNeedsReview, isTrue);
    expect(table.rows[3].label, 'Anthony Ny');
  });

  test('preserves ambiguous name words inside one OCR text token', () {
    final tokens = [
      ..._sampleGrid(),
      const OcrTextToken(
        text: 'Cedar Cedr Cedar',
        left: .01,
        top: .35,
        right: .15,
        bottom: .37,
      ),
      const OcrTextToken(
        text: 'A1',
        left: .18,
        top: .35,
        right: .22,
        bottom: .37,
      ),
    ];

    final table = parser.detect(tokens).candidates.single;

    expect(table.rows.last.label, 'Cedar Cedr Cedar');
  });

  test('preserves similar surname parts inside one OCR text token', () {
    final tokens = [
      ..._sampleGrid(),
      const OcrTextToken(
        text: 'Smith Smyth',
        left: .01,
        top: .35,
        right: .15,
        bottom: .37,
      ),
      const OcrTextToken(
        text: 'A1',
        left: .18,
        top: .35,
        right: .22,
        bottom: .37,
      ),
    ];

    final table = parser.detect(tokens).candidates.single;

    expect(table.rows.last.label, 'Smith Smyth');
  });

  test('preserves repeated-letter name parts inside one OCR text token', () {
    final tokens = [
      ..._sampleGrid(),
      const OcrTextToken(
        text: 'Allison Alison',
        left: .01,
        top: .35,
        right: .15,
        bottom: .37,
      ),
      const OcrTextToken(
        text: 'A1',
        left: .18,
        top: .35,
        right: .22,
        bottom: .37,
      ),
    ];

    final table = parser.detect(tokens).candidates.single;

    expect(table.rows.last.label, 'Allison Alison');
  });

  test('keeps similar name parts that come from separate OCR tokens', () {
    final tokens = [
      ..._sampleGrid(),
      const OcrTextToken(
        text: 'Cedar',
        left: .01,
        top: .35,
        right: .05,
        bottom: .37,
      ),
      const OcrTextToken(
        text: 'Cedr',
        left: .07,
        top: .35,
        right: .10,
        bottom: .37,
      ),
      const OcrTextToken(
        text: 'A1',
        left: .18,
        top: .35,
        right: .22,
        bottom: .37,
      ),
    ];

    final table = parser.detect(tokens).candidates.single;

    expect(table.rows.last.label, 'Cedar Cedr');
  });

  test('maps chosen header to calendar dates and rejects weekday mismatch', () {
    final table = parser.detect(_sampleGrid()).candidates.single;

    expect(parser.mapDates(table, DateTime(2026, 11, 16)), [
      DateTime(2026, 11, 16),
      DateTime(2026, 11, 17),
      DateTime(2026, 11, 18),
    ]);
    expect(
      () => parser.mapDates(table, DateTime(2026, 11, 17)),
      throwsFormatException,
    );
  });

  test('weekday mismatch is reported as a correction warning', () {
    final tokens = _sampleGrid().map((token) {
      if (token.text == 'Mon') {
        return OcrTextToken(
          text: 'Sun',
          left: token.left,
          top: token.top,
          right: token.right,
          bottom: token.bottom,
          page: token.page,
        );
      }
      return token;
    }).toList();
    final table = parser.detect(tokens).candidates.single;

    expect(
      () => parser.mapDates(table, DateTime(2026, 11, 16)),
      throwsA(
        isA<FormatException>().having(
          (error) => error.message,
          'message',
          contains('Printed weekdays disagree'),
        ),
      ),
    );
  });

  test('reports roster weekday labels that disagree with reviewed dates', () {
    final table = parser.detect(_sampleGrid()).candidates.single;
    final reviewedDates = parser.mapDates(
      table,
      DateTime(2026, 11, 16),
      dateOverrides: {
        0: DateTime(2026, 11, 17),
        1: DateTime(2026, 11, 18),
        2: DateTime(2026, 11, 19),
      },
    );

    expect(parser.weekdayMismatchColumns(table, reviewedDates), [0, 1, 2]);
    expect(
      parser.weekdayMismatchColumns(
        table,
        parser.mapDates(table, DateTime(2026, 11, 16)),
      ),
      isEmpty,
    );
  });

  test('allows a reviewed correction for an OCR date column', () {
    final table = parser.detect(_sampleGrid()).candidates.single;

    expect(
      parser.mapDates(
        table,
        DateTime(2026, 11, 16),
        dateOverrides: {1: DateTime(2026, 11, 18), 2: DateTime(2026, 11, 19)},
      ),
      [DateTime(2026, 11, 16), DateTime(2026, 11, 18), DateTime(2026, 11, 19)],
    );
  });

  test('a corrected OCR date bypasses an invalid recognized day number', () {
    const table = RosterGridCandidate(
      page: 0,
      headerTop: .1,
      columns: [
        RosterGridColumn(dayNumber: 16),
        RosterGridColumn(dayNumber: 32),
        RosterGridColumn(dayNumber: 18),
      ],
      rows: [],
    );

    expect(
      parser.mapDates(
        table,
        DateTime(2026, 11, 16),
        dateOverrides: {1: DateTime(2026, 11, 17)},
      ),
      [DateTime(2026, 11, 16), DateTime(2026, 11, 17), DateTime(2026, 11, 18)],
    );
  });

  test('rejects a correction for a nonexistent roster column', () {
    final table = parser.detect(_sampleGrid()).candidates.single;

    expect(
      () => parser.mapDates(
        table,
        DateTime(2026, 11, 16),
        dateOverrides: {3: DateTime(2026, 11, 19)},
      ),
      throwsFormatException,
    );
  });

  test(
    'rejects a small backwards date jump instead of guessing a new month',
    () {
      const table = RosterGridCandidate(
        page: 0,
        headerTop: .1,
        columns: [
          RosterGridColumn(dayNumber: 18),
          RosterGridColumn(dayNumber: 16),
          RosterGridColumn(dayNumber: 17),
        ],
        rows: [],
      );

      expect(
        () => parser.mapDates(table, DateTime(2026, 11, 18)),
        throwsFormatException,
      );
    },
  );

  test('maps legitimate late-month roster columns into the next month', () {
    const table = RosterGridCandidate(
      page: 0,
      headerTop: .1,
      columns: [
        RosterGridColumn(dayNumber: 20),
        RosterGridColumn(dayNumber: 21),
        RosterGridColumn(dayNumber: 1),
      ],
      rows: [],
    );

    expect(parser.mapDates(table, DateTime(2026, 11, 20)), [
      DateTime(2026, 11, 20),
      DateTime(2026, 11, 21),
      DateTime(2026, 12, 1),
    ]);
  });

  test('keeps an ambiguous multi-code cell unresolved', () {
    final tokens = [
      ..._sampleGrid(),
      OcrTextToken(text: 'A1/VS', left: .17, top: .20, right: .24, bottom: .22),
    ];
    final result = parser.detect(tokens);

    expect(result.candidates.single.rows.first.cells.first.isAmbiguous, isTrue);
  });

  test('nested scan agreement filters only regional grid artifacts', () {
    RosterGridCell read({
      String nested = 'a1',
      int page = 0,
      double left = .18,
      String region = 'mixed=columns',
      bool conflict = false,
    }) {
      final evidence = RecognitionObservationEvidence(
        text: nested,
        left: left,
        right: left + .04,
        top: .20,
        bottom: .22,
        page: page,
        source: RecognitionSource.fullPageOcr,
        geometryOrigin: RecognitionGeometryOrigin.ocrElementBounds,
        confidence: .98,
      );
      return parser.detect([
        for (final t in _sampleGrid())
          if (t.text != 'A1' || t.top != .20) t,
        OcrTextToken(
          text: 'A1',
          left: .18, right: .22, top: .20, bottom: .22,
          source: RecognitionSource.pdfText,
          geometryOrigin: RecognitionGeometryOrigin.pdfCharacterBounds,
          corroboratingObservations: [evidence],
        ),
        OcrTextToken(
          text: region,
          left: .005, right: .395, top: .20, bottom: .22,
          source: RecognitionSource.regionOcr,
          geometryOrigin: RecognitionGeometryOrigin.ocrElementBounds,
        ),
        if (conflict)
          const OcrTextToken(
            text: 'A2',
            left: .18, right: .22, top: .20, bottom: .22,
            source: RecognitionSource.regionOcr,
            geometryOrigin: RecognitionGeometryOrigin.ocrElementBounds,
          ),
      ]).candidates.single.rows.first.cells.first;
    }

    final agreed = read();
    expect(agreed.resolvedReading, 'A1');
    expect(agreed.observations, hasLength(2));
    expect(agreed.observations.expand((t) => t.corroboratingObservations)
        .single.text, 'a1');
    expect(read(nested: 'A-1').resolvedReading, isNull);
    expect(read(nested: 'A2').resolvedReading, isNull);
    expect(read(page: 1).resolvedReading, isNull);
    expect(read(left: .24).resolvedReading, isNull);
    expect(read(conflict: true).resolvedReading, isNull);
    expect(read(region: 'B2').resolvedReading, isNull);
  });

  test('corroborated printed codes ignore grid rules but keep conflicting scans', () {
    OcrTextToken token(String value, double left, double right,
        [RecognitionSource source = RecognitionSource.pdfText]) =>
        OcrTextToken(
          text: value,
          left: left,
          right: right,
          top: .20,
          bottom: .22,
          source: source,
          geometryOrigin: source == RecognitionSource.pdfText
              ? RecognitionGeometryOrigin.pdfCharacterBounds
              : RecognitionGeometryOrigin.ocrElementBounds,
        );
    RosterGridCell read(String scan, {String region = '= mixed fields ='}) => parser.detect([
      for (final t in _sampleGrid())
        if (t.text != 'A1' || t.top != .20) t,
      token('A1', .18, .22),
      token(scan, .18, .22, RecognitionSource.fullPageOcr),
      token('|', .23, .235, RecognitionSource.fullPageOcr),
      token(region, .005, .395, RecognitionSource.regionOcr),
    ]).candidates.single.rows.first.cells.first;
    final agreed = read('a1');
    expect(agreed.observations, hasLength(4));
    expect(agreed.resolvedReading, 'A1');
    expect(read('A1', region: 'mixed=columns').resolvedReading, 'A1');
    expect(read('A2').resolvedReading, isNull);
  });

  test('printed bands retain blank dates and quarantine a scan across people', () {
    final tokens = [
      for (final t in _gridWithMissedHeaders({}))
        if (!(t.top == .14 && t.text == 'D02'))
          OcrTextToken(text: t.text, top: t.top, bottom: t.bottom,
              left: t.left, right: t.right, source: RecognitionSource.pdfText,
              geometryOrigin: RecognitionGeometryOrigin.pdfCharacterBounds),
      const OcrTextToken(text: 'B7', left: .145, right: .155, top: .10,
          bottom: .19, source: RecognitionSource.regionOcr,
          geometryOrigin: RecognitionGeometryOrigin.ocrElementBounds),
    ];
    final table = parser.detect(tokens.reversed.toList()).candidates.single;
    expect(table.rows, hasLength(2));
    final first = table.rows.first.cells;
    expect(first, hasLength(15));
    expect(first.first.resolvedReading, isNull);
    expect(first.first.observations.map((t) => t.text), contains('B7'));
    expect(first[1].observations, isEmpty);
    expect(first[2].resolvedReading, 'D03');
    expect(table.rows.last.cells[1].resolvedReading, 'D02');
  });

  test('a separate scanned grid divider does not dispute a printed name', () {
    RosterGridRow row(String mark, double left) {
      final tokens = _gridWithMissedHeaders({})
        ..removeWhere((t) => t.text == 'Synthetic Staff 1')
        ..addAll([
          const OcrTextToken(text: 'River Sample', left: .01, right: .09,
              top: .14, bottom: .155, source: RecognitionSource.pdfText,
              geometryOrigin: RecognitionGeometryOrigin.pdfCharacterBounds),
          OcrTextToken(text: mark, left: left, right: .13, top: .14,
              bottom: .155, confidence: .23, source: RecognitionSource.fullPageOcr,
              geometryOrigin: RecognitionGeometryOrigin.ocrElementBounds),
        ]);
      return parser.detect(tokens).candidates.single.rows.first;
    }
    final clean = row('|', .112);
    expect(clean.label, 'River Sample');
    expect(clean.labelNeedsReview, isFalse);
    expect(clean.nameObservations, hasLength(2));
    expect(row('|', .07).labelNeedsReview, isTrue);
    expect(row('I', .112).labelNeedsReview, isTrue);
  });

  test('a flagged PDF name can be reviewed for one coworker date only', () {
    final grid = parser.detect(_sampleGrid()).candidates.single;
    const date = CivilDate(2035, 3, 5);
    const name = 'River Sample';
    final evidence = [
      const OcrTextToken(text: name, left: .01, right: .12, top: .3, bottom: .32,
          source: RecognitionSource.pdfText,
          geometryOrigin: RecognitionGeometryOrigin.pdfCharacterBounds),
      const OcrTextToken(text: 'Rivcr', left: .01, right: .05, top: .3,
          bottom: .32, source: RecognitionSource.regionOcr, confidence: .3),
    ];
    RosterGridCell cell(double top) => RosterGridCell(
      text: 'R1', isAmbiguous: false,
      observations: [OcrTextToken(text: 'R1', left: .2, right: .25,
          top: top, bottom: top + .02, source: RecognitionSource.pdfText,
          geometryOrigin: RecognitionGeometryOrigin.pdfCharacterBounds)],
    );
    RosterGridCandidate table({String? key, bool duplicate = false,
        bool disputedId = false, double y = .3}) => RosterGridCandidate(
      page: grid.page, headerTop: grid.headerTop, columns: grid.columns,
      rows: [
        RosterGridRow(label: 'Owner', cells: [cell(.2)]),
        RosterGridRow(label: name, labelNeedsReview: true,
          nameObservations: evidence,
          nameEvidenceRevision: rosterNameEvidenceRevision(evidence),
          staffIdReadings: disputedId ? ['001', '003'] : [],
          cells: [cell(y).withPeerReview(key)]),
        if (duplicate) const RosterGridRow(label: name, cells: []),
      ],
    );
    List<String> links(RosterGridCandidate t, {CivilDate day = date}) =>
        parser.coworkersForCell(t, selectedRow: 0, columnIndex: 0,
            code: 'R1', date: day, employer: 'North');
    String review(RosterGridCandidate t) =>
        parser.peerReviewKey(t, 0, 1, 0, date, 'North');
    expect(links(table()), isEmpty);
    final confirmed = table(key: review(table()));
    expect(links(confirmed), [name]);
    expect(confirmed.rows.last.labelNeedsReview, isTrue);
    expect(links(confirmed, day: date.addDays(1)), isEmpty);
    expect(links(table(key: review(table()), duplicate: true)), isEmpty);
    expect(links(table(key: review(table(disputedId: true)), disputedId: true)), isEmpty);
    expect(links(table(key: review(table(y: .4)), y: .4)), isEmpty);
  });

  test('PDF coworker confirmation stays with the reviewed people and day', () {
    final grid = parser.detect(_sampleGrid()).candidates.single;
    const date = CivilDate(2035, 3, 5);
    RosterGridCandidate table({String? review, String other = 'Peer',
        bool colour = false, String scan = 'A2'}) {
      RosterGridCell cell(double y) => RosterGridCell(
        text: 'A1 / $scan',
        isAmbiguous: true,
        requiresVisualReview: colour,
        observations: [
          for (final value in ['A1', scan])
            OcrTextToken(
              text: value, left: .18, top: y, right: .22, bottom: y + .02,
              source: value == 'A1'
                  ? RecognitionSource.pdfText
                  : RecognitionSource.regionOcr,
            ),
        ],
      );
      return RosterGridCandidate(
        page: grid.page,
        headerTop: grid.headerTop,
        columns: grid.columns,
        rows: [
          RosterGridRow(label: 'Employee', cells: [cell(.2)]),
          RosterGridRow(label: other, cells: [cell(.3).withPeerReview(review)]),
        ],
      );
    }
    final key = parser.peerReviewKey(table(), 0, 1, 0, date, 'North');
    List<String> links(RosterGridCandidate input,
        {CivilDate on = date, String employer = 'North'}) =>
        parser.coworkersForCell(input, selectedRow: 0, columnIndex: 0,
            code: 'A1', date: on, employer: employer, selectedCodeConfirmed: true);
    expect(links(table()), isEmpty);
    final confirmed = table(review: key);
    expect(links(confirmed), ['Peer']);
    expect(confirmed.rows.last.cells.single.resolvedReading, isNull);
    expect(links(confirmed, on: date.addDays(1)), isEmpty);
    expect(links(confirmed, employer: 'South'), isEmpty);
    expect(links(table(review: key, other: 'Different')), isEmpty);
    expect(links(table(review: key, colour: true)), isEmpty);
    expect(links(table(review: key, scan: 'A3')), isEmpty);
  });

  test('PDF code review keeps distinct printed readings unresolved', () {
    RosterGridCell cell(List<String> printed) => RosterGridCell(
      text: 'BLUR',
      isAmbiguous: true,
      observations: [
        for (final value in [...printed, 'BLUR'])
          OcrTextToken(
            text: value,
            left: .18,
            top: .20,
            right: .22,
            bottom: .22,
            source: value == 'BLUR'
                ? RecognitionSource.regionOcr
                : RecognitionSource.pdfText,
          ),
      ],
    );
    expect(rosterPdfCodeForReview(cell(['A01'])), 'A01');
    expect(rosterPdfCodeForReview(cell(['X'])), 'X');
    expect(rosterPdfCodeForReview(cell(['A01', 'A1'])), isNull);
    expect(rosterPdfCodeForReview(cell(['A 1'])), isNull);
    expect(rosterPdfCodeForReview(cell([])), isNull);
  });

  test('mixed-case OCR day off is a suggestion only with X evidence', () {
    RosterGridCandidate scan(
      String reading, {
      bool second = false,
      bool otherOff = true,
      RecognitionSource source = RecognitionSource.fullPageOcr,
    }) => parser.detect([
      for (final token in _sampleGrid())
        if (token.text == 'A1' && token.top == .20) ...[
          OcrTextToken(
            text: reading,
            left: .18,
            top: .20,
            right: .22,
            bottom: .22,
            source: source,
          ),
          if (second)
            const OcrTextToken(
              text: 'X',
              left: .181,
              top: .20,
              right: .221,
              bottom: .22,
              source: RecognitionSource.regionOcr,
            ),
        ] else if (otherOff || token.text != 'X')
          token,
    ]).candidates.single;

    bool suggests(RosterGridCandidate grid, {bool known = false}) =>
        suggestRosterDayOff(grid, grid.rows.first.cells.first,
            hasDoubleXDefinition: known);
    final conflict = scan('xX', second: true, otherOff: false);
    expect(suggests(conflict), isTrue);
    expect(conflict.rows.first.cells.first.resolvedReading, isNull);
    expect(conflict.rows.first.cells.first.observations.map((e) => e.text),
        ['xX', 'X']);
    final single = scan('xX');
    expect(suggests(single), isTrue);
    expect(single.rows.first.cells.first.text, 'xX');
    expect(suggests(single, known: true), isFalse);
    expect(suggests(conflict, known: true), isFalse);
    expect(suggests(scan('xX', otherOff: false)), isFalse);
    expect(suggests(scan('XX')), isFalse);
    expect(suggests(scan('xX', source: RecognitionSource.structuredSource)), isFalse);
    expect(suggests(scan('xX', source: RecognitionSource.pdfText)), isFalse);
    expect(suggests(scan('AX', second: true)), isFalse);
  });

  test('keeps conflicting recognition readings as structured alternatives', () {
    final result = parser.detect([
      ..._sampleGrid(),
      const OcrTextToken(
        text: 'AI',
        left: .17,
        top: .20,
        right: .24,
        bottom: .22,
        source: RecognitionSource.fullPageOcr,
        observationId: 'ocr-1',
      ),
    ]);

    final cell = result.candidates.single.rows.first.cells.first;
    expect(cell.isAmbiguous, isTrue);
    expect(cell.alternatives.map((alternative) => alternative.text), [
      'A1',
      'AI',
    ]);
    expect(cell.resolvedReading, isNull);
  });

  test(
    'keeps shifted overlapping PDF and OCR readings as separate alternatives',
    () {
      final result = parser.detect([
        ..._sampleGrid(),
        const OcrTextToken(
          text: 'AI',
          left: .20,
          top: .205,
          right: .26,
          bottom: .225,
          page: 0,
          source: RecognitionSource.fullPageOcr,
          observationId: 'synthetic-shifted-ocr-ai',
        ),
      ]);

      final cell = result.candidates.single.rows.first.cells.first;
      expect(cell.isAmbiguous, isTrue);
      expect(cell.alternatives.map((alternative) => alternative.text), [
        'A1',
        'AI',
      ]);
      expect(
        cell.alternatives.map((alternative) => alternative.observationIds),
        [
          [],
          ['synthetic-shifted-ocr-ai'],
        ],
      );
      expect(cell.resolvedReading, isNull);
    },
  );

  test('keeps a merged staff name in physical left-to-right order', () {
    final tokens = _sampleGrid()
        .where(
          (token) =>
              !(token.text == 'Person One' ||
                  token.text == 'A1' && token.top == .20),
        )
        .toList();
    tokens.addAll([
      const OcrTextToken(
        text: 'Worker',
        left: .09,
        top: .20,
        right: .13,
        bottom: .22,
        source: RecognitionSource.pdfText,
      ),
      const OcrTextToken(
        text: 'A1',
        left: .18,
        top: .20,
        right: .22,
        bottom: .22,
        source: RecognitionSource.pdfText,
      ),
      const OcrTextToken(
        text: 'Synthetic',
        left: .02,
        top: .213,
        right: .08,
        bottom: .233,
        source: RecognitionSource.fullPageOcr,
      ),
      const OcrTextToken(
        text: 'Worker',
        left: .09,
        top: .213,
        right: .13,
        bottom: .233,
        source: RecognitionSource.fullPageOcr,
      ),
      const OcrTextToken(
        text: 'AI',
        left: .19,
        top: .213,
        right: .23,
        bottom: .233,
        source: RecognitionSource.regionOcr,
      ),
    ]);

    final table = parser.detect(tokens).candidates.single;

    expect(table.rows.first.label, 'Synthetic Worker');
    expect(
      table.rows.first.nameObservations.map((observation) => observation.text),
      ['Synthetic', 'Worker', 'Worker'],
    );
    expect(table.rows.first.cells.first.isAmbiguous, isTrue);
    expect(
      table.rows.first.cells.first.alternatives.map(
        (alternative) => alternative.text,
      ),
      ['A1', 'AI'],
    );
  });

  test('keeps a vertically shifted reading separate when duplicate labels make ownership unclear', () {
    final tokens = _sampleGrid()
        .where((token) => !(token.text == 'A1' && token.top == .20))
        .toList();
    tokens.addAll([
      const OcrTextToken(
        text: 'A1',
        left: .18,
        top: .20,
        right: .22,
        bottom: .22,
        source: RecognitionSource.pdfText,
      ),
      const OcrTextToken(
        text: 'Person One',
        left: .02,
        top: .213,
        right: .13,
        bottom: .233,
        source: RecognitionSource.fullPageOcr,
      ),
      const OcrTextToken(
        text: 'AI',
        left: .19,
        top: .213,
        right: .23,
        bottom: .233,
        source: RecognitionSource.regionOcr,
      ),
    ]);

    final table = parser.detect(tokens).candidates.single;

    expect(table.rows.map((row) => row.label), [
      'Person One',
      'Person One',
      'Person Two',
    ]);
    expect(table.rows[0].cells.first.text, 'A1');
    expect(table.rows[1].cells.first.text, 'AI');
    expect(table.rows[2].cells[1].text, 'A1');
  });

  test(
    'keeps left-to-right name order after shifted OCR rows are associated',
    () {
      final tokens = _sampleGrid()
          .where(
            (token) =>
                !(token.text == 'A1' && token.top == .20) &&
                token.text != 'Person One',
          )
          .toList();
      tokens.addAll([
        const OcrTextToken(
          text: 'Worker',
          left: .05,
          top: .20,
          right: .13,
          bottom: .22,
          source: RecognitionSource.pdfText,
        ),
        const OcrTextToken(
          text: 'A1',
          left: .18,
          top: .20,
          right: .22,
          bottom: .22,
          source: RecognitionSource.pdfText,
        ),
        const OcrTextToken(
          text: 'Synthetic',
          left: .02,
          top: .213,
          right: .073,
          bottom: .233,
          source: RecognitionSource.pdfText,
        ),
        const OcrTextToken(
          text: 'Worker',
          left: .078,
          top: .213,
          right: .13,
          bottom: .233,
          source: RecognitionSource.fullPageOcr,
        ),
        const OcrTextToken(
          text: 'AI',
          left: .19,
          top: .213,
          right: .23,
          bottom: .233,
          source: RecognitionSource.regionOcr,
        ),
      ]);

      final table = parser.detect(tokens).candidates.single;

      expect(table.rows.first.label, 'Synthetic Worker');
      expect(table.rows.first.cells.first.isAmbiguous, isTrue);
    },
  );

  test(
    'keeps explanatory prose visible without treating it as a staff row',
    () {
      const tokens = [
        OcrTextToken(text: 'Mon', left: .48, top: .10, right: .52, bottom: .12),
        OcrTextToken(text: 'Tue', left: .63, top: .10, right: .67, bottom: .12),
        OcrTextToken(text: 'Wed', left: .78, top: .10, right: .82, bottom: .12),
        OcrTextToken(
          text: '16th',
          left: .48,
          top: .13,
          right: .52,
          bottom: .15,
        ),
        OcrTextToken(
          text: '17th',
          left: .63,
          top: .13,
          right: .67,
          bottom: .15,
        ),
        OcrTextToken(
          text: '18th',
          left: .78,
          top: .13,
          right: .82,
          bottom: .15,
        ),
        OcrTextToken(
          text: 'Long Staff Member',
          left: .02,
          top: .20,
          right: .35,
          bottom: .22,
        ),
        OcrTextToken(text: 'A1', left: .48, top: .20, right: .52, bottom: .22),
        OcrTextToken(text: 'OFF', left: .63, top: .20, right: .67, bottom: .22),
        OcrTextToken(text: 'VS', left: .78, top: .20, right: .82, bottom: .22),
        OcrTextToken(
          text: 'This explanatory footer text',
          left: .02,
          top: .36,
          right: .35,
          bottom: .38,
        ),
        OcrTextToken(
          text: 'text-layer and',
          left: .48,
          top: .36,
          right: .59,
          bottom: .38,
        ),
        OcrTextToken(
          text: 'visual readings',
          left: .63,
          top: .36,
          right: .72,
          bottom: .38,
        ),
        OcrTextToken(
          text: 'are intentional.',
          left: .78,
          top: .36,
          right: .91,
          bottom: .38,
        ),
      ];

      final table = parser.detect(tokens).candidates.single;

      expect(table.rows.map((row) => row.label), ['Long Staff Member']);
      expect(table.unmatchedTextRows, [
        'This explanatory footer text text-layer and visual readings are intentional.',
      ]);
    },
  );

  test('keeps a text-only footer with prose markers out of staff rows', () {
    const tokens = [
      OcrTextToken(text: 'Mon', left: .48, top: .10, right: .52, bottom: .12),
      OcrTextToken(text: 'Tue', left: .63, top: .10, right: .67, bottom: .12),
      OcrTextToken(text: 'Wed', left: .78, top: .10, right: .82, bottom: .12),
      OcrTextToken(text: '16th', left: .48, top: .13, right: .52, bottom: .15),
      OcrTextToken(text: '17th', left: .63, top: .13, right: .67, bottom: .15),
      OcrTextToken(text: '18th', left: .78, top: .13, right: .82, bottom: .15),
      OcrTextToken(
        text: 'Long Staff Member',
        left: .02,
        top: .20,
        right: .35,
        bottom: .22,
      ),
      OcrTextToken(text: 'A1', left: .48, top: .20, right: .52, bottom: .22),
      OcrTextToken(text: 'OFF', left: .63, top: .20, right: .67, bottom: .22),
      OcrTextToken(text: 'VS', left: .78, top: .20, right: .82, bottom: .22),
      OcrTextToken(
        text: 'Synthetic test only conflicting',
        left: .02,
        top: .36,
        right: .35,
        bottom: .38,
      ),
      OcrTextToken(
        text: 'this is only',
        left: .48,
        top: .36,
        right: .59,
        bottom: .38,
      ),
      OcrTextToken(
        text: 'a synthetic note',
        left: .63,
        top: .36,
        right: .72,
        bottom: .38,
      ),
      OcrTextToken(
        text: 'please review',
        left: .78,
        top: .36,
        right: .91,
        bottom: .38,
      ),
    ];

    final table = parser.detect(tokens).candidates.single;

    expect(
      table.rows.map((row) => row.label),
      isNot(contains('Synthetic test only conflicting')),
    );
    expect(
      table.unmatchedTextRows,
      contains(
        'Synthetic test only conflicting this is only a synthetic note please review',
      ),
    );
  });

  test(
    'does not associate overlapping shift cells with different staff names',
    () {
      final tokens = _sampleGrid()
          .where((token) => !(token.text == 'A1' && token.top == .20))
          .toList();
      tokens.addAll([
        const OcrTextToken(
          text: 'A1',
          left: .18,
          top: .20,
          right: .22,
          bottom: .22,
          source: RecognitionSource.pdfText,
        ),
        const OcrTextToken(
          text: 'Person Three',
          left: .02,
          top: .213,
          right: .13,
          bottom: .233,
          source: RecognitionSource.fullPageOcr,
        ),
        const OcrTextToken(
          text: 'AI',
          left: .19,
          top: .213,
          right: .23,
          bottom: .233,
          source: RecognitionSource.regionOcr,
        ),
      ]);

      final table = parser.detect(tokens).candidates.single;

      expect(table.rows.map((row) => row.label), [
        'Person One',
        'Person Three',
        'Person Two',
      ]);
      expect(table.rows.first.cells.first.text, 'A1');
      expect(table.rows[1].cells.first.text, 'AI');
    },
  );

  test('keeps overlapping same-name physical rows separate', () {
    const tokens = [
      OcrTextToken(text: 'Mon', left: .17, top: .10, right: .23, bottom: .12),
      OcrTextToken(text: 'Tue', left: .29, top: .10, right: .35, bottom: .12),
      OcrTextToken(text: 'Wed', left: .41, top: .10, right: .48, bottom: .12),
      OcrTextToken(text: '16th', left: .17, top: .13, right: .23, bottom: .15),
      OcrTextToken(text: '17th', left: .29, top: .13, right: .35, bottom: .15),
      OcrTextToken(text: '18th', left: .41, top: .13, right: .48, bottom: .15),
      OcrTextToken(
        text: 'Person Same',
        left: .02,
        top: .20,
        right: .13,
        bottom: .22,
        source: RecognitionSource.pdfText,
      ),
      OcrTextToken(
        text: 'A1',
        left: .18,
        top: .20,
        right: .22,
        bottom: .22,
        source: RecognitionSource.pdfText,
      ),
      OcrTextToken(
        text: 'Person Same',
        left: .02,
        top: .213,
        right: .13,
        bottom: .233,
        source: RecognitionSource.fullPageOcr,
      ),
      OcrTextToken(
        text: 'AI',
        left: .19,
        top: .213,
        right: .23,
        bottom: .233,
        source: RecognitionSource.regionOcr,
      ),
    ];

    final table = parser.detect(tokens).candidates.single;

    expect(table.rows.map((row) => row.label), ['Person Same', 'Person Same']);
    expect(table.rows[0].cells.first.text, 'A1');
    expect(table.rows[1].cells.first.text, 'AI');
  });

  test(
    'does not associate a reading whose bounds cross a date-cell boundary',
    () {
      const tokens = [
        OcrTextToken(text: 'Mon', left: .17, top: .10, right: .23, bottom: .12),
        OcrTextToken(text: 'Tue', left: .29, top: .10, right: .35, bottom: .12),
        OcrTextToken(text: 'Wed', left: .41, top: .10, right: .48, bottom: .12),
        OcrTextToken(
          text: '16th',
          left: .17,
          top: .13,
          right: .23,
          bottom: .15,
        ),
        OcrTextToken(
          text: '17th',
          left: .29,
          top: .13,
          right: .35,
          bottom: .15,
        ),
        OcrTextToken(
          text: '18th',
          left: .41,
          top: .13,
          right: .48,
          bottom: .15,
        ),
        OcrTextToken(
          text: 'Person One',
          left: .02,
          top: .20,
          right: .13,
          bottom: .22,
          source: RecognitionSource.pdfText,
        ),
        OcrTextToken(
          text: 'A1',
          left: .18,
          top: .20,
          right: .22,
          bottom: .22,
          source: RecognitionSource.pdfText,
        ),
        OcrTextToken(
          text: 'Person One',
          left: .02,
          top: .213,
          right: .13,
          bottom: .233,
          source: RecognitionSource.fullPageOcr,
        ),
        OcrTextToken(
          text: 'AI',
          left: .20,
          top: .213,
          right: .31,
          bottom: .233,
          source: RecognitionSource.regionOcr,
        ),
      ];

      final table = parser.detect(tokens).candidates.single;

      expect(table.rows, hasLength(2));
      expect(table.rows.first.cells.first.text, 'A1');
      expect(table.rows.first.cells.first.isAmbiguous, isFalse);
      // Center-based placement may put the token in one cell, but its
      // physical bounds cross the date boundary, so it must remain unresolved.
      expect(table.rows.last.cells.first.text, 'AI');
      expect(table.rows.last.cells.first.hasUncertainColumn, isTrue);
      expect(table.rows.last.cells.first.resolvedReading, isNull);
      expect(table.rows.last.labelNeedsReview, isTrue);
    },
  );

  test(
    'confirmed cell reading stays blocked by uncertain physical position',
    () {
      const cell = RosterGridCell(
        text: 'A1 / AI',
        isAmbiguous: true,
        hasUncertainColumn: true,
        alternatives: [
          RosterReadingAlternative(text: 'A1'),
          RosterReadingAlternative(text: 'AI'),
        ],
        confirmedReading: 'A1',
      );

      expect(cell.resolvedReading, isNull);
    },
  );

  test('does not infer a roster from a plain event list', () {
    final result = parser.detect(const [
      OcrTextToken(
        text: '2026-11-17 09:00 17:00 Ramp shift',
        left: .1,
        top: .1,
        right: .9,
        bottom: .12,
      ),
    ]);

    expect(result.candidates, isEmpty);
  });

  test('does not mistake numeric shift codes for numbered date headers', () {
    const tokens = [
      OcrTextToken(text: 'A1', left: .55, top: .13, right: .59, bottom: .15),
      OcrTextToken(text: 'LO2', left: .67, top: .13, right: .73, bottom: .15),
      OcrTextToken(text: 'VS3', left: .79, top: .13, right: .84, bottom: .15),
      OcrTextToken(
        text: 'Person One',
        left: .02,
        top: .20,
        right: .13,
        bottom: .22,
      ),
    ];

    expect(parser.detect(tokens).candidates, isEmpty);
  });

  test('keeps separate same-date roster tables on one page', () {
    final first = _sampleGrid();
    final second = [
      const OcrTextToken(
        text: 'Mon',
        left: .17,
        top: .50,
        right: .23,
        bottom: .52,
      ),
      const OcrTextToken(
        text: 'Tue',
        left: .29,
        top: .50,
        right: .35,
        bottom: .52,
      ),
      const OcrTextToken(
        text: 'Wed',
        left: .41,
        top: .50,
        right: .48,
        bottom: .52,
      ),
      const OcrTextToken(
        text: '16th',
        left: .17,
        top: .53,
        right: .23,
        bottom: .55,
      ),
      const OcrTextToken(
        text: '17th',
        left: .29,
        top: .53,
        right: .35,
        bottom: .55,
      ),
      const OcrTextToken(
        text: '18th',
        left: .41,
        top: .53,
        right: .48,
        bottom: .55,
      ),
      const OcrTextToken(
        text: 'Person Three',
        left: .02,
        top: .60,
        right: .13,
        bottom: .62,
      ),
      const OcrTextToken(
        text: 'VS',
        left: .18,
        top: .60,
        right: .22,
        bottom: .62,
      ),
      const OcrTextToken(
        text: 'A1',
        left: .30,
        top: .60,
        right: .34,
        bottom: .62,
      ),
      const OcrTextToken(
        text: 'LO1',
        left: .42,
        top: .60,
        right: .46,
        bottom: .62,
      ),
    ];

    final result = parser.detect([...first, ...second]);

    expect(result.candidates, hasLength(2));
    expect(result.candidates.last.rows.single.label, 'Person Three');
  });

  test('declines two roster grids arranged side by side on one date row', () {
    const tokens = [
      OcrTextToken(text: '16', left: .08, top: .10, right: .12, bottom: .12),
      OcrTextToken(text: '17', left: .13, top: .10, right: .17, bottom: .12),
      OcrTextToken(text: '18', left: .18, top: .10, right: .22, bottom: .12),
      OcrTextToken(text: '16', left: .40, top: .10, right: .44, bottom: .12),
      OcrTextToken(text: '17', left: .45, top: .10, right: .49, bottom: .12),
      OcrTextToken(text: '18', left: .50, top: .10, right: .54, bottom: .12),
      OcrTextToken(
        text: 'Person One',
        left: .01,
        top: .20,
        right: .06,
        bottom: .22,
      ),
      OcrTextToken(text: 'A1', left: .09, top: .20, right: .11, bottom: .22),
      OcrTextToken(text: 'VS', left: .14, top: .20, right: .16, bottom: .22),
      OcrTextToken(text: 'LO1', left: .19, top: .20, right: .21, bottom: .22),
      OcrTextToken(
        text: 'Person Two',
        left: .32,
        top: .20,
        right: .37,
        bottom: .22,
      ),
      OcrTextToken(text: 'AA', left: .41, top: .20, right: .43, bottom: .22),
      OcrTextToken(text: 'PM', left: .46, top: .20, right: .48, bottom: .22),
      OcrTextToken(text: 'VA', left: .51, top: .20, right: .53, bottom: .22),
    ];

    expect(parser.detect(tokens).candidates, isEmpty);
  });

  test('declines side by side roster grids with separate date runs', () {
    const tokens = [
      OcrTextToken(text: '1', left: .06, top: .10, right: .10, bottom: .12),
      OcrTextToken(text: '2', left: .12, top: .10, right: .16, bottom: .12),
      OcrTextToken(text: '3', left: .18, top: .10, right: .22, bottom: .12),
      OcrTextToken(text: '4', left: .28, top: .10, right: .32, bottom: .12),
      OcrTextToken(text: '5', left: .34, top: .10, right: .38, bottom: .12),
      OcrTextToken(text: '6', left: .40, top: .10, right: .44, bottom: .12),
      OcrTextToken(
        text: 'Person One',
        left: .01,
        top: .20,
        right: .05,
        bottom: .22,
      ),
      OcrTextToken(text: 'A1', left: .07, top: .20, right: .09, bottom: .22),
      OcrTextToken(text: 'VS', left: .13, top: .20, right: .15, bottom: .22),
      OcrTextToken(text: 'LO1', left: .19, top: .20, right: .21, bottom: .22),
      OcrTextToken(
        text: 'Person Two',
        left: .23,
        top: .20,
        right: .27,
        bottom: .22,
      ),
      OcrTextToken(text: 'AA', left: .29, top: .20, right: .31, bottom: .22),
      OcrTextToken(text: 'PM', left: .35, top: .20, right: .37, bottom: .22),
      OcrTextToken(text: 'VA', left: .41, top: .20, right: .43, bottom: .22),
    ];

    expect(parser.detect(tokens).candidates, isEmpty);
  });

  test('keeps a name spill local instead of making every date ambiguous', () {
    const tokens = [
      OcrTextToken(text: '1', left: .06, top: .10, right: .10, bottom: .12),
      OcrTextToken(text: '2', left: .12, top: .10, right: .16, bottom: .12),
      OcrTextToken(text: '3', left: .18, top: .10, right: .22, bottom: .12),
      OcrTextToken(text: '4', left: .24, top: .10, right: .28, bottom: .12),
      OcrTextToken(text: '5', left: .30, top: .10, right: .34, bottom: .12),
      OcrTextToken(text: '6', left: .36, top: .10, right: .40, bottom: .12),
      OcrTextToken(
        text: 'Jordan',
        left: .005,
        top: .20,
        right: .035,
        bottom: .22,
      ),
      OcrTextToken(
        text: 'Example',
        left: .035,
        top: .20,
        right: .065,
        bottom: .22,
      ),
      OcrTextToken(text: 'X', left: .07, top: .20, right: .09, bottom: .22),
      OcrTextToken(text: 'VA', left: .13, top: .20, right: .15, bottom: .22),
      OcrTextToken(text: 'X', left: .19, top: .20, right: .21, bottom: .22),
      OcrTextToken(text: 'D1', left: .25, top: .20, right: .27, bottom: .22),
      OcrTextToken(text: 'DL', left: .31, top: .20, right: .33, bottom: .22),
      OcrTextToken(text: 'A', left: .37, top: .20, right: .39, bottom: .22),
    ];

    final table = parser.detect(tokens).candidates.single;

    expect(table.rows.single.cells.map((cell) => cell.text), [
      'Example X',
      'VA',
      'X',
      'D1',
      'DL',
      'A',
    ]);
    expect(
      table.rows.single.cells.skip(1).every((cell) => !cell.isAmbiguous),
      isTrue,
    );
  });

  test('ignores name-like reference text beyond the roster table', () {
    final tokens = [
      ..._sampleGrid(),
      const OcrTextToken(
        text: 'Shared',
        left: .54,
        top: .20,
        right: .59,
        bottom: .22,
      ),
      const OcrTextToken(
        text: 'Coverage',
        left: .595,
        top: .20,
        right: .66,
        bottom: .22,
      ),
    ];

    final table = parser.detect(tokens).candidates.single;

    expect(table.rows.first.cells.map((cell) => cell.text), [
      'A1',
      'OFF',
      'VS',
    ]);
    expect(table.rows.first.cells.every((cell) => !cell.isAmbiguous), isTrue);
  });

  test('keeps rows with an embedded second staff label fully unresolved', () {
    const tokens = [
      OcrTextToken(text: '1', left: .06, top: .10, right: .10, bottom: .12),
      OcrTextToken(text: '2', left: .12, top: .10, right: .16, bottom: .12),
      OcrTextToken(text: '3', left: .18, top: .10, right: .22, bottom: .12),
      OcrTextToken(text: '4', left: .24, top: .10, right: .28, bottom: .12),
      OcrTextToken(text: '5', left: .30, top: .10, right: .34, bottom: .12),
      OcrTextToken(text: '6', left: .36, top: .10, right: .40, bottom: .12),
      OcrTextToken(
        text: 'Person One',
        left: .01,
        top: .20,
        right: .04,
        bottom: .22,
      ),
      OcrTextToken(text: 'A1', left: .07, top: .20, right: .09, bottom: .22),
      OcrTextToken(text: 'VS', left: .13, top: .20, right: .15, bottom: .22),
      OcrTextToken(text: 'LO1', left: .19, top: .20, right: .21, bottom: .22),
      OcrTextToken(
        text: 'Person',
        left: .225,
        top: .20,
        right: .24,
        bottom: .22,
      ),
      OcrTextToken(text: 'Two', left: .242, top: .20, right: .255, bottom: .22),
      OcrTextToken(text: 'AA', left: .25, top: .20, right: .27, bottom: .22),
      OcrTextToken(text: 'PM', left: .31, top: .20, right: .33, bottom: .22),
      OcrTextToken(text: 'VA', left: .37, top: .20, right: .39, bottom: .22),
    ];

    final table = parser.detect(tokens).candidates.single;

    expect(table.rows.single.cells.every((cell) => cell.isAmbiguous), isTrue);
  });

  test('keeps an all-caps embedded staff label fully unresolved', () {
    const tokens = [
      OcrTextToken(text: '1', left: .06, top: .10, right: .10, bottom: .12),
      OcrTextToken(text: '2', left: .12, top: .10, right: .16, bottom: .12),
      OcrTextToken(text: '3', left: .18, top: .10, right: .22, bottom: .12),
      OcrTextToken(text: '4', left: .24, top: .10, right: .28, bottom: .12),
      OcrTextToken(text: '5', left: .30, top: .10, right: .34, bottom: .12),
      OcrTextToken(text: '6', left: .36, top: .10, right: .40, bottom: .12),
      OcrTextToken(
        text: 'PERSON ONE',
        left: .01,
        top: .20,
        right: .04,
        bottom: .22,
      ),
      OcrTextToken(text: 'A1', left: .07, top: .20, right: .09, bottom: .22),
      OcrTextToken(text: 'VS', left: .13, top: .20, right: .15, bottom: .22),
      OcrTextToken(text: 'LO1', left: .19, top: .20, right: .21, bottom: .22),
      OcrTextToken(
        text: 'CHARLIE',
        left: .225,
        top: .20,
        right: .245,
        bottom: .22,
      ),
      OcrTextToken(
        text: 'DELTA',
        left: .247,
        top: .20,
        right: .275,
        bottom: .22,
      ),
      OcrTextToken(text: 'AA', left: .25, top: .20, right: .27, bottom: .22),
      OcrTextToken(text: 'PM', left: .31, top: .20, right: .33, bottom: .22),
      OcrTextToken(text: 'VA', left: .37, top: .20, right: .39, bottom: .22),
    ];

    final table = parser.detect(tokens).candidates.single;

    expect(table.rows.single.cells.every((cell) => cell.isAmbiguous), isTrue);
  });

  test('keeps an initial and all-caps surname fully unresolved', () {
    const tokens = [
      OcrTextToken(text: '1', left: .06, top: .10, right: .10, bottom: .12),
      OcrTextToken(text: '2', left: .12, top: .10, right: .16, bottom: .12),
      OcrTextToken(text: '3', left: .18, top: .10, right: .22, bottom: .12),
      OcrTextToken(text: '4', left: .24, top: .10, right: .28, bottom: .12),
      OcrTextToken(text: '5', left: .30, top: .10, right: .34, bottom: .12),
      OcrTextToken(text: '6', left: .36, top: .10, right: .40, bottom: .12),
      OcrTextToken(
        text: 'Person One',
        left: .01,
        top: .20,
        right: .04,
        bottom: .22,
      ),
      OcrTextToken(text: 'A1', left: .07, top: .20, right: .09, bottom: .22),
      OcrTextToken(text: 'VS', left: .13, top: .20, right: .15, bottom: .22),
      OcrTextToken(text: 'LO1', left: .19, top: .20, right: .21, bottom: .22),
      OcrTextToken(text: 'K', left: .225, top: .20, right: .228, bottom: .22),
      OcrTextToken(
        text: 'MORGAN',
        left: .230,
        top: .20,
        right: .258,
        bottom: .22,
      ),
      OcrTextToken(text: 'AA', left: .25, top: .20, right: .27, bottom: .22),
      OcrTextToken(text: 'PM', left: .31, top: .20, right: .33, bottom: .22),
      OcrTextToken(text: 'VA', left: .37, top: .20, right: .39, bottom: .22),
    ];

    final table = parser.detect(tokens).candidates.single;

    expect(table.rows.single.cells.every((cell) => cell.isAmbiguous), isTrue);
  });

  test('does not flag adjacent short uppercase shift codes as a name', () {
    const tokens = [
      OcrTextToken(text: '1', left: .06, top: .10, right: .10, bottom: .12),
      OcrTextToken(text: '2', left: .12, top: .10, right: .16, bottom: .12),
      OcrTextToken(text: '3', left: .18, top: .10, right: .22, bottom: .12),
      OcrTextToken(text: '4', left: .24, top: .10, right: .28, bottom: .12),
      OcrTextToken(text: '5', left: .30, top: .10, right: .34, bottom: .12),
      OcrTextToken(text: '6', left: .36, top: .10, right: .40, bottom: .12),
      OcrTextToken(
        text: 'Person One',
        left: .01,
        top: .20,
        right: .04,
        bottom: .22,
      ),
      OcrTextToken(text: 'A1', left: .07, top: .20, right: .09, bottom: .22),
      OcrTextToken(text: 'LAVS', left: .13, top: .20, right: .15, bottom: .22),
      OcrTextToken(text: 'OFF', left: .153, top: .20, right: .170, bottom: .22),
      OcrTextToken(text: 'LO1', left: .19, top: .20, right: .21, bottom: .22),
      OcrTextToken(text: 'AA', left: .25, top: .20, right: .27, bottom: .22),
      OcrTextToken(text: 'PM', left: .31, top: .20, right: .33, bottom: .22),
      OcrTextToken(text: 'VA', left: .37, top: .20, right: .39, bottom: .22),
    ];

    final table = parser.detect(tokens).candidates.single;

    expect(table.rows.single.cells.every((cell) => !cell.isAmbiguous), isTrue);
  });

  test('offers positioned OCR with two date columns as manual recovery', () {
    const tokens = [
      OcrTextToken(
        text: 'Nov 23, 2026',
        left: .18,
        top: .10,
        right: .29,
        bottom: .12,
      ),
      OcrTextToken(
        text: 'Nov 24, 2026',
        left: .42,
        top: .10,
        right: .53,
        bottom: .12,
      ),
      OcrTextToken(
        text: 'Synthetic Staff',
        left: .02,
        top: .20,
        right: .13,
        bottom: .22,
      ),
      OcrTextToken(text: 'A1', left: .20, top: .20, right: .23, bottom: .22),
      OcrTextToken(text: 'OFF', left: .44, top: .20, right: .48, bottom: .22),
      OcrTextToken(
        text: 'Another Staff',
        left: .02,
        top: .28,
        right: .13,
        bottom: .30,
      ),
      OcrTextToken(text: 'VA', left: .20, top: .28, right: .23, bottom: .30),
      OcrTextToken(text: 'A1', left: .44, top: .28, right: .48, bottom: .30),
    ];

    expect(parser.detect(tokens).candidates, isEmpty);
    final recovery = parser.detectManualRecovery(tokens);

    expect(recovery.candidates, hasLength(1));
    expect(recovery.candidates.single.isManualRecovery, isTrue);
    expect(
      recovery.candidates.single.headerText,
      'Nov 23, 2026 · Nov 24, 2026',
    );
    expect(recovery.candidates.single.rows.map((row) => row.label), [
      'Synthetic Staff',
      'Another Staff',
    ]);
    expect(
      recovery.candidates.single.rows.first.cells.map((cell) => cell.text),
      ['A1', 'OFF'],
    );
  });

  test(
    'manual recovery accepts two sparse date columns across a roster period',
    () {
      const tokens = [
        OcrTextToken(
          text: 'Dec 1, 2026',
          left: .18,
          top: .10,
          right: .29,
          bottom: .12,
        ),
        OcrTextToken(
          text: 'Dec 15, 2026',
          left: .62,
          top: .10,
          right: .73,
          bottom: .12,
        ),
        OcrTextToken(
          text: 'Synthetic Staff',
          left: .02,
          top: .20,
          right: .13,
          bottom: .22,
        ),
        OcrTextToken(text: 'A1', left: .20, top: .20, right: .23, bottom: .22),
        OcrTextToken(text: 'VC', left: .64, top: .20, right: .68, bottom: .22),
        OcrTextToken(
          text: 'Another Staff',
          left: .02,
          top: .28,
          right: .13,
          bottom: .30,
        ),
        OcrTextToken(text: 'VA', left: .20, top: .28, right: .23, bottom: .30),
        OcrTextToken(text: 'A1', left: .64, top: .28, right: .68, bottom: .30),
      ];

      final recovery = parser.detectManualRecovery(tokens);

      expect(recovery.candidates, hasLength(1));
      expect(recovery.candidates.single.isManualRecovery, isTrue);
      expect(
        recovery.candidates.single.columns.map((column) => column.dayNumber),
        [1, 15],
      );
      expect(recovery.candidates.single.rows.map((row) => row.label), [
        'Synthetic Staff',
        'Another Staff',
      ]);
    },
  );

  test('does not treat a roster title date range as two schedule columns', () {
    const tokens = [
      OcrTextToken(
        text: 'DEPARTMENT',
        left: .01,
        top: .10,
        right: .13,
        bottom: .12,
      ),
      OcrTextToken(text: 'RAMP', left: .14, top: .10, right: .19, bottom: .12),
      OcrTextToken(
        text: 'ROSTER',
        left: .20,
        top: .10,
        right: .27,
        bottom: .12,
      ),
      OcrTextToken(
        text: 'DECEMBER',
        left: .28,
        top: .10,
        right: .39,
        bottom: .12,
      ),
      OcrTextToken(text: '1ST', left: .40, top: .10, right: .44, bottom: .12),
      OcrTextToken(text: 'TILL', left: .45, top: .10, right: .50, bottom: .12),
      OcrTextToken(text: '15TH', left: .51, top: .10, right: .56, bottom: .12),
      OcrTextToken(text: '2026', left: .57, top: .10, right: .63, bottom: .12),
      OcrTextToken(
        text: 'Synthetic Staff',
        left: .02,
        top: .20,
        right: .14,
        bottom: .22,
      ),
      OcrTextToken(text: 'A1', left: .42, top: .20, right: .45, bottom: .22),
      OcrTextToken(text: 'VA', left: .53, top: .20, right: .56, bottom: .22),
      OcrTextToken(
        text: 'Another Staff',
        left: .02,
        top: .28,
        right: .14,
        bottom: .30,
      ),
      OcrTextToken(text: 'OFF', left: .42, top: .28, right: .46, bottom: .30),
      OcrTextToken(text: 'A1', left: .53, top: .28, right: .56, bottom: .30),
    ];

    final recovery = parser.detectManualRecovery(tokens);

    expect(recovery.candidates, isEmpty);
  });

  test(
    'does not join a split date-range title into sparse schedule columns',
    () {
      const tokens = [
        OcrTextToken(
          text: 'December 1st',
          left: .28,
          top: .10,
          right: .43,
          bottom: .12,
        ),
        OcrTextToken(
          text: '15th',
          left: .51,
          top: .10,
          right: .56,
          bottom: .12,
        ),
        OcrTextToken(
          text: 'TILL',
          left: .44,
          top: .13,
          right: .50,
          bottom: .15,
        ),
        OcrTextToken(
          text: '2026',
          left: .57,
          top: .13,
          right: .63,
          bottom: .15,
        ),
        OcrTextToken(
          text: 'Synthetic Staff',
          left: .02,
          top: .20,
          right: .14,
          bottom: .22,
        ),
        OcrTextToken(text: 'A1', left: .40, top: .20, right: .45, bottom: .22),
        OcrTextToken(text: 'VA', left: .53, top: .20, right: .56, bottom: .22),
        OcrTextToken(
          text: 'Another Staff',
          left: .02,
          top: .28,
          right: .14,
          bottom: .30,
        ),
        OcrTextToken(text: 'OFF', left: .40, top: .28, right: .46, bottom: .30),
        OcrTextToken(text: 'A1', left: .53, top: .28, right: .56, bottom: .30),
      ];

      expect(parser.detectManualRecovery(tokens).candidates, isEmpty);
    },
  );

  test('ignores OCR-confused range wording in a roster title', () {
    const tokens = [
      OcrTextToken(
        text: 'DEPARTMENT',
        left: .01,
        top: .10,
        right: .13,
        bottom: .12,
      ),
      OcrTextToken(text: 'RAMP', left: .14, top: .10, right: .19, bottom: .12),
      OcrTextToken(
        text: 'ROSTER',
        left: .20,
        top: .10,
        right: .27,
        bottom: .12,
      ),
      OcrTextToken(
        text: 'DECEMBER',
        left: .28,
        top: .10,
        right: .39,
        bottom: .12,
      ),
      OcrTextToken(text: '1ST', left: .40, top: .10, right: .44, bottom: .12),
      OcrTextToken(text: 'T1LL', left: .45, top: .10, right: .50, bottom: .12),
      OcrTextToken(text: '15TH', left: .51, top: .10, right: .56, bottom: .12),
      OcrTextToken(text: '2026', left: .57, top: .10, right: .63, bottom: .12),
      OcrTextToken(
        text: 'Synthetic Staff',
        left: .02,
        top: .20,
        right: .14,
        bottom: .22,
      ),
      OcrTextToken(text: 'A1', left: .42, top: .20, right: .45, bottom: .22),
      OcrTextToken(text: 'VA', left: .53, top: .20, right: .56, bottom: .22),
      OcrTextToken(
        text: 'Another Staff',
        left: .02,
        top: .28,
        right: .14,
        bottom: .30,
      ),
      OcrTextToken(text: 'OFF', left: .42, top: .28, right: .46, bottom: .30),
      OcrTextToken(text: 'A1', left: .53, top: .28, right: .56, bottom: .30),
    ];

    expect(parser.detectManualRecovery(tokens).candidates, isEmpty);
  });

  test('detects the roster grid without numeric legend panel columns', () {
    final centers = List.generate(15, (index) => .16 + index * .028);
    final tokens = <OcrTextToken>[
      const OcrTextToken(
        text: 'NAME',
        left: .02,
        top: .08,
        right: .10,
        bottom: .095,
      ),
      for (var index = 0; index < centers.length; index++)
        OcrTextToken(
          text: '${index + 1}',
          left: centers[index] - .006,
          top: .08,
          right: centers[index] + .006,
          bottom: .095,
        ),
      // This separate right-hand panel contains numeric legend details on the
      // same visual band. They must not become extra roster date columns.
      for (final (index, value) in [(0, '8'), (1, '12'), (2, '16')])
        OcrTextToken(
          text: value,
          left: .78 + index * .07,
          top: .08,
          right: .81 + index * .07,
          bottom: .095,
        ),
      for (final (rowIndex, name) in [
        (0, 'Synthetic Staff One'),
        (1, 'Synthetic Staff Two'),
      ]) ...[
        OcrTextToken(
          text: name,
          left: .01,
          top: .14 + rowIndex * .03,
          right: .12,
          bottom: .155 + rowIndex * .03,
        ),
        for (var index = 0; index < centers.length; index++)
          OcrTextToken(
            text: index.isEven ? 'A1' : 'OFF',
            left: centers[index] - .009,
            top: .14 + rowIndex * .03,
            right: centers[index] + .009,
            bottom: .155 + rowIndex * .03,
          ),
      ],
    ];

    final detected = parser.detect(tokens);

    expect(detected.candidates, hasLength(1));
    expect(detected.candidates.single.columns, hasLength(15));
    expect(
      detected.candidates.single.columns.map((column) => column.dayNumber),
      [for (var day = 1; day <= 15; day++) day],
    );
    expect(detected.candidates.single.rows.map((row) => row.label), [
      'Synthetic Staff One',
      'Synthetic Staff Two',
    ]);
  });

  test(
    'keeps a roster with one missed date header and flags adjacent cells',
    () {
      const centers = [.15, .25, .45, .55];
      final tokens = <OcrTextToken>[
        for (var index = 0; index < centers.length; index++)
          OcrTextToken(
            text: ['1', '2', '4', '5'][index],
            left: centers[index] - .006,
            top: .08,
            right: centers[index] + .006,
            bottom: .095,
          ),
        const OcrTextToken(
          text: 'Synthetic Staff',
          left: .01,
          top: .14,
          right: .09,
          bottom: .155,
        ),
        for (final center in [.15, .25, .35, .45, .55])
          OcrTextToken(
            text: 'A1',
            left: center - .009,
            top: .14,
            right: center + .009,
            bottom: .155,
          ),
      ];

      final detected = parser.detect(tokens);

      expect(detected.candidates, hasLength(1));
      expect(
        detected.candidates.single.columns.map((column) => column.dayNumber),
        [1, 2, 4, 5],
      );
      final row = detected.candidates.single.rows.single;
      expect(row.cells.first.isAmbiguous, isFalse);
      expect(row.cells[1].isAmbiguous, isTrue);
      expect(row.cells[2].isAmbiguous, isTrue);
      expect(row.cells.last.isAmbiguous, isFalse);
    },
  );

  test('recovers a missing middle header without shifting roster cells', () {
    final table = parser.detect(_gridWithMissedHeaders({3})).candidates.single;

    expect(table.columns, hasLength(15));
    expect(table.columns.map((column) => column.dayNumber), [
      for (var day = 1; day <= 15; day++) day,
    ]);
    expect(table.columns[3].needsDateConfirmation, isFalse);
    expect(table.columns[2].needsDateConfirmation, isFalse);
    expect(table.columns[4].needsDateConfirmation, isFalse);
    for (final row in table.rows) {
      expect(row.cells, hasLength(15));
      expect(row.cells[2].text, 'D03');
      expect(row.cells[3].text, 'D04');
      expect(row.cells[4].text, 'D05');
      expect(row.cells[3].isAmbiguous, isFalse);
    }
    expect(parser.mapDates(table, DateTime(2026, 12, 1)), [
      for (var day = 1; day <= 15; day++) DateTime(2026, 12, day),
    ]);
  });

  test(
    'resumes a saved, strongly supported middle date without a second review',
    () {
      const candidate = RosterGridCandidate(
        page: 0,
        headerTop: .1,
        columns: [
          RosterGridColumn(dayNumber: 3),
          RosterGridColumn(dayNumber: 4, needsDateConfirmation: true),
          RosterGridColumn(dayNumber: 5),
        ],
        rows: [
          RosterGridRow(
            label: 'Synthetic Staff A',
            cells: [
              RosterGridCell(text: 'A1', isAmbiguous: false),
              RosterGridCell(text: 'D04', isAmbiguous: false),
              RosterGridCell(text: 'A1', isAmbiguous: false),
            ],
          ),
          RosterGridRow(
            label: 'Synthetic Staff B',
            cells: [
              RosterGridCell(text: 'B1', isAmbiguous: false),
              RosterGridCell(text: 'D04', isAmbiguous: false),
              RosterGridCell(text: 'B1', isAmbiguous: false),
            ],
          ),
        ],
      );

      final resumed = parser.normalizeRecoveredDateReviews(candidate);

      expect(resumed.columns[1].needsDateConfirmation, isFalse);
    },
  );

  test(
    'keeps saved edge or unsupported date reviews for manual confirmation',
    () {
      const edge = RosterGridCandidate(
        page: 0,
        headerTop: .1,
        columns: [
          RosterGridColumn(dayNumber: 1, needsDateConfirmation: true),
          RosterGridColumn(dayNumber: 2),
        ],
        rows: [
          RosterGridRow(
            label: 'Synthetic Staff A',
            cells: [
              RosterGridCell(text: 'A1', isAmbiguous: false),
              RosterGridCell(text: 'B1', isAmbiguous: false),
            ],
          ),
          RosterGridRow(
            label: 'Synthetic Staff B',
            cells: [
              RosterGridCell(text: 'A1', isAmbiguous: false),
              RosterGridCell(text: 'B1', isAmbiguous: false),
            ],
          ),
        ],
      );
      const unsupported = RosterGridCandidate(
        page: 0,
        headerTop: .1,
        columns: [
          RosterGridColumn(dayNumber: 3),
          RosterGridColumn(dayNumber: 4, needsDateConfirmation: true),
          RosterGridColumn(dayNumber: 5),
        ],
        rows: [
          RosterGridRow(
            label: 'Synthetic Staff A',
            cells: [
              RosterGridCell(text: 'A1', isAmbiguous: false),
              RosterGridCell(text: 'D04', isAmbiguous: false),
              RosterGridCell(text: 'A1', isAmbiguous: false),
            ],
          ),
        ],
      );

      expect(
        parser
            .normalizeRecoveredDateReviews(edge)
            .columns
            .first
            .needsDateConfirmation,
        isTrue,
      );
      expect(
        parser
            .normalizeRecoveredDateReviews(unsupported)
            .columns[1]
            .needsDateConfirmation,
        isTrue,
      );
    },
  );

  test(
    'recovers two consecutive missed headers when geometry supports them',
    () {
      final table = parser
          .detect(_gridWithMissedHeaders({3, 4}))
          .candidates
          .single;

      expect(table.columns.map((column) => column.dayNumber), [
        for (var day = 1; day <= 15; day++) day,
      ]);
      expect(
        table.columns.where((column) => column.needsDateConfirmation).length,
        0,
      );
      for (final row in table.rows) {
        expect(row.cells[2].text, 'D03');
        expect(row.cells[3].text, 'D04');
        expect(row.cells[4].text, 'D05');
        expect(row.cells[5].text, 'D06');
      }
    },
  );

  test('does not infer a date for an intentional blank header gap', () {
    final centers = List.generate(15, (index) => .15 + index * .028);
    final visibleDays = [
      for (var day = 1; day <= 15; day++)
        if (day != 4) day,
    ];
    final tokens = <OcrTextToken>[
      for (var index = 0; index < visibleDays.length; index++)
        OcrTextToken(
          text: '${visibleDays[index]}',
          left: centers[index] - .005,
          top: .08,
          right: centers[index] + .005,
          bottom: .095,
        ),
      for (var rowIndex = 0; rowIndex < 2; rowIndex++) ...[
        OcrTextToken(
          text: 'Synthetic Staff ${rowIndex + 1}',
          left: .01,
          top: .14 + rowIndex * .04,
          right: .09,
          bottom: .155 + rowIndex * .04,
        ),
        for (var index = 0; index < visibleDays.length; index++)
          OcrTextToken(
            text: 'D${visibleDays[index].toString().padLeft(2, '0')}',
            left: centers[index] - .005,
            top: .14 + rowIndex * .04,
            right: centers[index] + .005,
            bottom: .155 + rowIndex * .04,
          ),
      ],
    ];

    final columns = parser.detect(tokens).candidates.single.columns;

    expect(columns, hasLength(14));
    expect(columns.any((column) => column.needsDateConfirmation), isFalse);
  });

  test('preserves an unresolved date gap when another gap is recovered', () {
    final tokens = _gridWithMissedHeaders({3, 8})
        .where((token) => !(token.text == 'D09' && token.top > .17))
        .toList();

    final table = parser.detect(tokens).candidates.single;

    expect(table.columns.map((column) => column.dayNumber), [
      1,
      2,
      3,
      4,
      5,
      6,
      7,
      8,
      10,
      11,
      12,
      13,
      14,
      15,
    ]);
    expect(
      table.rows.every(
        (row) =>
            row.cells[7].hasUncertainColumn && row.cells[8].hasUncertainColumn,
      ),
      isTrue,
      reason: 'The unsupported missing day 5 must remain visible for review.',
    );
  });

  test('does not guess missing first or last dates without edge evidence', () {
    for (final missingDay in [1, 15]) {
      final centers = List.generate(15, (index) => .15 + index * .028);
      final tokens = <OcrTextToken>[
        for (var day = 1; day <= 15; day++)
          if (day != missingDay)
            OcrTextToken(
              text: '$day',
              left: centers[day - 1] - .005,
              top: .08,
              right: centers[day - 1] + .005,
              bottom: .095,
            ),
        for (var rowIndex = 0; rowIndex < 2; rowIndex++) ...[
          OcrTextToken(
            text: 'Synthetic Staff ${rowIndex + 1}',
            left: .01,
            top: .14 + rowIndex * .04,
            right: .09,
            bottom: .155 + rowIndex * .04,
          ),
          for (var day = 1; day <= 15; day++)
            OcrTextToken(
              text: 'D${day.toString().padLeft(2, '0')}',
              left: centers[day - 1] - .005,
              top: .14 + rowIndex * .04,
              right: centers[day - 1] + .005,
              bottom: .155 + rowIndex * .04,
            ),
        ],
      ];

      final columns = parser.detect(tokens).candidates.single.columns;

      expect(columns, hasLength(14), reason: 'Missing edge date $missingDay');
      expect(columns.any((column) => column.needsDateConfirmation), isFalse);
    }
  });

  test('marks missing edge dates for confirmation when an explicit range and aligned staff rows support them', () {
    const dayCount = 15;
    const spacing = .045;
    final centers = [
      for (var index = 0; index < dayCount; index++) .14 + index * spacing,
    ];
    final tokens = <OcrTextToken>[
      const OcrTextToken(
        text: 'December 1st till 15th roster 2026',
        left: .12,
        top: .02,
        right: .45,
        bottom: .04,
      ),
      for (final day in [14, 15])
        OcrTextToken(
          text: '$day',
          left: centers[day - 1] - .006,
          top: .08,
          right: centers[day - 1] + .006,
          bottom: .095,
        ),
      for (var rowIndex = 0; rowIndex < 3; rowIndex++) ...[
        OcrTextToken(
          text: 'Synthetic Staff ${rowIndex + 1}',
          left: .01,
          top: .14 + rowIndex * .04,
          right: .10,
          bottom: .155 + rowIndex * .04,
        ),
        for (var column = 0; column < dayCount; column++)
          OcrTextToken(
            text: 'D${(column + 1).toString().padLeft(2, '0')}',
            left: centers[column] - .008,
            top: .14 + rowIndex * .04,
            right: centers[column] + .008,
            bottom: .155 + rowIndex * .04,
          ),
      ],
    ];

    final detection = parser.detect(tokens);

    expect(detection.candidates, hasLength(1));
    final table = detection.candidates.single;
    expect(table.columns.map((column) => column.dayNumber), [
      for (var day = 1; day <= dayCount; day++) day,
    ]);
    expect(
      table.columns
          .where((column) => column.needsDateConfirmation)
          .map((column) => column.dayNumber),
      [for (var day = 1; day <= 13; day++) day],
    );
    expect(table.rows, hasLength(3));
    for (final row in table.rows) {
      expect(row.cells, hasLength(dayCount));
      expect(row.cells.first.text, 'D01');
      expect(row.cells[13].text, 'D14');
      expect(row.cells.last.text, 'D15');
    }
  });

  test('does not infer edge dates from a range without aligned staff rows', () {
    final tokens = <OcrTextToken>[
      const OcrTextToken(
        text: 'December 1st till 15th roster 2026',
        left: .12,
        top: .02,
        right: .45,
        bottom: .04,
      ),
      for (final entry in [(14, .725), (15, .770)])
        OcrTextToken(
          text: '${entry.$1}',
          left: entry.$2 - .006,
          top: .08,
          right: entry.$2 + .006,
          bottom: .095,
        ),
      OcrTextToken(
        text: 'Synthetic Staff',
        left: .01,
        top: .14,
        right: .10,
        bottom: .155,
      ),
      OcrTextToken(
        text: 'D14',
        left: .725 - .008,
        top: .14,
        right: .725 + .008,
        bottom: .155,
      ),
      OcrTextToken(
        text: 'D15',
        left: .770 - .008,
        top: .14,
        right: .770 + .008,
        bottom: .155,
      ),
    ];

    expect(parser.detect(tokens).candidates, isEmpty);
  });

  test('does not treat cross-month range endpoints as a two-day roster', () {
    final tokens = <OcrTextToken>[
      const OcrTextToken(
        text: 'November 25 till December 5 roster 2026',
        left: .12,
        top: .02,
        right: .55,
        bottom: .04,
      ),
      for (final entry in [(25, .20), (5, .75)])
        OcrTextToken(
          text: '${entry.$1}',
          left: entry.$2 - .006,
          top: .08,
          right: entry.$2 + .006,
          bottom: .095,
        ),
      for (var rowIndex = 0; rowIndex < 2; rowIndex++) ...[
        OcrTextToken(
          text: 'Synthetic Staff ${rowIndex + 1}',
          left: .01,
          top: .14 + rowIndex * .04,
          right: .10,
          bottom: .155 + rowIndex * .04,
        ),
        for (final entry in [(25, .20), (5, .75)])
          OcrTextToken(
            text: 'D${entry.$1}',
            left: entry.$2 - .008,
            top: .14 + rowIndex * .04,
            right: entry.$2 + .008,
            bottom: .155 + rowIndex * .04,
          ),
      ],
    ];

    expect(parser.detect(tokens).candidates, isEmpty);
    expect(parser.detectManualRecovery(tokens).candidates, isEmpty);
  });

  test(
    'recovers a missing date inside an explicitly labeled cross-month roster',
    () {
      const dayCount = 11;
      const spacing = .045;
      final centers = [
        for (var index = 0; index < dayCount; index++) .25 + index * spacing,
      ];
      final dates = [
        for (var offset = 0; offset < dayCount; offset++)
          DateTime(2026, 11, 25 + offset),
      ];
      const missingOffset = 7; // December 2.
      final tokens = <OcrTextToken>[
        const OcrTextToken(
          text: 'November 25 till December 5 roster 2026',
          left: .12,
          top: .02,
          right: .62,
          bottom: .04,
        ),
        for (var index = 0; index < dayCount; index++)
          if (index != missingOffset)
            OcrTextToken(
              text: '${dates[index].day}',
              left: centers[index] - .006,
              top: .08,
              right: centers[index] + .006,
              bottom: .095,
            ),
        for (var rowIndex = 0; rowIndex < 3; rowIndex++) ...[
          OcrTextToken(
            text: 'Synthetic Staff ${rowIndex + 1}',
            left: .01,
            top: .14 + rowIndex * .04,
            right: .10,
            bottom: .155 + rowIndex * .04,
          ),
          for (var index = 0; index < dayCount; index++)
            OcrTextToken(
              text: 'S${index + 1}',
              left: centers[index] - .008,
              top: .14 + rowIndex * .04,
              right: centers[index] + .008,
              bottom: .155 + rowIndex * .04,
            ),
        ],
      ];

      final detected = parser.detect(tokens);

      expect(detected.candidates, hasLength(1));
      final table = detected.candidates.single;
      expect(
        table.columns.map(
          (column) => (column.year, column.month, column.dayNumber),
        ),
        dates.map((date) => (date.year, date.month, date.day)),
      );
      expect(
        table.columns
            .where((column) => column.needsDateConfirmation)
            .map((column) => (column.month, column.dayNumber)),
        [(12, 2)],
      );
      expect(table.rows, hasLength(3));
      expect(table.rows.every((row) => row.cells.length == dayCount), isTrue);
    },
  );

  test('recovered explicit date columns cross month boundaries correctly', () {
    const spacing = .05;
    final centers = [
      for (var index = 0; index < 6; index++) .25 + index * spacing,
    ];
    const printedDates = {
      0: '2026-11-28',
      1: '2026-11-29',
      2: '2026-11-30',
      4: '2026-12-02',
      5: '2026-12-03',
    };
    final tokens = <OcrTextToken>[
      for (final entry in printedDates.entries)
        OcrTextToken(
          text: entry.value,
          left: centers[entry.key] - .018,
          top: .08,
          right: centers[entry.key] + .018,
          bottom: .095,
        ),
      for (var rowIndex = 0; rowIndex < 3; rowIndex++) ...[
        OcrTextToken(
          text: 'Synthetic Staff ${rowIndex + 1}',
          left: .01,
          top: .14 + rowIndex * .04,
          right: .12,
          bottom: .155 + rowIndex * .04,
        ),
        for (var columnIndex = 0; columnIndex < centers.length; columnIndex++)
          OcrTextToken(
            text: 'S${columnIndex + 1}',
            left: centers[columnIndex] - .009,
            top: .14 + rowIndex * .04,
            right: centers[columnIndex] + .009,
            bottom: .155 + rowIndex * .04,
          ),
      ],
    ];

    final detected = parser.detect(tokens);

    expect(detected.candidates, hasLength(1));
    final columns = detected.candidates.single.columns;
    expect(
      columns.map((column) => (column.year, column.month, column.dayNumber)),
      [
        (2026, 11, 28),
        (2026, 11, 29),
        (2026, 11, 30),
        (2026, 12, 1),
        (2026, 12, 2),
        (2026, 12, 3),
      ],
    );
    expect(columns[3].needsDateConfirmation, isTrue);
    expect(
      parser.mapDates(
        detected.candidates.single,
        DateTime(2026, 11, 28),
        dateOverrides: {3: DateTime(2026, 12, 1)},
      ),
      [
        DateTime(2026, 11, 28),
        DateTime(2026, 11, 29),
        DateTime(2026, 11, 30),
        DateTime(2026, 12, 1),
        DateTime(2026, 12, 2),
        DateTime(2026, 12, 3),
      ],
    );
  });

  test('does not infer a column when a middle gap has irregular spacing', () {
    final tokens = _gridWithMissedHeaders({3}).map((token) {
      if (token.top < .1 && token.text == '5') {
        return OcrTextToken(
          text: token.text,
          left: token.left - .012,
          top: token.top,
          right: token.right - .012,
          bottom: token.bottom,
          page: token.page,
        );
      }
      return token;
    }).toList();

    final detection = parser.detect(tokens);

    expect(detection.candidates, isNotEmpty);
    expect(
      detection.candidates.first.columns.any(
        (column) => column.needsDateConfirmation,
      ),
      isFalse,
    );
  });

  test(
    'recovers two separate missed headers without moving adjacent cells',
    () {
      final table = parser
          .detect(_gridWithMissedHeaders({4, 7}))
          .candidates
          .single;

      expect(table.columns.map((column) => column.dayNumber), [
        for (var day = 1; day <= 15; day++) day,
      ]);
      expect([
        for (var index = 0; index < table.columns.length; index++)
          if (table.columns[index].needsDateConfirmation) index,
      ], isEmpty);
      for (final row in table.rows) {
        expect(row.cells, hasLength(15));
        for (var index = 0; index < row.cells.length; index++) {
          expect(
            row.cells[index].text,
            'D${(index + 1).toString().padLeft(2, '0')}',
          );
        }
      }
    },
  );

  test('gets month and year from a title with a date range between them', () {
    final tokens = [
      OcrTextToken(
        text: 'DECEMBER',
        left: .10,
        top: .02,
        right: .18,
        bottom: .035,
      ),
      OcrTextToken(text: '1ST', left: .20, top: .02, right: .23, bottom: .035),
      OcrTextToken(text: 'TILL', left: .25, top: .02, right: .29, bottom: .035),
      OcrTextToken(text: '15TH', left: .31, top: .02, right: .36, bottom: .035),
      OcrTextToken(text: '2026', left: .38, top: .02, right: .43, bottom: .035),
      OcrTextToken(
        text: 'STAFF',
        left: .01,
        top: .08,
        right: .09,
        bottom: .095,
      ),
      for (var index = 0; index < 3; index++)
        OcrTextToken(
          text: '${index + 1}',
          left: .20 + index * .10,
          top: .08,
          right: .22 + index * .10,
          bottom: .095,
        ),
      const OcrTextToken(
        text: 'Synthetic Staff',
        left: .01,
        top: .14,
        right: .12,
        bottom: .155,
      ),
      for (var index = 0; index < 3; index++)
        OcrTextToken(
          text: 'A1',
          left: .20 + index * .10,
          top: .14,
          right: .22 + index * .10,
          bottom: .155,
        ),
    ];

    final detected = parser.detect(tokens);

    expect(detected.candidates, hasLength(1));
    expect(detected.candidates.single.columns.first.month, 12);
    expect(detected.candidates.single.columns.first.year, 2026);
  });

  test(
    'detects all fifteen days with a compact header beneath a date-range title',
    () {
      const titleTokens = [
        OcrTextToken(
          text: 'DEPARTMENT',
          left: .01,
          top: .03,
          right: .12,
          bottom: .045,
        ),
        OcrTextToken(
          text: 'RAMP',
          left: .13,
          top: .03,
          right: .19,
          bottom: .045,
        ),
        OcrTextToken(
          text: 'ROSTER',
          left: .20,
          top: .03,
          right: .27,
          bottom: .045,
        ),
        OcrTextToken(
          text: 'DECEMBER',
          left: .28,
          top: .03,
          right: .39,
          bottom: .045,
        ),
        OcrTextToken(
          text: '1ST–15TH',
          left: .40,
          top: .03,
          right: .55,
          bottom: .045,
        ),
        OcrTextToken(
          text: '2026',
          left: .56,
          top: .03,
          right: .62,
          bottom: .045,
        ),
        OcrTextToken(
          text: 'QA fixture only',
          left: .01,
          top: .055,
          right: .14,
          bottom: .065,
        ),
        OcrTextToken(
          text: 'SCHEDULE',
          left: .01,
          top: .08,
          right: .10,
          bottom: .09,
        ),
      ];
      final centers = List.generate(15, (index) => .16 + index * .028);
      final dayHeaders = [
        for (var index = 0; index < centers.length; index++)
          OcrTextToken(
            text: '${index + 1}',
            left: centers[index] - .006,
            top: .11,
            right: centers[index] + .006,
            bottom: .12,
          ),
      ];
      final weekdayHeaders = [
        for (var index = 0; index < centers.length; index++)
          OcrTextToken(
            text: const [
              'Tue',
              'Wed',
              'Thu',
              'Fri',
              'Sat',
              'Sun',
              'Mon',
            ][index % 7],
            left: centers[index] - .009,
            top: .13,
            right: centers[index] + .009,
            bottom: .145,
          ),
      ];
      final staffRows = [
        for (final (rowIndex, name) in [
          (0, 'Synthetic Staff One'),
          (1, 'Synthetic Staff Two'),
        ]) ...[
          OcrTextToken(
            text: name,
            left: .01,
            top: .18 + rowIndex * .04,
            right: .12,
            bottom: .195 + rowIndex * .04,
          ),
          for (var index = 0; index < centers.length; index++)
            OcrTextToken(
              text: index.isEven ? 'A1' : 'OFF',
              left: centers[index] - .009,
              top: .18 + rowIndex * .04,
              right: centers[index] + .009,
              bottom: .195 + rowIndex * .04,
            ),
        ],
      ];
      final tokens = [
        ...titleTokens,
        ...dayHeaders,
        ...weekdayHeaders,
        ...staffRows,
      ];

      final table = parser.detect(tokens).candidates.single;
      final dates = parser.mapDates(table, DateTime(2026, 12, 1));

      expect(table.columns.map((column) => column.dayNumber), [
        for (var day = 1; day <= 15; day++) day,
      ]);
      expect(table.columns.first.month, 12);
      expect(table.columns.first.year, 2026);
      expect(table.columns.first.month, 12);
      expect(table.columns.first.year, 2026);
      expect(dates, [
        for (var day = 1; day <= 15; day++) DateTime(2026, 12, day),
      ]);
      expect(table.rows.map((row) => row.label), [
        'Synthetic Staff One',
        'Synthetic Staff Two',
      ]);
      expect(table.rows.first.cells.map((cell) => cell.text).length, 15);
    },
  );

  test('coalesces close duplicate date headers from PDF text and OCR', () {
    final tokens = _gridWithMissedHeaders({});
    final dateHeaders = tokens
        .where(
          (token) =>
              token.centerY < .12 && RegExp(r'^\d{1,2}$').hasMatch(token.text),
        )
        .toList(growable: false);
    final ocrDuplicates = [
      for (final token in dateHeaders)
        OcrTextToken(
          text: token.text,
          left: token.left + .002,
          top: token.top + .001,
          right: token.right + .002,
          bottom: token.bottom + .001,
          source: RecognitionSource.fullPageOcr,
        ),
    ];

    final detection = const RosterGridImportParser().detect([
      ...tokens,
      ...ocrDuplicates,
    ]);

    expect(detection.candidates, hasLength(1));
    expect(
      detection.candidates.single.columns.map((column) => column.dayNumber),
      [for (var day = 1; day <= 15; day++) day],
    );
    expect(detection.candidates.single.rows.first.cells, hasLength(15));
  });

  test('keeps separated duplicate date headers ambiguous', () {
    final tokens = _gridWithMissedHeaders({});
    final dayEight = tokens.singleWhere(
      (token) => token.centerY < .12 && token.text == '8',
    );
    final separatedDuplicate = OcrTextToken(
      text: dayEight.text,
      left: dayEight.left + .12,
      top: dayEight.top,
      right: dayEight.right + .12,
      bottom: dayEight.bottom,
      source: RecognitionSource.fullPageOcr,
    );

    final detection = const RosterGridImportParser().detect([
      ...tokens,
      separatedDuplicate,
    ]);

    expect(detection.candidates, isEmpty);
  });
}

List<OcrTextToken> _sampleGrid() => const [
  OcrTextToken(text: 'Mon', left: .17, top: .10, right: .23, bottom: .12),
  OcrTextToken(text: 'Tue', left: .29, top: .10, right: .35, bottom: .12),
  OcrTextToken(text: 'Wed', left: .41, top: .10, right: .48, bottom: .12),
  OcrTextToken(text: '16th', left: .17, top: .13, right: .23, bottom: .15),
  OcrTextToken(text: '17th', left: .29, top: .13, right: .35, bottom: .15),
  OcrTextToken(text: '18th', left: .41, top: .13, right: .48, bottom: .15),
  OcrTextToken(
    text: 'Person One',
    left: .02,
    top: .20,
    right: .13,
    bottom: .22,
  ),
  OcrTextToken(text: 'A1', left: .18, top: .20, right: .22, bottom: .22),
  OcrTextToken(text: 'OFF', left: .30, top: .20, right: .34, bottom: .22),
  OcrTextToken(text: 'VS', left: .42, top: .20, right: .46, bottom: .22),
  OcrTextToken(
    text: 'Person Two',
    left: .02,
    top: .28,
    right: .13,
    bottom: .30,
  ),
  OcrTextToken(text: 'X', left: .18, top: .28, right: .22, bottom: .30),
  OcrTextToken(text: 'A1', left: .30, top: .28, right: .34, bottom: .30),
  OcrTextToken(text: 'LO1', left: .42, top: .28, right: .46, bottom: .30),
];

RosterGridCell _firstCellWithVisualLegend({
  required int fillArgb,
  required Map<int, String> mappings,
}) {
  final fill = OcrVisualRegion(
    id: 'synthetic-color-variance-fill',
    page: 0,
    left: .155,
    top: .195,
    right: .245,
    bottom: .225,
    argb: fillArgb,
    confidence: .98,
    source: 'synthetic-test',
  );
  final tokens = _sampleGrid().toList();
  tokens[6] = tokens[6].copyWith(visualRegions: [fill]);
  final detection = RosterGridImportParser(visualLegendMappings: mappings)
      .detect(tokens);
  return detection.candidates.single.rows.first.cells.first;
}

RosterGridCell _firstCellWithLegendSeparator(String separator) {
  const cellFill = OcrVisualRegion(
    id: 'synthetic-green-cell',
    page: 0,
    left: .155,
    top: .195,
    right: .245,
    bottom: .225,
    argb: 0xFF00A500,
    confidence: .98,
    source: 'synthetic-test',
  );
  const keySwatch = OcrVisualRegion(
    id: 'synthetic-green-key',
    page: 0,
    left: .12,
    top: .50,
    right: .17,
    bottom: .54,
    argb: 0xFF00A500,
    confidence: .98,
    source: 'synthetic-test',
  );
  final tokens = _sampleGrid().toList();
  tokens[6] = tokens[6].copyWith(visualRegions: const [cellFill]);
  tokens.add(
    OcrTextToken(
      text: 'Green fill $separator Training',
      left: .10,
      top: .50,
      right: .70,
      bottom: .54,
      visualRegions: const [keySwatch],
    ),
  );
  final detection = const RosterGridImportParser().detect(tokens);
  return detection.candidates.single.rows.first.cells.first;
}
