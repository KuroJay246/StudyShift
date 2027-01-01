import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/platform/schedule_import_file_bridge.dart';

void main() {
  const bridge = ScheduleImportFileBridge();
  final row = [
    'A01',
    0.1,
    0.2,
    0.3,
    0.4,
    2,
    'id1',
    'pass',
    'fullPageOcr',
    'unknown',
    0.8,
    [],
  ];
  List decode(List values) => bridge.decodeOcrTokensForTest(
    jsonEncode({
      'layoutV1': [values],
    }),
    extractionId: 'sample',
  );
  test('compact positions preserve page, text and bounds', () {
    final token = decode(row).single;
    expect(token.text, 'A01');
    expect(token.page, 2);
    expect(token.left, 0.1);
    expect(token.bottom, 0.4);
  });
  test('compact positions reject missing fields and invalid bounds', () {
    expect(() => decode(row.sublist(1)), throwsFormatException);
    expect(() => decode([...row]..[2] = -1), throwsFormatException);
  });
}
