import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/data/roster_legend_import.dart';
import 'package:shift_study/data/roster_grid_import.dart';
import 'package:shift_study/domain/work_code_legend.dart';

void main() {
  group('legend observations', () {
    const parser = RosterLegendImportParser();
    OcrTextToken cell(
      String text,
      double x,
      double y, [
      RecognitionSource pass = RecognitionSource.pdfText,
      int page = 0,
    ]) => OcrTextToken(
      text: text,
      left: x,
      right: x + .11,
      top: y,
      bottom: y + .02,
      source: pass,
      page: page,
    );

    final heading = cell('SHIFT LEGEND', .05, .10);
    final common = [heading, cell('M6', .05, .2), cell('0800-1200', .20, .2)];
    const scan = RecognitionSource.regionOcr;

    test('lower code baseline after a short reference stays on its row', () {
      final result = parser.detect([
        heading,
        cell('Q7', .05, .203),
        cell('0800-1200', .20, .2),
        cell('TX012', .40, .2),
        cell('Dock', .55, .2),
      ]);
      expect(result.definitions.map((item) => item.code), ['Q7']);
      expect(result.definitions.single.assignmentDetails, 'TX012 Dock');
    });

    test('embedded PDF text survives a spurious scanned section boundary', () {
      final merged = [
        ...common,
        cell('Dock', .40, .2, scan),
        cell('NOTES', .05, .25, scan),
        cell('D4', .05, .3),
        cell('1400-1600', .20, .3),
        cell('Dispatch', .40, .3),
        cell('SHIFT LEGEND', .05, .10, scan, 1),
        cell('B8', .05, .4, scan, 1),
        cell('1200-1500', .20, .4, scan, 1),
      ];
      final result = parser.detectWithSelectableFallback(
        mergedTokens: merged,
        selectableTokens: const [],
      );
      expect(
        result.definitions.map((entry) => entry.code),
        unorderedEquals(['M6', 'D4', 'B8']),
      );
      expect(
        result.definitions.singleWhere((d) => d.code == 'D4').assignmentDetails,
        'Dispatch',
      );
      expect(
        result.definitions.singleWhere((d) => d.code == 'M6').assignmentDetails,
        'Dock',
      );
    });

    test('parallel five-day grid exposes 35 clean printed timed definitions', () {
      OcrTextToken printed(String value, double x, double y, double width) =>
          OcrTextToken(
            text: value,
            left: x,
            right: x + width,
            top: y,
            bottom: y + .007,
            source: RecognitionSource.pdfText,
          );
      final pdf = [
        for (var i = 0; i < 5; i++) printed('${i + 1}', .15 + .032 * i, .08, .009),
        printed('SHIFT', .325, .08, .032),
        printed('LEGEND', .36, .08, .04),
        for (var j = 0; j < 35; j++) ...[
          printed('Synthetic', .03, .1 + j * .012, .08),
          for (var i = 0; i < 5; i++)
            printed('ZZ', .15 + .032 * i, .1 + j * .012, .012),
          printed('K$j', .298, .1 + j * .012, .021),
          printed(j < 3 ? '0700-1000/1200-1600' : '0900-1700',
              .34, .1 + j * .012, .13),
          printed('RG0$j;', .49, .1 + j * .012, .045),
          printed('Lead', .55, .1 + j * .012, .04),
        ],
      ];
      final result = parser.detectWithSelectableFallback(
        selectableTokens: pdf,
        mergedTokens: [
          ...pdf,
          cell('Support', .55, .1, scan),
        ],
      );
      expect(result.printedDefinitions.map((d) => d.code),
          unorderedEquals([for (var j = 0; j < 35; j++) 'K$j']));
      expect(result.printedDefinitions.where((d) => d.timeWindows.length == 2),
          hasLength(3));
      // Existing legend rendering normalizes semicolon separators.
      expect(result.printedDefinitions.first.assignmentDetails, 'RG00 Lead');
      expect(result.printedDefinitions.first.flightIds, ['RG00']);
    });

    test('a visual pass over printed hours cannot splice words into duties', () {
      final pdf = [
        ...common,
        cell('RX014', .34, .2),
        cell('RX132', .48, .2),
        cell('Shared', .62, .2),
        cell('Desk', .76, .2),
      ];
      final result = parser.detectWithSelectableFallback(
        selectableTokens: pdf,
        mergedTokens: [
          ...pdf,
          cell('ome-', .20, .2, scan),
          cell('[era', .34, .2, scan),
          cell('nwa', .48, .2, scan),
          cell('North', .88, .2, scan),
        ],
      );
      final clean = result.definitions.single;
      expect(clean.assignmentDetails, 'RX014 RX132 Shared Desk North');
      expect(clean.flightIds, ['RX014', 'RX132']);
      expect(result.printedDefinitions.single.assignmentDetails,
          'RX014 RX132 Shared Desk');
    });

    test('interleaved scan text cannot replace a printed directory entry', () {
      final pdf = [...common, cell('RX014', .40, .2), cell('RX132', .72, .2)];
      final result = parser.detectWithSelectableFallback(
        selectableTokens: pdf,
        mergedTokens: [
          ...pdf,
          const OcrTextToken(text: '|', left: .036, right: .041, top: .2,
              bottom: .22, source: RecognitionSource.regionOcr),
          cell('ew-', .32, .2, scan),
          cell('nwa', .55, .2, scan),
        ],
      );
      expect(result.definitions.single.assignmentDetails, 'RX014 RX132');
      expect(result.scanDescriptions['M6'], ['ew- RX014 nwa RX132']);
    });

    test('a noisy visual pass still exposes reference and role conflicts', () {
      final pdf = [...common, cell('RX014', .36, .2), cell('Lead', .55, .2)];
      final result = parser.detectWithSelectableFallback(
        selectableTokens: pdf,
        mergedTokens: [
          ...pdf,
          cell('ot-', .20, .2, scan),
          cell('RX14', .36, .2, scan),
          cell('Support', .55, .2, scan),
        ],
      );
      expect(result.definitions.map((d) => d.assignmentDetails),
          unorderedEquals(['RX014 Lead', 'RX14 Support']));
    });

    test('positioned PDF role and competing OCR word are independent', () {
      final pdf = [...common, cell('Lead', .40, .2)];
      final result = parser.detectWithSelectableFallback(
        selectableTokens: pdf,
        mergedTokens: [
          ...pdf,
          cell('Support', .40, .2, scan),
          cell('Dock', .60, .2, scan),
        ],
      );
      expect(result.definitions.map((d) => d.assignmentDetails),
          unorderedEquals(['Lead Dock', 'Support Dock']));
      expect(result.printedDefinitions.single.assignmentDetails, 'Lead');
    });

    test('one combined code cannot suppress another printed code', () {
      final result = parser.detectWithSelectableFallback(
        mergedTokens: [
          ...common,
          cell('Dock', .40, .2, scan),
          cell('B8', .05, .4, scan),
          cell('1200-1500', .20, .4, scan),
        ],
        selectableTokens: [
          ...common,
          cell('D4', .05, .3),
          cell('1400-1600', .20, .3),
        ],
      );
      expect(
        result.definitions.map((d) => d.code),
        unorderedEquals(['M6', 'B8', 'D4']),
      );
      expect(
        result.definitions.singleWhere((d) => d.code == 'M6').assignmentDetails,
        'Dock',
      );
    });

    test('equal hours on another page cannot suppress a printed assignment', () {
      final result = parser.detectWithSelectableFallback(
        selectableTokens: [...common, cell('Dock', .40, .2)],
        mergedTokens: [
          cell('SHIFT LEGEND', .05, .10, scan, 1),
          cell('M6', .05, .2, scan, 1),
          cell('0800-1200', .20, .2, scan, 1),
          cell('Dock', .40, .2, scan, 1),
          cell('East', .55, .2, scan, 1),
        ],
      );
      expect(
        result.definitions.map((d) => d.assignmentDetails),
        unorderedEquals(['Dock', 'Dock East']),
      );
      expect(result.definitions.map((d) => d.id).toSet(), hasLength(2));
    });

    test('competing alphabetic OCR roles remain separate alternatives', () {
      const page = RecognitionSource.fullPageOcr;
      final result = parser.detect([
        cell('SHIFT LEGEND', .05, .10, page),
        cell('M6', .05, .2, page),
        cell('0800-1200', .20, .2, page),
        cell('Lead', .40, .2, page),
        cell('Support', .40, .2, scan),
        cell('Dock', .55, .2, page),
      ]);
      expect(
        result.definitions.map((d) => d.assignmentDetails),
        unorderedEquals(['Lead Dock', 'Support Dock']),
      );
      expect(result.definitions.map((d) => d.id).toSet(), hasLength(2));
    });

    test('competing hours are alternatives, not a fabricated split', () {
      final result = parser.detectWithSelectableFallback(
        mergedTokens: [...common, cell('1800-2200', .20, .2, scan)],
        selectableTokens: common,
      );
      expect(result.definitions, hasLength(2));
      expect(
        result.definitions.map((d) => d.timeWindows.single.startMinute),
        unorderedEquals([480, 1080]),
      );
    });

    test('disjoint fields remain one split with both references', () {
      final printed = [...common, cell('TX012', .55, .2)];
      final result = parser.detectWithSelectableFallback(
        mergedTokens: [
          ...printed,
          cell('0800-1200', .20, .2, scan),
          cell('1300-1600', .35, .2, scan),
          cell('TX12', .70, .2, scan),
        ],
        selectableTokens: printed,
      );
      final split = result.definitions.single;
      expect(split.timeWindows, hasLength(2));
      expect(split.flightIds, ['TX012', 'TX12']);
    });

    test('preserves conflicting identifiers without combining operations', () {
      for (final other in ['TX12', 'TX013', 'TX-012']) {
        final printed = [...common, cell('TX012', .40, .2)];
        final result = parser.detectWithSelectableFallback(
          mergedTokens: [
            ...printed,
            cell(other, .40, .2, scan),
            cell('Dock', .60, .2, scan),
          ],
          selectableTokens: printed,
        );
        expect(
          result.definitions.map((d) => d.assignmentDetails),
          unorderedEquals(['TX012 Dock', '$other Dock']),
        );
        expect(result.definitions.map((d) => d.id).toSet(), hasLength(2));
      }
    });
  });

  test('OCR rule fragments stay out of the assignment label', () {
    OcrTextToken cell(String text, double left, double right, double y) =>
        OcrTextToken(
          text: text,
          left: left,
          right: right,
          top: y,
          bottom: y + .02,
          source: RecognitionSource.fullPageOcr,
        );
    final result = const RosterLegendImportParser().detect([
      cell('SHIFT LEGEND', .05, .25, .10),
      cell('M6', .06, .09, .20),
      cell('1400-1800', .12, .26, .20),
      cell('\u2014-', .28, .30, .20),
      cell('Dispatch', .35, .49, .20),
      cell('M7', .06, .09, .30),
      cell('0800-1600', .12, .26, .30),
      cell('Check-in - North', .35, .56, .30),
      cell('--', .60, .63, .30),
    ]);
    expect(
      result.definitions.map((entry) => entry.assignmentDetails),
      unorderedEquals(['Dispatch', 'Check-in - North']),
    );
  });

  test('overprinted OCR noise stays out of a positioned PDF description', () {
    OcrTextToken token(
      String value,
      double left,
      double right, [
      RecognitionSource source = RecognitionSource.pdfText,
    ]) => OcrTextToken(
      text: value,
      left: left,
      right: right,
      top: .2,
      bottom: .22,
      source: source,
    );
    final pdf = [
      const OcrTextToken(
        text: 'SHIFT LEGEND',
        left: .05,
        right: .35,
        top: .1,
        bottom: .12,
        source: RecognitionSource.pdfText,
      ),
      token('R7', .06, .09),
      token('0800-1400', .12, .31),
      token('Packing', .35, .48),
      token('Team', .49, .57),
    ];
    String details(List<OcrTextToken> readings) =>
        const RosterLegendImportParser()
            .detectWithSelectableFallback(
              mergedTokens: [...pdf, ...readings],
              selectableTokens: pdf,
            )
            .definitions
            .single
            .assignmentDetails;
    for (final alternate in ['QA', 'Dispatch', 'PackingTeamEast']) {
      expect(
        details([token(alternate, .35, .57, RecognitionSource.regionOcr)]),
        contains(alternate),
      );
    }
    // A second reading of the code occupies the same column and must
    // never be promoted to a task name.
    expect(
      details([token('Rl', .061, .095, RecognitionSource.fullPageOcr)]),
      'Packing Team',
    );
    expect(
      details([token('Day', .095, .119, RecognitionSource.pdfText)]),
      'Day Packing Team',
    );
    final noise = token('paccxkingteam', .35, .57, RecognitionSource.regionOcr);
    expect(details([noise]), 'Packing Team');
    expect(
      details([noise, token('North', .65, .75, RecognitionSource.fullPageOcr)]),
      'Packing Team North',
    );
    expect(
      details([token('BX902', .35, .48, RecognitionSource.fullPageOcr)]),
      contains('BX902'),
    );
  });

  test(
    'fused OCR over selectable legend words preserves the printed phrase',
    () {
      OcrTextToken word(
        String text,
        double left,
        double right, {
        RecognitionSource source = RecognitionSource.pdfText,
      }) => OcrTextToken(
        text: text,
        left: left,
        right: right,
        top: .20,
        bottom: .22,
        source: source,
      );
      final pdf = [
        const OcrTextToken(
          text: 'SHIFT LEGEND',
          left: .05,
          top: .10,
          right: .35,
          bottom: .12,
        ),
        word('R7', .06, .09),
        word('0800-1400', .12, .31),
        word('Stock', .35, .42),
        word('&', .43, .44),
        word('Packing', .45, .55),
      ];
      String details(OcrTextToken reading) {
        final entry = const RosterLegendImportParser()
            .detectWithSelectableFallback(
              mergedTokens: [...pdf, reading],
              selectableTokens: pdf,
            )
            .definitions
            .single;
        expect(entry.code, 'R7');
        expect(entry.timeWindows.single.startMinute, 480);
        expect(entry.timeWindows.single.endMinute, 840);
        return entry.assignmentDetails;
      }

      for (final source in [
        RecognitionSource.fullPageOcr,
        RecognitionSource.regionOcr,
      ]) {
        expect(
          details(word('STOCK&Packing', .349, .551, source: source)),
          'Stock & Packing',
        );
        expect(
          details(word('Stock/Packing', .349, .551, source: source)),
          contains('Stock/Packing'),
        );
        expect(
          details(word('Stock&Packing', .60, .80, source: source)),
          'Stock & Packing Stock&Packing',
        );
      }
      expect(
        details(word('Stock&Packing', .349, .551)),
        contains('Stock&Packing'),
      );
    },
  );

  test(
    'clipped OCR legend prefixes do not repeat selectable assignment words',
    () {
      String details(String fragment, double left, RecognitionSource source) {
        OcrTextToken word(
          String text,
          double x,
          double width, {
          RecognitionSource origin = RecognitionSource.pdfText,
        }) => OcrTextToken(
          text: text,
          left: x,
          right: x + width,
          top: .20,
          bottom: .21,
          source: origin,
        );
        final tokens = [
          const OcrTextToken(
            text: 'SHIFT LEGEND',
            left: .6,
            top: .10,
            right: .9,
            bottom: .11,
          ),
          word('EY', .60, .03),
          word('0800-1500', .67, .08),
          word('Stock', .77, .06),
          word(fragment, left, .02, origin: source),
        ];
        return const RosterLegendImportParser()
            .detect(tokens)
            .definitions
            .single
            .assignmentDetails;
      }

      expect(details('St', .768, RecognitionSource.regionOcr), 'Stock');
      expect(details('S', .772, RecognitionSource.regionOcr), 'Stock');
      expect(details('S:', .772, RecognitionSource.regionOcr), 'Stock');
      expect(details('St', .85, RecognitionSource.regionOcr), 'Stock St');
      expect(details('St', .768, RecognitionSource.pdfText), 'St Stock');
      expect(details('QC', .768, RecognitionSource.regionOcr), 'QC Stock');
    },
  );

  test('split PDF heading keeps both DA choices and ignores colour keys', () {
    OcrTextToken word(String text, double x, double y) => OcrTextToken(
      text: text,
      left: x,
      right: x + .03,
      top: y,
      bottom: y + .01,
    );
    final result = const RosterLegendImportParser().detect([
      word('SHI', .64, .4),
      word('FT', .67, .4),
      word('LEGEND', .71, .4),
      word('DA', .64, .43),
      word('0630-0930/1200-1600', .7, .43),
      word('DA', .64, .46),
      word('1700-2100', .7, .46),
      word('=', .83, .46),
      word('COLOR LEGEND', .64, .51),
      word('XX', .64, .54),
      word('1100-1200', .7, .54),
    ]);
    expect(result.definitions.map((entry) => entry.code), ['DA', 'DA']);
    expect(result.definitions.first.timeWindows, hasLength(2));
    expect(result.definitions.last.timeWindows.single.startMinute, 1020);
    expect(result.definitions.last.assignmentDetails, isEmpty);
  });

  test(
    'retains a selectable PDF legend when combined observations lose it',
    () {
      const heading = OcrTextToken(
        text: 'SHIFT LEGEND',
        left: .6,
        top: .10,
        right: .9,
        bottom: .11,
      );
      const code = OcrTextToken(
        text: 'DA',
        left: .6,
        top: .20,
        right: .63,
        bottom: .21,
      );
      const hours = OcrTextToken(
        text: '1400-1800',
        left: .67,
        top: .20,
        right: .76,
        bottom: .21,
      );
      const parser = RosterLegendImportParser();

      final recovered = parser.detectWithSelectableFallback(
        mergedTokens: const [code, hours],
        selectableTokens: const [heading, code, hours],
      );
      expect(recovered.hasLegendHeading, isTrue);
      expect(recovered.definitions.single.code, 'DA');
      expect(recovered.definitions.single.timeWindows.single.startMinute, 840);

      final combined = parser.detectWithSelectableFallback(
        mergedTokens: const [heading, code, hours],
        selectableTokens: const [heading],
      );
      expect(combined.definitions.single.code, 'DA');
    },
  );

  test('adjacent schedule cells cannot split a timed legend row', () {
    OcrTextToken token(String text, double left, double top, double right) =>
        OcrTextToken(
          text: text,
          left: left,
          top: top,
          right: right,
          bottom: top + .008,
        );
    final result = const RosterLegendImportParser().detect([
      token('SHIFT LEGEND', .6, .10, .9),
      token('TR', .60, .20, .62),
      token('1030-1430', .67, .20, .72),
      token('X', .4, .201, .42),
      token('TRAINING', .76, .202, .9),
      token('GT', .60, .23, .62),
      token('0830-1630', .67, .23, .72),
      token('X', .4, .231, .42),
      token('TRAINING', .76, .232, .9),
    ]);
    expect(result.definitions.map((entry) => entry.code), ['TR', 'GT']);
    expect(result.definitions.first.timeWindows.single.startMinute, 630);
    expect(result.definitions.last.timeWindows.single.endMinute, 990);
  });

  test('parallel legends isolate times and same-code assignment choices', () {
    OcrTextToken cell(String text, double x, double width, double y) =>
        OcrTextToken(
          text: text,
          left: x,
          right: x + width,
          top: y,
          bottom: y + .02,
          source: RecognitionSource.pdfText,
        );

    final result = const RosterLegendImportParser().detect([
      cell('SHIFT LEGEND', .05, .20, .10),
      cell('SHIFT', .55, .08, .10),
      cell('LEGEND', .64, .11, .10),
      cell('Q7', .06, .03, .20),
      cell('0600-1000', .12, .13, .20),
      cell('Packing', .27, .13, .20),
      cell('B8', .56, .03, .20),
      cell('1400-1800', .62, .13, .20),
      cell('Dispatch', .77, .13, .20),
      for (final offset in [0.0, .5]) ...[
        cell('R3', .06 + offset, .03, .30),
        cell('1300-1500', .12 + offset, .13, .30),
        cell(offset == 0 ? 'Receiving' : 'Stock', .27 + offset, .13, .30),
      ],
    ]);
    expect(result.definitions, hasLength(4));
    expect(result.definitions.map((entry) => entry.id).toSet(), hasLength(4));
    expect(
      result.definitions.map(
        (entry) => (
          entry.code,
          entry.timeWindows.single.startMinute,
          entry.timeWindows.single.endMinute,
          entry.assignmentDetails,
        ),
      ),
      unorderedEquals([
        ('Q7', 360, 600, 'Packing'),
        ('B8', 840, 1080, 'Dispatch'),
        ('R3', 780, 900, 'Receiving'),
        ('R3', 780, 900, 'Stock'),
      ]),
    );
  });

  test('keeps a side-by-side roster header and legend in separate columns', () {
    final tokens = <OcrTextToken>[
      OcrTextToken(text: 'Staff', left: .05, top: .10, right: .09, bottom: .11),
      for (var day = 1; day <= 15; day++)
        OcrTextToken(
          text: '$day',
          left: .18 + (day - 1) * .037,
          top: .10,
          right: .195 + (day - 1) * .037,
          bottom: .11,
        ),
      const OcrTextToken(
        text: 'SHIFT',
        left: .784,
        top: .10,
        right: .808,
        bottom: .11,
      ),
      const OcrTextToken(
        text: 'LEGEND',
        left: .818,
        top: .10,
        right: .86,
        bottom: .11,
      ),
      const OcrTextToken(
        text: 'Jordan',
        left: .05,
        top: .177,
        right: .10,
        bottom: .188,
      ),
      for (final entry in [
        ('.190', 'X'),
        ('.226', 'X'),
        ('.263', 'A'),
        ('.299', 'X'),
        ('.336', 'AA'),
        ('.373', 'A'),
        ('.409', 'AV'),
        ('.447', 'PM'),
        ('.483', 'X'),
        ('.520', 'PM'),
        ('.556', 'X'),
        ('.593', 'DL'),
        ('.630', 'BC'),
        ('.666', 'BA'),
        ('.702', 'VA'),
      ])
        OcrTextToken(
          text: entry.$2,
          left: double.parse(entry.$1),
          top: .177,
          right: double.parse(entry.$1) + .015,
          bottom: .188,
        ),
      const OcrTextToken(
        text: 'PM',
        left: .759,
        top: .184,
        right: .774,
        bottom: .192,
      ),
      const OcrTextToken(
        text: '1600-0100',
        left: .809,
        top: .184,
        right: .862,
        bottom: .192,
      ),
    ];

    final result = const RosterLegendImportParser().detect(tokens);

    expect(result.hasLegendHeading, isTrue);
    expect(result.definitions.map((definition) => definition.code), ['PM']);
    expect(result.definitions.single.timeWindows, const [
      WorkCodeTimeWindow(startMinute: 960, endMinute: 60, endDayOffset: 1),
    ]);
    expect(result.definitions.single.assignmentDetails, isEmpty);
  });

  test('recognizes the common F-to-E OCR error in the legend heading', () {
    final result = const RosterLegendImportParser().detect([
      OcrTextToken(
        text: 'SHIET LEGEND',
        left: .50,
        top: .10,
        right: .60,
        bottom: .11,
      ),
      OcrTextToken(text: 'VA', left: .502, top: .13, right: .522, bottom: .14),
      OcrTextToken(
        text: '1200-1900',
        left: .532,
        top: .13,
        right: .60,
        bottom: .14,
      ),
    ]);

    expect(result.hasLegendHeading, isTrue);
    expect(result.definitions, hasLength(1));
    expect(result.definitions.single.code, 'VA');
    expect(result.definitions.single.timeWindows, const [
      WorkCodeTimeWindow(startMinute: 720, endMinute: 1140),
    ]);
  });

  test('recognizes an independent shift definitions section', () {
    final result = const RosterLegendImportParser().detect([
      OcrTextToken(
        text: 'Shift definitions',
        left: .05,
        top: .10,
        right: .32,
        bottom: .12,
      ),
      OcrTextToken(text: 'PM', left: .06, top: .14, right: .09, bottom: .16),
      OcrTextToken(
        text: '14:00–22:00',
        left: .12,
        top: .14,
        right: .25,
        bottom: .16,
      ),
      OcrTextToken(
        text: 'Evening shift',
        left: .28,
        top: .14,
        right: .48,
        bottom: .16,
      ),
    ]);

    expect(result.hasLegendHeading, isTrue);
    expect(result.definitions, hasLength(1));
    expect(result.definitions.single.code, 'PM');
    expect(result.definitions.single.timeWindows, const [
      WorkCodeTimeWindow(startMinute: 840, endMinute: 1320),
    ]);
    expect(result.definitions.single.assignmentDetails, contains('Evening'));
  });

  test('uses the code column instead of a short English description word', () {
    final result = const RosterLegendImportParser().detect(const [
      OcrTextToken(
        text: 'SHIFT LEGEND',
        left: .05,
        top: .10,
        right: .25,
        bottom: .12,
      ),
      OcrTextToken(text: 'DA', left: .06, top: .189, right: .09, bottom: .201),
      OcrTextToken(text: 'Day', left: .13, top: .178, right: .16, bottom: .190),
      OcrTextToken(
        text: 'assignment',
        left: .17,
        top: .178,
        right: .31,
        bottom: .190,
      ),
      OcrTextToken(
        text: '14:00–18:00',
        left: .35,
        top: .176,
        right: .49,
        bottom: .188,
      ),
    ]);

    expect(result.definitions, hasLength(1));
    expect(result.definitions.single.code, 'DA');
    expect(result.definitions.single.assignmentDetails, 'Day assignment');
  });

  test('keeps multiple legend-like sections separate', () {
    final result = const RosterLegendImportParser().detect([
      OcrTextToken(
        text: 'SHIFT LEGEND',
        left: .05,
        top: .10,
        right: .25,
        bottom: .12,
      ),
      OcrTextToken(
        text: 'unreadable 1200-1300',
        left: .06,
        top: .14,
        right: .30,
        bottom: .16,
      ),
      OcrTextToken(
        text: 'SHIFT CODE LEGEND',
        left: .05,
        top: .40,
        right: .30,
        bottom: .42,
      ),
      OcrTextToken(
        text: 'unreadable 1500-1600',
        left: .06,
        top: .44,
        right: .30,
        bottom: .46,
      ),
    ]);

    expect(result.hasLegendHeading, isTrue);
    expect(result.definitions, isEmpty);
    expect(result.ignoredRows, 2);
  });

  test('does not import visual color-key labels as shift codes', () {
    final result = const RosterLegendImportParser().detect([
      OcrTextToken(
        text: 'SHIFT DEFINITIONS',
        left: .05,
        top: .10,
        right: .30,
        bottom: .12,
      ),
      OcrTextToken(text: 'AM', left: .06, top: .14, right: .09, bottom: .16),
      OcrTextToken(
        text: '06:00-14:00',
        left: .12,
        top: .14,
        right: .24,
        bottom: .16,
      ),
      OcrTextToken(
        text: 'Morning shift',
        left: .28,
        top: .14,
        right: .46,
        bottom: .16,
      ),
      OcrTextToken(
        text: 'COLOUR KEY',
        left: .05,
        top: .30,
        right: .25,
        bottom: .32,
      ),
      OcrTextToken(text: 'BLACK', left: .06, top: .34, right: .12, bottom: .36),
      OcrTextToken(
        text: 'fill means contract break',
        left: .15,
        top: .34,
        right: .42,
        bottom: .36,
      ),
    ]);

    expect(result.definitions, hasLength(1));
    expect(result.definitions.single.code, 'AM');
    expect(result.ignoredRows, 0);
  });

  test('joins adjacent OCR fragments for one split roster code', () {
    final result = const RosterLegendImportParser().detect([
      OcrTextToken(
        text: 'SHIFT LEGEND',
        left: .05,
        top: .10,
        right: .20,
        bottom: .11,
      ),
      OcrTextToken(text: 'V', left: .06, top: .13, right: .067, bottom: .14),
      OcrTextToken(text: 'A', left: .069, top: .13, right: .076, bottom: .14),
      OcrTextToken(
        text: '1400-2000',
        left: .10,
        top: .13,
        right: .16,
        bottom: .14,
      ),
      OcrTextToken(
        text: 'ZX123; Shared service',
        left: .20,
        top: .13,
        right: .42,
        bottom: .14,
      ),
    ]);

    expect(result.definitions, hasLength(1));
    expect(result.definitions.single.code, 'VA');
    expect(result.definitions.single.timeWindows, const [
      WorkCodeTimeWindow(startMinute: 840, endMinute: 1200),
    ]);
  });

  test('deduplicates repeated PDF and OCR readings of a split time window', () {
    final result = const RosterLegendImportParser().detect(const [
      OcrTextToken(
        text: 'SHIFT LEGEND',
        left: .05,
        top: .10,
        right: .25,
        bottom: .12,
      ),
      OcrTextToken(text: 'FS', left: .06, top: .14, right: .08, bottom: .16),
      OcrTextToken(
        text: '06:30-09:30',
        left: .12,
        top: .14,
        right: .24,
        bottom: .16,
      ),
      OcrTextToken(
        text: '06:30-09:30',
        left: .121,
        top: .14,
        right: .241,
        bottom: .16,
      ),
      OcrTextToken(text: '/', left: .25, top: .14, right: .26, bottom: .16),
      OcrTextToken(
        text: '13:30-16:30',
        left: .28,
        top: .14,
        right: .40,
        bottom: .16,
      ),
    ]);

    expect(result.definitions, hasLength(1));
    expect(result.definitions.single.timeWindows, const [
      WorkCodeTimeWindow(startMinute: 390, endMinute: 570),
      WorkCodeTimeWindow(startMinute: 810, endMinute: 990),
    ]);
  });

  test(
    'does not duplicate legend assignment wording from overlapping reads',
    () {
      final result = const RosterLegendImportParser().detect(const [
        OcrTextToken(
          text: 'SHIFT LEGEND',
          left: .05,
          top: .10,
          right: .25,
          bottom: .12,
        ),
        OcrTextToken(text: 'PM', left: .06, top: .14, right: .08, bottom: .16),
        OcrTextToken(
          text: '16:00-01:00',
          left: .12,
          top: .14,
          right: .24,
          bottom: .16,
        ),
        OcrTextToken(
          text: 'next',
          left: .27,
          top: .14,
          right: .31,
          bottom: .16,
        ),
        OcrTextToken(
          text: 'next',
          left: .271,
          top: .14,
          right: .311,
          bottom: .16,
        ),
        OcrTextToken(text: 'day', left: .33, top: .14, right: .36, bottom: .16),
        OcrTextToken(
          text: 'day',
          left: .331,
          top: .14,
          right: .361,
          bottom: .16,
        ),
      ]);

      expect(result.definitions, hasLength(1));
      expect(result.definitions.single.assignmentDetails, 'next day');
    },
  );

  test(
    'recognizes no-time leave, training, and personal-day legend entries',
    () {
      final result = const RosterLegendImportParser().detect(const [
        OcrTextToken(
          text: 'SHIFT LEGEND',
          left: .05,
          top: .08,
          right: .25,
          bottom: .10,
        ),
        OcrTextToken(text: 'DL', left: .06, top: .14, right: .08, bottom: .16),
        OcrTextToken(
          text: 'Leave',
          left: .12,
          top: .14,
          right: .20,
          bottom: .16,
        ),
        OcrTextToken(text: 'BC', left: .06, top: .22, right: .08, bottom: .24),
        OcrTextToken(
          text: 'Training',
          left: .12,
          top: .22,
          right: .24,
          bottom: .24,
        ),
        OcrTextToken(text: 'BA', left: .06, top: .30, right: .08, bottom: .32),
        OcrTextToken(
          text: 'Personal day',
          left: .12,
          top: .30,
          right: .28,
          bottom: .32,
        ),
      ]);

      expect(result.definitions.map((entry) => entry.code), ['DL', 'BC', 'BA']);
      expect(
        result.definitions.every((entry) => entry.timeWindows.isEmpty),
        isTrue,
      );
      expect(result.definitions.map((entry) => entry.assignmentDetails), [
        'Leave',
        'Training',
        'Personal day',
      ]);
    },
  );

  test('keeps closely spaced legend rows assigned to their own codes', () {
    final result = const RosterLegendImportParser().detect(const [
      OcrTextToken(
        text: 'SHIFT LEGEND',
        left: .05,
        top: .10,
        right: .20,
        bottom: .11,
      ),
      OcrTextToken(text: 'VA', left: .06, top: .90, right: .08, bottom: .91),
      OcrTextToken(
        text: '1400-2000',
        left: .10,
        top: .90,
        right: .16,
        bottom: .91,
      ),
      OcrTextToken(text: 'VT', left: .06, top: .908, right: .08, bottom: .918),
      OcrTextToken(
        text: '1200-1900',
        left: .10,
        top: .908,
        right: .16,
        bottom: .918,
      ),
    ]);

    expect(result.definitions.map((definition) => definition.code).toList(), [
      'VA',
      'VT',
    ]);
    expect(result.definitions[0].timeWindows, const [
      WorkCodeTimeWindow(startMinute: 840, endMinute: 1200),
    ]);
    expect(result.definitions[1].timeWindows, const [
      WorkCodeTimeWindow(startMinute: 720, endMinute: 1140),
    ]);
  });

  test('splits a code from its time when OCR combines them in one box', () {
    final result = const RosterLegendImportParser().detect([
      OcrTextToken(
        text: 'SHIFT LEGEND',
        left: .05,
        top: .10,
        right: .20,
        bottom: .11,
      ),
      OcrTextToken(
        text: 'VA 1400-2000 QQ847',
        left: .06,
        top: .13,
        right: .30,
        bottom: .14,
      ),
    ]);

    expect(result.definitions, hasLength(1));
    expect(result.definitions.single.code, 'VA');
    expect(result.definitions.single.timeWindows, const [
      WorkCodeTimeWindow(startMinute: 840, endMinute: 1200),
    ]);
  });
  test('reads legend rows near the bottom of a roster page', () {
    final result = const RosterLegendImportParser().detect([
      const OcrTextToken(
        text: 'SHIFT LEGEND',
        left: .05,
        top: .10,
        right: .20,
        bottom: .11,
      ),
      const OcrTextToken(
        text: 'VA',
        left: .06,
        top: .90,
        right: .08,
        bottom: .91,
      ),
      const OcrTextToken(
        text: '1400-2000',
        left: .10,
        top: .90,
        right: .16,
        bottom: .91,
      ),
    ]);
    expect(result.definitions, hasLength(1));
    expect(result.definitions.single.code, 'VA');
    expect(result.definitions.single.timeWindows, const [
      WorkCodeTimeWindow(startMinute: 840, endMinute: 1200),
    ]);
  });

  test('does not treat a different word as the shift legend heading', () {
    final result = const RosterLegendImportParser().detect([
      OcrTextToken(
        text: 'SHIRT LEGEND',
        left: .50,
        top: .10,
        right: .60,
        bottom: .11,
      ),
      OcrTextToken(text: 'VA', left: .502, top: .13, right: .522, bottom: .14),
      OcrTextToken(
        text: '1200-1900',
        left: .532,
        top: .13,
        right: .60,
        bottom: .14,
      ),
    ]);

    expect(result.hasLegendHeading, isFalse);
    expect(result.definitions, isEmpty);
  });

  test('parses colon and AM/PM legend windows from OCR text', () {
    final result = const RosterLegendImportParser().detect([
      OcrTextToken(
        text: 'SHIFT LEGEND',
        left: .50,
        top: .10,
        right: .60,
        bottom: .11,
      ),
      OcrTextToken(text: 'Q7', left: .502, top: .13, right: .522, bottom: .14),
      OcrTextToken(
        text: '6:30 AM–9:30 AM / 12:00–4:00 PM',
        left: .532,
        top: .13,
        right: .72,
        bottom: .14,
      ),
    ]);

    expect(result.definitions, hasLength(1));
    expect(result.definitions.single.code, 'Q7');
    expect(result.definitions.single.timeWindows, const [
      WorkCodeTimeWindow(startMinute: 390, endMinute: 570),
      WorkCodeTimeWindow(startMinute: 720, endMinute: 960),
    ]);
  });

  test('parses a colon-formatted overnight legend window', () {
    final result = const RosterLegendImportParser().detect([
      OcrTextToken(
        text: 'SHIFT LEGEND',
        left: .50,
        top: .10,
        right: .60,
        bottom: .11,
      ),
      OcrTextToken(text: 'OVN', left: .502, top: .13, right: .522, bottom: .14),
      OcrTextToken(
        text: '11:30 PM–1:30 AM',
        left: .532,
        top: .13,
        right: .66,
        bottom: .14,
      ),
    ]);

    expect(result.definitions, hasLength(1));
    expect(result.definitions.single.timeWindows, const [
      WorkCodeTimeWindow(startMinute: 1410, endMinute: 90, endDayOffset: 1),
    ]);
  });

  test(
    'does not guess meridiem for ambiguous colon-formatted legend times',
    () {
      final result = const RosterLegendImportParser().detect([
        OcrTextToken(
          text: 'SHIFT LEGEND',
          left: .50,
          top: .10,
          right: .60,
          bottom: .11,
        ),
        OcrTextToken(
          text: 'Q7',
          left: .502,
          top: .13,
          right: .522,
          bottom: .14,
        ),
        OcrTextToken(
          text: '6:30–9:30',
          left: .532,
          top: .13,
          right: .60,
          bottom: .14,
        ),
      ]);

      expect(result.definitions, isEmpty);
      expect(result.ignoredRows, 1);
    },
  );

  test('extracts code windows and flight references from a titled legend', () {
    const tokens = <OcrTextToken>[
      OcrTextToken(
        text: 'SHIFT',
        left: .50,
        top: .10,
        right: .535,
        bottom: .11,
      ),
      OcrTextToken(
        text: 'LEGEND',
        left: .54,
        top: .10,
        right: .59,
        bottom: .11,
      ),
      OcrTextToken(text: 'Q7', left: .502, top: .13, right: .522, bottom: .14),
      OcrTextToken(
        text: '0630-0930/1200-1600',
        left: .532,
        top: .13,
        right: .625,
        bottom: .14,
      ),
      OcrTextToken(
        text: 'ZX1020;',
        left: .635,
        top: .13,
        right: .675,
        bottom: .14,
      ),
      OcrTextToken(
        text: 'YK204;',
        left: .68,
        top: .13,
        right: .715,
        bottom: .14,
      ),
      OcrTextToken(
        text: 'QW3601',
        left: .72,
        top: .13,
        right: .755,
        bottom: .14,
      ),
      // A code-like schedule cell to the left of the legend columns must not
      // be mistaken for a legend row.
      OcrTextToken(text: 'AL', left: .43, top: .15, right: .45, bottom: .16),
      OcrTextToken(text: 'OVN', left: .502, top: .17, right: .522, bottom: .18),
      OcrTextToken(
        text: '1830-0130',
        left: .532,
        top: .17,
        right: .58,
        bottom: .18,
      ),
      OcrTextToken(
        text: 'ZX3201/2;',
        left: .635,
        top: .17,
        right: .68,
        bottom: .18,
      ),
      OcrTextToken(
        text: 'TK4090',
        left: .685,
        top: .17,
        right: .72,
        bottom: .18,
      ),
      OcrTextToken(
        text: 'ROSTER',
        left: .50,
        top: .25,
        right: .55,
        bottom: .26,
      ),
      OcrTextToken(
        text: 'SUBJECT TO CHANGE',
        left: .56,
        top: .25,
        right: .72,
        bottom: .26,
      ),
    ];

    final result = const RosterLegendImportParser().detect(tokens);

    expect(result.definitions, hasLength(2));
    expect(result.definitions[0].code, 'Q7');
    expect(result.definitions[0].timeWindows, [
      const WorkCodeTimeWindow(startMinute: 390, endMinute: 570),
      const WorkCodeTimeWindow(startMinute: 720, endMinute: 960),
    ]);
    expect(result.definitions[0].flightIds, ['ZX1020', 'YK204', 'QW3601']);
    expect(result.definitions[1].code, 'OVN');
    expect(result.definitions[1].timeWindows, [
      const WorkCodeTimeWindow(
        startMinute: 1110,
        endMinute: 90,
        endDayOffset: 1,
      ),
    ]);
    expect(result.definitions[1].flightIds, ['ZX3201/2', 'TK4090']);
    expect(result.ignoredRows, 0);
  });

  test('joins OCR-spaced digits in a split shift time window', () {
    final result = const RosterLegendImportParser().detect(const [
      OcrTextToken(
        text: 'SHIFT',
        left: .50,
        top: .10,
        right: .535,
        bottom: .11,
      ),
      OcrTextToken(
        text: 'LEGEND',
        left: .54,
        top: .10,
        right: .59,
        bottom: .11,
      ),
      OcrTextToken(text: 'A1', left: .502, top: .13, right: .522, bottom: .14),
      OcrTextToken(
        text: '0630-0930/1200-1 600',
        left: .532,
        top: .13,
        right: .635,
        bottom: .14,
      ),
      OcrTextToken(
        text: 'QQ2725',
        left: .645,
        top: .13,
        right: .685,
        bottom: .14,
      ),
    ]);

    expect(result.definitions, hasLength(1));
    expect(result.definitions.single.timeWindows, [
      const WorkCodeTimeWindow(startMinute: 390, endMinute: 570),
      const WorkCodeTimeWindow(startMinute: 720, endMinute: 960),
    ]);
    expect(result.definitions.single.flightIds, ['QQ2725']);
    expect(result.definitions.single.assignmentDetails, 'QQ2725');
  });

  test('finds a split shift with nearby assignments in a wide legend row', () {
    final result = const RosterLegendImportParser().detect(const [
      OcrTextToken(
        text: 'SHIFT LEGEND',
        left: .08,
        top: .10,
        right: .22,
        bottom: .11,
      ),
      OcrTextToken(text: 'AS', left: .10, top: .13, right: .12, bottom: .14),
      OcrTextToken(
        text: '06:00–09:00 / 13:30–16:30',
        left: .40,
        top: .13,
        right: .60,
        bottom: .14,
      ),
      OcrTextToken(
        text: 'ZX1020',
        left: .63,
        top: .13,
        right: .68,
        bottom: .14,
      ),
      OcrTextToken(text: 'QW333', left: .70, top: .13, right: .74, bottom: .14),
    ]);

    expect(result.hasLegendHeading, isTrue);
    expect(result.ignoredRows, 0);
    expect(result.definitions, hasLength(1));
    expect(result.definitions.single.code, 'AS');
    expect(result.definitions.single.timeWindows, const [
      WorkCodeTimeWindow(startMinute: 360, endMinute: 540),
      WorkCodeTimeWindow(startMinute: 810, endMinute: 990),
    ]);
    expect(result.definitions.single.flightIds, ['ZX1020', 'QW333']);
    expect(result.definitions.single.assignmentDetails, 'ZX1020 QW333');
    expect(result.ignoredRows, 0);
  });

  test(
    'does not infer definitions from time rows without a legend heading',
    () {
      final result = const RosterLegendImportParser().detect(const [
        OcrTextToken(text: 'A1', left: .10, top: .10, right: .12, bottom: .11),
        OcrTextToken(
          text: '0600-0900',
          left: .14,
          top: .10,
          right: .20,
          bottom: .11,
        ),
      ]);

      expect(result.definitions, isEmpty);
      expect(result.hasLegendHeading, isFalse);
    },
  );

  test('stops reading legend rows at the next roster section heading', () {
    final result = const RosterLegendImportParser().detect(const [
      OcrTextToken(
        text: 'SHIFT LEGEND',
        left: .05,
        top: .10,
        right: .20,
        bottom: .11,
      ),
      OcrTextToken(text: 'A1', left: .06, top: .13, right: .08, bottom: .14),
      OcrTextToken(
        text: '0600-1400',
        left: .10,
        top: .13,
        right: .16,
        bottom: .14,
      ),
      OcrTextToken(
        text: 'SUPERVISORS',
        left: .05,
        top: .20,
        right: .18,
        bottom: .21,
      ),
      // The supervisor directory happens to contain a code-like ID and a
      // time range; it must not become another shift definition.
      OcrTextToken(text: 'B2', left: .06, top: .23, right: .08, bottom: .24),
      OcrTextToken(
        text: '0900-1700',
        left: .10,
        top: .23,
        right: .16,
        bottom: .24,
      ),
    ]);

    expect(result.definitions, hasLength(1));
    expect(result.definitions.single.code, 'A1');
  });

  test('does not collapse punctuation into a different code', () {
    final result = const RosterLegendImportParser().detect(const [
      OcrTextToken(
        text: 'SHIFT LEGEND',
        left: .05,
        top: .10,
        right: .20,
        bottom: .11,
      ),
      OcrTextToken(text: 'A-S', left: .06, top: .13, right: .08, bottom: .14),
      OcrTextToken(
        text: '0600-1400',
        left: .10,
        top: .13,
        right: .16,
        bottom: .14,
      ),
    ]);

    expect(result.definitions, isEmpty);
    expect(result.ignoredRows, 1);
  });

  test('recognizes explicit nonworking legend descriptions without times', () {
    final result = const RosterLegendImportParser().detect(const [
      OcrTextToken(
        text: 'SHIFT LEGEND',
        left: .05,
        top: .10,
        right: .20,
        bottom: .11,
      ),
      OcrTextToken(text: 'Z', left: .06, top: .13, right: .07, bottom: .14),
      OcrTextToken(
        text: 'Day off',
        left: .10,
        top: .13,
        right: .16,
        bottom: .14,
      ),
      OcrTextToken(text: 'LV', left: .06, top: .16, right: .08, bottom: .17),
      OcrTextToken(
        text: 'Annual leave',
        left: .10,
        top: .16,
        right: .20,
        bottom: .17,
      ),
      OcrTextToken(text: 'SL', left: .06, top: .19, right: .08, bottom: .20),
      OcrTextToken(
        text: 'Sick leave',
        left: .10,
        top: .19,
        right: .18,
        bottom: .20,
      ),
      OcrTextToken(text: 'CB', left: .06, top: .22, right: .08, bottom: .23),
      OcrTextToken(
        text: 'Contract break',
        left: .10,
        top: .22,
        right: .21,
        bottom: .23,
      ),
    ]);

    expect(result.definitions, hasLength(4));
    expect(result.definitions.map((definition) => definition.code), [
      'Z',
      'LV',
      'SL',
      'CB',
    ]);
    expect(
      result.definitions.map((definition) => definition.assignmentDetails),
      ['Day off', 'Annual leave', 'Sick leave', 'Contract break'],
    );
    expect(
      result.definitions.every((definition) => definition.timeWindows.isEmpty),
      isTrue,
    );
  });

  test(
    'does not turn an unexplained code row into a nonworking definition',
    () {
      final result = const RosterLegendImportParser().detect(const [
        OcrTextToken(
          text: 'SHIFT LEGEND',
          left: .05,
          top: .10,
          right: .20,
          bottom: .11,
        ),
        OcrTextToken(text: 'Q9', left: .06, top: .13, right: .08, bottom: .14),
        OcrTextToken(
          text: 'Special coverage',
          left: .10,
          top: .13,
          right: .20,
          bottom: .14,
        ),
      ]);

      expect(result.definitions, isEmpty);
      expect(result.ignoredRows, 0);
    },
  );

  test(
    'flags definitions with leftover OCR clock fragments for manual review',
    () {
      const uncertain = WorkCodeLegend(
        id: 'ocr-legend-uncertain',
        code: 'T8',
        assignmentDetails: '0610-09Ooo/1 ZX100 ExampleCarrier',
        timeWindows: [WorkCodeTimeWindow(startMinute: 180, endMinute: 960)],
      );
      const clear = WorkCodeLegend(
        id: 'ocr-legend-clear',
        code: 'Q7',
        assignmentDetails: 'ZX1000 QW3333',
        timeWindows: [WorkCodeTimeWindow(startMinute: 390, endMinute: 570)],
      );

      expect(
        const RosterLegendImportParser().isSafeToPreselect(uncertain),
        isFalse,
      );
      expect(const RosterLegendImportParser().isSafeToPreselect(clear), isTrue);
    },
  );

  test('does not preselect incomplete or invalid detected code patterns', () {
    const parser = RosterLegendImportParser();
    const threeBlocks = WorkCodeLegend(
      id: 'three-blocks',
      code: 'Q7',
      timeWindows: [
        WorkCodeTimeWindow(startMinute: 360, endMinute: 480),
        WorkCodeTimeWindow(startMinute: 600, endMinute: 720),
        WorkCodeTimeWindow(startMinute: 840, endMinute: 960),
      ],
    );
    const invalidTime = WorkCodeLegend(
      id: 'invalid-time',
      code: 'DA',
      timeWindows: [WorkCodeTimeWindow(startMinute: 540, endMinute: 540)],
    );
    const unexplained = WorkCodeLegend(id: 'unexplained', code: 'ZX');
    const dayOff = WorkCodeLegend(
      id: 'day-off',
      code: 'OFF',
      assignmentDetails: 'Day off',
    );

    expect(parser.isSafeToPreselect(threeBlocks), isFalse);
    expect(parser.isSafeToPreselect(invalidTime), isFalse);
    expect(parser.isSafeToPreselect(unexplained), isFalse);
    expect(parser.isSafeToPreselect(dayOff), isTrue);
  });
}
