import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/data/roster_grid_import.dart';
import 'package:shift_study/data/roster_import_processing.dart';
import 'package:shift_study/platform/local_pdf_text_extractor.dart';

// Count source reads instead of relying on wall time or a particular machine.
class _CountedTokens extends UnmodifiableListView<OcrTextToken> {
  _CountedTokens(super.source);

  int reads = 0;

  @override
  OcrTextToken operator [](int index) {
    reads++;
    return super[index];
  }
}

void main() {
  test('native roster preserves shaded cells without competing OCR', () async {
    final doc = (await extractPdfTextLayer(
      _syntheticDailyRosterPdf(artwork: '1 1 0 rg 139 673 25 12 re f'),
    ))!;
    expect(doc.textOnlyPageObjects, isFalse);
    final inspection = await inspectNativePdfRoster(doc);
    final table = inspection!.matrix.candidates.single;
    expect(table.rows, hasLength(2));
    final first = table.rows.first.cells.first;
    expect(first.text, 'A01');
    expect(first.visualFills.single.argb, 0xffffff00);
    expect(first.requiresVisualReview, isTrue);
    expect(first.resolvedReading, isNull);
    final next = table.rows.first.cells[1];
    // The fixture's next word crosses the inferred column boundary.
    // It must stay reviewable for that reason alone.
    expect(next.text, 'A02');
    expect(next.requiresVisualReview, isFalse);
    expect(next.hasUncertainColumn, isTrue);
    expect(next.resolvedReading, isNull);
  });
  test(
    'unrecognized artwork and incomplete dates keep visual verification',
    () async {
      for (final bytes in [
        _syntheticDailyRosterPdf(artwork: '10 10 m 20 20 l 30 10 l h f'),
        _syntheticDailyRosterPdf(missingHeaderDay: 4),
      ]) {
        final doc = (await extractPdfTextLayer(bytes))!;
        expect(await inspectNativePdfRoster(doc), isNull);
      }
    },
  );
  test('merges duplicate PDF and Android text without repeating the page', () {
    const selectableText =
        'SYNTHETIC STAFF ROSTER\nEMPLOYEE: QA TEST USER\nDATE SHIFT CODE';
    const documentReadText =
        '\n--- Page 1 ---\nSYNTHETIC STAFF ROSTER\n'
        'EMPLOYEE: QA TEST USER\nDATE SHIFT CODE\n'
        'OCR-only note: blue cells indicate a contract break.\n';

    final merged = mergePdfRecognizedText(
      selectableText: selectableText,
      documentReadText: documentReadText,
    );

    expect(RegExp('SYNTHETIC STAFF ROSTER').allMatches(merged), hasLength(1));
    expect(
      merged,
      contains('OCR-only note: blue cells indicate a contract break.'),
    );
  });

  test('keeps distinct text from each PDF reading pass', () {
    final merged = mergePdfRecognizedText(
      selectableText: 'Selectable staff name',
      documentReadText: 'OCR-only colored-cell note',
    );

    expect(merged, contains('Selectable staff name'));
    expect(merged, contains('OCR-only colored-cell note'));
  });

  test(
    'deduplicates overlapping pages while retaining adjacent unique pages',
    () {
      final merged = mergePdfRecognizedText(
        selectableText:
            '--- Page 1 ---\nFirst page\n'
            '--- Page 2 ---\nShared middle page',
        documentReadText:
            '--- Page 2 ---\nShared middle page\n'
            '--- Page 3 ---\nLast page',
      );

      expect(RegExp('--- Page 1 ---').allMatches(merged), hasLength(1));
      expect(RegExp('--- Page 2 ---').allMatches(merged), hasLength(1));
      expect(RegExp('--- Page 3 ---').allMatches(merged), hasLength(1));
      expect(
        merged.indexOf('First page'),
        lessThan(merged.indexOf('Shared middle page')),
      );
      expect(
        merged.indexOf('Shared middle page'),
        lessThan(merged.indexOf('Last page')),
      );
    },
  );

  test('retains identical text on separate physical pages', () {
    final merged = mergePdfRecognizedText(
      selectableText:
          '--- Page 1 ---\nRepeated header\n'
          '--- Page 2 ---\nRepeated header',
      documentReadText:
          '--- Page 1 ---\nRepeated header\n'
          '--- Page 2 ---\nRepeated header',
    );

    expect(RegExp('Repeated header').allMatches(merged), hasLength(2));
  });

  test('preserves conflicting compact codes on an overlapping page', () {
    final merged = mergePdfRecognizedText(
      selectableText: '--- Page 1 ---\nShift code A1',
      documentReadText: '--- Page 1 ---\nShift code AI',
    );

    expect(merged, contains('Shift code A1'));
    expect(merged, contains('Shift code AI'));
  });

  test('supplements selectable PDF text with non-overlapping OCR tokens', () {
    const textTokens = [
      OcrTextToken(
        text: 'Roster',
        left: .1,
        top: .1,
        right: .3,
        bottom: .15,
        page: 0,
      ),
    ];
    const ocrTokens = [
      OcrTextToken(
        text: 'Roster',
        left: .11,
        top: .1,
        right: .29,
        bottom: .15,
        page: 0,
      ),
      OcrTextToken(
        text: 'PM',
        left: .7,
        top: .4,
        right: .8,
        bottom: .46,
        page: 0,
      ),
      OcrTextToken(
        text: 'Day 2',
        left: .1,
        top: .1,
        right: .3,
        bottom: .15,
        page: 1,
      ),
    ];

    final merged = mergePdfTextAndOcrTokens(
      textLayerTokens: textTokens,
      ocrTokens: ocrTokens,
    );

    expect(merged.map((token) => token.text), ['Roster', 'PM', 'Day 2']);
    expect(merged.map((token) => token.page), [0, 0, 1]);
  });
  test('collapses an OCR name phrase matching adjacent PDF words', () {
    const pdfTokens = [
      OcrTextToken(
        text: 'Riley',
        left: .20,
        top: .40,
        right: .31,
        bottom: .45,
        page: 0,
        source: RecognitionSource.pdfText,
        observationId: 'pdf-first-name',
      ),
      OcrTextToken(
        text: 'Parker',
        left: .32,
        top: .40,
        right: .46,
        bottom: .45,
        page: 0,
        source: RecognitionSource.pdfText,
        observationId: 'pdf-last-name',
      ),
    ];
    const phraseOcr = OcrTextToken(
      text: 'Riley Parker',
      left: .195,
      top: .395,
      right: .465,
      bottom: .455,
      page: 0,
      source: RecognitionSource.regionOcr,
      observationId: 'ocr-full-name',
      recognitionPassId: 'row-pass',
    );

    final merged = mergePdfTextAndOcrTokens(
      textLayerTokens: pdfTokens,
      ocrTokens: const [phraseOcr],
    );

    expect(merged.map((token) => token.text), ['Riley', 'Parker']);
    expect(
      merged.first.corroboratingObservations.map(
        (observation) => observation.text,
      ),
      ['Riley Parker'],
    );
    expect(merged.last.corroboratingObservations, isEmpty);
  });
  test(
    'keeps an uncertain phrase when it matches multiple PDF word sequences',
    () {
      const first = OcrTextToken(
        text: 'Riley',
        left: .20,
        top: .40,
        right: .31,
        bottom: .45,
        page: 0,
        source: RecognitionSource.pdfText,
      );
      const last = OcrTextToken(
        text: 'Parker',
        left: .32,
        top: .40,
        right: .46,
        bottom: .45,
        page: 0,
        source: RecognitionSource.pdfText,
      );
      const phrase = OcrTextToken(
        text: 'Riley Parker',
        left: .195,
        top: .395,
        right: .465,
        bottom: .455,
        page: 0,
        source: RecognitionSource.regionOcr,
      );

      final merged = mergePdfTextAndOcrTokens(
        textLayerTokens: const [first, last, first, last],
        ocrTokens: const [phrase],
      );

      expect(merged, hasLength(5));
      expect(merged.last.text, 'Riley Parker');
    },
  );

  test('retains OCR evidence when duplicate PDF text is collapsed', () {
    const pdf = OcrTextToken(
      text: 'Marrvin',
      left: .10,
      top: .10,
      right: .30,
      bottom: .14,
      page: 0,
      source: RecognitionSource.pdfText,
      observationId: 'pdf-name-1',
      recognitionPassId: 'pdf-text-pass',
      geometryOrigin: RecognitionGeometryOrigin.pdfCharacterBounds,
    );
    const ocr = OcrTextToken(
      text: 'Marrvin',
      left: .101,
      top: .101,
      right: .301,
      bottom: .141,
      page: 0,
      source: RecognitionSource.regionOcr,
      observationId: 'ocr-name-1',
      recognitionPassId: 'region-pass-1',
      geometryOrigin: RecognitionGeometryOrigin.ocrElementBounds,
      confidence: .42,
    );

    final merged = mergePdfTextAndOcrTokens(
      textLayerTokens: const [pdf],
      ocrTokens: const [ocr],
    );

    expect(merged, hasLength(1));
    expect(merged.single.source, RecognitionSource.pdfText);
    expect(merged.single.observationId, 'pdf-name-1');
    expect(merged.single.confidence, isNull);
    expect(merged.single.corroboratingObservations, hasLength(1));
    final evidence = merged.single.corroboratingObservations.single;
    expect(evidence.text, 'Marrvin');
    expect(evidence.source, RecognitionSource.regionOcr);
    expect(evidence.observationId, 'ocr-name-1');
    expect(evidence.recognitionPassId, 'region-pass-1');
    expect(evidence.geometryOrigin, RecognitionGeometryOrigin.ocrElementBounds);
    expect(evidence.confidence, .42);
  });
  test(
    'repeated reconciliation does not duplicate identified OCR evidence',
    () {
      const pdf = OcrTextToken(
        text: 'Morgan',
        left: .10,
        top: .10,
        right: .30,
        bottom: .14,
        page: 0,
        source: RecognitionSource.pdfText,
        corroboratingObservations: [
          RecognitionObservationEvidence(
            text: 'Morgan',
            left: .101,
            top: .101,
            right: .301,
            bottom: .141,
            page: 0,
            source: RecognitionSource.fullPageOcr,
            observationId: 'ocr-observation',
            recognitionPassId: 'ocr-pass-1',
            geometryOrigin: RecognitionGeometryOrigin.ocrElementBounds,
            confidence: .91,
          ),
        ],
      );
      const sameObservation = OcrTextToken(
        text: 'Morgan',
        left: .101,
        top: .101,
        right: .301,
        bottom: .141,
        page: 0,
        source: RecognitionSource.fullPageOcr,
        observationId: 'ocr-observation',
        recognitionPassId: 'ocr-pass-1',
        geometryOrigin: RecognitionGeometryOrigin.ocrElementBounds,
        confidence: .91,
      );
      final merged = mergePdfTextAndOcrTokens(
        textLayerTokens: const [pdf],
        ocrTokens: const [sameObservation],
      );
      expect(merged, hasLength(1));
      expect(merged.single.corroboratingObservations, hasLength(1));
    },
  );
  test('preserves same-text OCR evidence from distinct recognition passes', () {
    const pdf = OcrTextToken(
      text: 'Morgan',
      left: .10,
      top: .10,
      right: .30,
      bottom: .14,
      page: 0,
      source: RecognitionSource.pdfText,
      corroboratingObservations: [
        RecognitionObservationEvidence(
          text: 'Morgan',
          left: .101,
          top: .101,
          right: .301,
          bottom: .141,
          page: 0,
          source: RecognitionSource.fullPageOcr,
          observationId: 'ocr-observation',
          recognitionPassId: 'ocr-pass-1',
          geometryOrigin: RecognitionGeometryOrigin.ocrElementBounds,
          confidence: .91,
        ),
      ],
    );
    const secondPass = OcrTextToken(
      text: 'Morgan',
      left: .101,
      top: .101,
      right: .301,
      bottom: .141,
      page: 0,
      source: RecognitionSource.fullPageOcr,
      observationId: 'ocr-observation',
      recognitionPassId: 'ocr-pass-2',
      geometryOrigin: RecognitionGeometryOrigin.ocrElementBounds,
      confidence: .90,
    );
    final merged = mergePdfTextAndOcrTokens(
      textLayerTokens: const [pdf],
      ocrTokens: const [secondPass],
    );
    expect(merged, hasLength(1));
    expect(
      merged.single.corroboratingObservations.map(
        (observation) => observation.recognitionPassId,
      ),
      ['ocr-pass-1', 'ocr-pass-2'],
    );
  });

  test(
    'keeps additional OCR text when only part of its box overlaps PDF text',
    () {
      const pdf = OcrTextToken(
        text: 'Alex',
        left: .10,
        top: .10,
        right: .20,
        bottom: .14,
      );
      const ocr = OcrTextToken(
        text: 'Alex AM',
        left: .10,
        top: .10,
        right: .35,
        bottom: .14,
      );

      final merged = mergePdfTextAndOcrTokens(
        textLayerTokens: [pdf],
        ocrTokens: [ocr],
      );

      expect(merged.map((token) => token.text), ['Alex', 'Alex AM']);
    },
  );

  test('preserves conflicting OCR and PDF readings for later review', () {
    const pdf = OcrTextToken(
      text: 'Morrison',
      left: .10,
      top: .10,
      right: .30,
      bottom: .14,
    );
    const ocr = OcrTextToken(
      text: 'Morris',
      left: .10,
      top: .10,
      right: .30,
      bottom: .14,
    );

    final merged = mergePdfTextAndOcrTokens(
      textLayerTokens: [pdf],
      ocrTokens: [ocr],
    );

    expect(merged.map((token) => token.text), ['Morrison', 'Morris']);
  });

  test('keeps OCR observations when duplicate association is not unique', () {
    const pdf = OcrTextToken(
      text: 'Q1',
      left: .10,
      top: .10,
      right: .30,
      bottom: .14,
    );
    const ocrCopies = [
      OcrTextToken(text: 'Q1', left: .10, top: .10, right: .30, bottom: .14),
      OcrTextToken(text: 'Q1', left: .10, top: .10, right: .30, bottom: .14),
    ];

    final merged = mergePdfTextAndOcrTokens(
      textLayerTokens: [pdf],
      ocrTokens: ocrCopies,
    );

    expect(merged, hasLength(3));
  });

  test('keeps an OCR observation matching multiple PDF tokens', () {
    const pdfTokens = [
      OcrTextToken(text: 'Q1', left: .10, top: .10, right: .30, bottom: .14),
      OcrTextToken(text: 'Q1', left: .10, top: .10, right: .30, bottom: .14),
    ];
    const ocr = OcrTextToken(
      text: 'Q1',
      left: .10,
      top: .10,
      right: .30,
      bottom: .14,
    );

    final merged = mergePdfTextAndOcrTokens(
      textLayerTokens: pdfTokens,
      ocrTokens: [ocr],
    );

    expect(merged, hasLength(3));
  });

  test('dense repeated codes only compare nearby PDF rows', () {
    const count = 128;
    OcrTextToken token(int row, {required bool printed}) => OcrTextToken(
      text: 'R7',
      left: .25,
      right: .31,
      top: (row + .1) / count,
      bottom: (row + .8) / count,
      source: printed ? RecognitionSource.pdfText : RecognitionSource.regionOcr,
      observationId: printed ? 'pdf-$row' : 'scan-$row',
    );
    final printed = _CountedTokens([
      for (var i = count - 1; i >= 0; i--) token(i, printed: true),
    ]);
    final merged = mergePdfTextAndOcrTokens(
      textLayerTokens: printed,
      ocrTokens: [for (var i = 0; i < count; i++) token(i, printed: false)],
    );
    expect(merged, hasLength(count));
    for (final (index, token) in merged.indexed) {
      final row = count - 1 - index;
      expect(token.observationId, 'pdf-$row');
      expect(token.corroboratingObservations.single.observationId, 'scan-$row');
    }
    expect(printed.reads, lessThan(count * 8));
  });

  test(
    'roster source preview keeps a non-text PDF upright and bounded',
    () async {
      final png = await renderRosterPreview(_singlePageTextPdf(text: false), 0);
      expect(png, isNotNull);
      expect(png!.take(8), [137, 80, 78, 71, 13, 10, 26, 10]);
      final codec = await ui.instantiateImageCodec(png);
      addTearDown(codec.dispose);
      final image = (await codec.getNextFrame()).image;
      addTearDown(image.dispose);
      expect(image.width / image.height, closeTo(612 / 792, .001));
      expect(image.height, lessThanOrEqualTo(2048));
      expect(image.width * image.height, lessThanOrEqualTo(3000000));
      final pixels = (await image.toByteData())!;
      // The synthetic document contains one black square in the lower left.
      int red(int x, int y) => pixels.getUint8((image.width * y + x) * 4);
      expect(red(5, image.height - 5), 0);
      expect(red(5, 5), 255);
      expect(red(image.width - 5, image.height - 5), 255);
    },
  );

  test(
    'roster source preview declines invalid pages and unsafe sizes',
    () async {
      final page = _singlePageTextPdf();
      expect(await renderRosterPreview(page, -1), isNull);
      expect(await renderRosterPreview(page, 1), isNull);
      expect(await renderRosterPreview(Uint8List(15), 0), isNull);
      expect(
        await renderRosterPreview(Uint8List(10 * 1024 * 1024 + 1), 0),
        isNull,
      );
    },
  );

  test(
    'roster source preview shares PDFium with selectable extraction',
    () async {
      final page = _singlePageTextPdf();
      final results = await Future.wait<Object?>([
        renderRosterPreview(page, 0),
        extractPdfTextLayer(page),
      ]);
      expect(results.first, isA<Uint8List>());
      expect((results.last as PdfTextLayerDocument).text, contains('Staff 01'));
    },
  );

  test('extracts selectable PDF text with positioned tokens locally', () async {
    final result = await extractPdfTextLayer(_singlePageTextPdf());

    expect(result, isNotNull);
    expect(result!.text, contains('Roster'));
    expect(result.text, contains('Staff 01'));
    expect(result.text, contains('PM'));
    expect(result.tokens.map((token) => token.text), contains('Staff'));
    expect(
      result.tokens.every((token) => token.source == RecognitionSource.pdfText),
      isTrue,
    );
    expect(
      result.tokens.every(
        (token) =>
            token.left >= 0 &&
            token.right <= 1 &&
            token.top >= 0 &&
            token.bottom <= 1,
      ),
      isTrue,
    );
  });

  test('returns no text-layer result for a PDF with no text objects', () async {
    final result = await extractPdfTextLayer(_singlePageTextPdf(text: false));
    expect(result, isNull);
  });

  test(
    'reads a synthetic Excel-style roster by physical date columns',
    () async {
      final document = await extractPdfTextLayer(_syntheticRosterPdf());

      expect(document, isNotNull);
      final detection = const RosterGridImportParser().detect(document!.tokens);
      expect(detection.candidates, hasLength(1));

      final roster = detection.candidates.single;
      expect(roster.columns.map((column) => column.dayNumber), [1, 2, 3, 4, 5]);
      expect(roster.columns.map((column) => column.month), everyElement(12));
      expect(roster.columns.map((column) => column.year), everyElement(2026));
      expect(roster.rows.map((row) => row.label), [
        'Alex Example',
        'Sam Worker',
        'Morgan Vale Vale',
      ]);
      expect(roster.rows.first.cells.map((cell) => cell.text), [
        'AM',
        'PM',
        'OFF',
        'PM',
        'AM',
      ]);
      expect(roster.rows.last.cells.map((cell) => cell.text), [
        'A1',
        'A1',
        'A1',
        'A1',
        'A1',
      ]);
      expect(roster.rows.last.labelNeedsReview, isTrue);
      expect(roster.rows[1].cells.map((cell) => cell.text), [
        'PM',
        'AM',
        'PM',
        'OFF',
        'AM',
      ]);
      expect(
        roster.rows
            .expand((row) => row.cells)
            .every((cell) => !cell.isAmbiguous),
        isTrue,
      );
    },
  );

  test('applies an explicit roster date range to bare day columns', () async {
    final document = await extractPdfTextLayer(
      _syntheticRosterPdf(monthInHeaders: false),
    );

    expect(document, isNotNull);
    final roster = const RosterGridImportParser()
        .detect(document!.tokens)
        .candidates
        .single;
    expect(roster.columns.map((column) => column.dayNumber), [1, 2, 3, 4, 5]);
    expect(roster.columns.map((column) => column.month), everyElement(12));
    expect(roster.columns.map((column) => column.year), everyElement(2026));
  });

  test('preserves all 15 positioned dates and staff names under a nearby range title', () async {
    final document = await extractPdfTextLayer(_syntheticDailyRosterPdf());

    expect(document, isNotNull);
    expect(document!.textOnlyPageObjects, isTrue);
    expect(
      canUseTextOnlyRosterFastPath(
        pageCount: document.pageCount,
        textOnlyPageObjects: document.textOnlyPageObjects,
        tokens: document.tokens,
      ),
      isFalse,
    );
    final detection = const RosterGridImportParser().detect(document.tokens);
    expect(detection.candidates, hasLength(1));
    final roster = detection.candidates.single;
    expect(roster.columns.map((column) => column.dayNumber), [
      for (var day = 1; day <= 15; day++) day,
    ]);
    expect(roster.rows.map((row) => row.label), [
      'Taylor ONeil-Smith',
      'Morgan Vale Vale',
    ]);
    expect(roster.rows, hasLength(2));
    expect(roster.rows.every((row) => row.cells.length == 15), isTrue);
    expect(roster.rows.first.cells.map((cell) => cell.text), [
      for (var day = 1; day <= 15; day++) 'A${day.toString().padLeft(2, '0')}',
    ]);
  });

  test(
    'flags a missing middle PDF date instead of silently shifting cells',
    () async {
      final document = await extractPdfTextLayer(
        _syntheticDailyRosterPdf(missingHeaderDay: 4),
      );

      expect(document, isNotNull);
      final detection = const RosterGridImportParser().detect(document!.tokens);
      expect(detection.candidates, hasLength(1));
      final roster = detection.candidates.single;
      expect(roster.columns.map((column) => column.dayNumber), [
        for (var day = 1; day <= 15; day++) day,
      ]);
      expect(
        roster.columns
            .where((column) => column.needsDateConfirmation)
            .map((column) => column.dayNumber),
        contains(4),
      );
      expect(roster.rows.map((row) => row.label), [
        'Taylor ONeil-Smith',
        'Morgan Vale Vale',
      ]);
      expect(roster.rows, hasLength(2));
      expect(roster.rows.first.cells, hasLength(15));
      expect(roster.rows.first.cells[3].text, 'A04');
      expect(roster.rows.last.cells, hasLength(15));
      expect(roster.rows.last.cells[3].text, 'B04');
      expect(
        canUseTextOnlyRosterFastPath(
          pageCount: document.pageCount,
          textOnlyPageObjects: document.textOnlyPageObjects,
          tokens: document.tokens,
        ),
        isFalse,
      );
    },
  );

  test('vector artwork keeps the visual verification path', () async {
    final document = await extractPdfTextLayer(
      _syntheticDailyRosterPdf(vectorCell: true),
    );
    expect(document, isNotNull);
    expect(document!.textOnlyPageObjects, isFalse);
    expect(
      canUseTextOnlyRosterFastPath(
        pageCount: document.pageCount,
        textOnlyPageObjects: document.textOnlyPageObjects,
        tokens: document.tokens,
      ),
      isFalse,
    );
  });

  test('complete text-only roster can skip the slow visual read', () async {
    final bytes = await File('test/fixtures/synthetic-fifteen-day-roster.pdf')
        .readAsBytes();
    final document = await extractPdfTextLayer(bytes);
    expect(document, isNotNull);
    expect(document!.textOnlyPageObjects, isTrue);
    expect(
      canUseTextOnlyRosterFastPath(
        pageCount: document.pageCount,
        textOnlyPageObjects: document.textOnlyPageObjects,
        tokens: document.tokens,
      ),
      isTrue,
    );
    final table = const RosterGridImportParser()
        .detect(document.tokens)
        .candidates
        .single;
    expect(table.columns, hasLength(15));
    expect(table.rows, hasLength(2));
    expect(table.rows.every((row) => row.cells.length == 15), isTrue);
  });

  test('complete text-only tables on every page can skip visual reading', () async {
    final bytes = await File('test/fixtures/synthetic-two-page-roster.pdf')
        .readAsBytes();
    final document = (await extractPdfTextLayer(bytes))!;
    expect(document.pageCount, 2);
    expect(document.textOnlyPageObjects, isTrue);
    final firstPage = document.tokens.where((token) => token.page == 0).toList();
    final secondPage = document.tokens.where((token) => token.page == 1).toList();
    expect(firstPage, isNotEmpty);
    expect(secondPage, isNotEmpty);
    final tables = const RosterGridImportParser().detect(document.tokens).candidates;
    expect(tables, hasLength(2));
    expect(tables.map((table) => table.page), [0, 1]);
    expect(tables.first.columns.map((column) => column.dayNumber), [
      for (var day = 1; day <= 15; day++) day,
    ]);
    expect(tables.last.columns.map((column) => column.dayNumber), [
      for (var day = 16; day <= 30; day++) day,
    ]);
    expect(
      canUseTextOnlyRosterFastPath(
        pageCount: document.pageCount,
        textOnlyPageObjects: document.textOnlyPageObjects,
        tokens: document.tokens,
      ),
      isTrue,
    );
    expect(
      canUseTextOnlyRosterFastPath(
        pageCount: 2,
        textOnlyPageObjects: true,
        tokens: firstPage,
      ),
      isFalse,
    );
    final incompleteSecondPage = [...document.tokens];
    final missingCellIndex = incompleteSecondPage.indexWhere(
      (token) => token.page == 1 && token.text == 'DA',
    );
    expect(missingCellIndex, greaterThanOrEqualTo(0));
    incompleteSecondPage.removeAt(missingCellIndex);
    expect(
      canUseTextOnlyRosterFastPath(
        pageCount: 2,
        textOnlyPageObjects: true,
        tokens: incompleteSecondPage,
      ),
      isFalse,
    );
  });
}

Uint8List _singlePageTextPdf({bool text = true}) {
  final content = text
      ? 'BT /F1 12 Tf 72 720 Td (Roster) Tj 0 -18 Td (Staff 01) Tj 0 -18 Td (PM) Tj ET'
      : '0 0 100 100 re f';
  final objects = <String>[
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 5 0 R >> >> /Contents 4 0 R >>',
    '<< /Length ${utf8.encode(content).length} >>\nstream\n$content\nendstream',
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
  ];
  final out = StringBuffer('%PDF-1.4\n');
  final offsets = <int>[0];
  for (var i = 0; i < objects.length; i++) {
    offsets.add(utf8.encode(out.toString()).length);
    out.write('${i + 1} 0 obj\n${objects[i]}\nendobj\n');
  }
  final xrefOffset = utf8.encode(out.toString()).length;
  out.write('xref\n0 ${objects.length + 1}\n');
  out.write('0000000000 65535 f \n');
  for (final offset in offsets.skip(1)) {
    out.write('${offset.toString().padLeft(10, '0')} 00000 n \n');
  }
  out.write('trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\n');
  out.write('startxref\n$xrefOffset\n%%EOF');
  return Uint8List.fromList(utf8.encode(out.toString()));
}

Uint8List _syntheticRosterPdf({bool monthInHeaders = true}) {
  final items = <(double, double, String)>[
    (40, 750, 'December 1st till 5th 2026'),
    (50, 710, 'Staff'),
    (175, 710, monthInHeaders ? 'Dec 1 2026' : '1'),
    (245, 710, monthInHeaders ? 'Dec 2 2026' : '2'),
    (315, 710, monthInHeaders ? 'Dec 3 2026' : '3'),
    (385, 710, monthInHeaders ? 'Dec 4 2026' : '4'),
    (455, 710, monthInHeaders ? 'Dec 5 2026' : '5'),
    (40, 675, 'Alex Example'),
    (178, 675, 'AM'),
    (248, 675, 'PM'),
    (318, 675, 'OFF'),
    (388, 675, 'PM'),
    (458, 675, 'AM'),
    (40, 645, 'Sam Worker'),
    (178, 645, 'PM'),
    (248, 645, 'AM'),
    (318, 645, 'PM'),
    (388, 645, 'OFF'),
    (458, 645, 'AM'),
    (40, 615, 'Morgan Vale Vale'),
    (178, 615, 'A1'),
    (248, 615, 'A1'),
    (318, 615, 'A1'),
    (388, 615, 'A1'),
    (458, 615, 'A1'),
    (40, 585, 'SHIFT DEFINITIONS'),
    (40, 565, 'AM = Morning duty,'),
    (178, 565, '06:00-10:00'),
    (248, 565, '12:00-14:00'),
  ];
  final commands = items
      .map((item) {
        final escaped = item.$3
            .replaceAll('\\', r'\\')
            .replaceAll('(', r'\(')
            .replaceAll(')', r'\)');
        return 'BT /F1 10 Tf 1 0 0 1 ${item.$1} ${item.$2} Tm ($escaped) Tj ET';
      })
      .join('\n');
  final objects = <String>[
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 5 0 R >> >> /Contents 4 0 R >>',
    '<< /Length ${utf8.encode(commands).length} >>\nstream\n$commands\nendstream',
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
  ];
  final out = StringBuffer('%PDF-1.4\n');
  final offsets = <int>[0];
  for (var i = 0; i < objects.length; i++) {
    offsets.add(utf8.encode(out.toString()).length);
    out.write('${i + 1} 0 obj\n${objects[i]}\nendobj\n');
  }
  final xrefOffset = utf8.encode(out.toString()).length;
  out.write('xref\n0 ${objects.length + 1}\n');
  out.write('0000000000 65535 f \n');
  for (final offset in offsets.skip(1)) {
    out.write('${offset.toString().padLeft(10, '0')} 00000 n \n');
  }
  out.write('trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\n');
  out.write('startxref\n$xrefOffset\n%%EOF');
  return Uint8List.fromList(utf8.encode(out.toString()));
}

Uint8List _syntheticDailyRosterPdf({
  int? missingHeaderDay,
  bool vectorCell = false,
  String artwork = '',
}) {
  const pageWidth = 612.0;
  const firstDateX = 147.0;
  const dateSpacing = 29.0;
  final items = <(double, double, String)>[
    (40, 750, 'December 1st till 15th roster 2026'),
    (40, 710, 'Staff'),
    for (var day = 1; day <= 15; day++)
      if (day != missingHeaderDay)
        (firstDateX + (day - 1) * dateSpacing, 710, '$day'),
    (40, 675, 'Taylor ONeil-Smith'),
    for (var day = 1; day <= 15; day++)
      (
        firstDateX + (day - 1) * dateSpacing + 3,
        675,
        'A${day.toString().padLeft(2, '0')}',
      ),
    (40, 645, 'Morgan Vale Vale'),
    for (var day = 1; day <= 15; day++)
      (
        firstDateX + (day - 1) * dateSpacing + 3,
        645,
        'B${day.toString().padLeft(2, '0')}',
      ),
  ];
  final commands =
      items
          .map((item) {
            final escaped = item.$3
                .replaceAll('\\', r'\\')
                .replaceAll('(', r'\(')
                .replaceAll(')', r'\)');
            return 'BT /F1 9 Tf 1 0 0 1 ${item.$1} ${item.$2} Tm ($escaped) Tj ET';
          })
          .join('\n') +
      (vectorCell ? '\n0 0 10 10 re f' : '\n$artwork');
  final objects = <String>[
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 $pageWidth 792] /Resources << /Font << /F1 5 0 R >> >> /Contents 4 0 R >>',
    '<< /Length ${utf8.encode(commands).length} >>\nstream\n$commands\nendstream',
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
  ];
  final out = StringBuffer('%PDF-1.4\n');
  final offsets = <int>[0];
  for (var index = 0; index < objects.length; index++) {
    offsets.add(utf8.encode(out.toString()).length);
    out.write('${index + 1} 0 obj\n${objects[index]}\nendobj\n');
  }
  final xrefOffset = utf8.encode(out.toString()).length;
  out.write('xref\n0 ${objects.length + 1}\n');
  out.write('0000000000 65535 f \n');
  for (final offset in offsets.skip(1)) {
    out.write('${offset.toString().padLeft(10, '0')} 00000 n \n');
  }
  out.write('trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\n');
  out.write('startxref\n$xrefOffset\n%%EOF');
  return Uint8List.fromList(utf8.encode(out.toString()));
}
