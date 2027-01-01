import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/data/roster_grid_import.dart';

OcrTextToken word(
  String text,
  double x,
  double y, {
  bool scan = false,
  double width = .04,
  double height = .004,
}) {
  return OcrTextToken(
    text: text,
    left: x,
    right: x + width,
    top: y - height / 2,
    bottom: y + height / 2,
    source: scan ? RecognitionSource.regionOcr : RecognitionSource.pdfText,
    geometryOrigin: scan
        ? RecognitionGeometryOrigin.ocrElementBounds
        : RecognitionGeometryOrigin.pdfCharacterBounds,
    confidence: scan ? .99 : null,
  );
}

RosterGridCandidate readGrid(List<OcrTextToken> scan) {
  final printed = [
    for (var i = 0; i < 5; i++) word('${i + 1}', .3 + i * .12, .09),
    for (final (name, y) in [('Example', .14), ('Sample', .155)]) ...[
      word(name, .02, y),
      word('Person', .07, y),
      for (var i = 0; i < 5; i++) word('D$i', .3 + i * .12, y),
    ],
  ];
  return const RosterGridImportParser()
      .detectPrintedAxis(printed, [...printed, ...scan])
      .candidates
      .single;
}

void main() {
  test(
    'a shifted scan covering one baseline cannot create an extra person',
    () {
      final table = readGrid([
        word('Example', .02, .143, height: .008, scan: true),
        word('Person', .07, .143, height: .008, scan: true),
        for (var i = 0; i < 5; i++)
          word(
            i == 2 ? 'K2' : 'D$i',
            .3 + i * .12,
            .143,
            height: .008,
            scan: true,
          ),
      ]);
      expect(table.rows, hasLength(2));
      final cell = table.rows.first.cells[2];
      expect(cell.resolvedReading, isNull);
      expect(cell.observations.map((e) => e.text), containsAll(['D2', 'K2']));
      expect(table.rows.last.cells[2].text, 'D2');
    },
  );

  test(
    'independent scan-only worker remains visible between printed staff',
    () {
      final table = readGrid([
        word('Another Worker', .02, .147, scan: true),
        for (var i = 0; i < 5; i++) word('K$i', .3 + i * .12, .147, scan: true),
      ]);
      expect(table.rows, hasLength(3));
      expect(table.rows[1].label, 'Another Worker');
    },
  );

  test('the same full name over printed words is evidence, not a spelling conflict', () {
    final table = readGrid([
      word('Example Person', .02, .14, width: .09, scan: true),
    ]);
    final row = table.rows.first;
    expect(row.label, 'Example Person');
    expect(row.labelNeedsReview, isFalse);
    expect(row.nameObservations, hasLength(3));
    expect(row.nameConflicts, isEmpty);
  });

  test(
    'a different spelling over the printed words must still be reviewed',
    () {
      final table = readGrid([
        word('Exampel Person', .02, .14, width: .09, scan: true),
      ]);
      expect(table.rows.first.labelNeedsReview, isTrue);
      expect(table.rows.first.nameObservations, hasLength(3));
    },
  );
}
