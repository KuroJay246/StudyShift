import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shift_study/data/roster_grid_import.dart';
import 'package:shift_study/data/schedule_import_draft_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('app.shiftstudy/import_draft');
  final saved = <String, String>{};

  setUp(() {
    saved.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'load':
              return saved['draft'];
            case 'save':
              saved['draft'] = call.arguments as String;
              return true;
            case 'clear':
              saved.remove('draft');
              return true;
            default:
              throw MissingPluginException();
          }
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test(
    'round trips one versioned staged draft without committing records',
    () async {
      final store = ScheduleImportDraftStore(channel: channel);
      const state = <String, Object?>{
        'step': 'confirmDates',
        'sourceName': 'synthetic-roster.pdf',
        'selectedRow': 2,
      };

      await store.save(state);
      final restored = await store.load();

      expect(restored.status, ScheduleImportDraftLoadStatus.available);
      expect(restored.state, state);
      final envelope = jsonDecode(saved['draft']!) as Map<String, Object?>;
      expect(envelope['version'], ScheduleImportDraftStore.formatVersion);
      expect(envelope['state'], state);
    },
  );

  test('preserves source-specific OCR evidence in staged token data', () async {
    const token = OcrTextToken(
      text: 'Synthetic Person',
      left: .02,
      top: .2,
      right: .12,
      bottom: .22,
      page: 0,
      source: RecognitionSource.pdfText,
      observationId: 'pdf-token',
      corroboratingObservations: [
        RecognitionObservationEvidence(
          text: 'Synthetic Person',
          left: .021,
          top: .201,
          right: .121,
          bottom: .221,
          page: 0,
          source: RecognitionSource.regionOcr,
          observationId: 'ocr-token',
          recognitionPassId: 'region-pass',
          geometryOrigin: RecognitionGeometryOrigin.ocrElementBounds,
          confidence: .42,
        ),
      ],
    );
    final store = ScheduleImportDraftStore(channel: channel);

    await store.save({
      'step': 'review',
      'sourceTokens': [token.toJson()],
    });
    final loaded = await store.load();
    final tokens = loaded.state!['sourceTokens']! as List;
    final restored = OcrTextToken.fromJson(
      Map<Object?, Object?>.from(tokens.single as Map),
    );

    expect(loaded.status, ScheduleImportDraftLoadStatus.available);
    expect(restored.source, RecognitionSource.pdfText);
    expect(restored.confidence, isNull);
    expect(restored.corroboratingObservations.single.confidence, .42);
    expect(
      restored.corroboratingObservations.single.observationId,
      'ocr-token',
    );
  });
  test(
    'keeps malformed corroboration review marker after draft save and reopen',
    () async {
      final store = ScheduleImportDraftStore(channel: channel);
      await store.save({
        'step': 'review',
        'sourceTokens': [
          {
            'text': 'Synthetic Person',
            'left': .02,
            'top': .2,
            'right': .12,
            'bottom': .22,
            'page': 0,
            'source': RecognitionSource.pdfText.name,
            'corroboratingObservations': [
              {
                'text': 'Synthetic Person',
                'source': RecognitionSource.regionOcr.name,
                'confidence': .42,
              },
            ],
          },
        ],
      });

      final loaded = await store.load();
      expect(loaded.status, ScheduleImportDraftLoadStatus.available);
      final serializedTokens = loaded.state!['sourceTokens']! as List;
      final restored = OcrTextToken.fromJson(
        Map<Object?, Object?>.from(serializedTokens.single as Map),
      );
      expect(restored.hasUndecodableCorroboratingEvidence, isTrue);
      expect(restored.hasUncertainOcrEvidence, isTrue);

      await store.save({
        ...loaded.state!,
        'sourceTokens': [restored.toJson()],
      });
      final reopened = await store.load();
      final reopenedTokens = reopened.state!['sourceTokens']! as List;
      final reopenedToken = OcrTextToken.fromJson(
        Map<Object?, Object?>.from(reopenedTokens.single as Map),
      );
      expect(reopenedToken.hasUndecodableCorroboratingEvidence, isTrue);
      expect(reopenedToken.hasUncertainOcrEvidence, isTrue);
    },
  );

  test('discard clears the draft explicitly', () async {
    final store = ScheduleImportDraftStore(channel: channel);
    await store.save(const {'step': 'review'});

    await store.clear();

    expect(
      await store.load().then((value) => value.status),
      ScheduleImportDraftLoadStatus.none,
    );
  });

  test(
    'invalid and unsupported drafts are preserved until explicit discard',
    () async {
      final store = ScheduleImportDraftStore(channel: channel);

      const invalidRaw = '{broken';
      saved['draft'] = invalidRaw;
      final invalid = await store.load();
      expect(invalid.status, ScheduleImportDraftLoadStatus.invalidRetained);
      expect(saved['draft'], invalidRaw);

      final unsupportedRaw = jsonEncode({
        'version': 999,
        'state': {'secret': 'x'},
      });
      saved['draft'] = unsupportedRaw;
      final unsupported = await store.load();
      expect(
        unsupported.status,
        ScheduleImportDraftLoadStatus.unsupportedRetained,
      );
      expect(unsupported.state, isNull);
      expect(saved['draft'], unsupportedRaw);

      await store.clear();
      expect(saved, isEmpty);
    },
  );

  test('oversized drafts are rejected before native storage', () async {
    final store = ScheduleImportDraftStore(channel: channel);

    await expectLater(
      store.save({'text': 'x' * (ScheduleImportDraftStore.maximumBytes + 1)}),
      throwsFormatException,
    );
    expect(saved, isEmpty);
  });
}
