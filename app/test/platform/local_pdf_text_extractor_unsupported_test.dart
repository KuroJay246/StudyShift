import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/platform/local_pdf_text_extractor_unsupported.dart';

void main() {
  test('browser adapter reports PDF extraction as unavailable', () async {
    await expectLater(
      extractPdfTextLayer(Uint8List.fromList([37, 80, 68, 70, 45, 49, 46, 55])),
      throwsA(isA<PdfTextExtractionUnavailable>()),
    );
  });

  test('browser error explains which local file types can be used', () {
    expect(
      const PdfTextExtractionUnavailable().toString(),
      contains('ICS, CSV, or XLSX'),
    );
  });
}
