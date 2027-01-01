import 'dart:typed_data';

import '../data/roster_grid_import.dart';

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
  final bool textOnlyPageObjects;
  final bool hasNativeTableEvidence;
}

/// Combines selectable PDF text and OCR observations without discarding
/// additional content or competing readings from different sources.
List<OcrTextToken> mergePdfTextAndOcrTokens({
  required List<OcrTextToken> textLayerTokens,
  required List<OcrTextToken> ocrTokens,
}) {
  final pdfByPageAndText = <(int, String), List<int>>{};
  for (var index = 0; index < textLayerTokens.length; index++) {
    final token = textLayerTokens[index];
    final text = token.text.trim();
    if (text.isEmpty) continue;
    pdfByPageAndText.putIfAbsent((token.page, text), () => []).add(index);
  }

  final pdfCandidatesByOcr = List.generate(ocrTokens.length, (_) => <int>[]);
  final ocrCandidatesByPdf = List.generate(
    textLayerTokens.length,
    (_) => <int>[],
  );
  for (var ocrIndex = 0; ocrIndex < ocrTokens.length; ocrIndex++) {
    final ocr = ocrTokens[ocrIndex];
    if (ocr.text.trim().isEmpty || !_hasValidNormalizedBounds(ocr)) continue;
    final candidates = pdfByPageAndText[(ocr.page, ocr.text.trim())];
    if (candidates == null) continue;
    for (final pdfIndex in candidates) {
      final pdf = textLayerTokens[pdfIndex];
      if (!_hasValidNormalizedBounds(pdf) ||
          !_areDuplicateObservations(pdf, ocr)) {
        continue;
      }
      pdfCandidatesByOcr[ocrIndex].add(pdfIndex);
      ocrCandidatesByPdf[pdfIndex].add(ocrIndex);
    }
  }

  final confirmedDuplicates = <int>{};
  for (var ocrIndex = 0; ocrIndex < pdfCandidatesByOcr.length; ocrIndex++) {
    final pdfCandidates = pdfCandidatesByOcr[ocrIndex];
    if (pdfCandidates.length != 1) continue;
    final pdfIndex = pdfCandidates.single;
    if (ocrCandidatesByPdf[pdfIndex].length == 1) {
      confirmedDuplicates.add(ocrIndex);
    }
  }

  final supplement = <OcrTextToken>[
    for (var index = 0; index < ocrTokens.length; index++)
      if (!confirmedDuplicates.contains(index) &&
          ocrTokens[index].text.trim().isNotEmpty)
        ocrTokens[index],
  ];
  return List.unmodifiable([...textLayerTokens, ...supplement]);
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

/// Signals that text extraction is deliberately unavailable in this build.
class PdfTextExtractionUnavailable implements Exception {
  const PdfTextExtractionUnavailable();

  @override
  String toString() =>
      'PDF text extraction is unavailable in the browser preview. Use an ICS, CSV, or XLSX file.';
}

/// The browser preview does not extract PDF text or start native OCR.
Future<PdfTextLayerDocument?> extractPdfTextLayer(Uint8List bytes) async {
  // Do not silently treat unsupported content as empty or route it through
  // Android's OCR channel. The browser import picker excludes PDFs as well.
  throw const PdfTextExtractionUnavailable();
}

/// Browser builds have no native PDFium renderer.
Future<Uint8List?> renderRosterPreview(Uint8List bytes, int page) async => null;
