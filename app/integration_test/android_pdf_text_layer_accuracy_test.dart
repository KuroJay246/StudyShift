import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shift_study/data/roster_grid_import.dart';
import 'package:shift_study/data/roster_legend_import.dart';
import 'package:shift_study/platform/local_pdf_text_extractor.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Android PDF text layer preserves digit one in A1', (
    tester,
  ) async {
    final document = await extractPdfTextLayer(_selectableTextPdf('A1'));

    expect(document, isNotNull);
    expect(document!.text, contains('A1'));
    expect(document.tokens.map((token) => token.text), contains('A1'));
    expect(document.tokens.map((token) => token.text), isNot(contains('Al')));
  });

  testWidgets(
    'Android PDFium keeps a synthetic 15-day roster aligned by physical column',
    (tester) async {
      final document = await extractPdfTextLayer(_syntheticRosterPdf());

      expect(document, isNotNull);
      final tokens = document!.tokens;
      final parser = const RosterGridImportParser();
      final detection = parser.detect(tokens);
      expect(detection.candidates, hasLength(1));

      final roster = detection.candidates.single;
      expect(roster.columns, hasLength(15));
      expect(roster.columns.map((column) => column.dayNumber), [
        for (var day = 1; day <= 15; day++) day,
      ]);
      expect(parser.mapDates(roster, DateTime(2026, 12, 1)), [
        for (var day = 1; day <= 15; day++) DateTime(2026, 12, day),
      ]);

      final selected = roster.rows.singleWhere(
        (row) => row.label == 'Alex Example',
      );
      expect(selected.cells, hasLength(15));
      expect(selected.cells.map((cell) => cell.text), [
        'DA',
        'X',
        'FS',
        'X',
        'AA',
        'A',
        'AV',
        'PM',
        'X',
        'PM',
        'X',
        'DL',
        'BC',
        'BA',
        'VA',
      ]);

      final legend = const RosterLegendImportParser().detect(tokens);
      expect(legend.hasLegendHeading, isTrue);
      final recoveredLegend = const RosterLegendImportParser()
          .detectWithSelectableFallback(
            mergedTokens: tokens
                .where(
                  (token) =>
                      token.text != 'SHIFT LEGEND' &&
                      token.text != 'SHIFT' &&
                      token.text != 'LEGEND',
                )
                .toList(),
            selectableTokens: tokens,
          );
      expect(
        recoveredLegend.definitions.map((definition) => definition.code),
        legend.definitions.map((definition) => definition.code),
      );
      final split = legend.definitions.singleWhere((item) => item.code == 'FS');
      expect(split.timeWindows, hasLength(2));
      final overnight = legend.definitions.singleWhere(
        (item) => item.code == 'PM',
      );
      expect(overnight.timeWindows.single.endDayOffset, 1);
      expect(overnight.assignmentDetails, isEmpty);

      expect(
        parser.coworkersForCell(
          roster,
          selectedRow: roster.rows.indexOf(selected),
          columnIndex: 14,
          code: 'VA',
        ),
        ['Jordan Sample'],
      );
    },
  );

  testWidgets(
    'Android PDF text layer keeps all 16 dates beside a right-hand code legend',
    (tester) async {
      final document = await extractPdfTextLayer(
        _syntheticRosterPdf(includeDay31: true),
      );

      expect(document, isNotNull);
      final parser = const RosterGridImportParser();
      final detection = parser.detect(document!.tokens);
      expect(detection.candidates, hasLength(1));
      final roster = detection.candidates.single;
      expect(roster.columns.map((column) => column.dayNumber), [
        for (var day = 16; day <= 31; day++) day,
      ]);
      expect(parser.mapDates(roster, DateTime(2026, 12, 16)), [
        for (var day = 16; day <= 31; day++) DateTime(2026, 12, day),
      ]);
      final selected = roster.rows.singleWhere(
        (row) => row.label == 'Alex Example',
      );
      expect(selected.cells, hasLength(16));
      expect(selected.cells.last.text, 'DA');
      expect(
        parser.coworkersForCell(
          roster,
          selectedRow: roster.rows.indexOf(selected),
          columnIndex: 15,
          code: 'DA',
        ),
        ['Jordan Sample'],
      );
    },
  );
}

Uint8List _selectableTextPdf(String text) {
  final escaped = text
      .replaceAll(r'\', r'\\')
      .replaceAll('(', r'\(')
      .replaceAll(')', r'\)');
  final commands = 'BT /F1 12 Tf 1 0 0 1 72 720 Tm ($escaped) Tj ET';
  final objects = <String>[
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources '
        '<< /Font << /F1 5 0 R >> >> /Contents 4 0 R >>',
    '<< /Length ${utf8.encode(commands).length} >>\n'
        'stream\n$commands\nendstream',
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
  ];
  final output = StringBuffer('%PDF-1.4\n');
  final offsets = <int>[0];
  for (var index = 0; index < objects.length; index++) {
    offsets.add(utf8.encode(output.toString()).length);
    output.write('${index + 1} 0 obj\n${objects[index]}\nendobj\n');
  }
  final xrefOffset = utf8.encode(output.toString()).length;
  output.write('xref\n0 ${objects.length + 1}\n');
  output.write('0000000000 65535 f \n');
  for (final offset in offsets.skip(1)) {
    output.write('${offset.toString().padLeft(10, '0')} 00000 n \n');
  }
  output.write('trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\n');
  output.write('startxref\n$xrefOffset\n%%EOF');
  return Uint8List.fromList(utf8.encode(output.toString()));
}

Uint8List _syntheticRosterPdf({bool includeDay31 = false}) {
  const pageWidth = 792.0;
  final pageHeight = includeDay31 ? 1224.0 : 792.0;
  const firstDateX = 147.0;
  final dateSpacing = includeDay31 ? 28.0 : 29.0;
  const selectedCodes = [
    'DA',
    'X',
    'FS',
    'X',
    'AA',
    'A',
    'AV',
    'PM',
    'X',
    'PM',
    'X',
    'DL',
    'BC',
    'BA',
    'VA',
  ];
  const coworkerCodes = [
    'X',
    'X',
    'A',
    'X',
    'AA',
    'A',
    'AV',
    'PM',
    'X',
    'PM',
    'X',
    'DL',
    'BC',
    'BA',
    'VA',
  ];
  final firstDay = includeDay31 ? 16 : 1;
  final lastDay = includeDay31 ? 31 : 15;
  final headingY = includeDay31 ? 1182.0 : 750.0;
  final dateY = includeDay31 ? 1142.0 : 710.0;
  final firstRowY = includeDay31 ? 1107.0 : 675.0;
  final secondRowY = includeDay31 ? 1077.0 : 645.0;
  final firstRow = includeDay31 ? [...selectedCodes, 'DA'] : selectedCodes;
  final secondRow = includeDay31 ? [...coworkerCodes, 'DA'] : coworkerCodes;
  final heading = includeDay31
      ? 'Synthetic department roster December 16th till 31st 2026'
      : 'Synthetic department roster December 1st till 15th 2026';
  final items = <(double, double, String)>[
    (40, headingY, heading),
    (40, dateY, 'Staff'),
    for (var day = firstDay; day <= lastDay; day++)
      (firstDateX + (day - firstDay) * dateSpacing, dateY, '$day'),
    (40, firstRowY, 'Alex Example'),
    for (var day = 0; day < firstRow.length; day++)
      (firstDateX + day * dateSpacing + 3, firstRowY, firstRow[day]),
    (40, secondRowY, 'Jordan Sample'),
    for (var day = 0; day < secondRow.length; day++)
      (firstDateX + day * dateSpacing + 3, secondRowY, secondRow[day]),
    (600, dateY, 'SHIFT LEGEND'),
    (600, dateY - 30, 'DA'),
    (640, dateY - 30, '1400-1800'),
    (600, dateY - 50, 'FS'),
    (640, dateY - 50, '0630-0930 / 1330-1630'),
    (600, dateY - 70, 'PM'),
    (640, dateY - 70, '1600-0100'),
    (600, dateY - 90, 'VA'),
    (640, dateY - 90, '1400-2000'),
  ];
  final commands = items
      .map((item) {
        final escaped = item.$3
            .replaceAll('\\', r'\\')
            .replaceAll('(', r'\(')
            .replaceAll(')', r'\)');
        return 'BT /F1 9 Tf 1 0 0 1 ${item.$1} ${item.$2} Tm ($escaped) Tj ET';
      })
      .join('\n');
  final objects = <String>[
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 $pageWidth $pageHeight] /Resources << /Font << /F1 5 0 R >> >> /Contents 4 0 R >>',
    '<< /Length ${utf8.encode(commands).length} >>\nstream\n$commands\nendstream',
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
  ];
  final output = StringBuffer('%PDF-1.4\n');
  final offsets = <int>[0];
  for (var index = 0; index < objects.length; index++) {
    offsets.add(utf8.encode(output.toString()).length);
    output.write('${index + 1} 0 obj\n${objects[index]}\nendobj\n');
  }
  final xrefOffset = utf8.encode(output.toString()).length;
  output.write('xref\n0 ${objects.length + 1}\n');
  output.write('0000000000 65535 f \n');
  for (final offset in offsets.skip(1)) {
    output.write('${offset.toString().padLeft(10, '0')} 00000 n \n');
  }
  output.write('trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\n');
  output.write('startxref\n$xrefOffset\n%%EOF');
  return Uint8List.fromList(utf8.encode(output.toString()));
}
