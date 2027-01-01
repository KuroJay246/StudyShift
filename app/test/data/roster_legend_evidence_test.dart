import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/data/roster_grid_import.dart';
import 'package:shift_study/data/roster_legend_import.dart';

void main() {
  const parser = RosterLegendImportParser();
  OcrTextToken field(
    String text,
    double left,
    double right, {
    bool scanned = false,
  }) => OcrTextToken(
    text: text,
    left: left,
    top: .2,
    right: right,
    bottom: .22,
    source: scanned ? RecognitionSource.regionOcr : RecognitionSource.pdfText,
  );

  final printed = [
    const OcrTextToken(
      text: 'SHIFT LEGEND',
      left: .05,
      right: .25,
      top: .1,
      bottom: .12,
      source: RecognitionSource.pdfText,
    ),
    field('K3', .05, .11),
    field('0900-1400', .15, .32),
    field('RG013', .38, .49),
    field('BX47', .65, .76),
  ];

  RosterLegendDetection read(List<OcrTextToken> scan) =>
      parser.detectWithSelectableFallback(
        mergedTokens: [...printed, ...scan],
        selectableTokens: printed,
      );

  test(
    'a fused scan matching both positioned references is review evidence',
    () {
      final result = read([field('RG013BX47', .38, .76, scanned: true)]);
      expect(result.definitions.single.assignmentDetails, 'RG013 BX47');
      expect(result.definitions.single.flightIds, ['RG013', 'BX47']);
      expect(result.scanDescriptions['K3'], ['RG013BX47']);
    },
  );

  test('changed digits and punctuation remain separate interpretations', () {
    for (final other in ['RG13BX47', 'RG013BX48', 'RG013/BX47']) {
      final result = read([field(other, .38, .76, scanned: true)]);
      expect(
        result.definitions.map((d) => d.assignmentDetails),
        unorderedEquals(['RG013 BX47', other]),
      );
      expect(result.scanDescriptions, isEmpty);
    }
  });

  test('a text-only duty keeps a qualifier between printed words for review', () {
    final pdf = [
      ...printed.take(3),
      field('Dispatch', .38, .49),
      field('Team', .65, .76),
    ];
    final result = parser.detectWithSelectableFallback(
      mergedTokens: [...pdf, field('QA', .52, .59, scanned: true)],
      selectableTokens: pdf,
    );
    expect(result.definitions.single.assignmentDetails, 'Dispatch QA Team');
    expect(result.printedDefinitions.single.assignmentDetails, 'Dispatch Team');
    expect(result.definitions.single.flightIds, isEmpty);
    expect(result.scanDescriptions, isEmpty);
  });

  test('interleaved noise does not remove a separate trailing duty column', () {
    final result = read([
      field('ew-', .52, .59, scanned: true),
      field('North', .81, .92, scanned: true),
    ]);
    expect(result.definitions.single.assignmentDetails, 'RG013 BX47 North');
    expect(result.scanDescriptions['K3'], ['RG013 ew- BX47 North']);
    expect(result.printedDefinitions.single.assignmentDetails, 'RG013 BX47');
  });
}
