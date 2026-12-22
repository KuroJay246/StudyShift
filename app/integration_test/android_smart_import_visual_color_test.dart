import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shift_study/data/roster_grid_import.dart';
import 'package:shift_study/data/roster_grid_selection_resolver.dart';
import 'package:shift_study/platform/local_pdf_text_extractor.dart';
import 'package:shift_study/platform/schedule_import_file_bridge.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'complete text grids keep visual fills when verification is required',
    (tester) async {
      const channel = MethodChannel('app.shiftstudy/debug_ocr');
      final result = await channel.invokeMapMethod<String, Object?>(
        'extractSyntheticRosterPdf',
        {
          'pdfBytes': _coloredSyntheticRosterPdf(dense: true),
          'forceVisualVerification': true,
        },
      );
      expect(result, isNotNull);
      final tokens = const ScheduleImportFileBridge().decodeOcrTokensForTest(
        result!['tokens'],
        extractionId: result['extractionId']! as String,
      );
      expect(
        tokens.where((token) => token.visualRegions.isNotEmpty),
        isNotEmpty,
      );
      expect(
        const RosterGridImportParser().detect(tokens).candidates,
        isNotEmpty,
      );
    },
  );

  for (final combined in [false, true]) {
    testWidgets(
      combined
          ? 'Smart Import combines selectable text and visual fills through review'
          : 'PDF raster fills reach their physical cells and require review without a clear key',
      (tester) async {
        final pdfBytes = _coloredSyntheticRosterPdf();

        // Confirm the same generated document has positioned, selectable PDF text.
        final textRead = Stopwatch()..start();
        final pdfText = await extractPdfTextLayer(pdfBytes);
        textRead.stop();
        expect(pdfText, isNotNull);
        expect(pdfText!.tokens.map((token) => token.text), contains('TR'));
        expect(
          pdfText.tokens.map((token) => token.text).join(' '),
          contains('Green fill = Training'),
        );

        // The debug-only native bridge invokes the production ScheduleOcrReader
        // against the generated PDF. It returns the same token payload shape used
        // by ScheduleOcrService; it does not synthesize OCR or fill detections.
        const nativeChannel = MethodChannel('app.shiftstudy/debug_ocr');
        final ocrToReview = Stopwatch()..start();
        final nativeResult = await nativeChannel
            .invokeMapMethod<String, Object?>('extractSyntheticRosterPdf', {
              'pdfBytes': pdfBytes,
            });
        final nativeMs = ocrToReview.elapsedMilliseconds;
        expect(nativeResult, isNotNull);
        expect(nativeResult!['name'], 'synthetic-color-roster.pdf');
        final tokens = const ScheduleImportFileBridge().decodeOcrTokensForTest(
          nativeResult['tokens'],
          extractionId: nativeResult['extractionId']! as String,
        );
        // Smart Import combines both sources. Keep native-only coverage separate.
        final observations = combined
            ? mergePdfTextAndOcrTokens(
                textLayerTokens: pdfText.tokens,
                ocrTokens: tokens,
              )
            : tokens;
        final detection = const RosterGridImportParser().detect(observations);
        expect(
          detection.candidates,
          hasLength(1),
          reason:
              'Synthetic PDF tokens: ${tokens.map((t) => t.text).join(" | ")}',
        );
        final roster = detection.candidates.single;
        final workerRows = roster.rows
            .where((row) => row.label.trim().toLowerCase() == 'worker')
            .toList(growable: false);
        expect(workerRows, hasLength(1));
        final worker = workerRows.single;
        // Stop at review model creation, before cell assertions or rendering.
        final selection = const RosterGridSelectionResolver().resolve(
          detection: detection,
          candidateIndex: 0,
          selectedRowIndex: roster.rows.indexOf(worker),
          firstDate: DateTime(2026, 12, 1),
        );
        ocrToReview.stop();
        debugPrint(
          'Synthetic visual roster read: selectable text ${textRead.elapsedMilliseconds} ms; '
          'native visual read $nativeMs ms; '
          'OCR through review model ${ocrToReview.elapsedMilliseconds} ms '
          '(${selection.cells.length} cells, includes native read).',
        );
        expect(worker.cells, hasLength(3));
        expect(worker.cells.map((cell) => cell.text), ['TR', 'A1', 'VA']);

        // The green legend applies to the first physical date cell only.
        final trainingCell = worker.cells[0];
        expect(trainingCell.text, 'TR');
        expect(trainingCell.visualMeaning?.toLowerCase(), 'training');
        expect(trainingCell.requiresVisualReview, isFalse);

        // A blue fill with no legend and two different fills in one cell must
        // remain unresolved through selection and cannot be saved by code alone.
        final unknownFill = worker.cells[1];
        expect(unknownFill.visualMeaning, isNull);
        expect(unknownFill.requiresVisualReview, isTrue);
        expect(selection.cells[1].needsReview, isTrue);
        expect(
          canAutomaticallyResolveRosterCodeCell(selection.cells[1]),
          isFalse,
        );
        expect(
          canResolveRosterCellReview(
            correctedCode: 'A1',
            excluded: false,
            requiresVisualReview: selection.cells[1].requiresVisualReview,
            visualReviewConfirmed: false,
          ),
          isFalse,
        );

        final conflictingFills = worker.cells[2];
        expect(conflictingFills.visualFills.length, greaterThanOrEqualTo(2));
        expect(conflictingFills.visualMeaning, isNull);
        expect(conflictingFills.requiresVisualReview, isTrue);
        expect(selection.cells[2].needsReview, isTrue);
        expect(
          canAutomaticallyResolveRosterCodeCell(selection.cells[2]),
          isFalse,
        );
        expect(
          canResolveRosterCellReview(
            correctedCode: 'VA',
            excluded: false,
            requiresVisualReview: selection.cells[2].requiresVisualReview,
            visualReviewConfirmed: false,
          ),
          isFalse,
        );
      },
    );
  }
}

Uint8List _coloredSyntheticRosterPdf({bool dense = false}) {
  const pageWidth = 792;
  const pageHeight = 792;
  // Green is the only legend-defined fill. Blue is intentionally unknown; the
  // last cell carries two separate, conflicting fill regions.
  final commands = <String>[
    'q 0.0 0.65 0.0 rg 135 650 52 30 re f Q',
    'q 0.0 0.2 0.85 rg 195 650 52 30 re f Q',
    'q 0.85 0.1 0.1 rg 252 650 21 30 re f Q',
    'q 0.9 0.8 0.0 rg 276 650 21 30 re f Q',
    for (final item in <(double, double, String)>[
      (40, 758, 'Synthetic roster December 1st 2026'),
      (40, 720, 'Staff'),
      (150, 720, '1'),
      (210, 720, '2'),
      (270, 720, '3'),
      if (dense) (330, 720, '4'),
      if (dense) (390, 720, '5'),
      (40, 670, 'Worker'),
      (150, 670, 'TR'),
      (210, 670, 'A1'),
      (270, 670, 'VA'),
      if (dense) ...[
        (330, 670, 'DA'),
        (390, 670, 'FS'),
        (40, 630, 'Alex'),
        (150, 630, 'VA'),
        (210, 630, 'DA'),
        (270, 630, 'FS'),
        (330, 630, 'A1'),
        (390, 630, 'TR'),
        (40, 590, 'Taylor'),
        (150, 590, 'FS'),
        (210, 590, 'A1'),
        (270, 590, 'DA'),
        (330, 590, 'TR'),
        (390, 590, 'VA'),
      ],
      if (dense) (480, 530, 'COLOR KEY') else (400, 620, 'COLOR KEY'),
      if (dense)
        (500, 510, 'Green fill = Training')
      else
        (430, 600, 'Green fill = Training'),
    ])
      'BT /F1 14 Tf 1 0 0 1 ${item.$1} ${item.$2} Tm (${item.$3}) Tj ET',
    if (dense)
      'q 0.0 0.65 0.0 rg 475 504 16 16 re f Q'
    else
      'q 0.0 0.65 0.0 rg 405 594 16 16 re f Q',
  ].join('\n');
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
