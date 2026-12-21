import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/platform/web_import_file_policy.dart';

void main() {
  group('WebImportFilePolicy', () {
    test('accepts supported browser-readable schedule files', () {
      expect(
        WebImportFilePolicy.classify('roster.CSV'),
        WebImportFileKind.table,
      );
      expect(
        WebImportFilePolicy.classify('classes.xlsx'),
        WebImportFileKind.table,
      );
      expect(
        WebImportFilePolicy.classify('my-calendar.ics'),
        WebImportFileKind.calendar,
      );
    });

    test('does not imply that browser preview can OCR PDF files', () {
      expect(
        WebImportFilePolicy.classify('scan.PDF'),
        WebImportFileKind.nativeRecognitionUnavailable,
      );
      expect(
        WebImportFilePolicy.classify('payload.exe'),
        WebImportFileKind.unsupported,
      );
    });
  });
}
