import 'dart:math' as math;

import '../domain/work_code_legend.dart';
import 'roster_grid_import.dart';

/// A conservative, unsaved proposal set parsed from a shift-legend table.
class RosterLegendDetection {
  const RosterLegendDetection({
    required this.definitions,
    required this.hasLegendHeading,
    required this.ignoredRows,
    this.printedDefinitions = const [],
    this.scanDescriptions = const {},
  });

  final List<WorkCodeLegend> definitions;
  /// Independent selectable-text candidates for review, never extra writes.
  final List<WorkCodeLegend> printedDefinitions;
  /// Alternate visual text for a unique printed row. Review only.
  final Map<String, List<String>> scanDescriptions;
  final bool hasLegendHeading;

  /// Rows that contain time ranges but could not be tied to a legend code.
  final int ignoredRows;
}

class _CombinedCodePrefix {
  const _CombinedCodePrefix({required this.codeToken, required this.timeStart});

  final OcrTextToken codeToken;
  final double timeStart;
}

/// Finds code/time/assignment rows only beneath an explicit shift-definition
/// section heading. It proposes reference data and never writes to the database.
class RosterLegendImportParser {
  const RosterLegendImportParser();

  /// Recover missing printed definitions independently. Keep complementary
  /// observations, including a description present only in the visual pass.
  RosterLegendDetection detectWithSelectableFallback({
    required List<OcrTextToken> mergedTokens,
    required List<OcrTextToken> selectableTokens,
  }) {
    // Native hybrid recognition can include positioned PDF evidence even
    // when the separate text extraction returned no layer. Reuse the same
    // per-definition fallback without promoting OCR to printed evidence.
    var printedTokens = selectableTokens;
    if (printedTokens.isEmpty &&
        mergedTokens.length <= 50000 &&
        mergedTokens.any((token) => token.source == RecognitionSource.pdfText) &&
        mergedTokens.any((token) => token.source != RecognitionSource.pdfText)) {
      printedTokens = mergedTokens
          .where((token) => token.source == RecognitionSource.pdfText)
          .toList(growable: false);
    }
    if (printedTokens.isEmpty || identical(mergedTokens, printedTokens)) {
      return detect(mergedTokens);
    }
    final anchors = <WorkCodeLegend, OcrTextToken>{};
    final combined = _detect(mergedTokens, '', anchors: anchors);
    final printed = _detect(printedTokens, 'printed-', anchors: anchors);
    if (printed.definitions.isEmpty) return combined;
    if (combined.definitions.isEmpty) return printed;

    final byCode = <String, List<WorkCodeLegend>>{};
    for (final entry in combined.definitions) {
      (byCode[entry.code] ??= []).add(entry);
    }
    // Keep a single text row when a scan interleaves stray words through
    // an intact PDF description. Retain other readings for explicit review.
    // Never fold different positions, times, roles or identifiers together.
    final printedCounts = <String, int>{};
    for (final entry in printed.definitions) {
      printedCounts.update(entry.code, (n) => n + 1, ifAbsent: () => 1);
    }
    final scans = <String, List<String>>{};
    final canonical = <String, WorkCodeLegend>{};
    final recovered = <WorkCodeLegend>[];
    for (final entry in printed.definitions) {
      final variants = byCode[entry.code];
      if (variants != null &&
          printedCounts[entry.code] == 1 &&
          entry.timeWindows.isNotEmpty &&
          entry.assignmentDetails.trim().isNotEmpty) {
        final reconciled = {
          for (final candidate in variants)
            _sameField(anchors[entry]!, anchors[candidate]!)
                ? _printedRowDetails(entry, candidate)
                : null,
        };
        final alternatives = {
          for (final variant in variants)
            if (variant.assignmentDetails != entry.assignmentDetails)
              variant.assignmentDetails,
        };
        if (reconciled.length == 1 &&
            reconciled.single != null &&
            alternatives.isNotEmpty) {
          scans[entry.code] = List.unmodifiable(alternatives);
          canonical[entry.code] = entry.copyWith(
            assignmentDetails: reconciled.single,
          );
          continue;
        }
      }
      final present = variants?.any((candidate) {
        // Row indexes shift when a scan finds an extra line. A second
        // interval can supplement a printed one only at the same position.
        if (!_sameField(anchors[entry]!, anchors[candidate]!)) {
          return false;
        }
        if (!entry.timeWindows.every(candidate.timeWindows.contains)) {
          return false;
        }
        // Extra observed words can lie between the printed words. Require
        // whole tokens in order: a shorter identifier is never a prefix match.
        final observed = candidate.assignmentDetails.toUpperCase().split(' ');
        var next = 0;
        for (final word in entry.assignmentDetails.toUpperCase().split(' ')) {
          if (word.isEmpty) continue;
          final index = observed.indexOf(word, next);
          if (index < 0) return false;
          next = index + 1;
        }
        return true;
      });
      if (present != true) {
        recovered.add(entry);
      }
    }

    return RosterLegendDetection(
      definitions: List.unmodifiable([
        for (final candidate in combined.definitions)
          if (!canonical.containsKey(candidate.code))
            candidate
          else if (identical(candidate, byCode[candidate.code]!.first))
            canonical[candidate.code]!,
        ...recovered,
      ]),
      scanDescriptions: Map.unmodifiable(scans),
      printedDefinitions: printed.definitions,
      hasLegendHeading: true,
      ignoredRows: combined.ignoredRows,
    );
  }

  String? _printedRowDetails(WorkCodeLegend pdf, WorkCodeLegend scan) {
    if (pdf.employer != scan.employer ||
        pdf.assignmentRole != scan.assignmentRole ||
        pdf.timeWindows.length != scan.timeWindows.length) {
      return null;
    }
    for (final (i, window) in pdf.timeWindows.indexed) {
      if (scan.timeWindows[i] != window) return null;
    }
    // A scan can fuse several distinct printed references into one token.
    // Require an exact, ordered character match for a reference-only field.
    // Preserve punctuation, leading zeros and the raw scan for review.
    if (pdf.flightIds.length > 1 &&
        pdf.assignmentDetails == pdf.flightIds.join(' ') &&
        scan.assignmentDetails == pdf.flightIds.join()) {
      return pdf.assignmentDetails;
    }
    if (pdf.flightIds.length != scan.flightIds.length) return null;
    for (final (i, reference) in pdf.flightIds.indexed) {
      if (scan.flightIds[i] != reference) return null;
    }
    if (pdf.assignmentDetails == scan.assignmentDetails) {
      return pdf.assignmentDetails;
    }
    // Equality of two empty reference lists provides no corroboration.
    // For text-only duties the geometry pass has already removed matching
    // fused or clipped copies. A surviving word or punctuation change must
    // stay visible in the unchecked proposal alongside the printed source.
    if (pdf.flightIds.isEmpty) return null;
    final words = pdf.assignmentDetails.split(' ');
    final observed = scan.assignmentDetails.split(' ');
    var next = 0;
    for (final word in words) {
      final found = observed.indexOf(word, next);
      if (found < 0) return null;
      // A punctuated identifier can be absent from flightIds. Never
      // downgrade an additional numeric field to decorative OCR noise.
      for (var i = next; i < found; i++) {
        if (RegExp(r'\d').hasMatch(observed[i])) return null;
      }
      next = found + 1;
    }
    if (next == words.length) return null;
    // Only the interleaved observations are competing evidence. A separate
    // trailing assignment column remains part of the unchecked proposal.
    return [pdf.assignmentDetails, ...observed.skip(next)].join(' ');
  }

  static const _otherSectionHeadings = {
    'STAFF',
    'EMPLOYEES',
    'SUPERVISORS',
    'PERMANENT SUPERVISORS',
    'ACTING SUPERVISORS',
    'SHIFT ASSIGNMENTS',
    'COLOR KEY',
    'COLOUR KEY',
    'COLOR LEGEND',
    'COLOUR LEGEND',
    'SYMBOL KEY',
    'SYMBOL LEGEND',
    'VISUAL KEY',
    'ROSTER NOTES',
    'NOTES',
    'TRAINING',
    'LEAVE',
    'DAYS OFF',
    'CONTACTS',
  };

  static final _codePattern = RegExp(r'^[A-Z0-9]{1,6}$');
  static final _timeRangePattern = RegExp(
    r'(?<![A-Z0-9])((?:\d{1,2}\s*:\s*\d{2}|\d(?:\s*\d){2,3}))(?:\s*([AP])\.?M\.?)?\s*[-–]\s*((?:\d{1,2}\s*:\s*\d{2}|\d(?:\s*\d){2,3}))(?:\s*([AP])\.?M\.?)?(?![A-Z0-9])',
    caseSensitive: false,
  );
  static final _flightPattern = RegExp(
    r'\b[A-Z]{1,3}\s*\d{2,5}(?:/\d{1,4})?\b',
    caseSensitive: false,
  );
  static final _explicitNonWorkingDescriptionPattern = RegExp(
    r'\b(?:DAY\s+OFF|OFF\s+DAY|PERSONAL\s+DAY|OFF|REST(?:ING)?\s+DAY|LEAVE|SICK(?:NESS)?(?:\s+LEAVE)?|CONTRACT\s+BREAK|UNPAID\s+BREAK|PUBLIC\s+HOLIDAY|HOLIDAY|ABSENCE|TRAINING)\b',
    caseSensitive: false,
  );
  static final _unparsedTimeFragmentPattern = RegExp(
    r'\b\d{3,4}\s*[-–]\s*\d{1,4}[OIl]\w*',
    caseSensitive: false,
  );

  /// Avoid preselecting OCR definitions whose assignment text still contains
  /// an unreadable time-like fragment. The parsed window may have come from a
  /// neighboring token; users can verify the source before selecting it.
  bool isSafeToPreselect(WorkCodeLegend definition) {
    final windows = definition.timeWindows;
    if (!_codePattern.hasMatch(definition.code.trim().toUpperCase()) ||
        windows.length > 2 ||
        windows.any((window) => !window.isValid) ||
        (windows.isEmpty && nonTimedRosterCategory(definition) == null)) {
      return false;
    }
    final start = definition.effectiveStartDate;
    final end = definition.effectiveEndDate;
    if (start != null && end != null && start.compareTo(end) > 0) {
      return false;
    }
    return !_unparsedTimeFragmentPattern.hasMatch(definition.assignmentDetails);
  }

  RosterLegendDetection detect(List<OcrTextToken> tokens) =>
      _detect(tokens, '');

  RosterLegendDetection _detect(
    List<OcrTextToken> tokens,
    String prefix, {
    Map<WorkCodeLegend, OcrTextToken>? anchors,
  }) {
    if (tokens.length > 50000) {
      throw const FormatException(
        'The document contains too much text to review.',
      );
    }
    final pageRows = <int, List<List<OcrTextToken>>>{};
    for (final page in tokens.map((token) => token.page).toSet()) {
      pageRows[page] = _groupRows(tokens.where((token) => token.page == page));
    }

    final definitions = <WorkCodeLegend>[];
    var hasLegendHeading = false;
    var ignoredRows = 0;
    for (final pageEntry in pageRows.entries) {
      final rows = pageEntry.value;
      for (var headerIndex = 0; headerIndex < rows.length; headerIndex++) {
        final header = rows[headerIndex];
        final headings = _legendHeadingLefts(header);
        if (headings.isEmpty) continue;
        hasLegendHeading = true;
        final headerY = _centerY(header);
        // Each explicit legend has its own row baselines. Limit the scan
        // before grouping so a neighbouring code cannot become a second
        // interval or assignment on the left. Keep the original first ID.
        for (final (column, headerLeft) in headings.indexed) {
          final right = column + 1 < headings.length
              ? headings[column + 1] - .015
              : double.infinity;
          final legendRows = _groupRows(
            tokens.where(
              (token) =>
                  token.page == pageEntry.key &&
                  token.left >= headerLeft - .015 &&
                  token.left < right &&
                  token.centerY > headerY + .002,
            ),
          );

          for (var rowIndex = 0; rowIndex < legendRows.length; rowIndex++) {
            final row = legendRows[rowIndex];
            if (row.isEmpty) continue;
            // A legend is one independent reference section. Do not let the
            // scan continue into later staff, supervisor, leave, or notes
            // sections merely because those rows happen to contain times.
            if (_isFollowingSectionHeading(row)) break;
            // Some roster templates place the code legend below the schedule
            // table, close to the page footer. Keep the explicit legend-heading
            // scope, but allow those bottom-of-page code rows to be collected.
            if (_centerY(row) - headerY > .95) break;
            final key = column == 0
                ? '${pageEntry.key}-$rowIndex'
                : '${pageEntry.key}-c$column-$rowIndex';
            final readings = _fieldReadings(_preferPrintedDescription(row));
            for (final (index, reading) in readings.indexed) {
              final parsed = _parseLegendRow(
                reading,
                headerLeft: headerLeft,
                rowKey: index == 0 ? '$prefix$key' : '$prefix$key-alt$index',
              );
              if (parsed == null) {
                if (_containsTimeRange(reading)) ignoredRows++;
                continue;
              }
              // A scanned rule before the code is not the row's identity.
              // Anchor to the actual printed code when available.
              anchors?[parsed] = reading.firstWhere(
                (t) => t.source == RecognitionSource.pdfText &&
                    t.text.trim().toUpperCase() == parsed.code,
                orElse: () => row.first,
              );
              definitions.add(parsed);
            }
          }
        }
      }
    }
    final unique = List<WorkCodeLegend>.unmodifiable(_deduplicate(definitions));
    return RosterLegendDetection(
      definitions: unique,
      printedDefinitions: tokens.every((t) => t.source == RecognitionSource.pdfText)
          ? unique
          : const [],
      hasLegendHeading: hasLegendHeading,
      ignoredRows: ignoredRows,
    );
  }

  // One physical time or identifier can have several competing readings.
  // Preserve a coherent alternative per recognition pass, sharing fields
  // outside the disputed area. Never construct a product of possible rows.
  Iterable<List<OcrTextToken>> _fieldReadings(List<OcrTextToken> row) sync* {
    // Roles and locations can differ without containing any digits.
    // Keep the existing printed-phrase cleanup for fused and clipped words.
    // When the description is OCR-only, competing passes are peers.
    final printed = row.any((token) => token.source == RecognitionSource.pdfText);
    final digit = RegExp(r'\d');
    // A single printed description word can have a different OCR reading.
    // Keep fused multi-word readings and narrow clipped prefixes in their
    // existing handling. An overlapping fragment alone is not a whole word.
    final letters = RegExp(r'^\p{L}+$', unicode: true);
    final lastTime = row.lastIndexWhere((t) => _timeRangePattern.hasMatch(t.text));
    final words = printed && lastTime >= 0
        ? row.skip(lastTime + 1).where((t) => letters.hasMatch(t.text.trim())).toSet()
        : const <OcrTextToken>{};
    final fields = row.where((token) => printed
        ? digit.hasMatch(token.text) || words.contains(token)
        : token.text.trim().isNotEmpty).toList();
    final passes = {
      for (final token in fields) (token.source, token.recognitionPassId),
    };
    if (passes.length < 2) {
      yield row;
      return;
    }
    final disputed = <OcrTextToken>{};
    for (var index = 0; index < fields.length; index++) {
      final a = fields[index];
      for (var j = index + 1; j < fields.length; j++) {
        final b = fields[j];
        if ((a.source == b.source &&
                a.recognitionPassId == b.recognitionPassId) ||
            !_sameField(a, b) ||
            _normalize(a.text) == _normalize(b.text)) {
          continue;
        }
        if (words.contains(a) || words.contains(b)) {
          if (!words.contains(a) || !words.contains(b)) continue;
          final overlap = math.min(a.right, b.right) - math.max(a.left, b.left);
          if (overlap < math.max(a.right - a.left, b.right - b.left) * .7) {
            continue;
          }
        }
        disputed.addAll([a, b]);
      }
    }
    if (disputed.isEmpty) {
      yield row;
      return;
    }
    for (final pass in {
      for (final token in disputed) (token.source, token.recognitionPassId),
    }) {
      // For a field missing from this pass keep one consistent fallback,
      // never both readings from two other passes.
      final chosen = <OcrTextToken>{};
      for (final preferred in [true, false]) {
        for (final token in disputed) {
          if (((token.source, token.recognitionPassId) == pass) != preferred) {
            continue;
          }
          if (!chosen.any((other) => _sameField(token, other))) {
            chosen.add(token);
          }
        }
      }
      yield [
        for (final token in row)
          if (!disputed.contains(token) || chosen.contains(token)) token,
      ];
    }
  }

  bool _sameField(OcrTextToken a, OcrTextToken b) {
    if (a.page != b.page) return false;
    final width = math.min(a.right - a.left, b.right - b.left);
    final height = math.min(a.bottom - a.top, b.bottom - b.top);
    return width > 0 &&
        height > 0 &&
        math.min(a.right, b.right) - math.max(a.left, b.left) >= width * .7 &&
        math.min(a.bottom, b.bottom) - math.max(a.top, b.top) >= height * .5;
  }

  // A graphic elsewhere on the page can force visual verification even
  // when the legend itself is selectable. An OCR word printed over a PDF
  // description is another reading of the same space, not another duty.
  // Keep time/code evidence and any additional columns in the review.
  List<OcrTextToken> _preferPrintedDescription(List<OcrTextToken> row) {
    final printed =
        row.where((t) => t.source == RecognitionSource.pdfText).toList()
          ..sort((a, b) => a.left.compareTo(b.left));
    if (printed.length < 3 || printed.length == row.length) return row;
    final lastTime = printed.lastIndexWhere(
      (t) => _timeRangePattern.hasMatch(t.text),
    );
    if (lastTime < 1 ||
        !_codePattern.hasMatch(_normalize(printed.first.text))) {
      return row;
    }
    // A word read on top of printed hours is not an additional duty.
    // The same pass can produce a run of letters over numeric references
    // too. Restrict suppression to occupied fields, never a separate column.
    final digit = RegExp(r'\d');
    bool visualWord(OcrTextToken token) =>
        (token.source == RecognitionSource.regionOcr ||
            token.source == RecognitionSource.fullPageOcr) &&
        !digit.hasMatch(token.text);
    final windows = printed
        .where((t) => _timeRangePattern.hasMatch(t.text))
        .toList();
    final overHours = row
        .where(
          (token) =>
              visualWord(token) && windows.any((w) => _sameField(w, token)),
        )
        .toSet();
    final affectedPasses = {
      for (final token in overHours) (token.source, token.recognitionPassId),
    };
    final references = printed
        .skip(lastTime + 1)
        .where((t) => _flightPattern.hasMatch(t.text))
        .toList();
    final letters = RegExp(r'^\p{L}+$', unicode: true);
    final words = printed
        .skip(lastTime + 1)
        .where((t) => letters.hasMatch(t.text.trim()))
        .toList();
    return row.where((t) {
      if (!visualWord(t)) return true;
      if (overHours.contains(t)) return false;
      if (affectedPasses.contains((t.source, t.recognitionPassId)) &&
          references.any((ref) => _sameField(t, ref))) {
        return false;
      }
      // Numeric identifiers and punctuation can change the assignment.
      if (!letters.hasMatch(t.text.trim())) return true;
      final covered = words
          .where(
            (w) =>
                w.centerX >= t.left &&
                w.centerX <= t.right &&
                w.centerY >= t.top &&
                w.centerY <= t.bottom &&
                w.page == t.page,
          )
          .toList();
      if (covered.length < 2) return true;
      if (t.left < covered.first.left || t.right > covered.last.right) {
        return true;
      }
      // Geometry alone cannot dismiss a conflicting role or assignment.
      // Only tolerate a short, internal OCR insertion in an otherwise
      // complete phrase. Keep prefixes, suffixes and substitutions visible.
      final phrase = _normalize(covered.map((w) => w.text).join());
      final read = _normalize(t.text);
      if (read == phrase) return false;
      final extra = read.length - phrase.length;
      if (extra < 1 || extra > 2) return true;
      var i = 0;
      while (i < phrase.length && phrase[i] == read[i]) {
        i++;
      }
      return i == 0 ||
          i == phrase.length ||
          phrase.substring(i) != read.substring(i + extra);
    }).toList();
  }

  WorkCodeLegend? _parseLegendRow(
    List<OcrTextToken> row, {
    required double headerLeft,
    required String rowKey,
  }) {
    final sorted = _deduplicateOverlappingReadings(row)
      ..sort((a, b) => a.left.compareTo(b.left));
    final joined = sorted.map((token) => token.text.trim()).join(' ');
    final ranges = _timeRangePattern.allMatches(joined).toList();
    if (ranges.isEmpty) {
      return _parseExplicitNonWorkingRow(
        sorted,
        headerLeft: headerLeft,
        rowKey: rowKey,
      );
    }
    final firstRange = ranges.first;
    final combinedPrefix = _combinedCodePrefix(sorted, firstRange.start);
    final timeStart =
        combinedPrefix?.timeStart ??
        _textOffsetToTokenLeft(sorted, joined, firstRange.start);
    if (timeStart == null) return null;

    final eligibleCodes = sorted.where((token) {
      final code = _normalize(token.text);
      final center = token.centerX;
      return _codePattern.hasMatch(code) &&
          token.left >= headerLeft - .015 &&
          center < timeStart;
    }).toList();
    if (combinedPrefix != null &&
        combinedPrefix.codeToken.left >= headerLeft - .015 &&
        combinedPrefix.codeToken.centerX < timeStart) {
      eligibleCodes.add(combinedPrefix.codeToken);
    }
    if (eligibleCodes.isEmpty) return null;
    final explicitUppercaseCodes = eligibleCodes
        .where(
          (token) => RegExp(r'^[A-Z0-9]{1,6}$').hasMatch(token.text.trim()),
        )
        .toList();
    final codeCandidates = explicitUppercaseCodes.isNotEmpty
        ? explicitUppercaseCodes
        : eligibleCodes;
    // A short natural-language word such as "Day" can look like a roster
    // code after normalization. Prefer the first uppercase code cluster in
    // the code column, while keeping split codes such as "V A" together.
    codeCandidates.sort((a, b) => a.left.compareTo(b.left));
    final codeCluster = <OcrTextToken>[];
    if (explicitUppercaseCodes.isNotEmpty) {
      for (final token in codeCandidates) {
        if (codeCluster.isEmpty || token.left - codeCluster.last.right <= .01) {
          codeCluster.add(token);
        } else {
          break;
        }
      }
    } else {
      codeCandidates.sort((a, b) => b.centerX.compareTo(a.centerX));
      codeCluster.addAll(codeCandidates);
    }
    final codeToken = explicitUppercaseCodes.isNotEmpty
        ? codeCluster.last
        : codeCluster.first;
    final code = identical(codeToken, combinedPrefix?.codeToken)
        ? _normalize(codeToken.text)
        : _joinAdjacentCodeFragments(codeCluster, codeToken);
    final tokensAfterCode = sorted
        .where((token) => token.centerX > codeToken.centerX)
        // A wider OCR box can put another reading of the same code just
        // right of its printed center. Keep it in the original observations
        // for cell review, never in the assignment or reference fields.
        .where(
          (token) =>
              token.centerX >= timeStart ||
              token.centerX >= codeToken.right ||
              !_codePattern.hasMatch(_normalize(token.text)),
        )
        .where((token) => !_clippedAssignmentPrefix(token, sorted))
        .where((token) => !_fusedAssignmentReading(token, sorted))
        .toList();
    final rangeText = tokensAfterCode.map((token) => token.text).join(' ');
    final contentAfterCode =
        combinedPrefix != null && identical(codeToken, combinedPrefix.codeToken)
        ? rangeText.replaceFirst(RegExp('^\\s*${RegExp.escape(code)}\\s*'), '')
        : rangeText;
    final rangeMatches = _timeRangePattern
        .allMatches(contentAfterCode)
        .toList();
    final rowHas24HourEvidence = rangeMatches.any((match) {
      return [match.group(1)!, match.group(3)!].any((value) {
        final hour = _hour(value);
        return hour != null && hour > 12;
      });
    });
    final parsedRanges = rangeMatches
        .map(
          (match) =>
              _timeWindow(match, rowHas24HourEvidence: rowHas24HourEvidence),
        )
        .toList();
    if (parsedRanges.isEmpty || parsedRanges.any((window) => window == null)) {
      return null;
    }
    final windows = <WorkCodeTimeWindow>[];
    for (final window in parsedRanges.cast<WorkCodeTimeWindow>()) {
      // Selectable PDF text and OCR can both report the same printed time.
      // Keep the split-shift order, but don't turn corroborating copies of an
      // identical printed window into overlapping intervals.
      if (!windows.contains(window)) windows.add(window);
    }
    if (windows.any((window) => !window.isValid)) return null;

    final remainder = contentAfterCode
        .replaceAll(_timeRangePattern, ' ')
        .replaceAll(RegExp(r'(?<![A-Z0-9])/(?![A-Z0-9])'), ' ')
        .replaceAll(RegExp(r'[;|,]+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final flights = _flightPattern
        .allMatches(remainder)
        .map(
          (match) =>
              match.group(0)!.replaceAll(RegExp(r'\s+'), '').toUpperCase(),
        )
        .toSet()
        .toList(growable: false);
    // OCR can read table rules as a standalone dash or equals sign.
    final details = isRosterSeparator(remainder)
        ? ''
        : remainder.replaceAll(
            RegExp(r'^[-\u2013\u2014]{2,}\s+|\s+[-\u2013\u2014]{2,}$'),
            '',
          );
    final id = 'ocr-legend-$rowKey-$code';
    return WorkCodeLegend(
      id: id,
      code: code,
      assignmentDetails: details,
      flightIds: flights,
      timeWindows: List.unmodifiable(windows),
    );
  }

  WorkCodeLegend? _parseExplicitNonWorkingRow(
    List<OcrTextToken> row, {
    required double headerLeft,
    required String rowKey,
  }) {
    if (row.isEmpty || row.first.left < headerLeft - .015) return null;

    final firstText = row.first.text.trim();
    var code = _normalize(firstText);
    var description = row.skip(1).map((token) => token.text.trim()).join(' ');

    // Some recognizers put a short code and its explicit meaning in one text
    // box. Split only a syntactically clear leading code; retain the complete
    // remaining description for review.
    if (!_codePattern.hasMatch(code)) {
      final combined = RegExp(
        r'^\s*([A-Za-z0-9]{1,6})\s*(?:[:–—-]\s*|\s+)(.+?)\s*$',
      ).firstMatch(firstText);
      if (combined == null) return null;
      code = combined.group(1)!.toUpperCase();
      description = [
        combined.group(2)!,
        description,
      ].where((part) => part.trim().isNotEmpty).join(' ');
    }
    description = description.replaceFirst(RegExp(r'^[\s:–—-]+'), '').trim();
    if (description.isEmpty ||
        !_explicitNonWorkingDescriptionPattern.hasMatch(description)) {
      return null;
    }

    return WorkCodeLegend(
      id: 'ocr-legend-$rowKey-$code',
      code: code,
      assignmentDetails: description,
      timeWindows: const [],
    );
  }

  WorkCodeTimeWindow? _timeWindow(
    RegExpMatch match, {
    required bool rowHas24HourEvidence,
  }) {
    final startText = match.group(1)!;
    final endText = match.group(3)!;
    final startMeridiem = match.group(2)?.toUpperCase();
    final endMeridiem = match.group(4)?.toUpperCase();
    final hasMeridiem = startMeridiem != null || endMeridiem != null;
    final isColonTime = startText.contains(':') || endText.contains(':');
    final matchHas24HourEvidence = [startText, endText].any((value) {
      final hour = _hour(value);
      return hour != null && hour > 12;
    });
    final assume24Hour = rowHas24HourEvidence || matchHas24HourEvidence;
    if (isColonTime && !hasMeridiem && !assume24Hour) return null;

    final starts = _parseClockCandidates(
      startText,
      startMeridiem,
      assume24Hour: assume24Hour,
    );
    final ends = _parseClockCandidates(
      endText,
      endMeridiem,
      assume24Hour: assume24Hour,
    );
    if (starts.isEmpty || ends.isEmpty) return null;
    final durations = [
      for (final start in starts)
        for (final end in ends)
          (start: start, end: end, duration: (end - start + 1440) % 1440),
    ]..sort((a, b) => a.duration.compareTo(b.duration));
    final selected = durations.first;
    if (selected.duration == 0) return null;
    return WorkCodeTimeWindow(
      startMinute: selected.start,
      endMinute: selected.end,
      endDayOffset: selected.end <= selected.start ? 1 : 0,
    );
  }

  List<int> _parseClockCandidates(
    String value,
    String? meridiem, {
    required bool assume24Hour,
  }) {
    final hour = _hour(value);
    final minute = _minute(value);
    if (hour == null || minute == null || minute > 59) return const [];

    if (meridiem != null) {
      if (hour < 1 || hour > 12) return const [];
      return [((hour % 12) + (meridiem == 'P' ? 12 : 0)) * 60 + minute];
    }
    if (hour > 23) return const [];
    if (assume24Hour) return [hour * 60 + minute];
    if (hour == 0 || hour > 12 || !value.contains(':')) {
      return [hour * 60 + minute];
    }
    // With an AM/PM marker on the other endpoint, either meridiem may fit;
    // _timeWindow chooses the shortest valid positive interval. Without any
    // marker, colon-formatted 1–12-hour ranges are rejected as ambiguous.
    return [hour % 12 * 60 + minute, (hour % 12 + 12) * 60 + minute];
  }

  int? _hour(String value) {
    final normalized = value.replaceAll(RegExp(r'\s+'), '');
    if (normalized.contains(':')) {
      return int.tryParse(normalized.split(':').first);
    }
    final digits = normalized.padLeft(4, '0');
    return int.tryParse(digits.substring(0, 2));
  }

  int? _minute(String value) {
    final normalized = value.replaceAll(RegExp(r'\s+'), '');
    if (normalized.contains(':')) {
      return int.tryParse(normalized.split(':').last);
    }
    final digits = normalized.padLeft(4, '0');
    return int.tryParse(digits.substring(2));
  }

  List<WorkCodeLegend> _deduplicate(List<WorkCodeLegend> entries) {
    final result = <WorkCodeLegend>[];
    final keys = <String>{};
    for (final entry in entries) {
      final key = [
        entry.code,
        entry.timeWindows
            .map(
              (window) =>
                  '${window.startMinute}-${window.endMinute}-${window.endDayOffset}',
            )
            .join(','),
        entry.assignmentDetails.toLowerCase(),
      ].join('|');
      if (keys.add(key)) result.add(entry);
    }
    return result;
  }

  List<List<OcrTextToken>> _groupRows(Iterable<OcrTextToken> source) {
    final tokens = [...source]..sort((a, b) => a.centerY.compareTo(b.centerY));
    if (tokens.isEmpty) return const [];
    final rowGroups = <List<OcrTextToken>>[];
    var current = <OcrTextToken>[tokens.first];
    var currentY = tokens.first.centerY;
    var height = (tokens.first.bottom - tokens.first.top).abs();
    for (final token in tokens.skip(1)) {
      final tokenHeight = (token.bottom - token.top).abs();
      final referenceHeight = height > 0 && tokenHeight > 0
          ? (height < tokenHeight ? height : tokenHeight)
          : (height > tokenHeight ? height : tokenHeight);
      // Selectable PDF text can place the code-column baseline lower than the
      // description/time columns. Allow that modest vertical offset, but begin
      // a new row when another code follows an already complete code/time row.
      final tolerance = (referenceHeight * 1.2).clamp(.002, .016);
      if ((token.centerY - currentY).abs() > tolerance ||
          _startsNextDefinition(current, token)) {
        current.sort((a, b) => a.left.compareTo(b.left));
        rowGroups.add(current);
        current = <OcrTextToken>[];
      }
      current.add(token);
      currentY =
          current.map((item) => item.centerY).reduce((a, b) => a + b) /
          current.length;
      height =
          current
              .map((item) => (item.bottom - item.top).abs())
              .reduce((a, b) => a + b) /
          current.length;
    }
    current.sort((a, b) => a.left.compareTo(b.left));
    rowGroups.add(current);
    return rowGroups;
  }

  static final _shortCode = RegExp(r'^[A-Z0-9]{1,6}$');

  // Large staff tables have thousands of short codes. Only a row with a
  // time range can start another definition at nearly the same baseline.
  bool _startsNextDefinition(List<OcrTextToken> row, OcrTextToken token) {
    if (!_shortCode.hasMatch(token.text.trim()) || !_containsTimeRange(row)) {
      return false;
    }
    final codes = row.where((item) => _shortCode.hasMatch(item.text.trim()));
    if (codes.isEmpty ||
        codes.any((code) {
          final gap = token.left - code.right;
          return gap >= -.002 && gap <= .01;
        })) {
      return false;
    }
    final sorted = [...row]..sort((a, b) => a.left.compareTo(b.left));
    final joined = sorted.map((item) => item.text.trim()).join(' ');
    final range = _timeRangePattern.firstMatch(joined);
    if (range == null) return false;
    final start = _textOffsetToTokenLeft(sorted, joined, range.start);
    // A short reference after the time may arrive before the shift code
    // when the printed baselines differ. Only split a complete definition.
    return start != null &&
        token.centerX < start &&
        codes.any((code) => code.centerX < start);
  }

  bool _isLegendHeading(List<OcrTextToken> row) {
    return _legendHeadingLefts(row).isNotEmpty;
  }

  static final _compactHeadings = {
    for (final heading in rosterLegendSectionHeadings) heading.replaceAll(' ', ''),
    'SHIETLEGEND',
  };

  List<double> _legendHeadingLefts(List<OcrTextToken> row) {
    final sorted = [...row]..sort((a, b) => a.left.compareTo(b.left));
    // Each candidate below is a contiguous slice of this normalized row.
    final compact = normalizedRosterSectionHeading(sorted).replaceAll(' ', '');
    if (!_compactHeadings.any(compact.contains)) return const [];
    final lefts = <double>[];
    var coveredRight = double.negativeInfinity;
    for (var start = 0; start < sorted.length; start++) {
      // PDF and OCR can both report the same heading in the same space.
      if (sorted[start].left < coveredRight) continue;
      final endLimit = math.min(sorted.length, start + 4);
      for (var end = start + 1; end <= endLimit; end++) {
        final text = normalizedRosterSectionHeading(sorted.sublist(start, end));
        // PDF text extraction can split SHIFT into SHI and FT. Require
        // the full heading to avoid treating colour keys as shift codes.
        // OCR commonly confuses the F with E in this bold all-caps heading.
        if (isRosterLegendHeading(text)) {
          var headingLeft = sorted[start].left;
          coveredRight = sorted[end - 1].right;
          // A centered legend title can sit to the right of its code column.
          // When the calendar header is alongside it, the gutter after the
          // last numbered date separates the schedule from the legend.
          if (lefts.isEmpty && start >= 2) {
            final last = int.tryParse(sorted[start - 1].text.trim());
            final previous = int.tryParse(sorted[start - 2].text.trim());
            final dateRight = sorted[start - 1].right;
            if (last != null &&
                last >= 2 &&
                last <= 31 &&
                previous == last - 1 &&
                dateRight < headingLeft) {
              headingLeft = (dateRight + headingLeft) / 2;
            }
          }
          lefts.add(headingLeft);
          break;
        }
      }
    }
    return lefts;
  }

  bool _isFollowingSectionHeading(List<OcrTextToken> row) {
    final text = normalizedRosterSectionHeading(row);
    if (_containsTimeRange(row)) return false;
    // A second independent code-definition heading closes the previous
    // section; the outer scan will then process the new section on its own.
    return _isLegendHeading(row) || _otherSectionHeadings.contains(text);
  }

  bool _containsTimeRange(List<OcrTextToken> row) =>
      _timeRangePattern.hasMatch(row.map((token) => token.text).join(' '));

  double? _textOffsetToTokenLeft(
    List<OcrTextToken> tokens,
    String joined,
    int offset,
  ) {
    var textOffset = 0;
    for (final token in tokens) {
      final text = token.text.trim();
      if (offset >= textOffset && offset <= textOffset + text.length) {
        return token.left;
      }
      textOffset += text.length + 1;
    }
    return null;
  }

  _CombinedCodePrefix? _combinedCodePrefix(
    List<OcrTextToken> tokens,
    int rangeStart,
  ) {
    var textOffset = 0;
    for (final token in tokens) {
      final text = token.text.trim();
      final rangeOffset = rangeStart - textOffset;
      if (rangeOffset > 0 && rangeOffset <= text.length) {
        final code = text.substring(0, rangeOffset).trim();
        final width = token.right - token.left;
        if (!_codePattern.hasMatch(code) || width <= 0) return null;
        final splitX = token.left + width * rangeOffset / text.length;
        return _CombinedCodePrefix(
          codeToken: OcrTextToken(
            text: code,
            left: token.left,
            top: token.top,
            right: splitX,
            bottom: token.bottom,
            page: token.page,
          ),
          timeStart: splitX,
        );
      }
      textOffset += text.length + 1;
    }
    return null;
  }

  // OCR can report several printed words as one token. Keep the selectable
  // spacing only when the whole phrase agrees, including punctuation. Never
  // collapse a time, numeric reference, or a repeated phrase elsewhere.
  bool _fusedAssignmentReading(OcrTextToken token, List<OcrTextToken> row) {
    if (token.source != RecognitionSource.regionOcr &&
        token.source != RecognitionSource.fullPageOcr) {
      return false;
    }
    final text = token.text.trim();
    if (text.length < 2 || RegExp(r'[\d\s]').hasMatch(text)) return false;
    if (token.right <= token.left || token.bottom <= token.top) return false;
    final words = row
        .where((word) {
          if (word.page != token.page ||
              word.source != RecognitionSource.pdfText) {
            return false;
          }
          final width = word.right - word.left;
          final height = word.bottom - word.top;
          final overlapX =
              math.min(token.right, word.right) -
              math.max(token.left, word.left);
          final overlapY =
              math.min(token.bottom, word.bottom) -
              math.max(token.top, word.top);
          return width > 0 &&
              height > 0 &&
              overlapX >= width * .7 &&
              overlapY >= height * .5;
        })
        .toList(growable: false);
    return words.length > 1 &&
        _normalize(words.map((word) => word.text).join()) == _normalize(text);
  }

  // A narrow roster OCR strip can end partway through a word in the
  // neighboring legend. Only suppress a prefix printed over the same word
  // in the assignment. Keep the original evidence and all grid readings.
  bool _clippedAssignmentPrefix(OcrTextToken token, List<OcrTextToken> row) {
    if (token.source != RecognitionSource.regionOcr) return false;
    final prefix = token.text.trim().replaceFirst(RegExp(r':$'), '');
    if (!RegExp(r'^[a-zA-Z]{1,3}$').hasMatch(prefix)) return false;
    final width = token.right - token.left;
    final height = token.bottom - token.top;
    if (width <= 0 || height <= 0) return false;
    return row.any((word) {
      if (word.source != RecognitionSource.pdfText || word.page != token.page) {
        return false;
      }
      final text = word.text.trim();
      if (text.length <= prefix.length ||
          !text.startsWith(prefix) ||
          !RegExp(r'^[a-zA-Z]{4,}$').hasMatch(text)) {
        return false;
      }
      final overlapY =
          math.min(word.bottom, token.bottom) - math.max(word.top, token.top);
      return (word.left - token.left).abs() <= width * .4 &&
          token.right < word.right &&
          overlapY >= height * .5;
    });
  }

  List<OcrTextToken> _deduplicateOverlappingReadings(
    List<OcrTextToken> tokens,
  ) {
    final unique = <OcrTextToken>[];
    for (final token in tokens) {
      final duplicate = unique.any((known) {
        if (known.page != token.page ||
            _normalize(known.text) != _normalize(token.text)) {
          return false;
        }
        return _sameField(known, token);
      });
      if (!duplicate) unique.add(token);
    }
    return unique;
  }

  double _centerY(List<OcrTextToken> row) =>
      row.map((token) => token.centerY).reduce((a, b) => a + b) / row.length;

  String _normalize(String text) =>
      text.trim().replaceAll(RegExp(r'\s+'), '').toUpperCase();

  String _joinAdjacentCodeFragments(
    List<OcrTextToken> codesNearTime,
    OcrTextToken rightmost,
  ) {
    final ordered = [...codesNearTime]
      ..sort((a, b) => a.left.compareTo(b.left));
    final rightmostIndex = ordered.indexOf(rightmost);
    if (rightmostIndex < 0) return _normalize(rightmost.text);

    final fragments = <String>[_normalize(rightmost.text)];
    var nextLeft = rightmost.left;
    for (var index = rightmostIndex - 1; index >= 0; index--) {
      final previous = ordered[index];
      final fragment = _normalize(previous.text);
      final gap = nextLeft - previous.right;
      if (fragment.length != 1 ||
          !RegExp(r'^[A-Z0-9]$').hasMatch(fragment) ||
          gap < -.005 ||
          gap > .01) {
        break;
      }
      fragments.insert(0, fragment);
      nextLeft = previous.left;
    }
    return fragments.join();
  }
}
