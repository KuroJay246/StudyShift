import 'dart:ffi' as ffi;
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:pdfium_flutter/pdfium_flutter.dart';

import '../data/roster_grid_import.dart';

const _maxPdfBytes = 10 * 1024 * 1024;
const _maxPdfPages = 12;
const _maxPdfCharacters = 150000;

class PdfTextLayerDocument {
  const PdfTextLayerDocument({
    required this.text,
    required this.tokens,
    required this.pageCount,
    required this.textOnlyPageObjects,
  });

  final String text;
  final List<OcrTextToken> tokens;
  final int pageCount;

  /// Every rendered page object is selectable text; no image, form, path or
  /// shading can contain an OCR-only roster cell or colour-coded instruction.
  final bool textOnlyPageObjects;
}

/// Combines selectable PDF text and OCR observations without discarding
/// additional content or competing readings from different sources.
List<OcrTextToken> mergePdfTextAndOcrTokens({
  required List<OcrTextToken> textLayerTokens,
  required List<OcrTextToken> ocrTokens,
}) {
  final pdfByPageAndText = <(int, String), List<({double y, int index})>>{};
  for (var index = 0; index < textLayerTokens.length; index++) {
    final token = textLayerTokens[index];
    final text = token.text.trim();
    if (text.isEmpty || !_hasValidNormalizedBounds(token)) continue;
    pdfByPageAndText.putIfAbsent((token.page, text), () => []).add((
      y: token.centerY,
      index: index,
    ));
  }
  for (final entries in pdfByPageAndText.values) {
    if (entries.length > 1) entries.sort((a, b) => a.y.compareTo(b.y));
  }

  // Only one-to-one observations can corroborate a cell. Counts preserve
  // ambiguous relationships without storing every pair of duplicate boxes.
  final pdfMatches = List.filled(ocrTokens.length, 0);
  final ocrMatches = List.filled(textLayerTokens.length, 0);
  final matchedPdf = List.filled(ocrTokens.length, 0);
  for (var ocrIndex = 0; ocrIndex < ocrTokens.length; ocrIndex++) {
    final ocr = ocrTokens[ocrIndex];
    if (ocr.text.trim().isEmpty || !_hasValidNormalizedBounds(ocr)) continue;
    final candidates = pdfByPageAndText[(ocr.page, ocr.text.trim())];
    if (candidates == null) continue;
    // The existing 85% PDF-area overlap requires its vertical midpoint
    // inside the OCR box. Find that range before testing exact geometry.
    var low = 0;
    var high = candidates.length;
    while (low < high) {
      final mid = (low + high) ~/ 2;
      if (candidates[mid].y < ocr.top) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    for (var i = low; i < candidates.length; i++) {
      final entry = candidates[i];
      if (entry.y > ocr.bottom) break;
      if (!_areDuplicateObservations(textLayerTokens[entry.index], ocr)) {
        continue;
      }
      pdfMatches[ocrIndex]++;
      ocrMatches[entry.index]++;
      matchedPdf[ocrIndex] = entry.index;
    }
  }

  final confirmedDuplicates = <int>{};
  final confirmedOcrByPdf = <int, List<int>>{};
  for (var ocrIndex = 0; ocrIndex < ocrTokens.length; ocrIndex++) {
    if (pdfMatches[ocrIndex] != 1) continue;
    final pdfIndex = matchedPdf[ocrIndex];
    if (ocrMatches[pdfIndex] == 1) {
      confirmedDuplicates.add(ocrIndex);
      confirmedOcrByPdf.putIfAbsent(pdfIndex, () => []).add(ocrIndex);
    }
  }

  final corroboratingOcrByPdf = <int, List<OcrTextToken>>{
    for (final entry in confirmedOcrByPdf.entries)
      entry.key: [for (final index in entry.value) ocrTokens[index]],
  };
  final phraseDuplicateOcr = <int>{};
  for (var ocrIndex = 0; ocrIndex < ocrTokens.length; ocrIndex++) {
    if (confirmedDuplicates.contains(ocrIndex)) continue;
    final ocr = ocrTokens[ocrIndex];
    final words = _normalizedWords(ocr.text);
    if (words.length < 2 || !_hasValidNormalizedBounds(ocr)) continue;
    final sequences = _matchingPdfWordSequences(words, ocr, textLayerTokens);
    if (sequences.length != 1) continue;
    phraseDuplicateOcr.add(ocrIndex);
    corroboratingOcrByPdf
        .putIfAbsent(sequences.single.first, () => [])
        .add(ocr);
  }
  final mergedTextTokens = [
    for (var pdfIndex = 0; pdfIndex < textLayerTokens.length; pdfIndex++)
      if (corroboratingOcrByPdf[pdfIndex] case final observations?)
        _withCorroboratingOcrEvidence(textLayerTokens[pdfIndex], observations)
      else
        textLayerTokens[pdfIndex],
  ];
  final supplement = <OcrTextToken>[
    for (var index = 0; index < ocrTokens.length; index++)
      if (!confirmedDuplicates.contains(index) &&
          !phraseDuplicateOcr.contains(index) &&
          ocrTokens[index].text.trim().isNotEmpty)
        ocrTokens[index],
  ];
  return List.unmodifiable([...mergedTextTokens, ...supplement]);
}

List<List<int>> _matchingPdfWordSequences(
  List<String> expectedWords,
  OcrTextToken ocr,
  List<OcrTextToken> pdfTokens,
) {
  final ocrCenterY = (ocr.top + ocr.bottom) / 2;
  final ocrHeight = ocr.bottom - ocr.top;
  final sameLine = <(int, OcrTextToken)>[];
  for (var index = 0; index < pdfTokens.length; index++) {
    final token = pdfTokens[index];
    if (token.page != ocr.page ||
        !_hasValidNormalizedBounds(token) ||
        (token.left + token.right) / 2 < ocr.left - .005 ||
        (token.left + token.right) / 2 > ocr.right + .005) {
      continue;
    }
    final tokenCenterY = (token.top + token.bottom) / 2;
    final tokenHeight = token.bottom - token.top;
    final verticalTolerance = (ocrHeight + tokenHeight) / 2 + .005;
    if ((tokenCenterY - ocrCenterY).abs() <= verticalTolerance) {
      sameLine.add((index, token));
    }
  }
  for (var firstIndex = 0; firstIndex < sameLine.length; firstIndex++) {
    for (
      var secondIndex = firstIndex + 1;
      secondIndex < sameLine.length;
      secondIndex++
    ) {
      final first = sameLine[firstIndex].$2;
      final second = sameLine[secondIndex].$2;
      if (_normalizedWords(first.text).isNotEmpty &&
          _sameWords(
            _normalizedWords(first.text),
            _normalizedWords(second.text),
          ) &&
          _areDuplicateObservations(first, second)) {
        // Duplicate positioned PDF words make the phrase-to-cell association
        // ambiguous; keep OCR available for review rather than guessing.
        return const [[], []];
      }
    }
  }
  sameLine.sort((a, b) => a.$2.left.compareTo(b.$2.left));
  final matches = <List<int>>[];
  for (var start = 0; start < sameLine.length; start++) {
    final words = <String>[];
    final indices = <int>[];
    var previousRight = sameLine[start].$2.left;
    for (var end = start; end < sameLine.length; end++) {
      final (pdfIndex, token) = sameLine[end];
      final maxGap = token.bottom - token.top + ocrHeight + .005;
      if (end > start && token.left - previousRight > maxGap) break;
      final tokenWords = _normalizedWords(token.text);
      if (tokenWords.isEmpty) break;
      words.addAll(tokenWords);
      indices.add(pdfIndex);
      if (words.length > expectedWords.length) break;
      if (words.length == expectedWords.length &&
          _sameWords(words, expectedWords)) {
        matches.add(List.unmodifiable(indices));
        break;
      }
      if (words.length >= expectedWords.length) break;
      previousRight = token.right;
    }
  }
  return matches;
}

List<String> _normalizedWords(String value) => [
  for (final word in value.trim().split(RegExp(r'\s+')))
    word.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), ''),
].where((word) => word.isNotEmpty).toList(growable: false);

bool _sameWords(List<String> first, List<String> second) {
  if (first.length != second.length) return false;
  for (var index = 0; index < first.length; index++) {
    if (first[index] != second[index]) return false;
  }
  return true;
}

OcrTextToken _withCorroboratingOcrEvidence(
  OcrTextToken canonical,
  Iterable<OcrTextToken> observations,
) {
  final evidence = [...canonical.corroboratingObservations];
  for (final token in observations) {
    final observation = RecognitionObservationEvidence.fromToken(token);
    // IDs are the only safe way to recognize a repeated observation. When an
    // ID is absent, keep the evidence even if its text and geometry match:
    // separate recognition passes can produce indistinguishable observations.
    final observationId = token.observationId;
    final alreadyRecorded =
        observationId != null &&
        observationId.isNotEmpty &&
        evidence.any(
          (existing) =>
              existing.source == observation.source &&
              existing.observationId == observation.observationId &&
              existing.recognitionPassId == observation.recognitionPassId,
        );
    if (!alreadyRecorded) evidence.add(observation);
  }
  return canonical.copyWith(corroboratingObservations: evidence);
}

bool _areDuplicateObservations(OcrTextToken textToken, OcrTextToken ocr) {
  final overlapWidth =
      (ocr.right < textToken.right ? ocr.right : textToken.right) -
      (ocr.left > textToken.left ? ocr.left : textToken.left);
  final overlapHeight =
      (ocr.bottom < textToken.bottom ? ocr.bottom : textToken.bottom) -
      (ocr.top > textToken.top ? ocr.top : textToken.top);
  if (overlapWidth <= 0 || overlapHeight <= 0) return false;

  final overlapArea = overlapWidth * overlapHeight;
  final ocrArea = (ocr.right - ocr.left) * (ocr.bottom - ocr.top);
  final textArea =
      (textToken.right - textToken.left) * (textToken.bottom - textToken.top);
  return ocrArea > 0 &&
      textArea > 0 &&
      overlapArea / ocrArea >= .85 &&
      overlapArea / textArea >= .85;
}

bool _hasValidNormalizedBounds(OcrTextToken token) =>
    [
      token.left,
      token.top,
      token.right,
      token.bottom,
    ].every((value) => value.isFinite && value >= 0 && value <= 1) &&
    token.left < token.right &&
    token.top < token.bottom;

bool _pdfiumInitialized = false;

/// Reads selectable PDF text and character geometry on device without OCR or
/// network access. Returns null when the document has no usable text layer.
Future<PdfTextLayerDocument?> extractPdfTextLayer(Uint8List bytes) =>
    Isolate.run(
      () => _extractPdfTextLayer(
        bytes,
        extractionId: DateTime.now().microsecondsSinceEpoch.toString(),
      ),
    );

PdfTextLayerDocument? _extractPdfTextLayer(
  Uint8List bytes, {
  required String extractionId,
}) {
  if (bytes.length < 8 || bytes.length > _maxPdfBytes) {
    throw const FormatException('This PDF is outside the supported file size.');
  }

  final pdfium = pdfiumBindings;
  if (!_pdfiumInitialized) {
    pdfium.FPDF_InitLibrary();
    _pdfiumInitialized = true;
  }

  final buffer = calloc<ffi.Uint8>(bytes.length);
  try {
    buffer.asTypedList(bytes.length).setAll(0, bytes);
    final document = pdfium.FPDF_LoadMemDocument64(
      buffer.cast<ffi.Void>(),
      bytes.length,
      ffi.nullptr,
    );
    if (document == ffi.nullptr) return null;
    try {
      final pageCount = pdfium.FPDF_GetPageCount(document);
      if (pageCount <= 0 || pageCount > _maxPdfPages) {
        throw const FormatException(
          'This PDF has too many pages or no readable pages.',
        );
      }
      final text = StringBuffer();
      final tokens = <OcrTextToken>[];
      var textOnlyPageObjects = true;
      for (var pageIndex = 0; pageIndex < pageCount; pageIndex++) {
        if (text.isNotEmpty) text.write('\n');
        text.write('--- Page ${pageIndex + 1} ---\n');
        final page = pdfium.FPDF_LoadPage(document, pageIndex);
        if (page == ffi.nullptr) {
          throw const FormatException('A PDF page could not be read.');
        }
        try {
          final objectCount = pdfium.FPDFPage_CountObjects(page);
          if (objectCount <= 0) textOnlyPageObjects = false;
          for (var objectIndex = 0; objectIndex < objectCount; objectIndex++) {
            final object = pdfium.FPDFPage_GetObject(page, objectIndex);
            if (object == ffi.nullptr ||
                pdfium.FPDFPageObj_GetType(object) != 1) {
              textOnlyPageObjects = false;
              break;
            }
          }
          final width = pdfium.FPDF_GetPageWidthF(page);
          final height = pdfium.FPDF_GetPageHeightF(page);
          final textPage = pdfium.FPDFText_LoadPage(page);
          if (textPage == ffi.nullptr) continue;
          try {
            final count = pdfium.FPDFText_CountChars(textPage);
            if (count < 0 || text.length + count > _maxPdfCharacters) {
              throw const FormatException(
                'This PDF contains too much text to check safely.',
              );
            }
            final chars = <_PdfCharacter>[];
            // Reuse the FFI result buffers for a page. Allocating and freeing
            // four native doubles for every glyph dominates dense rosters.
            final bounds = calloc<ffi.Double>(4);
            try {
              for (var index = 0; index < count; index++) {
                final codePoint = pdfium.FPDFText_GetUnicode(textPage, index);
                if (codePoint <= 0 || codePoint == 0xfffd) continue;
                final char = _characterFromCodePoint(codePoint);
                text.write(char);
                if (char.trim().isEmpty) {
                  chars.add(_PdfCharacter(char));
                  continue;
                }
                final hasBounds =
                    pdfium.FPDFText_GetCharBox(
                      textPage,
                      index,
                      bounds + 0,
                      bounds + 1,
                      bounds + 2,
                      bounds + 3,
                    ) !=
                    0;
                if (!hasBounds || width <= 0 || height <= 0) {
                  chars.add(_PdfCharacter(' '));
                  continue;
                }
                chars.add(
                  _PdfCharacter(
                    char,
                    left: (bounds[0] / width).clamp(0.0, 1.0),
                    right: (bounds[1] / width).clamp(0.0, 1.0),
                    top: (1 - bounds[3] / height).clamp(0.0, 1.0),
                    bottom: (1 - bounds[2] / height).clamp(0.0, 1.0),
                  ),
                );
              }
            } finally {
              calloc.free(bounds);
            }
            tokens.addAll(
              _wordTokens(chars, pageIndex, extractionId: extractionId),
            );
          } finally {
            pdfium.FPDFText_ClosePage(textPage);
          }
        } finally {
          pdfium.FPDF_ClosePage(page);
        }
      }
      final extracted = text.toString().trim();
      if (extracted.isEmpty || tokens.isEmpty) return null;
      return PdfTextLayerDocument(
        text: extracted,
        tokens: List.unmodifiable(tokens),
        pageCount: pageCount,
        textOnlyPageObjects: textOnlyPageObjects,
      );
    } finally {
      pdfium.FPDF_CloseDocument(document);
    }
  } on FormatException {
    rethrow;
  } catch (_) {
    // Malformed/unsupported PDFs fall through to the existing local PDF and
    // image recognition flow. Never return partial text as a complete read.
    return null;
  } finally {
    calloc.free(buffer);
    pdfium.FPDF_DestroyLibrary();
    _pdfiumInitialized = false;
  }
}

String _characterFromCodePoint(int value) {
  if (value <= 0xffff) return String.fromCharCode(value);
  final scalar = value - 0x10000;
  return String.fromCharCodes([
    0xd800 + (scalar >> 10),
    0xdc00 + (scalar & 0x3ff),
  ]);
}

List<OcrTextToken> _wordTokens(
  List<_PdfCharacter> chars,
  int page, {
  required String extractionId,
}) {
  final output = <OcrTextToken>[];
  final word = <_PdfCharacter>[];
  void flush() {
    if (word.isEmpty) return;
    final positioned = word.where((char) => char.left != null).toList();
    if (positioned.isNotEmpty) {
      output.add(
        OcrTextToken(
          text: word.map((char) => char.text).join(),
          left: positioned
              .map((char) => char.left!)
              .reduce((a, b) => a < b ? a : b),
          top: positioned
              .map((char) => char.top!)
              .reduce((a, b) => a < b ? a : b),
          right: positioned
              .map((char) => char.right!)
              .reduce((a, b) => a > b ? a : b),
          bottom: positioned
              .map((char) => char.bottom!)
              .reduce((a, b) => a > b ? a : b),
          page: page,
          source: RecognitionSource.pdfText,
          observationId: '$extractionId/page-$page/pdfium-${output.length}',
          recognitionPassId: '$extractionId/pdfium-text',
          geometryOrigin: RecognitionGeometryOrigin.pdfCharacterBounds,
        ),
      );
    }
    word.clear();
  }

  _PdfCharacter? previous;
  for (final char in chars) {
    if (char.left == null || char.text.trim().isEmpty) {
      flush();
      previous = null;
      continue;
    }
    if (previous != null) {
      final prior = previous;
      final sameLine = (prior.top! - char.top!).abs() <= .01;
      final gap = char.left! - prior.right!;
      final priorWidth = (prior.right! - prior.left!).abs();
      if (!sameLine || gap > (priorWidth * 1.8).clamp(.003, .02)) flush();
    }
    word.add(char);
    previous = char;
  }
  flush();
  return output;
}

class _PdfCharacter {
  const _PdfCharacter(
    this.text, {
    this.left,
    this.top,
    this.right,
    this.bottom,
  });

  final String text;
  final double? left;
  final double? top;
  final double? right;
  final double? bottom;
}
