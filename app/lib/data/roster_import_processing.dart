import 'package:flutter/foundation.dart';

import '../domain/supervisor_roster_parser.dart';
import '../platform/local_pdf_text_extractor.dart';
import 'csv_schedule_import.dart';
import 'roster_grid_import.dart';
import 'roster_legend_import.dart';
import 'roster_supervisor_import.dart';
import 'xlsx_schedule_import.dart';

typedef RosterInspection = ({
  RosterGridDetection matrix,
  List<String> headers,
  CoworkerRosterPreview? coworkers,
});

// XLSX bytes are compressed, so use a lower cutoff for workbooks.
const _textThreshold = 16 * 1024;
const _workbookThreshold = 8 * 1024;
const _tokenThreshold = 512;

typedef PositionedRosterInspection = ({
  RosterGridDetection matrix,
  RosterLegendDetection legend,
});

/// A hybrid page or unknown artwork always requires visual verification.
Future<PositionedRosterInspection?> inspectNativePdfRoster(
  PdfTextLayerDocument doc,
) async {
  if (!doc.hasNativeTableEvidence ||
      doc.tokens.any((token) => token.source != RecognitionSource.pdfText)) {
    return null;
  }
  final result = await inspectPositionedRoster(doc.tokens);
  if (result == null ||
      !hasPositionedRosterCoverage(result.matrix, doc.pageCount)) {
    return null;
  }
  return result;
}

/// For a verified text-only PDF, return null if even one page needs a
/// visual cross-check. Never use a manual recovery table to skip OCR.
Future<PositionedRosterInspection?> inspectPositionedRoster(
  List<OcrTextToken> tokens, {
  List<OcrTextToken> selectable = const [],
  int? textOnlyPageCount,
}) async {
  final input = (
    tokens: tokens,
    selectable: selectable,
    pages: textOnlyPageCount,
  );
  if (tokens.length + selectable.length < _tokenThreshold) {
    return _positioned(input);
  }
  return compute(_positioned, input);
}

PositionedRosterInspection? _positioned(
  ({List<OcrTextToken> tokens, List<OcrTextToken> selectable, int? pages})
  input,
) {
  const parser = RosterGridImportParser();
  var matrix = parser.detect(input.tokens);
  if (input.pages case final pages?) {
    if (!isCompleteRosterGrid(matrix, pages)) return null;
  } else if (matrix.candidates.isEmpty && input.tokens.isNotEmpty) {
    if (input.selectable.isNotEmpty) {
      matrix = parser.detectPrintedAxis(input.selectable, input.tokens);
    }
    if (matrix.candidates.isEmpty) {
      matrix = parser.detectManualRecovery(input.tokens);
    }
  }
  return (
    matrix: matrix,
    legend: const RosterLegendImportParser().detectWithSelectableFallback(
      mergedTokens: input.tokens,
      selectableTokens: input.selectable,
    ),
  );
}

Future<RosterInspection> inspectCsvRoster(String text) async {
  if (text.length < _textThreshold) return _csv(text);
  return compute(_csv, text);
}

Future<RosterInspection> inspectXlsxRoster(Uint8List bytes) async {
  if (bytes.length < _workbookThreshold) return _xlsx(bytes);
  return compute(_xlsx, bytes);
}

RosterInspection _csv(String text) {
  const parser = CsvScheduleImportParser();
  return _inspect(
    parser.detectRosterGrid(text),
    () => parser.inspectHeaders(text),
    () => parser.parseCoworkerRoster(text),
  );
}

RosterInspection _xlsx(Uint8List bytes) {
  const parser = XlsxScheduleImportParser();
  return _inspect(
    parser.detectRosterGrid(bytes),
    () => parser.inspectHeaders(bytes),
    () => parser.parseCoworkerRoster(bytes),
  );
}

RosterInspection _inspect(
  RosterGridDetection matrix,
  List<String> Function() readHeaders,
  CoworkerRosterPreview Function() readCoworkers,
) {
  if (matrix.candidates.isNotEmpty) {
    return (matrix: matrix, headers: const <String>[], coworkers: null);
  }
  final headers = readHeaders();
  return (
    matrix: matrix,
    headers: headers,
    coworkers: _isCoworkerRosterHeaders(headers) ? readCoworkers() : null,
  );
}

Future<List<ParsedSupervisorRosterEntry>> parseRosterSupervisors(
  String text,
) async {
  final parse = const SupervisorRosterParser().parse;
  if (text.length < _textThreshold) return parse(text);
  return compute(parse, text);
}

Future<List<ParsedSupervisorRosterEntry>> parsePositionedSupervisors(
  List<OcrTextToken> tokens,
) async {
  final parse = const RosterSupervisorImportParser().parse;
  if (tokens.length < _tokenThreshold) return parse(tokens);
  return compute(parse, tokens);
}

bool _isCoworkerRosterHeaders(List<String> headers) {
  final normalized = headers
      .map((header) => header.trim().toLowerCase().replaceAll(' ', '_'))
      .toSet();
  const dateFields = {'date', 'shift_date', 'work_date'};
  const codeFields = {'code', 'shift_code', 'roster_code'};
  const coworkerFields = {'coworkers', 'coworker', 'colleagues'};
  return normalized.any(dateFields.contains) &&
      normalized.any(codeFields.contains) &&
      normalized.any(coworkerFields.contains) &&
      !normalized.contains('title') &&
      !normalized.contains('category') &&
      !normalized.contains('start') &&
      !normalized.contains('end');
}
