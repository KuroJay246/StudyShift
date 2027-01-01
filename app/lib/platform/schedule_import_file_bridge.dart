import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../data/roster_grid_import.dart';
import 'web_browser_adapter.dart';
import 'web_import_file_policy.dart';

class ImportedCalendarFile {
  const ImportedCalendarFile({
    required this.name,
    this.bytes,
    this.sourceUri,
    this.extractedText,
    this.ocrTokens = const [],
    this.requiresOcr = false,
    this.visualVerificationIncomplete = false,
  });

  final String name;
  final Uint8List? bytes;

  /// Android Storage Access Framework URI retained only for an import draft.
  /// The URI is never included in schedule records, backups, or exports.
  final String? sourceUri;
  final String? extractedText;
  final List<OcrTextToken> ocrTokens;
  final bool requiresOcr;
  final bool visualVerificationIncomplete;
}

class ScheduleImportFileBridge {
  const ScheduleImportFileBridge();

  static const _channel = MethodChannel('app.shiftstudy/import');
  static const _webImportAccept =
      '.ics,.csv,.xlsx,text/calendar,text/csv,application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';

  /// Structured formats available in the browser preview. PDF and image
  /// recognition remains in the native Android import flow.
  static bool supportsBrowserImport(String fileName) {
    final kind = WebImportFilePolicy.classify(fileName);
    return kind == WebImportFileKind.calendar ||
        kind == WebImportFileKind.table;
  }

  Future<ImportedCalendarFile?> openImport() async {
    if (kIsWeb) {
      final selected = await WebBrowserAdapter.pickFile(
        accept: _webImportAccept,
      );
      if (selected == null) return null;
      if (!supportsBrowserImport(selected.name)) {
        throw FormatException(WebImportFilePolicy.errorMessage(selected.name));
      }
      return ImportedCalendarFile(
        name: selected.name,
        bytes: selected.bytes,
        sourceUri: WebBrowserAdapter.retainImportFile(
          name: selected.name,
          bytes: selected.bytes,
        ),
      );
    }
    final selected = await _channel.invokeMapMethod<String, Object?>(
      'openImport',
    );
    if (selected == null) return null;
    final name = selected['name'];
    if (name is! String || name.trim().isEmpty) {
      throw const FormatException('The selected import file is unavailable.');
    }
    final text = selected['text'];
    if (text is String && text.trim().isNotEmpty) {
      return ImportedCalendarFile(
        name: name,
        extractedText: text,
        visualVerificationIncomplete:
            selected['visualVerificationIncomplete'] == true,
        ocrTokens: _decodeOcrTokens(
          selected['tokens'],
          extractionId: _extractionId(selected),
        ),
        // Native Android defers OCR until the user approves the one-time
        // privacy prompt. Text payloads are already extracted (test bridges
        // and future platforms may return them directly).
        requiresOcr: selected['requiresOcr'] == true,
      );
    }
    final bytes = selected['bytes'];
    if (bytes != null) {
      if (bytes is! Uint8List || bytes.isEmpty) {
        throw const FormatException('The selected import file is empty.');
      }
      return ImportedCalendarFile(
        name: name,
        bytes: bytes,
        sourceUri: selected['sourceUri'] is String
            ? selected['sourceUri'] as String
            : null,
      );
    }
    final requiresOcr = selected['requiresOcr'] == true;
    if (requiresOcr) return ImportedCalendarFile(name: name, requiresOcr: true);
    throw const FormatException('The selected file could not be read.');
  }

  Future<ImportedCalendarFile> extractSelectedOcr({
    bool forceVisualVerification = false,
  }) async {
    if (kIsWeb) {
      throw const FormatException(
        'PDF and image recognition is not available in the browser preview. Choose an ICS, CSV, or XLSX file, or use the Android app for document recognition.',
      );
    }
    final selected = await _channel.invokeMapMethod<String, Object?>(
      'extractSelectedOcr',
      {'forceVisualVerification': forceVisualVerification},
    );
    if (selected == null) {
      throw const FormatException(
        'The selected document is no longer available.',
      );
    }
    final name = selected['name'];
    final text = selected['text'];
    if (name is! String || text is! String || text.trim().isEmpty) {
      throw const FormatException('No readable schedule text was found.');
    }
    return ImportedCalendarFile(
      name: name,
      extractedText: text,
      visualVerificationIncomplete:
          selected['visualVerificationIncomplete'] == true,
      ocrTokens: _decodeOcrTokens(
        selected['tokens'],
        extractionId: _extractionId(selected),
      ),
    );
  }

  Future<void> discardSelectedOcr() async {
    if (kIsWeb) return;
    await _channel.invokeMethod<void>('discardSelectedOcr');
  }

  Future<ImportedCalendarFile> readDraftSource(String uri) async {
    if (kIsWeb) {
      final selected = WebBrowserAdapter.readRetainedImportFile(uri);
      if (selected == null || selected.bytes.isEmpty) {
        throw const FormatException(
          'The browser no longer has the selected file. Choose it again to continue; your saved review is still available.',
        );
      }
      return ImportedCalendarFile(
        name: selected.name,
        bytes: selected.bytes,
        sourceUri: uri,
      );
    }
    final selected = await _channel.invokeMapMethod<String, Object?>(
      'readDraftSource',
      {'uri': uri},
    );
    final name = selected?['name'];
    final bytes = selected?['bytes'];
    if (name is! String || bytes is! Uint8List || bytes.isEmpty) {
      throw const FormatException(
        'The selected file is no longer available. Choose it again to continue.',
      );
    }
    return ImportedCalendarFile(name: name, bytes: bytes, sourceUri: uri);
  }

  Future<ImportedCalendarFile?> openCalendar() async {
    if (kIsWeb) {
      final selected = await WebBrowserAdapter.pickFile(
        accept: '.csv,.xlsx,text/csv,application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      );
      if (selected == null) return null;
      final name = selected.name.toLowerCase();
      if (!name.endsWith('.csv') && !name.endsWith('.xlsx')) {
        throw FormatException(WebImportFilePolicy.errorMessage(selected.name));
      }
      return ImportedCalendarFile(name: selected.name, bytes: selected.bytes);
    }
    final selected = await _channel.invokeMapMethod<String, Object?>(
      'openCalendar',
    );
    if (selected == null) return null;
    final name = selected['name'];
    final bytes = selected['bytes'];
    if (name is! String || bytes is! Uint8List || bytes.isEmpty) {
      throw const FormatException('The selected calendar file is unavailable.');
    }
    return ImportedCalendarFile(name: name, bytes: bytes);
  }

  Future<ImportedCalendarFile?> openOcrImport({
    bool rosterTable = false,
  }) async {
    if (kIsWeb) {
      throw const FormatException(
        'PDF and image recognition is not available in the browser preview. Choose an ICS, CSV, or XLSX file instead.',
      );
    }
    final selected = await _channel.invokeMapMethod<String, Object?>(
      'openOcrImport',
      {'rosterTable': rosterTable},
    );
    if (selected == null) return null;
    final name = selected['name'];
    final text = selected['text'];
    final encodedTokens = selected['tokens'];
    if (name is! String || text is! String || text.trim().isEmpty) {
      throw const FormatException('No readable schedule text was found.');
    }
    return ImportedCalendarFile(
      name: name,
      extractedText: text,
      visualVerificationIncomplete:
          selected['visualVerificationIncomplete'] == true,
      ocrTokens: _decodeOcrTokens(
        encodedTokens,
        extractionId: _extractionId(selected),
      ),
    );
  }

  String _extractionId(Map<String, Object?> source) {
    final provided = source['extractionId'];
    return provided is String && provided.trim().isNotEmpty
        ? provided.trim()
        : 'local-${DateTime.now().microsecondsSinceEpoch}';
  }

  List<OcrTextToken> _decodeOcrTokens(
    Object? encoded, {
    required String extractionId,
  }) {
    if (encoded is! String || encoded.isEmpty) return const [];
    final envelope = jsonDecode(encoded);
    final compact = envelope is Map && envelope.length == 1 &&
        envelope.containsKey('layoutV1');
    final decoded = compact ? envelope['layoutV1'] : envelope;
    const fields = [
      'text', 'left', 'top', 'right', 'bottom', 'page', 'observationId',
      'recognitionPassId', 'source', 'geometryOrigin', 'confidence',
      'visualRegions',
    ];
    if (decoded is! List || decoded.length > 10000) {
      throw const FormatException('The document layout could not be reviewed.');
    }
    final result = <OcrTextToken>[];
    for (var index = 0; index < decoded.length; index++) {
      final raw = decoded[index];
      if (compact && (raw is! List || raw.length != fields.length)) {
        throw const FormatException('Incomplete document position.');
      }
      final value = compact ? Map.fromIterables(fields, raw as List) : raw;
      if (value is! Map) {
        throw const FormatException(
          'Some document positions could not be checked. Try importing the file again.',
        );
      }
      final rawVisualRegions = value['visualRegions'];
      if (value.containsKey('visualRegions') &&
          (rawVisualRegions is! List ||
              rawVisualRegions.any(
                (region) => OcrVisualRegion.tryFromJson(region) == null,
              ))) {
        throw const FormatException(
          'Some visual details could not be verified. Try importing the file again.',
        );
      }
      final text = value['text'];
      final left = value['left'];
      final top = value['top'];
      final right = value['right'];
      final bottom = value['bottom'];
      final page = value['page'];
      if (text is! String ||
          left is! num ||
          top is! num ||
          right is! num ||
          bottom is! num ||
          page is! int ||
          page < 0 ||
          page >= 12 ||
          [
            left,
            top,
            right,
            bottom,
          ].any((number) => !number.isFinite || number < 0 || number > 1) ||
          left > right ||
          top > bottom) {
        throw const FormatException(
          'Some document positions could not be checked. Try importing the file again.',
        );
      }
      final passId = value['recognitionPassId'] is String
          ? value['recognitionPassId'] as String
          : 'mlkit-full-page';
      result.add(
        OcrTextToken.fromJson(
          value.cast<Object?, Object?>(),
          fallbackSource: RecognitionSource.fullPageOcr,
          fallbackObservationId: '$extractionId/page-$page/$passId/$index',
          fallbackPassId: passId,
        ),
      );
    }
    return List.unmodifiable(result);
  }

  @visibleForTesting
  List<OcrTextToken> decodeOcrTokensForTest(
    Object? encoded, {
    required String extractionId,
  }) => _decodeOcrTokens(encoded, extractionId: extractionId);
}
