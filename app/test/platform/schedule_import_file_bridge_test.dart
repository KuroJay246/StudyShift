import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/data/roster_grid_import.dart';
import 'package:shift_study/data/roster_grid_selection_resolver.dart';
import 'package:shift_study/platform/schedule_import_file_bridge.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('app.shiftstudy/import');
  const bridge = ScheduleImportFileBridge();

  test(
    'selected PDF requests native visual verification when required',
    () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            expect(call.method, 'extractSelectedOcr');
            expect(call.arguments, {'forceVisualVerification': true});
            return {
              'name': 'synthetic-roster.pdf',
              'text': 'Synthetic schedule',
              'tokens': '[]',
            };
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );

      final result = await bridge.extractSelectedOcr(
        forceVisualVerification: true,
      );
      expect(result.extractedText, 'Synthetic schedule');
    },
  );

  test('browser import policy permits structured local formats only', () {
    expect(
      ScheduleImportFileBridge.supportsBrowserImport('ROSTER.CSV'),
      isTrue,
    );
    expect(
      ScheduleImportFileBridge.supportsBrowserImport('classes.xlsx'),
      isTrue,
    );
    expect(
      ScheduleImportFileBridge.supportsBrowserImport('calendar.ics'),
      isTrue,
    );
    expect(
      ScheduleImportFileBridge.supportsBrowserImport('roster.pdf'),
      isFalse,
    );
    expect(
      ScheduleImportFileBridge.supportsBrowserImport('roster.png'),
      isFalse,
    );
    expect(
      ScheduleImportFileBridge.supportsBrowserImport('program.exe'),
      isFalse,
    );
  });

  test(
    'rejects malformed OCR tokens instead of silently dropping them',
    () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            expect(call.method, 'extractSelectedOcr');
            return {
              'name': 'synthetic-roster.pdf',
              'text': 'Synthetic schedule',
              'tokens': jsonEncode([
                {
                  'text': 'AM',
                  'left': .1,
                  'top': .2,
                  'right': .2,
                  'bottom': .3,
                  'page': 0,
                },
                {'text': 'silently missing bounds'},
              ]),
            };
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );

      await expectLater(
        bridge.extractSelectedOcr(),
        throwsA(isA<FormatException>()),
      );
    },
  );

  test('marks decoded observations as local OCR source', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          expect(call.method, 'extractSelectedOcr');
          return {
            'name': 'synthetic-roster.pdf',
            'text': 'Synthetic schedule',
            'tokens': jsonEncode([
              {
                'text': 'PM',
                'left': .1,
                'top': .2,
                'right': .2,
                'bottom': .3,
                'page': 0,
              },
            ]),
          };
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );

    final file = await bridge.extractSelectedOcr();

    expect(file.ocrTokens.single.source, RecognitionSource.fullPageOcr);
  });

  test('preserves OCR confidence from the native token payload', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          expect(call.method, 'extractSelectedOcr');
          return {
            'name': 'synthetic-roster.pdf',
            'text': 'Synthetic schedule',
            'tokens': jsonEncode([
              {
                'text': 'SyntheticName',
                'left': .1,
                'top': .2,
                'right': .2,
                'bottom': .3,
                'page': 0,
                'confidence': .42,
              },
            ]),
          };
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );

    final file = await bridge.extractSelectedOcr();

    expect(file.ocrTokens.single.confidence, .42);
  });

  test('retains incomplete visual verification status from Android', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          expect(call.method, 'extractSelectedOcr');
          return {
            'name': 'synthetic-roster.pdf',
            'text': 'Selectable roster text',
            'tokens': '[]',
            'visualVerificationIncomplete': true,
          };
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );

    final file = await bridge.extractSelectedOcr();

    expect(file.visualVerificationIncomplete, isTrue);
  });

  test('keeps a conflicting native PDF and OCR code unresolved through roster selection', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          expect(call.method, 'extractSelectedOcr');
          return {
            'name': 'synthetic-conflicting-roster.pdf',
            'text': 'Synthetic roster with a code conflict',
            'extractionId': 'synthetic-extraction-42',
            'tokens': jsonEncode([
              for (final (text, left, right) in [
                ('Mon', .17, .23),
                ('Tue', .29, .35),
                ('Wed', .41, .48),
                ('16th', .17, .23),
                ('17th', .29, .35),
                ('18th', .41, .48),
              ])
                {
                  'text': text,
                  'left': left,
                  'top': text.endsWith('th') ? .13 : .10,
                  'right': right,
                  'bottom': text.endsWith('th') ? .15 : .12,
                  'page': 0,
                },
              {
                'text': 'Synthetic Person One',
                'left': .02,
                'top': .20,
                'right': .13,
                'bottom': .22,
                'page': 0,
              },
              {
                'text': 'A1',
                'left': .18,
                'top': .20,
                'right': .22,
                'bottom': .22,
                'page': 0,
                'source': 'pdfText',
                'observationId': 'pdf-a1-1',
                'recognitionPassId': 'pdf-positioned-text',
                'geometryOrigin': 'pdfWordBounds',
              },
              {
                'text': 'AI',
                'left': .18,
                'top': .20,
                'right': .22,
                'bottom': .22,
                'page': 0,
                'source': 'fullPageOcr',
                'observationId': 'ocr-ai-1',
                'recognitionPassId': 'full-page-300dpi',
                'geometryOrigin': 'ocrElementBounds',
                'confidence': .96,
              },
              {
                'text': 'OFF',
                'left': .30,
                'top': .20,
                'right': .34,
                'bottom': .22,
                'page': 0,
              },
              {
                'text': 'VS',
                'left': .42,
                'top': .20,
                'right': .46,
                'bottom': .22,
                'page': 0,
              },
              {
                'text': 'Synthetic Person Two',
                'left': .02,
                'top': .28,
                'right': .13,
                'bottom': .30,
                'page': 0,
              },
              {
                'text': 'X',
                'left': .18,
                'top': .28,
                'right': .22,
                'bottom': .30,
                'page': 0,
              },
              {
                'text': 'A1',
                'left': .30,
                'top': .28,
                'right': .34,
                'bottom': .30,
                'page': 0,
              },
              {
                'text': 'LO1',
                'left': .42,
                'top': .28,
                'right': .46,
                'bottom': .30,
                'page': 0,
              },
            ]),
          };
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );

    final imported = await bridge.extractSelectedOcr();
    final pdfReading = imported.ocrTokens.singleWhere(
      (token) => token.observationId == 'pdf-a1-1',
    );
    final ocrReading = imported.ocrTokens.singleWhere(
      (token) => token.observationId == 'ocr-ai-1',
    );
    expect(pdfReading.source, RecognitionSource.pdfText);
    expect(pdfReading.recognitionPassId, 'pdf-positioned-text');
    expect(ocrReading.source, RecognitionSource.fullPageOcr);
    expect(ocrReading.recognitionPassId, 'full-page-300dpi');

    final detection = const RosterGridImportParser().detect(imported.ocrTokens);
    expect(detection.candidates, hasLength(1));
    final parsedCell = detection.candidates.single.rows.first.cells.first;
    expect(parsedCell.alternatives.map((reading) => reading.text), [
      'A1',
      'AI',
    ]);
    expect(parsedCell.alternatives.map((reading) => reading.observationIds), [
      ['pdf-a1-1'],
      ['ocr-ai-1'],
    ]);
    expect(parsedCell.isAmbiguous, isTrue);
    expect(parsedCell.resolvedReading, isNull);

    final selection = const RosterGridSelectionResolver().resolve(
      detection: detection,
      candidateIndex: 0,
      selectedRowIndex: 0,
      firstDate: DateTime(2026, 11, 16),
    );
    final selectedCell = selection.cells.first;
    expect(selectedCell.needsReview, isTrue);
    expect(selectedCell.alternatives.map((reading) => reading.text), [
      'A1',
      'AI',
    ]);
    expect(canAutomaticallyResolveRosterCodeCell(selectedCell), isFalse);
  });

  test('decodes visual fill evidence without assigning it a meaning', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          expect(call.method, 'extractSelectedOcr');
          return {
            'name': 'synthetic-color-roster.pdf',
            'text': 'Synthetic roster',
            'tokens': jsonEncode([
              {
                'text': 'Synthetic Staff',
                'left': .01,
                'top': .2,
                'right': .1,
                'bottom': .23,
                'page': 0,
                'visualRegions': [
                  {
                    'id': 'synthetic-page-0-fill-1',
                    'page': 0,
                    'left': .15,
                    'top': .2,
                    'right': .25,
                    'bottom': .24,
                    'argb': 4280461926,
                    'confidence': .91,
                    'source': 'renderedPdfPixels',
                  },
                ],
              },
            ]),
          };
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );

    final file = await bridge.extractSelectedOcr();
    final region = file.ocrTokens.single.visualRegions.single;

    expect(region.id, 'synthetic-page-0-fill-1');
    expect(region.argb, 4280461926);
    expect(region.confidence, .91);
    expect(region.source, 'renderedPdfPixels');
    final resumedToken = OcrTextToken.fromJson(file.ocrTokens.single.toJson());
    expect(resumedToken.visualRegions.single.id, region.id);
    expect(resumedToken.text, file.ocrTokens.single.text);
  });

  test(
    'uses the native extraction id for OCR observation provenance',
    () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            expect(call.method, 'extractSelectedOcr');
            return {
              'name': 'synthetic-roster.pdf',
              'text': 'Synthetic schedule',
              'extractionId': 'native-run-123',
              'tokens': jsonEncode([
                {
                  'text': 'PM',
                  'left': .1,
                  'top': .2,
                  'right': .2,
                  'bottom': .3,
                  'page': 0,
                },
              ]),
            };
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );

      final file = await bridge.extractSelectedOcr();
      final token = file.ocrTokens.single;

      expect(token.observationId, 'native-run-123/page-0/mlkit-full-page/0');
      expect(token.recognitionPassId, 'mlkit-full-page');
    },
  );
}
