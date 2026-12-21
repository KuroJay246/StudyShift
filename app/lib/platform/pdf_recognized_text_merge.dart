/// Combines selectable PDF text with the Android document read without
/// repeating the same PDF text when both readers return it.
///
/// Android may add page markers or OCR-only text for regions that have no
/// selectable text. Those markers and additional text are retained when they
/// contain the PDFium result. If the two reads contain separate information,
/// both are kept for manual review.
String mergePdfRecognizedText({
  required String selectableText,
  required String documentReadText,
}) {
  final selectable = selectableText.trim();
  final documentRead = documentReadText.trim();
  if (selectable.isEmpty) return documentRead;
  if (documentRead.isEmpty) return selectable;

  final selectablePages = _splitPdfTextByPage(selectable);
  final documentReadPages = _splitPdfTextByPage(documentRead);
  if (selectablePages != null && documentReadPages != null) {
    final pageNumbers = {
      ...selectablePages.keys,
      ...documentReadPages.keys,
    }.toList()..sort();
    return [
      for (final pageNumber in pageNumbers)
        '--- Page $pageNumber ---\n${_mergePageText(selectable: selectablePages[pageNumber] ?? '', documentRead: documentReadPages[pageNumber] ?? '')}',
    ].join('\n').trim();
  }

  return _mergePageText(selectable: selectable, documentRead: documentRead);
}

String _mergePageText({
  required String selectable,
  required String documentRead,
}) {
  final cleanSelectable = selectable.trim();
  final cleanDocumentRead = documentRead.trim();
  if (cleanSelectable.isEmpty) return cleanDocumentRead;
  if (cleanDocumentRead.isEmpty) return cleanSelectable;

  final normalizedSelectable = _normalizePdfTextForComparison(cleanSelectable);
  final normalizedDocumentRead = _normalizePdfTextForComparison(
    cleanDocumentRead,
  );
  if (normalizedSelectable == normalizedDocumentRead ||
      normalizedDocumentRead.contains(normalizedSelectable)) {
    return cleanDocumentRead;
  }
  if (normalizedSelectable.contains(normalizedDocumentRead)) {
    return cleanSelectable;
  }

  return '$cleanSelectable\n$cleanDocumentRead';
}

Map<int, String>? _splitPdfTextByPage(String text) {
  final markers = RegExp(
    r'^\s*---\s*Page\s+(\d+)\s*---\s*$',
    multiLine: true,
  ).allMatches(text).toList(growable: false);
  if (markers.isEmpty) return null;

  final pages = <int, String>{};
  for (var index = 0; index < markers.length; index++) {
    final marker = markers[index];
    final pageNumber = int.parse(marker.group(1)!);
    final contentEnd = index + 1 < markers.length
        ? markers[index + 1].start
        : text.length;
    final content = text.substring(marker.end, contentEnd).trim();
    pages.update(
      pageNumber,
      (existing) => '$existing\n$content'.trim(),
      ifAbsent: () => content,
    );
  }
  return pages;
}

String _normalizePdfTextForComparison(String text) => text
    .replaceAll(RegExp(r'^\s*---\s*Page\s+\d+\s*---\s*$', multiLine: true), ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim()
    .toLowerCase();
