import 'dart:ffi' as ffi;
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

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
    this.hasNativeTableEvidence = false,
  });

  final String text;
  final List<OcrTextToken> tokens;
  final int pageCount;

  /// Every rendered page object is selectable text; no image, form, path or
  /// shading can contain an OCR-only roster cell or colour-coded instruction.
  final bool textOnlyPageObjects;
  final bool hasNativeTableEvidence;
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

// Keep the importer's PDFium calls serial: one worker must never tear down
// the native library while another worker is reading the next page.
Future<void> _pdfReady = Future.value();

Future<T?> _readPdf<T>(
  Uint8List bytes,
  T? Function(PDFium, FPDF_DOCUMENT, int) read,
) {
  if (bytes.length < 8 || bytes.length > _maxPdfBytes) {
    return Future.error(
      const FormatException('This PDF is outside the supported file size.'),
    );
  }
  final result = _pdfReady.then(
    (_) => Isolate.run(() => _readDocument(bytes, read)),
  );
  _pdfReady = result.then<void>((_) {}, onError: (Object _) {});
  return result;
}

T? _readDocument<T>(
  Uint8List bytes,
  T? Function(PDFium, FPDF_DOCUMENT, int) read,
) {
  final pdfium = pdfiumBindings;
  final buffer = calloc<ffi.Uint8>(bytes.length);
  try {
    pdfium.FPDF_InitLibrary();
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
      return read(pdfium, document, pageCount);
    } finally {
      pdfium.FPDF_CloseDocument(document);
    }
  } on FormatException {
    rethrow;
  } catch (_) {
    return null;
  } finally {
    calloc.free(buffer);
    pdfium.FPDF_DestroyLibrary();
  }
}

/// Renders the zero-based source page in memory for review. Never crop or
/// stretch it: annotations use normalized coordinates on the original page.
Future<Uint8List?> renderRosterPreview(Uint8List bytes, int page) async {
  if (page < 0 || page >= _maxPdfPages) return null;
  try {
    final pixels = await _readPdf(bytes, (pdfium, document, count) {
      if (page >= count) return null;
      final handle = pdfium.FPDF_LoadPage(document, page);
      if (handle == ffi.nullptr) return null;
      try {
        final w = pdfium.FPDF_GetPageWidthF(handle);
        final h = pdfium.FPDF_GetPageHeightF(handle);
        if (!w.isFinite || !h.isFinite || w <= 0 || h <= 0) return null;
        final scale = math.min(
          2048 / math.max(w, h),
          math.sqrt(3000000 / (w * h)),
        );
        final width = (w * scale).floor();
        final height = (h * scale).floor();
        if (width < 1 || height < 1) return null;
        final data = Uint8List(width * height * 4);
        final buffer = calloc<ffi.Uint8>(data.length);
        try {
          final bitmap = pdfium.FPDFBitmap_CreateEx(
            width,
            height,
            FPDFBitmap_BGRA,
            buffer.cast(),
            width * 4,
          );
          if (bitmap == ffi.nullptr) return null;
          try {
            if (pdfium.FPDFBitmap_FillRect(
                  bitmap,
                  0,
                  0,
                  width,
                  height,
                  0xffffffff,
                ) ==
                0) {
              return null;
            }
            pdfium.FPDF_RenderPageBitmap(
              bitmap,
              handle,
              0,
              0,
              width,
              height,
              0,
              0,
            );
            data.setAll(0, buffer.asTypedList(data.length));
            return (data, width, height);
          } finally {
            pdfium.FPDFBitmap_Destroy(bitmap);
          }
        } finally {
          calloc.free(buffer);
        }
      } finally {
        pdfium.FPDF_ClosePage(handle);
      }
    });
    if (pixels == null) return null;
    final (data, width, height) = pixels;
    final buffer = await ui.ImmutableBuffer.fromUint8List(data);
    try {
      final descriptor = ui.ImageDescriptor.raw(
        buffer,
        width: width,
        height: height,
        pixelFormat: ui.PixelFormat.bgra8888,
      );
      try {
        final codec = await descriptor.instantiateCodec();
        try {
          final frame = await codec.getNextFrame();
          try {
            final encoded = await frame.image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            return encoded == null ? null : Uint8List.sublistView(encoded);
          } finally {
            frame.image.dispose();
          }
        } finally {
          codec.dispose();
        }
      } finally {
        descriptor.dispose();
      }
    } finally {
      buffer.dispose();
    }
  } catch (_) {
    // A source preview is optional; the original review must remain usable.
    return null;
  }
}

/// Reads selectable PDF text and character geometry on device without OCR or
/// network access. Returns null when the document has no usable text layer.
Future<PdfTextLayerDocument?> extractPdfTextLayer(Uint8List bytes) =>
    _readPdf(bytes, (pdfium, document, pageCount) {
      final extractionId = DateTime.now().microsecondsSinceEpoch.toString();
      final text = StringBuffer();
      final tokens = <OcrTextToken>[];
      var textOnlyPageObjects = true;
      var native = true;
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
          List<OcrVisualRegion>? fills;
          try {
            fills = _tableObjects(pdfium, page, pageIndex, width, height);
          } on ArgumentError {
            fills = null;
          }
          if (fills == null) native = false;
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
                if (codePoint <= 0 || codePoint == 0xfffd) {
                  native = false;
                  continue;
                }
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
                  native = false;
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
            final words = _wordTokens(
              chars,
              pageIndex,
              extractionId: extractionId,
            ).toList();
            if (words.isEmpty) native = false;
            if (words.isNotEmpty && fills != null && fills.isNotEmpty) {
              words[0] = words.first.copyWith(visualRegions: fills);
            }
            tokens.addAll(words);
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
        hasNativeTableEvidence: native,
      );
    });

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

// Only skip raster recognition when all visible objects are ordinary text
// or axis-aligned table rectangles. Keep the latter as review evidence.
List<OcrVisualRegion>? _tableObjects(
  PDFium api,
  FPDF_PAGE page,
  int index,
  double width,
  double height,
) => using((arena) {
  final count = api.FPDFPage_CountObjects(page);
  if (count <= 0 ||
      count > 20000 ||
      width <= 0 ||
      height <= 0 ||
      api.FPDFPage_GetRotation(page) != 0 ||
      api.FPDFPage_GetAnnotCount(page) != 0) {
    return null;
  }
  final matrix = arena<FS_MATRIX>();
  final point = arena<ffi.Float>(2);
  final rgba = arena<ffi.UnsignedInt>(4);
  final regions = <OcrVisualRegion>[];
  var remaining = 80000;
  for (var i = 0; i < count; i++) {
    final obj = api.FPDFPage_GetObject(page, i);
    if (obj == ffi.nullptr) return null;
    final type = api.FPDFPageObj_GetType(obj);
    if (type == 1) {
      if (api.FPDFTextObj_GetTextRenderMode(obj).value != 0) return null;
      continue;
    }
    if (type != 2 ||
        api.FPDFPageObj_GetMatrix(obj, matrix) == 0 ||
        api.FPDFPageObj_GetFillColor(obj, rgba, rgba + 1, rgba + 2, rgba + 3) ==
            0 ||
        rgba[3] != 255) {
      return null;
    }
    final n = api.FPDFPath_CountSegments(obj);
    remaining -= n;
    if (n < 4 || remaining < 0) return null;
    final corners = <(double, double)>[];
    bool rectangle() {
      if (corners.length == 5 && corners.last == corners.first) {
        corners.removeLast();
      }
      if (corners.length != 4 || corners.toSet().length != 4) return false;
      for (var j = 0; j < 4; j++) {
        final a = corners[j], b = corners[(j + 1) % 4];
        if (a.$1 != b.$1 && a.$2 != b.$2) return false;
      }
      final a = corners.first, b = corners[2];
      final w = (a.$1 - b.$1).abs(), h = (a.$2 - b.$2).abs();
      if (w < 1 ||
          h < 1 ||
          (rgba[0] == 255 && rgba[1] == 255 && rgba[2] == 255)) {
        return true;
      }
      if (regions.length >= 2000) return false;
      final left = (math.min(a.$1, b.$1) / width).clamp(0.0, 1.0);
      final right = (math.max(a.$1, b.$1) / width).clamp(0.0, 1.0);
      final top = (1 - math.max(a.$2, b.$2) / height).clamp(0.0, 1.0);
      final bottom = (1 - math.min(a.$2, b.$2) / height).clamp(0.0, 1.0);
      if (left < right && top < bottom) {
        regions.add(
          OcrVisualRegion(
            id: 'vector-$index-${regions.length}',
            page: index,
            left: left,
            top: top,
            right: right,
            bottom: bottom,
            argb: 0xff000000 | (rgba[0] << 16) | (rgba[1] << 8) | rgba[2],
            confidence: 1,
            source: 'pdfVectorFill',
          ),
        );
      }
      return true;
    }

    for (var j = 0; j < n; j++) {
      final seg = api.FPDFPath_GetPathSegment(obj, j);
      if (seg == ffi.nullptr ||
          api.FPDFPathSegment_GetPoint(seg, point, point + 1) == 0) {
        return null;
      }
      final kind = api.FPDFPathSegment_GetType(seg);
      if (kind == 2) {
        if (j > 0 && !rectangle()) return null;
        corners.clear();
      } else if (kind != 0 || j == 0 || corners.length >= 5) {
        return null;
      }
      final m = matrix.ref;
      final x = m.a * point[0] + m.c * point[1] + m.e;
      final y = m.b * point[0] + m.d * point[1] + m.f;
      if (!x.isFinite || !y.isFinite) return null;
      corners.add((x, y));
    }
    if (!rectangle()) return null;
  }
  return regions;
});
