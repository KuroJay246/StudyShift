import 'dart:convert';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';

import '../domain/civil_time_resolver.dart';
import '../domain/roster_association.dart';
import '../domain/roster_service.dart';
import '../domain/work_code_legend.dart';
import '../domain/schedule.dart';

const rosterLegendSectionHeadings = {
  'SHIFT LEGEND',
  'SHIFT DEFINITIONS',
  'SHIFT DEFINITION',
  'SHIFT CODE LEGEND',
  'SHIFT CODE DEFINITIONS',
  'WORK CODE LEGEND',
};

String normalizedRosterSectionHeading(Iterable<OcrTextToken> row) => row
    .map((token) => token.text.trim())
    .where((token) => token.isNotEmpty)
    .join(' ')
    .toUpperCase()
    .replaceAll(RegExp(r'[^A-Z0-9 ]'), ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

bool isRosterLegendHeading(String text) =>
    rosterLegendSectionHeadings.contains(text) ||
    RegExp(r'^SHI[FE]TLEGEND$').hasMatch(text.replaceAll(' ', ''));

// Several definition panels can share the calendar header. Require the
// whole side strip to be headings so a note cannot hide roster evidence.
bool isRosterLegendStrip(String text) {
  if (isRosterLegendHeading(text)) return true;
  if (text.isEmpty) return false;
  final words = text.split(' ');
  var start = 0;
  for (var end = 1; end <= words.length; end++) {
    // Even a character-by-character split of SHIFT LEGEND has 11 words.
    if (end - start > 11) return false;
    if (isRosterLegendHeading(words.sublist(start, end).join(' '))) {
      start = end;
    }
  }
  return start == words.length;
}

enum RecognitionSource {
  unknown,
  pdfText,
  fullPageOcr,
  regionOcr,
  structuredSource,
}

/// The only PDF shortcut allowed before the normal visual cross-check. A
/// PDF made entirely of text objects cannot hide raster or vector-only cells;
/// every page must contain one complete roster table with an unambiguous value
/// for every date in every detected staff row. Anything less complete keeps
/// the existing OCR path.
bool canUseTextOnlyRosterFastPath({
  required int pageCount,
  required bool textOnlyPageObjects,
  required List<OcrTextToken> tokens,
}) {
  if (pageCount < 1 || !textOnlyPageObjects) {
    return false;
  }
  return isCompleteRosterGrid(
    const RosterGridImportParser().detect(tokens),
    pageCount,
  );
}

/// The caller must separately verify that all page objects are text.
bool isCompleteRosterGrid(RosterGridDetection detection, int pageCount) =>
    hasPositionedRosterCoverage(detection, pageCount) &&
    detection.candidates.every(
      (table) => table.rows.every(
        (row) =>
            !row.labelNeedsReview &&
            row.cells.every((cell) => cell.resolvedReading != null),
      ),
    );

/// Geometry coverage is independent of approval. A blank or shaded cell on a
/// verified native page stays in review without inventing a second reading.
bool hasPositionedRosterCoverage(RosterGridDetection detection, int pageCount) {
  if (pageCount < 1) return false;
  final tables = detection.candidates;
  if (tables.length != pageCount) {
    return false;
  }
  final pages = tables.map((table) => table.page).toSet();
  if (pages.length != pageCount ||
      !pages.containsAll(List<int>.generate(pageCount, (page) => page))) {
    return false;
  }
  return tables.every(
    (table) =>
        !table.isManualRecovery &&
        table.columns.length >= 5 &&
        table.rows.length >= 2 &&
        !table.columns.any((column) => column.needsDateConfirmation) &&
        table.rows.every(
          (row) =>
              row.label.trim().isNotEmpty &&
              row.cells.length == table.columns.length,
        ),
  );
}

enum RecognitionGeometryOrigin {
  unknown,
  pdfCharacterBounds,
  pdfWordBounds,
  ocrElementBounds,
  ocrLineBounds,
  structuredCell,
  estimated,
}

/// Raw fill evidence from a rendered PDF/image. The color has no meaning until
/// a document legend is explicitly confirmed by a caller.
class OcrVisualRegion {
  const OcrVisualRegion({
    required this.id,
    required this.page,
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
    required this.argb,
    required this.confidence,
    required this.source,
  });

  final String id;
  final int page;
  final double left, top, right, bottom;
  final int argb;
  final double confidence;
  final String source;

  Map<String, Object?> toJson() => {
    'id': id,
    'page': page,
    'left': left,
    'top': top,
    'right': right,
    'bottom': bottom,
    'argb': argb,
    'confidence': confidence,
    'source': source,
  };

  static OcrVisualRegion? tryFromJson(Object? value) {
    if (value is! Map) return null;
    final id = value['id'], source = value['source'], page = value['page'];
    final argb = value['argb'], confidence = value['confidence'];
    final left = value['left'], top = value['top'];
    final right = value['right'], bottom = value['bottom'];
    if (id is! String ||
        id.isEmpty ||
        source is! String ||
        source.isEmpty ||
        page is! int ||
        page < 0 ||
        argb is! int ||
        argb < 0 ||
        argb > 0xFFFFFFFF ||
        confidence is! num ||
        [left, top, right, bottom].any((value) => value is! num)) {
      return null;
    }
    final l = (left as num).toDouble(), t = (top as num).toDouble();
    final r = (right as num).toDouble(), b = (bottom as num).toDouble();
    final score = confidence.toDouble();
    if ([
          l,
          t,
          r,
          b,
        ].any((value) => !value.isFinite || value < 0 || value > 1) ||
        l >= r ||
        t >= b ||
        !score.isFinite ||
        score < 0 ||
        score > 1) {
      return null;
    }
    return OcrVisualRegion(
      id: id,
      page: page,
      left: l,
      top: t,
      right: r,
      bottom: b,
      argb: argb,
      confidence: score,
      source: source,
    );
  }

  static List<OcrVisualRegion> decodeList(Object? raw) => raw is List
      ? raw
            .map(tryFromJson)
            .whereType<OcrVisualRegion>()
            .toList(growable: false)
      : const [];
}

const _minimumRosterNameConfidenceForAutomaticUse = 0.65;
const _maximumRecognitionPages = 12;

/// A source-specific observation supporting the same visible text as an
/// [OcrTextToken]. It keeps OCR confidence and geometry separate when a
/// selectable-PDF token is retained as the canonical parser token.
class RecognitionObservationEvidence {
  const RecognitionObservationEvidence({
    required this.text,
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
    required this.page,
    required this.source,
    this.observationId,
    this.recognitionPassId,
    this.geometryOrigin = RecognitionGeometryOrigin.unknown,
    this.confidence,
    this.visualRegions = const [],
  });

  final String text;
  final double left;
  final double top;
  final double right;
  final double bottom;
  final int page;
  final RecognitionSource source;
  final String? observationId;
  final String? recognitionPassId;
  final RecognitionGeometryOrigin geometryOrigin;
  final double? confidence;
  final List<OcrVisualRegion> visualRegions;

  bool get isOcr =>
      source == RecognitionSource.fullPageOcr ||
      source == RecognitionSource.regionOcr;

  factory RecognitionObservationEvidence.fromToken(OcrTextToken token) =>
      RecognitionObservationEvidence(
        text: token.text,
        left: token.left,
        top: token.top,
        right: token.right,
        bottom: token.bottom,
        page: token.page,
        source: token.source,
        observationId: token.observationId,
        recognitionPassId: token.recognitionPassId,
        geometryOrigin: token.geometryOrigin,
        confidence: token.confidence,
        visualRegions: token.visualRegions,
      );

  Map<String, Object?> toJson() => {
    'text': text,
    'left': left,
    'top': top,
    'right': right,
    'bottom': bottom,
    'page': page,
    'source': source.name,
    'observationId': observationId,
    'recognitionPassId': recognitionPassId,
    'geometryOrigin': geometryOrigin.name,
    'confidence': confidence,
    'visualRegions': [for (final region in visualRegions) region.toJson()],
  };

  static RecognitionObservationEvidence? fromJson(Object? value) {
    if (value is! Map || value['text'] is! String) return null;
    T? enumValue<T extends Enum>(List<T> values, Object? raw) {
      for (final item in values) {
        if (item.name == raw) return item;
      }
      return null;
    }

    double? number(Object? raw) =>
        raw is num && raw.isFinite ? raw.toDouble() : null;

    final source = enumValue(RecognitionSource.values, value['source']);
    final left = number(value['left']);
    final top = number(value['top']);
    final right = number(value['right']);
    final bottom = number(value['bottom']);
    final page = value['page'];
    if (source == null ||
        left == null ||
        top == null ||
        right == null ||
        bottom == null ||
        page is! int ||
        left < 0 ||
        top < 0 ||
        right > 1 ||
        bottom > 1 ||
        left >= right ||
        top >= bottom ||
        page < 0 ||
        page >= _maximumRecognitionPages) {
      return null;
    }
    final rawConfidence = value['confidence'];
    final confidence =
        rawConfidence is num &&
            rawConfidence.isFinite &&
            rawConfidence >= 0 &&
            rawConfidence <= 1
        ? rawConfidence.toDouble()
        : null;
    return RecognitionObservationEvidence(
      text: value['text'] as String,
      left: left,
      top: top,
      right: right,
      bottom: bottom,
      page: page,
      source: source,
      observationId: value['observationId'] is String
          ? value['observationId'] as String
          : null,
      recognitionPassId: value['recognitionPassId'] is String
          ? value['recognitionPassId'] as String
          : null,
      geometryOrigin:
          enumValue(
            RecognitionGeometryOrigin.values,
            value['geometryOrigin'],
          ) ??
          RecognitionGeometryOrigin.unknown,
      confidence: confidence,
      visualRegions: OcrVisualRegion.decodeList(value['visualRegions']),
    );
  }
}

/// Text recognized from one word in a document, with its page-relative bounds.
/// Coordinates are normalized to 0..1 by the Android OCR bridge.
class OcrTextToken {
  const OcrTextToken({
    required this.text,
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
    this.page = 0,
    this.source = RecognitionSource.unknown,
    this.observationId,
    this.recognitionPassId,
    this.geometryOrigin = RecognitionGeometryOrigin.unknown,
    this.confidence,
    this.corroboratingObservations = const [],
    this.hasUndecodableCorroboratingEvidence = false,
    this.visualRegions = const [],
  });

  final String text;
  final double left;
  final double top;
  final double right;
  final double bottom;
  final int page;
  final RecognitionSource source;
  final String? observationId;
  final String? recognitionPassId;
  final RecognitionGeometryOrigin geometryOrigin;
  final double? confidence;
  final List<RecognitionObservationEvidence> corroboratingObservations;

  /// A declared nested observation could not be decoded. Keep the associated
  /// name under review instead of treating its evidence as absent.
  final bool hasUndecodableCorroboratingEvidence;
  final List<OcrVisualRegion> visualRegions;

  Iterable<RecognitionObservationEvidence> get ocrObservations sync* {
    if (source == RecognitionSource.fullPageOcr ||
        source == RecognitionSource.regionOcr) {
      yield RecognitionObservationEvidence.fromToken(this);
    }
    yield* corroboratingObservations.where((evidence) => evidence.isOcr);
  }

  bool get hasUncertainOcrEvidence =>
      hasUndecodableCorroboratingEvidence ||
      ocrObservations.any((evidence) {
        final score = evidence.confidence;
        return score == null ||
            !score.isFinite ||
            score < 0 ||
            score > 1 ||
            score < _minimumRosterNameConfidenceForAutomaticUse;
      });

  OcrTextToken copyWith({
    List<RecognitionObservationEvidence>? corroboratingObservations,
    bool? hasUndecodableCorroboratingEvidence,
    List<OcrVisualRegion>? visualRegions,
  }) => OcrTextToken(
    text: text,
    left: left,
    top: top,
    right: right,
    bottom: bottom,
    page: page,
    source: source,
    observationId: observationId,
    recognitionPassId: recognitionPassId,
    geometryOrigin: geometryOrigin,
    confidence: confidence,
    corroboratingObservations:
        corroboratingObservations ?? this.corroboratingObservations,
    hasUndecodableCorroboratingEvidence:
        hasUndecodableCorroboratingEvidence ??
        this.hasUndecodableCorroboratingEvidence,
    visualRegions: visualRegions ?? this.visualRegions,
  );

  double get centerX => (left + right) / 2;
  double get centerY => (top + bottom) / 2;

  Map<String, Object?> toJson() => {
    'text': text,
    'left': left,
    'top': top,
    'right': right,
    'bottom': bottom,
    'page': page,
    'source': source.name,
    'observationId': observationId,
    'recognitionPassId': recognitionPassId,
    'geometryOrigin': geometryOrigin.name,
    'confidence': confidence,
    'hasUndecodableCorroboratingEvidence': hasUndecodableCorroboratingEvidence,
    'corroboratingObservations': [
      for (final evidence in corroboratingObservations) evidence.toJson(),
    ],
    'visualRegions': [for (final region in visualRegions) region.toJson()],
  };

  static OcrTextToken fromJson(
    Map<Object?, Object?> map, {
    RecognitionSource fallbackSource = RecognitionSource.unknown,
    String? fallbackObservationId,
    String? fallbackPassId,
  }) {
    T? enumValue<T extends Enum>(List<T> values, Object? value) {
      for (final item in values) {
        if (item.name == value) return item;
      }
      return null;
    }

    final confidence = map['confidence'];
    final rawCorroboratingObservations = map['corroboratingObservations'];
    final decodedCorroboratingObservations =
        rawCorroboratingObservations is List
        ? rawCorroboratingObservations
              .map(RecognitionObservationEvidence.fromJson)
              .whereType<RecognitionObservationEvidence>()
              .toList(growable: false)
        : const <RecognitionObservationEvidence>[];
    final hasUndecodableCorroboratingEvidence =
        map['hasUndecodableCorroboratingEvidence'] == true ||
        (map.containsKey('corroboratingObservations') &&
            rawCorroboratingObservations is! List) ||
        (rawCorroboratingObservations is List &&
            decodedCorroboratingObservations.length !=
                rawCorroboratingObservations.length);
    return OcrTextToken(
      text: map['text'] is String ? map['text'] as String : '',
      left: (map['left'] as num?)?.toDouble() ?? 0,
      top: (map['top'] as num?)?.toDouble() ?? 0,
      right: (map['right'] as num?)?.toDouble() ?? 0,
      bottom: (map['bottom'] as num?)?.toDouble() ?? 0,
      page: map['page'] is int ? map['page'] as int : 0,
      source:
          enumValue(RecognitionSource.values, map['source']) ?? fallbackSource,
      observationId: map['observationId'] is String
          ? map['observationId'] as String
          : fallbackObservationId,
      recognitionPassId: map['recognitionPassId'] is String
          ? map['recognitionPassId'] as String
          : fallbackPassId,
      geometryOrigin:
          enumValue(RecognitionGeometryOrigin.values, map['geometryOrigin']) ??
          RecognitionGeometryOrigin.unknown,
      confidence:
          confidence is num &&
              confidence.isFinite &&
              confidence >= 0 &&
              confidence <= 1
          ? confidence.toDouble()
          : null,
      corroboratingObservations: decodedCorroboratingObservations,
      hasUndecodableCorroboratingEvidence: hasUndecodableCorroboratingEvidence,
      visualRegions: OcrVisualRegion.decodeList(map['visualRegions']),
    );
  }
}

class RosterReadingAlternative {
  const RosterReadingAlternative({
    required this.text,
    this.observationIds = const [],
  });

  final String text;
  final List<String> observationIds;

  Map<String, Object?> toJson() => {
    'text': text,
    'observationIds': observationIds,
  };

  static RosterReadingAlternative? fromJson(Object? value) {
    if (value is! Map) return null;
    final text = value['text'];
    if (text is! String || text.trim().isEmpty) return null;
    final ids = value['observationIds'];
    return RosterReadingAlternative(
      text: text,
      observationIds: ids is List
          ? ids.whereType<String>().toList(growable: false)
          : const [],
    );
  }
}

class RosterGridColumn {
  const RosterGridColumn({
    required this.dayNumber,
    this.weekday,
    this.month,
    this.year,
    this.needsDateConfirmation = false,
    this.observations = const [],
  });

  final int dayNumber;
  final int? weekday;
  final int? month;
  final int? year;
  final List<OcrTextToken> observations;

  /// True when the physical column is supported by table geometry and row
  /// content but its printed date heading was not recognized.
  final bool needsDateConfirmation;
}

class _RosterDateHeader {
  const _RosterDateHeader({required this.day, this.month, this.year});

  final int day;
  final int? month;
  final int? year;
}

// Roster columns are civil days, even when local midnights are 23 or 25
// hours apart. Never convert the source instant into a different time zone.
int _rosterDayDistance(DateTime start, DateTime end) =>
    DateTime.utc(end.year, end.month, end.day)
        .difference(DateTime.utc(start.year, start.month, start.day))
        .inDays;

({int span, Map<int, CivilDate> missing}) rosterDateCoverage(
  List<DateTime> dates,
) {
  if (dates.isEmpty) return (span: 0, missing: const <int, CivilDate>{});
  final ordered = [...dates]..sort();
  final span = _rosterDayDistance(ordered.first, ordered.last) + 1;
  final first = CivilDate.fromDateTime(ordered.first);
  final covered = dates.map(CivilDate.fromDateTime).toSet();
  final missing = <int, CivilDate>{};
  for (var offset = 0; offset < span; offset++) {
    final day = first.addDays(offset);
    if (!covered.contains(day)) missing[offset] = day;
  }
  return (span: span, missing: missing);
}

class _RosterDateRange {
  const _RosterDateRange({required this.start, required this.end});

  final DateTime start;
  final DateTime end;
}

class _RosterHeaderToken {
  const _RosterHeaderToken(this.token, this.header);

  final OcrTextToken token;
  final _RosterDateHeader header;
}

class _PhysicalRosterHeader {
  const _PhysicalRosterHeader({
    required this.header,
    required this.centerX,
    this.token,
    this.needsDateConfirmation = false,
  });

  final _RosterDateHeader header;
  final double centerX;
  final OcrTextToken? token;
  final bool needsDateConfirmation;
}

class _PhysicalHeaderRecovery {
  const _PhysicalHeaderRecovery(this.headers, this.recoveredGapIndexes);

  final List<_PhysicalRosterHeader> headers;
  final Set<int> recoveredGapIndexes;
}

class _CellTextResolution {
  const _CellTextResolution({
    required this.text,
    required this.hasConflict,
    this.alternatives = const [],
  });

  final String text;
  final bool hasConflict;
  final List<RosterReadingAlternative> alternatives;
}

class RosterGridCell {
  const RosterGridCell({
    required this.text,
    required this.isAmbiguous,
    this.hasEmbeddedStaffLabel = false,
    this.hasMultipleCodeText = false,
    this.hasUncertainColumn = false,
    this.observations = const [],
    this.alternatives = const [],
    this.confirmedReading,
    this.peerReviewKey,
    this.visualFills = const [],
    this.visualMeaning,
    this.requiresVisualReview = false,
  });

  final String text;
  final bool isAmbiguous;
  final bool hasEmbeddedStaffLabel;
  final bool hasMultipleCodeText;
  final bool hasUncertainColumn;
  final List<OcrTextToken> observations;
  final List<RosterReadingAlternative> alternatives;
  final String? confirmedReading;
  final String? peerReviewKey;
  final List<OcrVisualRegion> visualFills;
  final String? visualMeaning;
  final bool requiresVisualReview;

  RosterGridCell withPeerReview(String? key) => RosterGridCell(
    text: text,
    isAmbiguous: isAmbiguous,
    hasEmbeddedStaffLabel: hasEmbeddedStaffLabel,
    hasMultipleCodeText: hasMultipleCodeText,
    hasUncertainColumn: hasUncertainColumn,
    observations: observations,
    alternatives: alternatives,
    visualFills: visualFills,
    visualMeaning: visualMeaning,
    requiresVisualReview: requiresVisualReview,
    confirmedReading: confirmedReading,
    peerReviewKey: key,
  );

  String? get resolvedReading {
    if (hasEmbeddedStaffLabel || hasUncertainColumn || requiresVisualReview) {
      return null;
    }
    if (confirmedReading != null && confirmedReading!.trim().isNotEmpty) {
      return confirmedReading!.trim();
    }
    if (isAmbiguous || hasMultipleCodeText || alternatives.length > 1) {
      return null;
    }
    return text.trim().isEmpty ? null : text.trim();
  }
}

bool isRosterStaffIdentifier(String value) =>
    value.isNotEmpty &&
    value.length <= 128 &&
    !const {'-', '--', 'N/A', 'NULL', 'UNKNOWN'}.contains(value.toUpperCase());

bool isScannedStaffIdentifier(String value) =>
    isRosterStaffIdentifier(value) &&
    RegExp(r'^[\p{L}\p{N}][\p{L}\p{N}._/-]*$', unicode: true).hasMatch(value);

// Competing readings occupy one physical position. Adjacent pieces of an
// identifier must never be offered separately as complete employee IDs.
bool hasSingleStaffIdPosition(
  List<OcrTextToken> observations,
  List<String> readings,
) {
  final tokens = observations.where((token) => readings.contains(token.text.trim()));
  if (tokens.isEmpty) return false;
  final first = tokens.first;
  return tokens.every((t) =>
      t.page == first.page &&
      t.left <= first.centerX && first.centerX <= t.right &&
      t.top <= first.centerY && first.centerY <= t.bottom);
}

class RosterGridRow {
  const RosterGridRow({
    required this.label,
    required this.cells,
    this.rowId = '',
    this.staffId,
    this.staffIdReadings = const [],
    this.markers = const [],
    this.labelNeedsReview = false,
    this.nameObservations = const [],
    this.nameConflicts = const [],
    this.nameEvidenceRevision = '',
    this.detectedLabel,
    this.confirmedName,
    this.confirmedNameEvidenceRevision,
  });

  /// Stable physical-row identity. This is derived from page/table geometry,
  /// never from a recognized or user-corrected name.
  final String rowId;

  /// Literal identifier from an explicit staff column. Scope this
  /// to the employer. Never infer it from a name, row number or OCR geometry.
  final String? staffId;

  /// Unresolved literal readings. Never use these alternatives as match keys.
  final List<String> staffIdReadings;
  final String label;
  final List<RosterGridCell> cells;
  final List<String> markers;
  final bool labelNeedsReview;
  final List<OcrTextToken> nameObservations;
  final List<RosterNameConflictGroup> nameConflicts;
  final String nameEvidenceRevision;
  final String? detectedLabel;
  final String? confirmedName;
  final String? confirmedNameEvidenceRevision;

  RosterGridRow withCells(List<RosterGridCell> next) => RosterGridRow(
    label: label,
    cells: List.unmodifiable(next),
    rowId: rowId,
    staffId: staffId,
    staffIdReadings: staffIdReadings,
    markers: markers,
    labelNeedsReview: labelNeedsReview,
    nameObservations: nameObservations,
    nameConflicts: nameConflicts,
    nameEvidenceRevision: nameEvidenceRevision,
    detectedLabel: detectedLabel,
    confirmedName: confirmedName,
    confirmedNameEvidenceRevision: confirmedNameEvidenceRevision,
  );

  bool get hasCurrentNameConfirmation =>
      confirmedName != null &&
      confirmedName!.trim().isNotEmpty &&
      confirmedNameEvidenceRevision != null &&
      confirmedNameEvidenceRevision == nameEvidenceRevision;
}

class RosterNameConflictGroup {
  const RosterNameConflictGroup({required this.alternatives});

  final List<RosterReadingAlternative> alternatives;

  Map<String, Object?> toJson() => {
    'alternatives': alternatives.map((value) => value.toJson()).toList(),
  };

  static RosterNameConflictGroup? fromJson(Object? value) {
    if (value is! Map || value['alternatives'] is! List) return null;
    final alternatives = (value['alternatives'] as List)
        .map(RosterReadingAlternative.fromJson)
        .whereType<RosterReadingAlternative>()
        .toList(growable: false);
    return alternatives.length < 2
        ? null
        : RosterNameConflictGroup(alternatives: alternatives);
  }
}

String rosterNameEvidenceRevision(Iterable<OcrTextToken> observations) {
  final canonical =
      observations
          .map(
            (token) => <String, Object?>{
              'text': token.text.trim(),
              'page': token.page,
              'left': token.left,
              'top': token.top,
              'right': token.right,
              'bottom': token.bottom,
              'source': token.source.name,
              'observationId': token.observationId,
              'pass': token.recognitionPassId,
              'corroboration': token.corroboratingObservations
                  .map((observation) => observation.toJson())
                  .toList(),
              'hasUndecodableCorroboration':
                  token.hasUndecodableCorroboratingEvidence,
            },
          )
          .toList()
        ..sort((a, b) => jsonEncode(a).compareTo(jsonEncode(b)));
  return sha256.convert(utf8.encode(jsonEncode(canonical))).toString();
}

class RosterAssociationReview {
  const RosterAssociationReview(this.links, this.unresolved, [
    this._observedKeys = const {},
    this._observedCodes = const {},
  ]);

  final Map<String,Set<String>> _observedCodes;

  /// Positive evidence of a different duty only. An absent or unreadable
  /// entry never removes anyone. Preserve personal decisions for review.
  bool supersedes(RosterAssociation prior) {
    final codes = _observedCodes[prior.personKey];
    return prior.personKey.isNotEmpty &&
        prior.decision == CrewDecision.unreviewed &&
        codes != null && codes.length == 1 &&
        codes.single != prior.code.trim().toUpperCase();
  }

  // Transient lookup for explicitly identified peers with resolved shifts.
  // A changed assignment can drop out of links entirely. Absence alone,
  // an ambiguous code or a similar name must never imply removal.
  final Map<int, List<String Function(String)>> _observedKeys;

  int changedPeerAssignments(List<RosterAssociation> saved) {
    if (_observedKeys.isEmpty || saved.isEmpty) return 0;
    final current = {for (final link in links) link.workerKey};
    final expected = <(int, String), Set<String>>{};
    for (final prior in saved) {
      if (current.contains(prior.workerKey)) continue;
      final keys = expected.putIfAbsent((prior.dayOffset, prior.code), () => {});
      keys.add(prior.workerKey);
    }
    var conflicts = 0;
    for (final group in expected.entries) {
      final (offset, code) = group.key;
      for (final keyFor in _observedKeys[offset] ?? const <String Function(String)>[]) {
        if (group.value.remove(keyFor(code))) conflicts++;
        if (group.value.isEmpty) break;
      }
    }
    return conflicts;
  }

  final List<RosterAssociation> links;
  final int unresolved;
  // The plain-name list is a compatibility projection. Preserve separate
  // identities in links, including people who happen to share a display name.
  List<String> directNames(String code) => List.unmodifiable({
    for (final link in links)
      if (link.isDirectFor(code)) link.name.toLowerCase(): link.name,
  }.values);

  List<String> get names => List.unmodifiable(
    {for (final link in links) link.name.toLowerCase(): link.name}.values,
  );
}

class RosterGridCandidate {
  const RosterGridCandidate({
    required this.page,
    required this.headerTop,
    required this.columns,
    required this.rows,
    this.headerText = '',
    this.isManualRecovery = false,
    this.unmatchedTextRows = const [],
  });

  final int page;
  final double headerTop;
  final List<RosterGridColumn> columns;
  final List<RosterGridRow> rows;
  final String headerText;
  final bool isManualRecovery;

  /// Non-schedule lines found beside the detected table. Keep them visible
  /// for review without offering them as employee rows.
  final List<String> unmatchedTextRows;
}

/// A review option only. Geometry or conflicting OCR can still be wrong.
String? rosterPdfCodeForReview(RosterGridCell cell) {
  if (cell.hasEmbeddedStaffLabel) return null;
  final printed = cell.observations
      .where((token) => token.source == RecognitionSource.pdfText)
      .map((token) => token.text.trim())
      .toSet();
  if (printed.length != 1) return null;
  final code = printed.single;
  return RegExp(r'^[A-Z0-9][A-Z0-9_-]{0,9}$').hasMatch(code) ? code : null;
}

/// Offer a manual correction only. Never reinterpret an observed assignment
/// or manufacture a second recognition result for the evidence record.
bool suggestRosterDayOff(
  RosterGridCandidate table,
  RosterGridCell cell, {
  required bool hasDoubleXDefinition,
}) {
  if (hasDoubleXDefinition ||
      cell.hasEmbeddedStaffLabel ||
      cell.hasUncertainColumn ||
      cell.requiresVisualReview ||
      cell.visualMeaning != null ||
      cell.observations.isEmpty) {
    return false;
  }
  var mixedOcr = false;
  var literalX = false;
  for (final token in cell.observations) {
    if (token.hasUndecodableCorroboratingEvidence) return false;
    for (final reading in [
      RecognitionObservationEvidence.fromToken(token),
      ...token.corroboratingObservations,
    ]) {
      final value = reading.text.trim();
      if (value.toUpperCase() == 'X') {
        literalX = true;
      } else if (reading.isOcr && (value == 'xX' || value == 'Xx')) {
        mixedOcr = true;
      } else {
        return false;
      }
    }
  }
  if (!mixedOcr) return false;
  if (literalX) return cell.alternatives.isNotEmpty || cell.text.length == 2;
  if (cell.isAmbiguous || cell.hasMultipleCodeText) return false;
  return table.rows.any((row) => row.cells.any(
    (other) => other.resolvedReading?.toUpperCase() == 'X' ||
        (!other.hasUncertainColumn &&
            !other.requiresVisualReview &&
            other.alternatives.any((a) => a.text.trim().toUpperCase() == 'X')),
  ));
}

class RosterGridDetection {
  const RosterGridDetection(
    this.candidates, {
    this.sourceMatrix = const [],
    this.sourceText = '',
    this.sourceTokens = const [],
  });

  final List<RosterGridCandidate> candidates;

  /// Full decoded table, including sections outside the detected date grid.
  /// CSV/XLSX imports can use this to run legend and supervisor extraction
  /// against the same document as the selected employee schedule.
  final List<List<String>> sourceMatrix;

  /// Tab-separated rows preserve the source columns for text-based parsers.
  final String sourceText;

  /// Matrix text laid out in row order for parsers that use OCR-style tokens.
  /// Cell positions are intentionally compacted: CSV/XLSX columns have no
  /// printed geometry, and wide source columns must not make adjacent code
  /// and time cells appear far apart.
  final List<OcrTextToken> sourceTokens;
}

/// Detects table geometry without assigning event meanings or saving data.
/// A reviewer must select the table, confirm its first date and choose a row.
class RosterGridImportParser {
  /// Upgrades saved drafts created before confident interior date recovery was
  /// auto-confirmed. Only an internal day uniquely bracketed by consecutive
  /// day numbers with populated, unambiguous cells in multiple rows qualifies.
  /// Edge dates and weakly supported columns remain flagged for review.
  RosterGridCandidate normalizeRecoveredDateReviews(
    RosterGridCandidate candidate,
  ) {
    final columns = [...candidate.columns];
    var changed = false;
    for (var index = 1; index < columns.length - 1; index++) {
      final column = columns[index];
      if (!column.needsDateConfirmation ||
          columns[index - 1].dayNumber + 1 != column.dayNumber ||
          column.dayNumber + 1 != columns[index + 1].dayNumber) {
        continue;
      }
      final knownMonths = [
        columns[index - 1].month,
        column.month,
        columns[index + 1].month,
      ].whereType<int>().toSet();
      final knownYears = [
        columns[index - 1].year,
        column.year,
        columns[index + 1].year,
      ].whereType<int>().toSet();
      if (knownMonths.length > 1 || knownYears.length > 1) continue;
      final supportedRows = candidate.rows.where((row) {
        if (index >= row.cells.length) return false;
        final cell = row.cells[index];
        return cell.text.trim().isNotEmpty && !cell.isAmbiguous;
      }).length;
      if (supportedRows < 2) continue;
      columns[index] = RosterGridColumn(
        dayNumber: column.dayNumber,
        weekday: column.weekday,
        month: column.month,
        year: column.year,
        observations: column.observations,
      );
      changed = true;
    }
    if (!changed) return candidate;
    return RosterGridCandidate(
      page: candidate.page,
      headerTop: candidate.headerTop,
      headerText: candidate.headerText,
      columns: List.unmodifiable(columns),
      rows: candidate.rows,
      isManualRecovery: candidate.isManualRecovery,
      unmatchedTextRows: candidate.unmatchedTextRows,
    );
  }

  const RosterGridImportParser({this.visualLegendMappings = const {}});

  /// Exact ARGB-to-label mappings must come from a separately confirmed
  /// document legend. Color is never interpreted by itself.
  final Map<int, String> visualLegendMappings;

  static final _visualColorWordPattern = RegExp(
    r'\b(black|white|red|green|blue|yellow|orange|purple|violet|pink|gray|grey|brown)\b',
    caseSensitive: false,
  );
  static final _visualMeaningPattern = RegExp(
    r'(?:=|\bmeans\b|\bindicates\b|\brepresents\b|\bis\s+defined\s+as\b)\s*(.+)$',
    caseSensitive: false,
  );

  static final _dayPattern = RegExp(
    r'^\s*(?:mon(?:day)?|tue(?:sday)?|wed(?:nesday)?|thu(?:rsday)?|fri(?:day)?|sat(?:urday)?|sun(?:day)?)[,./ -]+([1-9]|[12]\d|3[01])(?:st|nd|rd|th)?\s*$|^\s*([1-9]|[12]\d|3[01])(?:st|nd|rd|th)?[,./ -]+(?:mon(?:day)?|tue(?:sday)?|wed(?:nesday)?|thu(?:rsday)?|fri(?:day)?|sat(?:urday)?|sun(?:day)?)\s*$|^\s*([1-9]|[12]\d|3[01])(?:st|nd|rd|th)?\s*$',
    caseSensitive: false,
  );
  static final _isoDatePattern = RegExp(
    r'^\s*(\d{4})[-/.](\d{1,2})[-/.](\d{1,2})\s*$',
  );
  static final _weekdayInTextPattern = RegExp(
    r'\b(mon(?:day)?|tue(?:sday)?|wed(?:nesday)?|thu(?:rsday)?|fri(?:day)?|sat(?:urday)?|sun(?:day)?)\b',
    caseSensitive: false,
  );
  static final _weekdayDatePrefix = RegExp(
    '${_weekdayInTextPattern.pattern}[, ]+',
    caseSensitive: false,
  );
  static final _monthNamePattern = RegExp(
    r'jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|jun(?:e)?|jul(?:y)?|aug(?:ust)?|sep(?:tember)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?',
    caseSensitive: false,
  );
  static final _staffLetterPattern = RegExp(r'\p{L}', unicode: true);
  static final _separatorsPattern = RegExp(r'[/|,;]');
  static const _maximumVisualColorChannelDifference = 8;

  RosterGridDetection detect(List<OcrTextToken> tokens) =>
      _detect(tokens, minimumDateHeaders: 3, isManualRecovery: false);

  /// Recover the table axis independently when overlaid OCR fragmented it.
  /// Keep the full scan for staff rows, blanks, conflicts and colour evidence.
  RosterGridDetection detectPrintedAxis(
    List<OcrTextToken> printed,
    List<OcrTextToken> combined,
  ) => _detect(
    printed,
    minimumDateHeaders: 3,
    isManualRecovery: false,
    visualBody: combined,
  );

  /// Finds plausible sparse date rows for an explicit user review when normal
  /// table recognition cannot confidently align a roster.
  RosterGridDetection detectManualRecovery(List<OcrTextToken> tokens) =>
      _detect(tokens, minimumDateHeaders: 2, isManualRecovery: true);

  RosterGridDetection _detect(
    List<OcrTextToken> tokens, {
    required int minimumDateHeaders,
    required bool isManualRecovery,
    bool allowStructuredTwoDateColumns = false,
    List<OcrTextToken>? visualBody,
  }) {
    if (tokens.length > 50000) {
      throw const FormatException(
        'The roster contains too much text to review.',
      );
    }
    // Collect every page once in encounter order. A key on a later page
    // can explain an earlier table, so finish reading keys before matching.
    final byPage = <int, List<OcrTextToken>>{};
    for (final token in tokens) {
      (byPage[token.page] ??= []).add(token);
    }
    final visualByPage = <int, List<OcrTextToken>>{};
    for (final token in visualBody ?? const <OcrTextToken>[]) {
      if (token.source != RecognitionSource.pdfText) {
        (visualByPage[token.page] ??= []).add(token);
      }
    }
    final pages = <(int, List<List<OcrTextToken>>, List<OcrVisualRegion>)>[];
    final documentVisualLegendMappings = <int, String>{};
    for (final entry in byPage.entries) {
      final visualRegions = <String, OcrVisualRegion>{};
      final legendRegions = <String, OcrVisualRegion>{};
      for (final token in entry.value.followedBy(
        visualByPage[entry.key] ?? const <OcrTextToken>[],
      )) {
        for (final region in [
          ...token.visualRegions,
          for (final observation in token.corroboratingObservations)
            ...observation.visualRegions,
        ]) {
          if (region.page != entry.key) continue;
          visualRegions[region.id] = region;
          // A later low-confidence observation must not erase an earlier key.
          if (region.confidence >= .8) legendRegions[region.id] = region;
        }
      }
      final rows = _groupRows(
        entry.value.where((token) => token.text.trim().isNotEmpty),
      );
      if (legendRegions.isNotEmpty) {
        documentVisualLegendMappings.addAll(
          _extractVisualLegendMappings(rows, legendRegions.values),
        );
      }
      pages.add((
        entry.key,
        rows,
        visualRegions.values.toList(growable: false),
      ));
    }
    documentVisualLegendMappings.addAll(visualLegendMappings);
    final candidates = <RosterGridCandidate>[];
    for (final (page, rows, visualRegions) in pages) {
      for (var index = 0; index < rows.length; index++) {
        if (isManualRecovery && _looksLikeDateRangeTitle(rows[index])) {
          continue;
        }
        final context = _monthYearContext(rows, index);
        final explicitRange = _explicitDateRangeContext(rows, index, context);
        final detectedDateTokens = _dateTokens(rows[index])
          ..sort((a, b) => a.token.centerX.compareTo(b.token.centerX));
        final minimumDetectedHeaders = explicitRange != null
            ? 2
            : minimumDateHeaders;
        final dateTokens = _selectDateColumnRun(
          detectedDateTokens,
          minimumColumns: minimumDetectedHeaders,
          allowSparseTwoColumns:
              isManualRecovery ||
              explicitRange != null ||
              allowStructuredTwoDateColumns,
        );
        if (dateTokens.length < minimumDetectedHeaders) continue;
        // Some OCR engines put the range word (for example, "till") on a
        // separate nearby line. Do not offer its two endpoints as a sparse
        // schedule header; the user should correct the table instead of
        // receiving a plausible-looking but false two-day import.
        if (isManualRecovery &&
            dateTokens.length == 2 &&
            explicitRange == null &&
            _hasNearbyDateRangeWording(rows, index)) {
          continue;
        }
        final dateHeaders = dateTokens.map((entry) => entry.header).toList();
        final dateKeys = dateHeaders.map((header) {
          if (header.month == null) return 'day:${header.day}';
          return '${header.year ?? ''}-${header.month}-${header.day}';
        });
        if (dateKeys.toSet().length != dateTokens.length) continue;
        final contextStart = index > 2 ? index - 2 : 0;
        final rangeContext =
            explicitRange != null ||
            rows
                .skip(contextStart)
                .take(index - contextStart)
                .any(_looksLikeDateRangeTitle);
        final followingRows = rows.skip(index + 1).toList(growable: false);
        final recovery = _recoverPhysicalHeaders(dateTokens, followingRows);
        if (isManualRecovery &&
            explicitRange != null &&
            dateTokens.length == 2 &&
            _rosterDayDistance(explicitRange.start, explicitRange.end) > 1) {
          // Two endpoints in a printed period title are not enough to offer a
          // sparse two-column schedule during manual recovery.
          continue;
        }
        final physicalHeaders = explicitRange == null
            ? recovery.headers
            : _recoverExplicitRangeColumns(
                    dateTokens,
                    explicitRange,
                    followingRows,
                  ) ??
                  recovery.headers;
        if (explicitRange != null &&
            physicalHeaders.length < minimumDateHeaders) {
          continue;
        }
        final columns = <RosterGridColumn>[];
        final centers = <double>[];
        final uncertainPhysicalGapIndexes = <int>{};
        for (final gapIndex in _missingHeaderGapIndexes(
          dateTokens,
        ).difference(recovery.recoveredGapIndexes)) {
          final rightHeaderToken = dateTokens[gapIndex + 1].token;
          final physicalBoundary = physicalHeaders.indexWhere(
            (header) => identical(header.token, rightHeaderToken),
          );
          if (physicalBoundary > 0) {
            uncertainPhysicalGapIndexes.add(physicalBoundary - 1);
          }
        }
        var inheritedMonth = explicitRange?.start.month ?? context?.month;
        var inheritedYear = explicitRange?.start.year ?? context?.year;
        int? previousDay;
        for (
          var dateIndex = 0;
          dateIndex < physicalHeaders.length;
          dateIndex++
        ) {
          final physical = physicalHeaders[dateIndex];
          final token = physical.token;
          final header = physical.header;
          final day = header.day;
          int? month;
          int? year;
          if (header.month != null) {
            month = header.month;
            year = header.year ?? context?.year;
            inheritedMonth = month;
            inheritedYear = year ?? inheritedYear;
            previousDay = day;
          } else if (rangeContext &&
              inheritedMonth != null &&
              inheritedYear != null) {
            if (previousDay != null && day < previousDay) {
              final nextMonth = inheritedMonth == 12 ? 1 : inheritedMonth + 1;
              inheritedYear = inheritedMonth == 12
                  ? inheritedYear + 1
                  : inheritedYear;
              inheritedMonth = nextMonth;
            }
            final validDate = DateTime(inheritedYear, inheritedMonth, day);
            if (validDate.year == inheritedYear &&
                validDate.month == inheritedMonth &&
                validDate.day == day) {
              month = inheritedMonth;
              year = inheritedYear;
            }
            previousDay = day;
          } else {
            month = dateIndex == 0 ? context?.month : null;
            year = dateIndex == 0 ? context?.year : null;
            previousDay = day;
          }
          if (centers.isNotEmpty &&
              (physical.centerX - centers.last).abs() < .01) {
            continue;
          }
          final neighboringGaps = <double>[
            if (dateIndex > 0)
              (physical.centerX - physicalHeaders[dateIndex - 1].centerX).abs(),
            if (dateIndex + 1 < physicalHeaders.length)
              (physicalHeaders[dateIndex + 1].centerX - physical.centerX).abs(),
          ];
          final weekdaySearchRadius = neighboringGaps.isEmpty
              ? .02
              : (neighboringGaps.reduce((a, b) => a < b ? a : b) * .45)
                    .clamp(.005, .04)
                    .toDouble();
          final weekdayToken = token == null
              ? null
              : _nearestWeekday(
                  rows,
                  token,
                  dateRowIndex: index,
                  maxHorizontalDistance: weekdaySearchRadius,
                );
          columns.add(
            RosterGridColumn(
              dayNumber: day,
              weekday: token == null
                  ? null
                  : _weekdayFromText(token.text) ??
                        (weekdayToken == null
                            ? null
                            : _weekdayFromText(weekdayToken.text)),
              month: month,
              year: year,
              needsDateConfirmation: physical.needsDateConfirmation,
              observations: [?token, ?weekdayToken],
            ),
          );
          centers.add(physical.centerX);
        }
        if (columns.length < minimumDateHeaders ||
            !(_reasonableColumns(centers) ||
                _reasonableColumnsWithUncertainHeaders(dateTokens) ||
                ((isManualRecovery || allowStructuredTwoDateColumns) &&
                    _reasonableSparseTwoColumns(centers)))) {
          continue;
        }
        final unmatchedTextRows = <String>[];
        final scan = visualByPage[page];
        final headerBottom = rows[index].map((t) => t.centerY).reduce(math.max);
        final tableRows = _dataRows(
          scan == null ? rows : [
            ...rows.take(index + 1),
            ..._groupRows([
              ...rows.skip(index + 1).expand((line) => line),
              ...scan.where((t) => t.centerY > headerBottom),
            ]),
          ],
          index,
          centers,
          visualRegions: visualRegions,
          visualLegendMappings: documentVisualLegendMappings,
          uncertainGapIndexes: uncertainPhysicalGapIndexes,
          unmatchedTextRows: unmatchedTextRows,
        );
        if (tableRows.isEmpty) continue;
        candidates.add(
          RosterGridCandidate(
            page: page,
            headerTop:
                rows[index]
                    .map((token) => token.centerY)
                    .reduce((a, b) => a + b) /
                rows[index].length,
            columns: List.unmodifiable(columns),
            rows: List.unmodifiable(tableRows),
            headerText: rows[index].map((token) => token.text).join(' · '),
            isManualRecovery: isManualRecovery || visualBody != null,
            unmatchedTextRows: List.unmodifiable(unmatchedTextRows),
          ),
        );
      }
    }
    return RosterGridDetection(List.unmodifiable(_deduplicate(candidates)));
  }

  Map<int, String> _extractVisualLegendMappings(
    List<List<OcrTextToken>> rows,
    Iterable<OcrVisualRegion> regions,
  ) {
    final mappings = <int, String>{};
    for (final row in rows) {
      final text = row.map((token) => token.text.trim()).join(' ');
      final normalized = text.replaceAll(RegExp(r'[-–—]+'), ' ');
      final colorMatch = _visualColorWordPattern.firstMatch(normalized);
      final meaningMatch = _visualMeaningPattern.firstMatch(text);
      if (colorMatch == null || meaningMatch == null) continue;
      final color = colorMatch.group(1)!.toLowerCase();
      final meaning = meaningMatch
          .group(1)!
          .replaceFirst(RegExp(r'^[\s=:–—−-]+'), '')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      if (meaning.isEmpty) continue;
      final top = row.map((token) => token.top).reduce(math.min);
      final bottom = row.map((token) => token.bottom).reduce(math.max);
      final rowHeight = bottom - top;
      if (rowHeight <= 0) continue;
      final swatches = regions.where((region) {
        final overlap =
            math.min(bottom, region.bottom) - math.max(top, region.top);
        return overlap > 0 &&
            overlap >= rowHeight * .35 &&
            _argbMatchesNamedColor(region.argb, color);
      });
      for (final swatch in swatches) {
        mappings[swatch.argb] = meaning;
      }
    }
    return mappings;
  }

  bool _argbMatchesNamedColor(int argb, String name) {
    final red = (argb >> 16) & 0xFF;
    final green = (argb >> 8) & 0xFF;
    final blue = argb & 0xFF;
    return switch (name) {
      'black' => red <= 48 && green <= 48 && blue <= 48,
      'white' => red >= 224 && green >= 224 && blue >= 224,
      'red' => red >= 160 && green <= 112 && blue <= 112,
      'green' => green >= 112 && green > red * 1.2 && green > blue * 1.12,
      'blue' => blue >= 112 && blue > red * 1.2 && blue > green * 1.12,
      'yellow' => red >= 160 && green >= 160 && blue <= 128,
      'orange' => red >= 160 && green >= 72 && green < 200 && blue <= 112,
      'purple' || 'violet' => red >= 72 && blue >= 96 && blue > green * 1.12,
      'pink' => red >= 168 && blue >= 128 && green < 176,
      'gray' || 'grey' =>
        red >= 48 &&
            red <= 224 &&
            (red - green).abs() <= 20 &&
            (green - blue).abs() <= 20,
      'brown' => red >= 80 && red > green * 1.2 && green > blue * 1.15,
      _ => false,
    };
  }

  String? _visualMeaningForFill(int argb, Map<int, String> mappings) {
    final exact = mappings[argb]?.trim();
    if (exact != null && exact.isNotEmpty) return exact;

    final red = (argb >> 16) & 0xFF;
    final green = (argb >> 8) & 0xFF;
    final blue = argb & 0xFF;
    final nearbyMeanings = mappings.entries
        .where((entry) {
          final candidate = entry.key;
          return (((candidate >> 16) & 0xFF) - red).abs() <=
                  _maximumVisualColorChannelDifference &&
              (((candidate >> 8) & 0xFF) - green).abs() <=
                  _maximumVisualColorChannelDifference &&
              ((candidate & 0xFF) - blue).abs() <=
                  _maximumVisualColorChannelDifference;
        })
        .map((entry) => entry.value.trim())
        .where((meaning) => meaning.isNotEmpty)
        .toSet();
    return nearbyMeanings.length == 1 ? nearbyMeanings.single : null;
  }

  bool _looksLikeDateRangeTitle(List<OcrTextToken> row) {
    final text = row
        .map((token) => token.text)
        .join(' ')
        .toLowerCase()
        .replaceAll('1', 'i')
        .replaceAll('|', 'i');
    return RegExp(r'\b(?:till?|through|until|to)\b').hasMatch(text);
  }

  bool _hasNearbyDateRangeWording(List<List<OcrTextToken>> rows, int rowIndex) {
    final first = (rowIndex - 1).clamp(0, rows.length);
    final afterLast = (rowIndex + 2).clamp(0, rows.length);
    return rows
        .skip(first)
        .take(afterLast - first)
        .any(_looksLikeDateRangeTitle);
  }

  /// Selects a coherent run of date columns when unrelated numeric text (for
  /// example a legend beside a roster) shares the same OCR line. If two
  /// similarly sized runs are present, leave the row ambiguous instead of
  /// guessing which is the schedule.
  List<_RosterHeaderToken> _selectDateColumnRun(
    List<_RosterHeaderToken> dateTokens, {
    required int minimumColumns,
    required bool allowSparseTwoColumns,
  }) {
    if (dateTokens.length < minimumColumns) return const [];
    final centers = dateTokens.map((entry) => entry.token.centerX).toList();
    if (_reasonableColumns(centers) ||
        _reasonableColumnsWithUncertainHeaders(dateTokens) ||
        _potentiallyRecoverableDateRun(dateTokens) ||
        (allowSparseTwoColumns && _reasonableSparseTwoColumns(centers))) {
      return dateTokens;
    }

    final gaps = [
      for (var index = 1; index < centers.length; index++)
        centers[index] - centers[index - 1],
    ];
    if (gaps.isEmpty) return const [];
    final sortedGaps = [...gaps]..sort();
    final typicalGap = sortedGaps[sortedGaps.length ~/ 2];
    if (typicalGap <= 0) return const [];

    final runs = <List<_RosterHeaderToken>>[];
    var runStart = 0;
    for (var index = 0; index < gaps.length; index++) {
      if (gaps[index] <= typicalGap * 1.6) continue;
      runs.add(dateTokens.sublist(runStart, index + 1));
      runStart = index + 1;
    }
    runs.add(dateTokens.sublist(runStart));

    final plausibleRuns =
        runs
            .where((run) {
              if (run.length < minimumColumns) return false;
              final runCenters = run
                  .map((entry) => entry.token.centerX)
                  .toList();
              return _reasonableColumns(runCenters) ||
                  (allowSparseTwoColumns &&
                      _reasonableSparseTwoColumns(runCenters));
            })
            .toList(growable: false)
          ..sort((left, right) => right.length.compareTo(left.length));
    if (plausibleRuns.isEmpty) return const [];
    if (plausibleRuns.length > 1 &&
        plausibleRuns[1].length * 2 >= plausibleRuns.first.length) {
      return const [];
    }
    return plausibleRuns.first;
  }

  /// Detects a roster table whose dates run across columns and staff names
  /// run down rows. CSV/XLSX callers pass their decoded cell matrix here so
  /// the same date/code review and ambiguity rules apply as for OCR tokens.
  /// A clearly labelled date column is pivoted in memory so the shared grid
  /// parser can read date-down worksheets without changing the retained source.
  RosterGridDetection detectMatrix(List<List<String>> matrix) {
    if (matrix.isEmpty || matrix.length > 500) {
      throw const FormatException(
        'This roster table is empty or has too many rows to review.',
      );
    }
    final preservedMatrix = matrix
        .map((row) => List<String>.unmodifiable(row))
        .toList(growable: false);
    final dateDownMatrix = _transposeDateDownMatrix(preservedMatrix);
    final detectionMatrix = dateDownMatrix ?? preservedMatrix;
    final columnCount = detectionMatrix.fold<int>(
      0,
      (maximum, row) => row.length > maximum ? row.length : maximum,
    );
    if (columnCount < 3 || columnCount > 32) {
      throw const FormatException(
        'This roster table needs one staff column and between 2 and 31 date columns.',
      );
    }
    final rowCount = detectionMatrix.length;
    final tokens = <OcrTextToken>[];
    for (var rowIndex = 0; rowIndex < rowCount; rowIndex++) {
      final row = detectionMatrix[rowIndex];
      for (var columnIndex = 0; columnIndex < row.length; columnIndex++) {
        final text = row[columnIndex].trim();
        if (text.isEmpty) continue;
        tokens.add(
          OcrTextToken(
            text: text,
            left: columnIndex / columnCount,
            top: rowIndex / rowCount,
            right: (columnIndex + 1) / columnCount,
            bottom: (rowIndex + 1) / rowCount,
            source: RecognitionSource.structuredSource,
            observationId: dateDownMatrix == null
                ? 'matrix/$rowIndex/$columnIndex'
                : 'matrix/$columnIndex/$rowIndex',
            recognitionPassId: 'structured-matrix',
            geometryOrigin: RecognitionGeometryOrigin.structuredCell,
          ),
        );
      }
    }
    // Exact CSV/XLSX cell boundaries make two dated columns unambiguous. OCR
    // still requires three headers for automatic recognition.
    final detected = columnCount == 3
        ? _detect(
            tokens,
            minimumDateHeaders: 2,
            isManualRecovery: false,
            allowStructuredTwoDateColumns: true,
          )
        : detect(tokens);
    final sourceText = preservedMatrix.map((row) => row.join('\t')).join('\n');
    final sourceTokens = _matrixTextTokens(preservedMatrix);
    return RosterGridDetection(
      detected.candidates,
      sourceMatrix: List.unmodifiable(preservedMatrix),
      sourceText: sourceText,
      sourceTokens: sourceTokens,
    );
  }

  List<List<String>>? _transposeDateDownMatrix(List<List<String>> matrix) {
    if (matrix.length < 3 || matrix.length > 32 || matrix.first.length < 2) {
      return null;
    }
    final dateHeader = matrix.first.first
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z ]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (!const {
      'date',
      'dates',
      'work date',
      'shift date',
      'roster date',
      'service date',
    }.contains(dateHeader)) {
      return null;
    }

    // A date in the first column is also normal for row-based event and
    // coworker files. Their field names must never become staff identities.
    final fields = matrix.first
        .skip(1)
        .map((value) => value.trim().toLowerCase().replaceAll(' ', '_'))
        .toSet();
    if ((fields.contains('title') && fields.contains('category')) ||
        (fields.contains('start') && fields.contains('end')) ||
        (fields.any(const {'code', 'shift_code', 'roster_code'}.contains) &&
            fields.any(
              const {'coworker', 'coworkers', 'colleagues'}.contains,
            ))) {
      return null;
    }

    var activeColumnCount = 0;
    for (final row in matrix) {
      for (var columnIndex = 0; columnIndex < row.length; columnIndex++) {
        if (row[columnIndex].trim().isNotEmpty &&
            columnIndex + 1 > activeColumnCount) {
          activeColumnCount = columnIndex + 1;
        }
      }
    }
    if (activeColumnCount < 2 || activeColumnCount > 32) return null;
    final staffNames = matrix.first
        .skip(1)
        .take(activeColumnCount - 1)
        .map((name) => name.trim())
        .toList(growable: false);
    if (staffNames.any((name) => name.isEmpty)) return null;

    final dateRows = matrix.skip(1).toList(growable: false);
    final parsedDates = <_RosterDateHeader>[];
    for (final row in dateRows) {
      if (row.isEmpty || row.first.trim().isEmpty) return null;
      final date = _dateHeader(row.first.trim());
      if (date == null) return null;
      parsedDates.add(date);
    }
    if (parsedDates.length < 2) return null;

    return List<List<String>>.unmodifiable([
      List<String>.unmodifiable([
        matrix.first.first,
        for (final row in dateRows) row.first,
      ]),
      for (var staffIndex = 0; staffIndex < staffNames.length; staffIndex++)
        List<String>.unmodifiable([
          staffNames[staffIndex],
          for (final row in dateRows)
            staffIndex + 1 < row.length ? row[staffIndex + 1] : '',
        ]),
    ]);
  }

  List<OcrTextToken> _matrixTextTokens(List<List<String>> matrix) {
    final nonEmptyRows = matrix
        .map(
          (row) => row
              .map((cell) => cell.trim())
              .where((cell) => cell.isNotEmpty)
              .toList(),
        )
        .toList(growable: false);
    final maxLength = nonEmptyRows
        .map((row) => row.fold<int>(0, (sum, cell) => sum + cell.length + 1))
        .fold<int>(0, (max, length) => length > max ? length : max)
        .clamp(1, 500);
    final characterWidth = .88 / maxLength;
    final tokens = <OcrTextToken>[];
    for (var rowIndex = 0; rowIndex < nonEmptyRows.length; rowIndex++) {
      final row = nonEmptyRows[rowIndex];
      var left = .04;
      for (final text in row) {
        final width = (text.length * characterWidth).clamp(.006, .88);
        tokens.add(
          OcrTextToken(
            text: text,
            left: left,
            top: rowIndex / matrix.length,
            right: left + width,
            bottom: (rowIndex + .8) / matrix.length,
            source: RecognitionSource.structuredSource,
            observationId: 'matrix/$rowIndex/${tokens.length}',
            recognitionPassId: 'structured-matrix',
            geometryOrigin: RecognitionGeometryOrigin.structuredCell,
          ),
        );
        left += width + characterWidth;
      }
    }
    return List.unmodifiable(tokens);
  }

  /// Compare each physical row directly with the selected row. Never traverse
  /// other workers, role hierarchies, or a reference graph transitively.
  RosterAssociationReview sharedAssignmentsForCell(
    RosterGridCandidate table, {
    required int selectedRow,
    required int columnIndex,
    required String code,
    required String employer,
    required CivilDate date,
    required String zone,
    required List<WorkCodeLegend> legends,
    bool selectedCodeConfirmed = false,
    bool Function(String)? isExplicitDayOff,
    Map<int, CivilDate> mappedDates = const {},
    List<WorkCodeLegend> conflicts = const [],
    bool automatic = false,
    String rosterVersion = '',
    String? peerReviewEmployer,
  }) {
    const unavailable = RosterAssociationReview([], 1);
    final employerKey = employer.trim().toLowerCase();
    if ((!automatic && employerKey.isEmpty) ||
        zone.isEmpty ||
        selectedRow < 0 ||
        selectedRow >= table.rows.length ||
        columnIndex < 0 ||
        columnIndex >= table.columns.length ||
        columnIndex >= table.rows[selectedRow].cells.length) {
      return unavailable;
    }
    String key(String text) => text.trim().toUpperCase();
    final target = key(code);
    final selected = table.rows[selectedRow].cells[columnIndex];
    if (target.isEmpty ||
        !selectedCodeConfirmed &&
            (selected.isAmbiguous ||
                selected.requiresVisualReview ||
                key(selected.text) != target)) {
      return unavailable;
    }
    bool inScope(WorkCodeLegend d) =>
        d.employer.trim().toLowerCase() == employerKey;
    final byCode = <String, List<WorkCodeLegend>>{};
    for (final d in legends.where(inScope)) {
      (byCode[key(d.code)] ??= []).add(d);
    }
    final resolver = CivilTimeResolver();
    final resolved = <(String, CivilDate), WorkCodeLegend?>{};
    WorkCodeLegend? resolve(String code, CivilDate day) {
      if (conflicts.any(
        (d) =>
            d.matchesWorkplace(employer) &&
            key(d.code) == code &&
            d.appliesOn(day),
      )) {
        return null;
      }
      final definition = selectEffectiveWorkCodeDefinition(
        byCode[code] ?? const [],
        day,
      );
      if (definition == null ||
          definition.timeWindows.isEmpty ||
          definition.id.trim().isEmpty) {
        return null;
      }
      for (final w in definition.timeWindows) {
        if (!w.isValid ||
            resolver.resolve(day, w.startMinute, zone).status !=
                CivilTimeStatus.unique ||
            resolver
                    .resolve(day.addDays(w.endDayOffset), w.endMinute, zone)
                    .status !=
                CivilTimeStatus.unique) {
          return null;
        }
      }
      return definition;
    }

    WorkCodeLegend? lookup(String code, CivilDate day) =>
        resolved.putIfAbsent((code, day), () => resolve(code, day));
    final root = lookup(target, date);
    if (root == null) return unavailable;
    final sourceRole = automatic ? resolveRosterRole(root) : root.assignmentRole;
    final refs = {
      for (final ref in root.flightIds)
        if (key(ref).isNotEmpty) key(ref): ref.trim(),
    };
    final columns = <int, int>{columnIndex: 0};
    for (final e in mappedDates.entries) {
      if (e.key < 0 || e.key >= table.columns.length || e.key == columnIndex) {
        continue;
      }
      if (e.value == date.addDays(1)) columns[e.key] = 1;
      if (e.value == date.addDays(-1)) columns[e.key] = -1;
    }
    bool explicit(WorkCodeLegend d) =>
        d.assignmentRole?.explicitAssignments == true &&
        d.effectiveStartDate != null &&
        d.effectiveEndDate != null;
    // Preserve explicit corrections made in the peer review dialog. A
    // decision is valid only for the exact pair, date and document evidence.
    final nameCounts = <String, int>{};
    // Review mode changes which evidence is eligible, never who it identifies.
    for (final row in table.rows) {
      nameCounts.update(_peerNameKey(row.label), (n) => n + 1, ifAbsent: () => 1);
    }
    final hasNumber = RegExp(r'[0-9]');
    final results = <String, RosterAssociation>{};
    final observedKeys = <int, List<String Function(String)>>{};
    final observedCodes = <String,Set<String>>{};
    var unresolved = 0;
    for (final (i, row) in table.rows.indexed) {
      if (i == selectedRow ||
          row.staffId != null &&
              row.staffId == table.rows[selectedRow].staffId ||
          (!automatic && row.labelNeedsReview) ||
          row.rowId.isNotEmpty && row.rowId == table.rows[selectedRow].rowId) {
        continue;
      }
      final name = row.label.trim().replaceAll(RegExp(r'\s+'), ' ');
      if (name.isEmpty) continue;
      for (final slot in columns.entries) {
        final offset = slot.value;
        if (slot.key >= row.cells.length) continue;
        final cell = row.cells[slot.key];
        final reviewed = automatic &&
            offset == 0 &&
            cell.peerReviewKey != null &&
            !cell.requiresVisualReview &&
            cell.peerReviewKey == peerReviewKey(
              table, selectedRow, i, columnIndex, date, peerReviewEmployer,
            ) &&
            rosterPdfCodeForReview(selected) == target &&
            rosterPdfCodeForReview(cell) == target &&
            canReviewPrintedPeer(table, i, slot.key) &&
            nameCounts[_peerNameKey(name)] == 1;
        if (row.labelNeedsReview && !reviewed) continue;
        final otherCode = reviewed ? target : key(cell.text);
        if (otherCode.isEmpty || isRosterSeparator(otherCode)) continue;
        // A native table's shading is independent of its literal printed
        // duty. Do not interpret the color, clear review for the person's
        // own shift, or trust alternate OCR readings.
        final printedWithFill = automatic &&
            cell.requiresVisualReview &&
            !cell.hasEmbeddedStaffLabel &&
            cell.visualMeaning == null &&
            cell.visualFills.isNotEmpty &&
            cell.visualFills.every((fill) => fill.source == 'pdfVectorFill') &&
            cell.observations.length == 1 &&
            cell.observations.single.geometryOrigin ==
                RecognitionGeometryOrigin.pdfCharacterBounds &&
            cell.observations.single.corroboratingObservations.isEmpty &&
            !cell.observations.single.hasUndecodableCorroboratingEvidence &&
            cell.alternatives.length <= 1 &&
            rosterPdfCodeForReview(cell) == otherCode;
        if (!reviewed &&
            (cell.isAmbiguous ||
                (cell.requiresVisualReview && !printedWithFill) ||
                cell.hasUncertainColumn ||
                cell.hasMultipleCodeText ||
                cell.hasEmbeddedStaffLabel)) {
          if (offset == 0) unresolved++;
          continue;
        }
        final other = lookup(otherCode, date.addDays(offset));
        // Distinguish assignment identity from the worker on this date.
        // A repeated name without a staff ID cannot authorize replacement.
        final personKey = (row.staffId != null ||
            nameCounts[_peerNameKey(name)] == 1)
            ? sha256.convert(utf8.encode(jsonEncode([
                employerKey, date.toString(), offset,
                if (row.staffId != null) ...['id',row.staffId]
                else ...['name',name.toLowerCase()],
              ]))).toString() : '';
        final nonWorking = (byCode[otherCode] ?? const <WorkCodeLegend>[])
            .where((d)=>d.appliesOn(date.addDays(offset))).toList();
        if (personKey.isNotEmpty && !printedWithFill &&
            (other != null || (nonWorking.length == 1 &&
            nonTimedRosterCategory(nonWorking.single) != null &&
            !conflicts.any((d)=>key(d.code)==otherCode)))) {
          observedCodes.putIfAbsent(personKey,()=>{}).add(otherCode);
        }
        if (other == null) {
          // A clear day off cannot share this assignment. This is not
          // replacement evidence and must never remove a recorded peer.
          if (offset == 0 &&
              isExplicitDayOff?.call(otherCode) == true &&
              !cell.requiresVisualReview &&
              !cell.isAmbiguous &&
              !row.labelNeedsReview &&
              (row.staffId != null || row.staffIdReadings.isEmpty) &&
              (row.staffId == null ||
                  table.rows.where((r) => r.staffId == row.staffId).length == 1) &&
              personKey.isNotEmpty &&
              !byCode.containsKey(otherCode) &&
              !conflicts.any((d) => key(d.code) == otherCode)) {
            continue;
          }
          if (offset == 0 &&
              !(byCode[otherCode] ?? const <WorkCodeLegend>[]).any(
                (d) => d.appliesOn(date) && nonTimedRosterCategory(d) != null,
              )) {
            unresolved++;
          }
          continue;
        }
        // Row IDs describe source geometry, not global employee IDs. Names
        // are never used to connect two different rosters or operations.
        String keyFor(String assignmentCode) => sha256
            .convert(
              utf8.encode(
                jsonEncode([
                  employerKey,
                  if (row.staffId != null) ...[
                    'staff-id',
                    row.staffId,
                  ] else ...[
                    table.page,
                    row.rowId.isEmpty ? 'index-$i' : row.rowId,
                  ],
                  key(assignmentCode),
                  date.toString(),
                  offset,
                ]),
              ),
            )
            .toString();
        if (row.staffId != null) {
          observedKeys.putIfAbsent(offset, () => []).add(keyFor);
        }
        final role =
            (automatic ? resolveRosterRole(other) : other.assignmentRole) ??
            const AssignmentRole(role: OperationalRole.unknown);
        final service = automatic && rosterServiceLabel(role) != null;
        final leftType = key(sourceRole?.referenceType ?? '');
        final rightType = key(role.referenceType);
        final leftTeam = key(sourceRole?.team ?? '');
        final rightTeam = key(role.team);
        // A service's team is its function group, not a crew assignment.
        if (!service &&
            (leftType != rightType ||
                (leftTeam.isNotEmpty &&
                    rightTeam.isNotEmpty &&
                    leftTeam != rightTeam))) {
          continue;
        }
        final otherRefs = other.flightIds
            .map(key)
            .where((v) => v.isNotEmpty)
            .toSet();
        final shared = [
          for (final entry in refs.entries)
            if (leftType == rightType &&
                otherRefs.contains(entry.key) &&
                (!automatic ||
                    (leftType != 'AIRLINE' &&
                        leftType != 'CARRIER' &&
                        ((explicit(root) && explicit(other)) ||
                            hasNumber.hasMatch(entry.key)))))
              entry.value,
        ];
        final sameCode = offset == 0 && target == otherCode;
        if (shared.isEmpty && !sameCode && !service) continue;
        final overlap = _definitionsOverlap(root, other, dayOffset: offset);
        if (service && !overlap) continue;
        final confirmed =
            !service &&
            !printedWithFill &&
            shared.isNotEmpty &&
            offset == 0 &&
            explicit(root) &&
            explicit(other);
        if (!confirmed && !overlap) {
          if (offset == 0) unresolved++;
          continue;
        }
        final confidence = confirmed
            ? AssociationConfidence.confirmed
            : shared.isEmpty
            ? AssociationConfidence.unresolved
            : AssociationConfidence.probable;
        final basis = service
            ? 'Rostered service availability · crew allocation unknown'
            : confirmed
            ? 'Dated roster assignments'
            : sameCode && automatic
            ? 'Same dated roster code'
            : shared.isEmpty
            ? 'Same code only · operation unknown'
            : 'Shared legend reference and overlapping times';
        final reason = printedWithFill
            ? '$basis · shading not interpreted'
            : basis;
        final worker = keyFor(otherCode);
        results.putIfAbsent(
          worker,
          () => RosterAssociation(
            workerKey: worker,
            name: name,
            code: reviewed ? otherCode : cell.text.trim(),
            rosterVersion: rosterVersion,
            duties: other.assignmentDetails,
            personKey: personKey,
            definitionId: other.id,
            sourceDefinitionId: root.id,
            shared: List.unmodifiable(shared),
            confidence: confidence,
            reason: reason,
            role: role,
            zone: zone,
            dayOffset: offset,
            multiple: otherRefs.length > 1,
            intervals: List.unmodifiable([
              for (final w in other.timeWindows)
                EventInterval(
                  startDayOffset: 0,
                  startMinute: w.startMinute,
                  endMinute: w.endMinute,
                  endDayOffset: w.endDayOffset,
                ),
            ]),
          )..validate(),
        );
      }
    }
    return RosterAssociationReview(
      List.unmodifiable(results.values),
      unresolved,
      observedKeys,
      observedCodes,
    );
  }

  // Bind the decision to both people, date, employer and observed cells.
  // A coworker confirmation never confirms a personal schedule cell.
  // Allow a person to verify a disputed spelling and code for this date
  // together. Never clear the row's identity warning for other operations.
  bool canReviewPrintedPeer(RosterGridCandidate table, int index, int column) {
    final row = table.rows[index];
    if (!row.labelNeedsReview) return true;
    if (row.staffIdReadings.isNotEmpty || row.nameEvidenceRevision.isEmpty ||
        column < 0 || column >= row.cells.length) {
      return false;
    }
    final cell = row.cells[column];
    if (cell.hasEmbeddedStaffLabel ||
        cell.requiresVisualReview) {
      return false;
    }
    bool printed(OcrTextToken t) =>
        t.source == RecognitionSource.pdfText &&
        t.geometryOrigin == RecognitionGeometryOrigin.pdfCharacterBounds;
    final codes = cell.observations.where(printed);
    if (codes.length != 1) return false;
    final code = codes.single;
    // A scan can straddle a divider even when the PDF is aligned. Require
    // the printed date above this cell, never an inferred missing header.
    if (cell.hasUncertainColumn) {
      if (column >= table.columns.length ||
          table.columns[column].needsDateConfirmation) {
        return false;
      }
      final aligned = table.columns.indexed.where((entry) =>
          entry.$2.observations.any((t) => printed(t) &&
              t.page == code.page && t.bottom <= code.top &&
              t.centerX >= code.left && t.centerX <= code.right));
      if (aligned.length != 1 || aligned.single.$1 != column) return false;
    }
    final names = row.nameObservations.where(printed).toList();
    if (names.isEmpty ||
        names.any((t) => t.page != code.page || t.right > code.left ||
            t.bottom <= code.top || t.top >= code.bottom) ||
        _hasRepeatedNameComponent(names) || _hasAmbiguousNameReading(names)) {
      return false;
    }
    final label = _rowLabel(names);
    return label.length >= 2 && label == row.label &&
        !_isStaffColumnHeading(label) && !_isRosterReferenceSection(label);
  }

  String _peerNameKey(String label) => label.toLowerCase()
      .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ').trim();

  String peerReviewKey(
    RosterGridCandidate table,
    int owner,
    int peer,
    int column,
    CivilDate date,
    String? employer,
  ) => sha256.convert(utf8.encode(jsonEncode([
    table.page, table.headerTop, column, date.toString(), employer?.trim(),
    for (final i in [owner, peer]) [
      i, table.rows[i].staffId, table.rows[i].rowId, table.rows[i].label,
      table.rows[i].nameEvidenceRevision,
      if (table.rows[i].labelNeedsReview) 'review-printed-name',
      for (final t in table.rows[i].cells[column].observations) t.toJson(),
    ],
  ]))).toString();

  List<String> coworkersForCell(
    RosterGridCandidate table, {
    required int selectedRow,
    required int columnIndex,
    required String code,
    bool selectedCodeConfirmed = false,
    CivilDate? date,
    List<WorkCodeLegend>? legends,
    String? employer,
  }) {
    if (selectedRow < 0 ||
        selectedRow >= table.rows.length ||
        columnIndex < 0 ||
        columnIndex >= table.columns.length) {
      throw const FormatException('The selected roster cell is unavailable.');
    }
    final target = code.trim().toUpperCase();
    if (target.isEmpty) return const [];
    final selectedCell = table.rows[selectedRow].cells[columnIndex];
    if (!selectedCodeConfirmed &&
        (selectedCell.isAmbiguous ||
            selectedCell.text.trim().toUpperCase() != target)) {
      return const [];
    }
    final names = <String>[];
    final seenNames = <String>{};
    void addName(String name) {
      if (seenNames.add(name.toLowerCase())) names.add(name);
    }

    for (var index = 0; index < table.rows.length; index++) {
      if (index == selectedRow ||
          table.rows[index].staffId != null &&
              table.rows[index].staffId == table.rows[selectedRow].staffId ||
          columnIndex >= table.rows[index].cells.length) {
        continue;
      }
      final cell = table.rows[index].cells[columnIndex];
      final name = table.rows[index].label.trim().replaceAll(
        RegExp(r'\s+'),
        ' ',
      );
      if (!cell.requiresVisualReview &&
          date != null &&
          cell.peerReviewKey != null &&
          cell.peerReviewKey == peerReviewKey(
            table, selectedRow, index, columnIndex, date, employer,
          ) &&
          rosterPdfCodeForReview(selectedCell) == target &&
          rosterPdfCodeForReview(cell) == target &&
          canReviewPrintedPeer(table, index, columnIndex) &&
          name.isNotEmpty &&
          table.rows.where((row) =>
              _peerNameKey(row.label) == _peerNameKey(name)).length == 1) {
        addName(name);
        continue;
      }
      if (table.rows[index].labelNeedsReview) continue;
      final normalized = cell.text.trim().toUpperCase();
      if (cell.isAmbiguous ||
          cell.requiresVisualReview ||
          const {
            'X',
            'OFF',
            'REST',
            'DAY OFF',
            'D/O',
            'DO',
          }.contains(normalized) ||
          name.isEmpty) {
        continue;
      }
      if (normalized == target) addName(name);
    }
    return List.unmodifiable(names);
  }

  bool _definitionsOverlap(
    WorkCodeLegend left,
    WorkCodeLegend right, {
    int dayOffset = 0,
  }) {
    for (final first in left.timeWindows) {
      final firstEnd = first.endMinute + first.endDayOffset * 1440;
      for (final second in right.timeWindows) {
        final secondEnd =
            second.endMinute + (second.endDayOffset + dayOffset) * 1440;
        if (first.startMinute < secondEnd &&
            second.startMinute + dayOffset * 1440 < firstEnd) {
          return true;
        }
      }
    }
    return false;
  }

  List<DateTime> mapDates(
    RosterGridCandidate table,
    DateTime firstDate, {
    Map<int, DateTime> dateOverrides = const {},
    bool allowWeekdayMismatch = false,
  }) {
    if (dateOverrides.keys.any(
      (index) => index < 0 || index >= table.columns.length,
    )) {
      throw const FormatException(
        'A reviewed date does not match a roster date column.',
      );
    }
    final firstOverride = dateOverrides[0];
    if (table.columns.isEmpty ||
        (firstOverride == null &&
            (table.columns.first.dayNumber != firstDate.day ||
                (table.columns.first.month != null &&
                    table.columns.first.month != firstDate.month) ||
                (table.columns.first.year != null &&
                    table.columns.first.year != firstDate.year)))) {
      throw const FormatException(
        'Choose a first date that matches the first date column.',
      );
    }
    final dates = <DateTime>[];
    var year = firstDate.year;
    var month = firstDate.month;
    var previousDay = 0;
    for (var index = 0; index < table.columns.length; index++) {
      final column = table.columns[index];
      final override = dateOverrides[index];
      if (override != null) {
        final mappedDate = DateTime(
          override.year,
          override.month,
          override.day,
        );
        if (mappedDate.year != override.year ||
            mappedDate.month != override.month ||
            mappedDate.day != override.day) {
          throw const FormatException('A reviewed roster date is not valid.');
        }
        dates.add(mappedDate);
        year = mappedDate.year;
        month = mappedDate.month;
        previousDay = mappedDate.day;
        continue;
      }
      if (column.year != null) {
        year = column.year!;
      }
      if (column.month != null) {
        if (index > 0 && column.year == null && column.month! < month) {
          year++;
        }
        month = column.month!;
      } else if (index > 0 && column.dayNumber < previousDay) {
        if (previousDay - column.dayNumber < 10) {
          throw const FormatException(
            'The roster date columns are out of order or combine separate tables.',
          );
        }
        month++;
        if (month > 12) {
          month = 1;
          year++;
        }
      } else if (column.month == null &&
          index > 0 &&
          column.dayNumber == previousDay) {
        throw const FormatException('The roster repeats a date column.');
      }
      final date = DateTime(year, month, column.dayNumber);
      if (date.year != year ||
          date.month != month ||
          date.day != column.dayNumber) {
        throw const FormatException('A roster date is not valid.');
      }
      if (column.weekday != null &&
          date.weekday != column.weekday &&
          !allowWeekdayMismatch) {
        throw FormatException(
          'Printed weekdays disagree with the selected roster dates. Check the printed heading for date ${column.dayNumber} before continuing.',
        );
      }
      dates.add(date);
      previousDay = column.dayNumber;
    }
    for (var index = 1; index < dates.length; index++) {
      if (!dates[index].isAfter(dates[index - 1])) {
        throw const FormatException(
          'Reviewed roster dates must be in increasing order without duplicates.',
        );
      }
    }
    return List.unmodifiable(dates);
  }

  /// Returns zero-based roster columns whose printed weekday disagrees with
  /// the date selected in the review step. Import review may allow the user
  /// to proceed, but must keep this discrepancy visible until corrected.
  List<int> weekdayMismatchColumns(
    RosterGridCandidate table,
    List<DateTime> reviewedDates,
  ) {
    if (reviewedDates.length != table.columns.length) {
      throw ArgumentError('Reviewed date count must match roster columns.');
    }
    final mismatches = <int>[];
    for (var index = 0; index < table.columns.length; index++) {
      final weekday = table.columns[index].weekday;
      if (weekday != null && weekday != reviewedDates[index].weekday) {
        mismatches.add(index);
      }
    }
    return mismatches;
  }

  List<List<OcrTextToken>> _groupRows(Iterable<OcrTextToken> source) {
    final ordered = source.toList()
      ..sort((a, b) => a.centerY.compareTo(b.centerY));
    final heights = ordered.map((token) => token.bottom - token.top).toList()
      ..sort();
    final medianHeight = heights.isEmpty ? 0 : heights[heights.length ~/ 2];
    // Keep closely stacked title/date rows separate. PDF and OCR boxes often
    // have different glyph heights, so a 90% height tolerance can combine two
    // adjacent baselines and turn a 15-day header into a few duplicate dates.
    final rowTolerance = (medianHeight * .75).clamp(.004, .012).toDouble();
    final rows = <List<OcrTextToken>>[];
    for (final token in ordered) {
      if (rows.isEmpty ||
          (rows.last.first.centerY - token.centerY).abs() > rowTolerance) {
        rows.add([token]);
      } else {
        rows.last.add(token);
      }
    }
    for (final row in rows) {
      row.sort((a, b) => a.centerX.compareTo(b.centerX));
    }
    return rows;
  }

  List<List<OcrTextToken>> _associateShiftedCellRows(
    Iterable<List<OcrTextToken>> source,
    List<(double, double)> cells,
  ) {
    final result = <List<OcrTextToken>>[];
    for (final row in source) {
      if (result.isNotEmpty &&
          _hasCrossSourceCellReading(result.last, row, cells)) {
        result.last.addAll(row);
      } else {
        result.add(List.of(row));
      }
    }
    for (final row in result) {
      row.sort((first, second) => first.left.compareTo(second.left));
    }
    return result;
  }

  List<List<OcrTextToken>> _associateUnlabelledCellRows(
    List<List<OcrTextToken>> source,
    List<(double, double)> cells,
    double firstDateBoundary,
  ) {
    if (source.length < 2 || cells.isEmpty) return source;
    final tokenHeights =
        source
            .expand((row) => row)
            .map((token) => token.bottom - token.top)
            .where((height) => height > 0)
            .toList()
          ..sort();
    if (tokenHeights.isEmpty) return source;
    final medianHeight = tokenHeights[tokenHeights.length ~/ 2];
    final maximumDistance = (medianHeight * 2).clamp(.01, .035).toDouble();
    double centerY(List<OcrTextToken> row) =>
        row.map((token) => token.centerY).reduce((a, b) => a + b) / row.length;

    bool hasCellReading(List<OcrTextToken> row) => row.any(
      (token) =>
          token.centerX >= firstDateBoundary &&
          cells.any(
            (bounds) =>
                token.centerX >= bounds.$1 &&
                token.centerX < bounds.$2 &&
                _isCompactCellReading(token.text),
          ),
    );

    bool hasNameLabel(List<OcrTextToken> row) {
      final nameTokens = row
          .where((token) => token.centerX <= firstDateBoundary)
          .toList(growable: false);
      final label = _rowLabel(nameTokens);
      return label.isNotEmpty &&
          !_isStaffColumnHeading(label) &&
          !_isRosterReferenceSection(label);
    }

    final labelledIndexes = [
      for (var index = 0; index < source.length; index++)
        if (hasNameLabel(source[index])) index,
    ];
    if (labelledIndexes.isEmpty) return source;

    final associated = [for (final row in source) List<OcrTextToken>.of(row)];
    final removeIndexes = <int>{};
    for (var index = 0; index < source.length; index++) {
      final row = source[index];
      if (hasNameLabel(row)) continue;
      if (!hasCellReading(row)) {
        // A highlighted cell can produce a tall, punctuated OCR box on
        // a separate baseline. Keep both readings for review only when
        // the box covers a single positioned code, never a second person.
        final scan = row.where((o) => o.centerX < cells.last.$2).singleOrNull;
        if (scan == null ||
            scan.centerX < firstDateBoundary ||
            scan.geometryOrigin != RecognitionGeometryOrigin.ocrElementBounds ||
            (scan.source != RecognitionSource.fullPageOcr &&
                scan.source != RecognitionSource.regionOcr)) {
          continue;
        }
        final column = cells
            .where(
              (bounds) => scan.centerX >= bounds.$1 && scan.centerX < bounds.$2,
            )
            .singleOrNull;
        if (column == null) continue;
        final target = labelledIndexes.where((candidate) {
          return source[candidate].any(
            (code) =>
                code.source == RecognitionSource.pdfText &&
                code.geometryOrigin ==
                    RecognitionGeometryOrigin.pdfCharacterBounds &&
                code.page == scan.page &&
                code.centerX >= column.$1 &&
                code.centerX < column.$2 &&
                code.centerX >= scan.left &&
                code.centerX < scan.right &&
                code.centerY >= scan.top &&
                code.centerY < scan.bottom &&
                _isCompactCellReading(code.text),
          );
        }).singleOrNull;
        if (target != null) {
          associated[target].add(scan);
          associated[target].sort((a, b) => a.centerX.compareTo(b.centerX));
          removeIndexes.add(index);
        }
        continue;
      }
      final center = centerY(source[index]);
      final nearest =
          labelledIndexes
              .where((candidate) => candidate != index)
              .map(
                (candidate) =>
                    (candidate, (centerY(source[candidate]) - center).abs()),
              )
              .toList()
            ..sort((first, second) => first.$2.compareTo(second.$2));
      if (nearest.isEmpty || nearest.first.$2 > maximumDistance) continue;
      if (nearest.length > 1 &&
          nearest[1].$2 - nearest.first.$2 < maximumDistance * .2) {
        continue;
      }
      associated[nearest.first.$1].addAll(source[index]);
      associated[nearest.first.$1].sort(
        (a, b) => a.centerX.compareTo(b.centerX),
      );
      removeIndexes.add(index);
    }
    return [
      for (var index = 0; index < associated.length; index++)
        if (!removeIndexes.contains(index)) associated[index],
    ];
  }

  bool _hasCrossSourceCellReading(
    List<OcrTextToken> firstRow,
    List<OcrTextToken> secondRow,
    List<(double, double)> cells,
  ) {
    // A tall scan can overlap two different employees and make their names
    // appear related. Separate, positioned PDF names with their own cells
    // outrank that overlap. Keep each scan on its row for conflict review.
    OcrTextToken? printedAnchor(List<OcrTextToken> row) {
      final printed = row.where(
        (token) =>
            token.source == RecognitionSource.pdfText &&
            token.geometryOrigin ==
                RecognitionGeometryOrigin.pdfCharacterBounds,
      );
      final name = printed
          .where((token) => token.centerX < cells.first.$1)
          .firstOrNull;
      if (name == null) return null;
      final hasCell = printed.any(
        (token) =>
            token.centerX >= cells.first.$1 &&
            token.centerX < cells.last.$2 &&
            token.top < name.bottom &&
            token.bottom > name.top &&
            _isCompactCellReading(token.text),
      );
      return hasCell ? name : null;
    }

    final a = printedAnchor(firstRow);
    final b = printedAnchor(secondRow);
    if (a != null && b != null && (a.bottom <= b.top || b.bottom <= a.top)) {
      return false;
    }
    if (!_hasOverlappingNameEvidence(firstRow, secondRow, cells.first.$1)) {
      return false;
    }
    for (final bounds in cells) {
      final firstReadings = firstRow.where(
        (token) =>
            token.centerX >= bounds.$1 &&
            token.centerX < bounds.$2 &&
            _isCompactCellReading(token.text),
      );
      final secondReadings = secondRow.where(
        (token) =>
            token.centerX >= bounds.$1 &&
            token.centerX < bounds.$2 &&
            _isCompactCellReading(token.text),
      );
      for (final first in firstReadings) {
        for (final second in secondReadings) {
          if (first.page != second.page ||
              first.source == RecognitionSource.unknown ||
              second.source == RecognitionSource.unknown ||
              first.source == second.source ||
              first.text.trim().toUpperCase() ==
                  second.text.trim().toUpperCase()) {
            continue;
          }
          final verticalOverlap =
              math.min(first.bottom, second.bottom) -
              math.max(first.top, second.top);
          final firstHeight = first.bottom - first.top;
          final secondHeight = second.bottom - second.top;
          final shorterHeight = math.min(firstHeight, secondHeight);
          final tallerHeight = math.max(firstHeight, secondHeight);
          if (verticalOverlap > 0 &&
              shorterHeight > 0 &&
              tallerHeight <= shorterHeight * 2) {
            return true;
          }
        }
      }
    }
    return false;
  }

  bool _hasOverlappingNameEvidence(
    List<OcrTextToken> firstRow,
    List<OcrTextToken> secondRow,
    double firstCellLeft,
  ) {
    final firstNames = _nameEvidencePhrases(firstRow, firstCellLeft);
    final secondNames = _nameEvidencePhrases(secondRow, firstCellLeft);
    for (final firstEvidence in firstNames) {
      final firstWords = _normalizedNameWords(firstEvidence.$1);
      if (firstWords.isEmpty) continue;
      for (final secondEvidence in secondNames) {
        if (firstEvidence.$2 != secondEvidence.$2) continue;
        final secondWords = _normalizedNameWords(secondEvidence.$1);
        if (firstWords.length == secondWords.length &&
            firstWords.containsAll(secondWords)) {
          // Duplicate names can identify two real staff rows. Matching words
          // alone cannot establish which physical row owns a displaced cell.
          continue;
        }
        final sharedCharacters = firstWords
            .where(secondWords.contains)
            .fold<int>(0, (total, word) => total + word.length);
        final shorterNameLength = math.min(
          firstWords.fold<int>(0, (total, word) => total + word.length),
          secondWords.fold<int>(0, (total, word) => total + word.length),
        );
        if (sharedCharacters < shorterNameLength * .8) continue;
        final horizontalOverlap =
            math.min(firstEvidence.$5, secondEvidence.$5) -
            math.max(firstEvidence.$3, secondEvidence.$3);
        final verticalOverlap =
            math.min(firstEvidence.$6, secondEvidence.$6) -
            math.max(firstEvidence.$4, secondEvidence.$4);
        if (horizontalOverlap > 0 && verticalOverlap > 0) return true;
      }
    }
    return false;
  }

  List<(String, int, double, double, double, double)> _nameEvidencePhrases(
    List<OcrTextToken> row,
    double firstCellLeft,
  ) {
    final tokens = row
        .where((token) => token.centerX < firstCellLeft)
        .toList(growable: false);
    final phrases = <(String, int, double, double, double, double)>[
      for (final token in tokens)
        (
          token.text,
          token.page,
          token.left,
          token.top,
          token.right,
          token.bottom,
        ),
    ];
    final byPage = <int, List<OcrTextToken>>{};
    for (final token in tokens) {
      byPage.putIfAbsent(token.page, () => []).add(token);
    }
    for (final pageTokens in byPage.values) {
      pageTokens.sort((first, second) => first.left.compareTo(second.left));
      final phrase = <OcrTextToken>[];
      for (final token in pageTokens) {
        if (phrase.isNotEmpty) {
          final previous = phrase.last;
          final verticalOverlap =
              math.min(previous.bottom, token.bottom) -
              math.max(previous.top, token.top);
          final gap = token.left - previous.right;
          final lineHeight = math.max(
            previous.bottom - previous.top,
            token.bottom - token.top,
          );
          if (verticalOverlap <= 0 || gap < 0 || gap > lineHeight * .8) {
            if (phrase.length > 1) {
              phrases.add(_namePhrase(phrase));
            }
            phrase
              ..clear()
              ..add(token);
            continue;
          }
        }
        phrase.add(token);
      }
      if (phrase.length > 1) {
        phrases.add(_namePhrase(phrase));
      }
    }
    return phrases;
  }

  (String, int, double, double, double, double) _namePhrase(
    List<OcrTextToken> tokens,
  ) => (
    tokens.map((value) => value.text).join(' '),
    tokens.first.page,
    tokens.map((value) => value.left).reduce(math.min),
    tokens.map((value) => value.top).reduce(math.min),
    tokens.map((value) => value.right).reduce(math.max),
    tokens.map((value) => value.bottom).reduce(math.max),
  );

  Set<String> _normalizedNameWords(String text) => {
    for (final word in text.split(RegExp(r'\s+')))
      word.toLowerCase().replaceAll(
        RegExp(r'[^\p{L}\p{N}]', unicode: true),
        '',
      ),
  }..removeWhere((word) => word.isEmpty);

  bool _isCompactCellReading(String text) =>
      RegExp(r'^[\p{L}\p{N}]{1,8}$', unicode: true).hasMatch(text.trim());

  // Exact coordinates here come from decoded cells, not OCR. A lone
  // numeric column, a name suffix or an unlabelled row number is insufficient.
  double? _staffIdColumn(List<OcrTextToken> header, double boundary) {
    final headings = <String, List<double>>{};
    for (final token in header) {
      if (token.geometryOrigin != RecognitionGeometryOrigin.structuredCell ||
          token.centerX > boundary) {
        continue;
      }
      final key = token.text.trim().toLowerCase().replaceAll(
        RegExp(r'[ _-]+'),
        ' ',
      );
      headings.putIfAbsent(key, () => []).add(token.centerX);
    }
    if (!headings.keys.any(
      const {
        'name',
        'employee',
        'employee name',
        'staff',
        'staff name',
        'worker',
        'worker name',
        'person name',
      }.contains,
    )) {
      return null;
    }
    final ids = [
      for (final entry in headings.entries)
        if (RegExp(r'^(employee|staff|worker|person) (id|number|no\.?)$')
            .hasMatch(entry.key))
          ...entry.value,
    ];
    return ids.length == 1 ? ids.single : null;
  }

  // Only isolate a positioned ID column when the entire non-date header
  // consists of two distinct, explicitly named fields.
  ({double left, double right})? _positionedIdBand(
    List<OcrTextToken> header,
    double boundary,
  ) {
    final words = header.where((t) => t.centerX <= boundary).toList()
      ..sort((a, b) => a.left.compareTo(b.left));
    if (words.any(
      (t) =>
          t.hasUncertainOcrEvidence ||
          !_preciseIdBounds(RecognitionObservationEvidence.fromToken(t)) ||
          t.corroboratingObservations.any(
            (other) =>
                other.text.trim().toLowerCase() != t.text.trim().toLowerCase(),
          ),
    )) {
      return null;
    }
    final id = RegExp(r'^(employee|staff|worker|person) (id|number|no\.?)$');
    final name = RegExp(r'^((employee|staff|worker|person) )?name$');
    String label(Iterable<OcrTextToken> tokens) => tokens
        .map((t) => t.text.trim().toLowerCase())
        .join(' ')
        .replaceAll(RegExp(r'\s+'), ' ');
    for (var i = 1; i < words.length; i++) {
      final end = words[i - 1].right;
      final start = words[i].left;
      if (end >= start) continue;
      final split = (end + start) / 2;
      final first = label(words.take(i)), second = label(words.skip(i));
      if (id.hasMatch(first) && name.hasMatch(second)) {
        return (left: 0.0, right: split);
      }
      if (name.hasMatch(first) && id.hasMatch(second)) {
        return (left: split, right: boundary);
      }
    }
    return null;
  }

  bool _preciseIdBounds(RecognitionObservationEvidence e) =>
      e.left < e.right &&
      e.top < e.bottom &&
      (e.isOcr &&
              e.geometryOrigin == RecognitionGeometryOrigin.ocrElementBounds ||
          e.source == RecognitionSource.pdfText &&
              const {
                RecognitionGeometryOrigin.pdfCharacterBounds,
                RecognitionGeometryOrigin.pdfWordBounds,
              }.contains(e.geometryOrigin));

  bool _corroboratedId(
    Iterable<OcrTextToken> values,
    ({double left, double right}) band,
  ) {
    final token = values.first;
    if (values.any((t) => t.hasUncertainOcrEvidence) ||
        !isScannedStaffIdentifier(token.text.trim())) {
      return false;
    }
    final sources = <RecognitionSource>{};
    for (final e in [
      for (final value in values) ...[
        RecognitionObservationEvidence.fromToken(value),
        ...value.corroboratingObservations,
      ],
    ]) {
      if (!_preciseIdBounds(e) ||
          e.text.trim() != token.text.trim() ||
          e.page != token.page ||
          e.left < band.left ||
          e.right > band.right ||
          e.left > token.centerX ||
          e.right < token.centerX ||
          e.top > token.centerY ||
          e.bottom < token.centerY) {
        return false;
      }
      sources.add(e.source);
    }
    return sources.length >= 2;
  }

  // Establish the printed baselines before bringing visual evidence back.
  // An OCR box must never determine the baseline of the next employee.
  // Return null for scans, sparse headers or pages with no positioned grid.
  List<List<OcrTextToken>>? _printedStaffBands(
    Iterable<List<OcrTextToken>> body,
    double nameEnd,
    double gridEnd,
    Set<OcrTextToken> spanning,
  ) {
    final printed = <OcrTextToken>[];
    final visual = <OcrTextToken>[];
    for (final row in body) {
      for (final t in row) {
        if (t.source == RecognitionSource.pdfText &&
            t.geometryOrigin == RecognitionGeometryOrigin.pdfCharacterBounds) {
          printed.add(t);
        } else {
          visual.add(t);
        }
      }
    }
    if (printed.isEmpty || visual.isEmpty) return null;
    final lines = _groupRows(printed);
    final anchors = <({double y, double top, double bottom, List<OcrTextToken> line})>[];
    for (final line in lines) {
      final names = line.where((t) => t.centerX <= nameEnd);
      final codes = line.where((t) => t.centerX > nameEnd &&
          t.centerX < gridEnd && _isCompactCellReading(t.text));
      if (names.isEmpty || codes.length < 2) continue;
      final ys = codes.map((t) => t.centerY).toList()..sort();
      final y = ys[ys.length ~/ 2];
      // Names and codes can use different fonts and vertical alignment.
      // Require actual glyph overlap within this printed baseline, without
      // assuming that the centre of one font lies inside the other.
      final top = codes.map((t) => t.top).reduce(math.min);
      final bottom = codes.map((t) => t.bottom).reduce(math.max);
      final aligned = names.where((t) => t.top < bottom && t.bottom > top);
      if (aligned.isEmpty) continue;
      anchors.add((
        y: y,
        top: math.min(top, aligned.map((t) => t.top).reduce(math.min)),
        bottom: math.max(bottom, aligned.map((t) => t.bottom).reduce(math.max)),
        line: line,
      ));
    }
    if (anchors.length < 2) return null;
    final remaining = <OcrTextToken>[];
    for (final token in visual) {
      var low = 0;
      var high = anchors.length;
      while (low < high) {
        final mid = (low + high) ~/ 2;
        if (anchors[mid].y < token.centerY) {
          low = mid + 1;
        } else {
          high = mid;
        }
      }
      if (low > 0 && (low == anchors.length ||
          token.centerY - anchors[low - 1].y < anchors[low].y - token.centerY)) {
        low--;
      }
      final band = anchors[low];
      final spansAnother = (low > 0 && token.top <= anchors[low - 1].y) ||
          (low + 1 < anchors.length && token.bottom >= anchors[low + 1].y);
      // A tall OCR box may centre just beyond the printed glyphs but still
      // enclose exactly one printed baseline. Keep it on that row, without
      // treating ambiguous readings or multi-row boxes as confirmation.
      final coversOne = !spansAnother &&
          token.geometryOrigin == RecognitionGeometryOrigin.ocrElementBounds &&
          token.top < band.y && token.bottom > band.y;
      if (!coversOne && (token.bottom <= band.top || token.top >= band.bottom ||
          token.centerY < band.top || token.centerY > band.bottom)) {
        remaining.add(token);
        continue;
      }
      if (spansAnother) spanning.add(token);
      band.line.add(token);
    }
    // Retain OCR-only rows and uncaptioned sections for the normal review
    // path. No empty date cell is filled by walking a list of codes.
    lines.addAll(_groupRows(remaining));
    for (final line in lines) {
      line.sort((a, b) => a.centerX.compareTo(b.centerX));
    }
    lines.sort((a, b) => a.first.centerY.compareTo(b.first.centerY));
    return lines;
  }

  List<RosterGridRow> _dataRows(
    List<List<OcrTextToken>> rows,
    int headerIndex,
    List<double> centers, {
    List<OcrVisualRegion> visualRegions = const [],
    required Map<int, String> visualLegendMappings,
    Set<int> uncertainGapIndexes = const <int>{},
    List<String>? unmatchedTextRows,
  }) {
    final firstGap = centers[1] - centers[0];
    final lastGap = centers.last - centers[centers.length - 2];
    final firstDateBoundary =
        centers.first - (firstGap > .25 ? .25 : firstGap) / 2;
    final cells = List.generate(centers.length, (index) {
      final gapBefore = index == 0
          ? firstGap
          : centers[index] - centers[index - 1];
      final gapAfter = index == centers.length - 1
          ? lastGap
          : centers[index + 1] - centers[index];
      final left = centers[index] - (gapBefore > .25 ? .25 : gapBefore) / 2;
      final right = centers[index] + (gapAfter > .25 ? .25 : gapAfter) / 2;
      return (left, right);
    });
    final result = <RosterGridRow>[];
    final detectedUnmatchedTextRows = <String>[];
    // A side legend has an independent baseline. Its first time can pull
    // one half of a name into the previous line. Only regroup the staff
    // table when a separate legend heading is beyond the last date.
    final sideHeading = normalizedRosterSectionHeading(
      rows[headerIndex].where((token) => token.centerX > cells.last.$2),
    );
    final body = rows.skip(headerIndex + 1);
    final staffRows = isRosterLegendStrip(sideHeading)
        ? _groupRows(
            body
                .expand((row) => row)
                .where((token) => token.centerX <= cells.last.$2),
          )
        : body;
    final spanning = <OcrTextToken>{};
    final bands = _printedStaffBands(
      staffRows, firstDateBoundary, cells.last.$2, spanning,
    );
    final physicalRows = _associateUnlabelledCellRows(
      _associateShiftedCellRows(bands ?? staffRows, cells),
      cells,
      firstDateBoundary,
    );
    final staffColumn = _staffIdColumn(rows[headerIndex], firstDateBoundary);
    final band = staffColumn == null
        ? _positionedIdBand(rows[headerIndex], firstDateBoundary)
        : null;
    bool isIdToken(OcrTextToken t) => band == null
        ? t.centerX == staffColumn
        : t.centerX >= band.left && t.centerX <= band.right;
    String? identifier(List<OcrTextToken> row) {
      if (staffColumn == null && band == null) return null;
      final values = row.where(isIdToken);
      if (values.isEmpty ||
          (band == null ? values.length != 1 : !_corroboratedId(values, band))) {
        return null;
      }
      final value = values.first.text.trim();
      return isRosterStaffIdentifier(value) ? value : null;
    }

    // A full-width section heading can occupy the first (ID) column.
    // Detect that boundary before stripping the ID from a person's label.
    final employeeRows = staffColumn == null && band == null
        ? physicalRows
        : physicalRows
              .takeWhile((row) {
                final heading = _rowLabel(
                  row.where((token) => token.centerX <= firstDateBoundary),
                );
                return !_isRosterReferenceSection(heading);
              })
              .toList(growable: false);

    final labelsById = <String, String>{};
    final conflicts = <String>{};
    if (staffColumn != null || band != null) {
      for (final row in employeeRows) {
        final id = identifier(row);
        if (id == null) continue;
        final name = _rowLabel(
          row.where((t) => t.centerX <= firstDateBoundary && !isIdToken(t)),
        );
        if (_isRosterReferenceSection(name)) break;
        if (name.isEmpty || _isStaffColumnHeading(name)) continue;
        final key = name.toLowerCase();
        if (labelsById.putIfAbsent(id, () => key) != key) conflicts.add(id);
      }
    }
    for (final row in employeeRows) {
      final id = identifier(row);
      final identityConflict =
          conflicts.contains(id) || band != null && id == null;
      final nameTokens = row
          .where(
            (token) => token.centerX <= firstDateBoundary && !isIdToken(token),
          )
          .toList(growable: false);
      final readings = _nameReadings(nameTokens);
      final label = _rowLabel(readings);
      final markers = _rowMarkers(nameTokens);
      if (_isRosterReferenceSection(label)) break;
      if (_isStaffColumnHeading(label)) continue;
      final looksLikeHeaderLabel =
          label.length < 2 || _hasRepeatedNameComponent(readings);
      // A vertical grid rule outside the printed name is not a letter.
      // Preserve it in the evidence and never suppress overlapping readings.
      final printedNames = nameTokens.where((t) =>
          t.source == RecognitionSource.pdfText &&
          t.geometryOrigin == RecognitionGeometryOrigin.pdfCharacterBounds);
      final hasLowConfidenceOcrName = nameTokens.any((token) {
        if (!token.hasUncertainOcrEvidence) return false;
        return token.text.trim() != '|' ||
            token.geometryOrigin != RecognitionGeometryOrigin.ocrElementBounds ||
            token.hasUndecodableCorroboratingEvidence ||
            token.corroboratingObservations.isNotEmpty ||
            printedNames.isEmpty ||
            !printedNames.every((t) => t.page == token.page &&
                t.right < token.left && t.top < token.bottom &&
                token.top < t.bottom);
      });
      final labelNeedsReview =
          looksLikeHeaderLabel ||
          hasLowConfidenceOcrName || nameTokens.any(spanning.contains) ||
          _hasAmbiguousNameReading(readings);
      // ML Kit groups a whole horizontal line together. A name-like token
      // inside date columns can be a second side-by-side staff row, so keep
      // every code on that line unresolved instead of assigning it to the
      // first label.
      final embeddedLabel = _hasEmbeddedStaffLabel(
        row,
        firstDateBoundary,
        cells.last.$2,
      );
      final rowTop = row.map((token) => token.top).reduce(math.min);
      final rowBottom = row.map((token) => token.bottom).reduce(math.max);
      // Disjoint rows cannot pass the exact cell-area test below.
      final rowFills = visualRegions.isEmpty
          ? visualRegions
          : visualRegions
                .where((fill) => fill.top < rowBottom && fill.bottom > rowTop)
                .toList(growable: false);
      final rowCells = <RosterGridCell>[];
      var populated = false;
      for (final bounds in cells) {
        final observations = row
            .where(
              (token) =>
                  token.centerX >= bounds.$1 && token.centerX < bounds.$2,
            )
            .toList(growable: false);
        final readings = _cellReadings(observations, bounds);
        final resolution = _resolveCellObservations(readings);
        final text = resolution.text;
        populated |= text.isNotEmpty;
        final hasMultipleCodeText =
            resolution.hasConflict || _separatorsPattern.hasMatch(text);
        final hasUncertainColumn =
            observations.any(spanning.contains) ||
            uncertainGapIndexes.contains(rowCells.length) ||
            uncertainGapIndexes.contains(rowCells.length - 1) ||
            readings.any(
              // A decoded spreadsheet/CSV cell has an exact physical column.
              // The inferred OCR bounds can be narrower than that cell when
              // only two date columns exist; that does not make it ambiguous.
              (token) =>
                  token.geometryOrigin !=
                      RecognitionGeometryOrigin.structuredCell &&
                  (token.left < bounds.$1 || token.right > bounds.$2),
            );
        final cellVisualFills = rowFills
            .where((region) {
              final overlapWidth =
                  math.min(bounds.$2, region.right) -
                  math.max(bounds.$1, region.left);
              final overlapHeight =
                  math.min(rowBottom, region.bottom) -
                  math.max(rowTop, region.top);
              return overlapWidth > 0 &&
                  overlapHeight > 0 &&
                  overlapWidth * overlapHeight >=
                      (bounds.$2 - bounds.$1) * (rowBottom - rowTop) * .12;
            })
            .toList(growable: false);
        final mappedMeanings = cellVisualFills
            .where((fill) => fill.confidence >= .8)
            .map(
              (fill) => _visualMeaningForFill(fill.argb, visualLegendMappings),
            )
            .whereType<String>()
            .map((meaning) => meaning.trim())
            .where((meaning) => meaning.isNotEmpty)
            .toSet();
        final hasUnmappedFill = cellVisualFills.any(
          (fill) =>
              fill.confidence < .8 ||
              _visualMeaningForFill(fill.argb, visualLegendMappings) == null,
        );
        rowCells.add(
          RosterGridCell(
            text: text,
            isAmbiguous:
                embeddedLabel || hasMultipleCodeText || hasUncertainColumn,
            hasEmbeddedStaffLabel: embeddedLabel,
            hasMultipleCodeText: hasMultipleCodeText,
            hasUncertainColumn: hasUncertainColumn,
            observations: List.unmodifiable(observations),
            alternatives: resolution.alternatives,
            visualFills: List.unmodifiable(cellVisualFills),
            visualMeaning: !hasUnmappedFill && mappedMeanings.length == 1
                ? mappedMeanings.single
                : null,
            requiresVisualReview:
                cellVisualFills.isNotEmpty &&
                (hasUnmappedFill || mappedMeanings.length != 1),
          ),
        );
      }
      final hasNamedBlankScheduleRow =
          label.trim().length >= 2 && !looksLikeHeaderLabel;
      final narrative = _isNarrativeNonScheduleRow(label, rowCells);
      final printedLabel = narrative || labelNeedsReview
          ? _printedStaffLabel(nameTokens, rowCells, cells)
          : null;
      if (narrative && printedLabel == null) {
        final line = [
          // Narrative text is not a staff name. Do not strip roster markers
          // from the middle of a structured note (for example, "is").
          if (nameTokens.length == 1 &&
              nameTokens.single.geometryOrigin ==
                  RecognitionGeometryOrigin.structuredCell)
            nameTokens.single.text.trim()
          else
            label,
          for (final cell in rowCells)
            if (cell.text.trim().isNotEmpty) cell.text.trim(),
        ].where((part) => part.isNotEmpty).join(' ');
        if (line.isNotEmpty) detectedUnmatchedTextRows.add(line);
        continue;
      }
      if (populated || hasNamedBlankScheduleRow) {
        final weekdayCells = rowCells
            .where((cell) => _isWeekdayHeaderCell(cell.text))
            .length;
        if (looksLikeHeaderLabel && weekdayCells * 2 >= rowCells.length) {
          continue;
        }
        final unclearRowNumber =
            result.where((candidate) => candidate.labelNeedsReview).length + 1;
        final immutableNameObservations = List<OcrTextToken>.unmodifiable(
          band == null ? nameTokens : [...nameTokens, ...row.where(isIdToken)],
        );
        final nameConflicts = _nameConflictGroups(readings);
        result.add(
          RosterGridRow(
            label: label.length < 2
                ? 'Unclear staff row $unclearRowNumber'
                : printedLabel ?? label,
            rowId: _physicalRowId(row),
            staffId: identityConflict ? null : id,
            staffIdReadings: identityConflict
                ? List<String>.unmodifiable({
                    for (final t in row.where(isIdToken)) ...[
                      t.text.trim(),
                      for (final other in t.corroboratingObservations)
                        other.text.trim(),
                    ],
                  })
                : const [],
            cells: List.unmodifiable(rowCells),
            markers: List.unmodifiable(markers),
            labelNeedsReview:
                identityConflict || labelNeedsReview || printedLabel != null,
            nameObservations: immutableNameObservations,
            nameConflicts: nameConflicts,
            nameEvidenceRevision: rosterNameEvidenceRevision(
              immutableNameObservations,
            ),
            detectedLabel: printedLabel ?? label,
          ),
        );
      }
    }
    unmatchedTextRows?.addAll(detectedUnmatchedTextRows);
    return result;
  }

  // A merged scan can make short codes look like sentences. Only recover
  // the searchable label when every column has independent PDF character
  // bounds on this baseline. The original observations, conflicting readings
  // and colour flags remain in the review model. Never auto-confirm a name.
  String? _printedStaffLabel(
    List<OcrTextToken> names,
    List<RosterGridCell> row,
    List<(double, double)> bounds,
  ) {
    bool printed(OcrTextToken token) =>
        token.source == RecognitionSource.pdfText &&
        token.geometryOrigin == RecognitionGeometryOrigin.pdfCharacterBounds;
    if (row.length < 5) return null;
    final original = names.where(printed).toList();
    if (original.isEmpty ||
        (original.length == names.length &&
            !row.any((cell) => cell.observations.any((t) => !printed(t))))) {
      return null;
    }
    final label = _rowLabel(original);
    if (label.length < 2 ||
        _isRosterReferenceSection(label) ||
        _isStaffColumnHeading(label) ||
        _hasRepeatedNameComponent(original) ||
        _hasAmbiguousNameReading(original)) {
      return null;
    }
    final baseline = original.first;
    bool sameLine(OcrTextToken token) =>
        token.top < baseline.bottom && token.bottom > baseline.top;
    if (!original.every(sameLine)) return null;
    for (final (i, cell) in row.indexed) {
      // A nearby unlabelled line may have been associated for review.
      // It cannot supply missing evidence for this printed name.
      final codes = cell.observations.where(printed).where(sameLine);
      if (codes.length != 1) return null;
      final code = codes.single;
      if (code.left < bounds[i].$1 ||
          code.right > bounds[i].$2 ||
          !_isCompactCellReading(code.text) ||
          _isWeekdayHeaderCell(code.text)) {
        return null;
      }
    }
    return label;
  }

  bool _isNarrativeNonScheduleRow(String label, List<RosterGridCell> cells) {
    final labelWords = label.trim().split(RegExp(r'\s+'));
    if (labelWords.length < 3) return false;
    final populated = cells
        .map((cell) => cell.text.trim())
        .where((value) => value.isNotEmpty)
        .toList(growable: false);
    // A footer sentence can sit entirely inside the name column. Retain it
    // as unmatched source text instead of offering it as a staff identity.
    // Named blank staff rows are still kept for review.
    if (populated.length < 2 &&
        labelWords.length >= 5 &&
        RegExp(r'[.!?;:]').hasMatch(label) &&
        RegExp(
          r'\b(?:only|should|must|note|notes|legend|definition|defines|contains|shown|applies)\b',
          caseSensitive: false,
        ).hasMatch(label)) {
      return true;
    }
    if (populated.length < 2) return false;
    final proseCells = populated.where((value) => value.contains(' '));
    final nonScheduleCells = populated
        .where((value) => !_looksLikeScheduleAssignment(value))
        .length;
    final sectionWords = labelWords
        .map((word) => word.toLowerCase().replaceAll(RegExp(r'[^a-z]'), ''))
        .toSet();
    final describesDocumentStructure = sectionWords.intersection(const {
      'staff',
      'employee',
      'employees',
      'rows',
      'columns',
      'roster',
      'schedule',
      'table',
      'entries',
    }).isNotEmpty;
    final sparseCaption =
        describesDocumentStructure &&
        nonScheduleCells > 0 &&
        populated.length <= math.max(4, (cells.length * .55).ceil());
    return sparseCaption ||
        (proseCells.length >= 2 &&
            nonScheduleCells >= 1 &&
            (populated.any((value) => RegExp(r'[.!?;]').hasMatch(value)) ||
                labelWords.length >= 4));
  }

  bool _looksLikeScheduleAssignment(String value) {
    final normalized = value.trim().toLowerCase().replaceAll(
      RegExp(r'\s+'),
      ' ',
    );
    if (_isCompactCellReading(normalized)) return true;
    if (RegExp(r'\b\d{1,2}[:.]\d{2}\b').hasMatch(normalized)) return true;
    if (const {
      'off',
      'day off',
      'rest day',
      'sick leave',
      'annual leave',
      'training',
      'public holiday',
      'bank holiday',
      'holiday',
    }.contains(normalized)) {
      return true;
    }
    final separatedValues = normalized.split(RegExp(r'[/|,;]'));
    return separatedValues.length > 1 &&
        separatedValues.every((part) => _isCompactCellReading(part.trim()));
  }

  String _physicalRowId(List<OcrTextToken> tokens) {
    if (tokens.isEmpty) return '';
    final page = tokens.first.page;
    final top = tokens
        .map((token) => token.top)
        .reduce((a, b) => a < b ? a : b);
    final bottom = tokens
        .map((token) => token.bottom)
        .reduce((a, b) => a > b ? a : b);
    final left = tokens
        .map((token) => token.left)
        .reduce((a, b) => a < b ? a : b);
    final right = tokens
        .map((token) => token.right)
        .reduce((a, b) => a > b ? a : b);
    String q(double value) => (value * 100000).round().toString();
    final key = '$page:${q(top)}:${q(bottom)}:${q(left)}:${q(right)}';
    return 'row-${sha256.convert(utf8.encode(key)).toString().substring(0, 24)}';
  }

  // OCR can return a single full-name box over several printed words.
  // Compare like units before checking for contradictory spellings. The
  // original tokens still drive confidence, provenance and review expiry.
  List<OcrTextToken> _nameReadings(List<OcrTextToken> tokens) {
    final printed = tokens.where((t) =>
        t.source == RecognitionSource.pdfText &&
        t.geometryOrigin == RecognitionGeometryOrigin.pdfCharacterBounds)
        .toList();
    if (printed.length < 2 || printed.length == tokens.length) return tokens;
    final phrase = printed.map((t) => t.text.trim()).join(' ');
    return tokens.where((t) =>
        (t.source != RecognitionSource.fullPageOcr &&
            t.source != RecognitionSource.regionOcr) ||
        t.geometryOrigin != RecognitionGeometryOrigin.ocrElementBounds ||
        t.text.trim().replaceAll(RegExp(r'\s+'), ' ') != phrase ||
        !printed.every((word) =>
            t.page == word.page && _samePrintedWordRegion(word, t)))
        .toList(growable: false);
  }

  List<RosterNameConflictGroup> _nameConflictGroups(List<OcrTextToken> tokens) {
    final readings = <(String, OcrTextToken)>[];
    for (final token in tokens) {
      final reading = token.text.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (reading.isNotEmpty) readings.add((reading, token));
    }
    final groups = <RosterNameConflictGroup>[];
    final used = <int>{};
    for (var i = 0; i < readings.length; i++) {
      if (used.contains(i)) continue;
      final members = <int>[i];
      for (var j = i + 1; j < readings.length; j++) {
        if (used.contains(j) ||
            readings[i].$1.toLowerCase() == readings[j].$1.toLowerCase() ||
            !_samePrintedWordRegion(readings[i].$2, readings[j].$2)) {
          continue;
        }
        // Avoid transitive over-grouping: every alternative must describe
        // the same physical printed word region as every other alternative.
        if (members.every(
          (member) =>
              _samePrintedWordRegion(readings[member].$2, readings[j].$2),
        )) {
          members.add(j);
        }
      }
      if (members.length < 2) continue;
      used.addAll(members);
      final alternatives = members
          .map((index) => readings[index])
          .map(
            (entry) => RosterReadingAlternative(
              text: entry.$1,
              observationIds: entry.$2.observationId == null
                  ? const []
                  : [entry.$2.observationId!],
            ),
          )
          .toList(growable: false);
      groups.add(RosterNameConflictGroup(alternatives: alternatives));
    }
    return List.unmodifiable(groups);
  }

  // Only suppress table furniture when two independent sources agree
  // inside this column. Keep every observation on the cell for review.
  List<OcrTextToken> _cellReadings(
    List<OcrTextToken> observations,
    (double, double) bounds,
  ) {
    if (observations.length < 2) return observations;
    final printed = observations.where((t) =>
        t.source == RecognitionSource.pdfText &&
        t.geometryOrigin == RecognitionGeometryOrigin.pdfCharacterBounds);
    if (printed.length != 1) return observations;
    final code = printed.single;
    bool contained(OcrTextToken t) => t.left >= bounds.$1 && t.right <= bounds.$2;
    if (!contained(code) || !_isCompactCellReading(code.text)) return observations;
    bool scan(OcrTextToken t) =>
        (t.source == RecognitionSource.fullPageOcr ||
            t.source == RecognitionSource.regionOcr) &&
        t.geometryOrigin == RecognitionGeometryOrigin.ocrElementBounds;
    // The PDF merge nests an exact visual match under the printed token.
    // A phrase match, loose punctuation or a displaced box is not proof of
    // this particular code. Never discard the original observations.
    if (code.hasUndecodableCorroboratingEvidence) return observations;
    final expected = code.text.trim().toUpperCase();
    var matched = false;
    for (final other in code.corroboratingObservations) {
      if (!other.isOcr ||
          other.geometryOrigin != RecognitionGeometryOrigin.ocrElementBounds ||
          other.text.trim().toUpperCase() != expected ||
          other.page != code.page ||
          other.left < bounds.$1 ||
          other.right > bounds.$2 ||
          other.left > code.centerX ||
          other.right < code.centerX ||
          other.top > code.centerY ||
          other.bottom < code.centerY) {
        return observations;
      }
      matched = true;
    }
    for (final t in observations) {
      if (identical(t, code)) continue;
      if (!scan(t)) return observations;
      final value = t.text.trim();
      if (value == '|' ||
          (t.source == RecognitionSource.regionOcr &&
              t.left < bounds.$1 && t.right > bounds.$2 &&
              value.contains('=') &&
              (value.contains(' ') ||
                  t.right - t.left >= 3 * (bounds.$2 - bounds.$1)))) {
        continue;
      }
      if (!contained(t) ||
          !_overlappingObservationBounds(code, t) ||
          value.toUpperCase() != expected) {
        return observations;
      }
      matched = true;
    }
    return matched ? [code] : observations;
  }

  _CellTextResolution _resolveCellObservations(
    List<OcrTextToken> observations,
  ) {
    final ordered =
        observations
            .where((token) => token.text.trim().isNotEmpty)
            .toList(growable: false)
          ..sort((a, b) => a.centerX.compareTo(b.centerX));
    final accepted = <OcrTextToken>[];
    final conflictingTokens = <OcrTextToken>[];
    var hasConflict = false;

    for (final token in ordered) {
      final normalized = token.text
          .trim()
          .replaceAll(RegExp(r'\s+'), ' ')
          .toLowerCase();
      var duplicate = false;
      for (final previous in accepted) {
        if (!_overlappingObservationBounds(previous, token)) continue;
        final previousText = previous.text
            .trim()
            .replaceAll(RegExp(r'\s+'), ' ')
            .toLowerCase();
        if (previousText == normalized) {
          duplicate = true;
          break;
        }
        hasConflict = true;
        conflictingTokens
          ..add(previous)
          ..add(token);
      }
      if (!duplicate) accepted.add(token);
    }

    final text = accepted
        .map((token) => token.text.trim())
        .where((value) => value.isNotEmpty)
        .join(hasConflict ? ' / ' : ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final alternativesByText = <String, RosterReadingAlternative>{};
    for (final token in conflictingTokens) {
      final value = token.text.trim();
      final key = value.toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
      final previous = alternativesByText[key];
      final ids = {
        ...?previous?.observationIds,
        if (token.observationId != null) token.observationId!,
      };
      alternativesByText[key] = RosterReadingAlternative(
        text: previous?.text ?? value,
        observationIds: List.unmodifiable(ids),
      );
    }
    return _CellTextResolution(
      text: text,
      hasConflict: hasConflict,
      alternatives: List.unmodifiable(alternativesByText.values),
    );
  }

  bool _overlappingObservationBounds(OcrTextToken first, OcrTextToken second) {
    if (first.page != second.page) return false;
    final horizontalOverlap =
        (first.right < second.right ? first.right : second.right) -
        (first.left > second.left ? first.left : second.left);
    final verticalOverlap =
        (first.bottom < second.bottom ? first.bottom : second.bottom) -
        (first.top > second.top ? first.top : second.top);
    final intersection =
        (horizontalOverlap > 0 ? horizontalOverlap : 0) *
        (verticalOverlap > 0 ? verticalOverlap : 0);
    final firstArea =
        (first.right - first.left).abs() * (first.bottom - first.top).abs();
    final secondArea =
        (second.right - second.left).abs() * (second.bottom - second.top).abs();
    final smallerArea = firstArea < secondArea ? firstArea : secondArea;
    // The Android PDF/OCR merge keeps different readings when at least 15% of
    // the smaller token overlaps. Use the same evidence threshold here: the
    // PDF and raster boxes can be shifted by font metrics, but still describe
    // one printed code in this already-resolved physical cell.
    return smallerArea > 0 && intersection / smallerArea >= .15;
  }

  bool _isRosterReferenceSection(String label) => const {
    'shift legend',
    'shift legends',
    'shift definitions',
    'code definitions',
    'code legend',
    'code legends',
    'shift codes',
    'permanent supervisor',
    'permanent supervisors',
    'acting supervisor',
    'acting supervisors',
    'supervisor',
    'supervisors',
    'supervisor list',
    'coworkers',
    'co-workers',
    'staff',
    'staff list',
    'employees',
    'employee list',
  }.contains(label.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' '));

  bool _isStaffColumnHeading(String label) => const {
    'employee',
    'employee name',
    'employee names',
    'employee no',
    'employee number',
    'name',
    'name of employee',
    'staff name',
    'staff names',
    'staff no',
    'staff number',
    'worker name',
  }.contains(label.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' '));

  bool _isWeekdayHeaderCell(String value) => const {
    'mon',
    'monday',
    'tue',
    'tues',
    'tuesday',
    'wed',
    'wednesday',
    'thu',
    'thur',
    'thurs',
    'thursday',
    'fri',
    'friday',
    'sat',
    'saturday',
    'sun',
    'sunday',
  }.contains(value.trim().toLowerCase());

  String _rowLabel(Iterable<OcrTextToken> source) {
    final words = <(String, OcrTextToken)>[];
    for (final token in source) {
      final rawWords = token.text.split(RegExp(r'\s+'));
      for (final rawWord in rawWords) {
        final word = rawWord
            .replaceAll(RegExp(r'^[!$|]+|[!$|]+$'), '')
            .replaceAll(RegExp(r'[*†‡]+$'), '')
            .trim();
        if (word.isEmpty ||
            (!_staffLetterPattern.hasMatch(word) &&
                !RegExp(r'^\d{2,}$').hasMatch(word))) {
          continue;
        }
        if (_looksLikeRosterMarker((word, token))) continue;
        final normalized = word.toLowerCase();
        var repeatedCopyIndex = -1;
        for (var index = 0; index < words.length; index++) {
          final existing = words[index];
          // Words split from one OCR line share the line's full bounding box,
          // so its geometry cannot establish that two name parts are copies.
          // Preserve every word from that token, even when spellings are close.
          if (identical(existing.$2, token)) continue;
          final sameText = existing.$1.toLowerCase() == normalized;
          final previous = existing.$2;
          final overlapWidth =
              (previous.right < token.right ? previous.right : token.right) -
              (previous.left > token.left ? previous.left : token.left);
          final overlapHeight =
              (previous.bottom < token.bottom
                  ? previous.bottom
                  : token.bottom) -
              (previous.top > token.top ? previous.top : token.top);
          final intersection =
              (overlapWidth > 0 ? overlapWidth : 0) *
              (overlapHeight > 0 ? overlapHeight : 0);
          final previousArea =
              (previous.right - previous.left) *
              (previous.bottom - previous.top);
          final tokenArea =
              (token.right - token.left) * (token.bottom - token.top);
          final smallerArea = previousArea < tokenArea
              ? previousArea
              : tokenArea;
          final overlappingExactCopy =
              sameText && smallerArea > 0 && intersection / smallerArea >= .1;
          if (overlappingExactCopy) {
            repeatedCopyIndex = index;
            break;
          }
        }
        if (repeatedCopyIndex < 0) {
          words.add((word, token));
        }
      }
    }
    // Only exact overlapping observations corroborate one another enough to
    // deduplicate. Conflicting spellings remain visible as alternatives;
    // nearby, similar words are never silently deleted as OCR fragments.
    final label = StringBuffer();
    for (var index = 0; index < words.length; index++) {
      if (index > 0) {
        final previous = words[index - 1];
        final current = words[index];
        label.write(
          previous.$1.toLowerCase() != current.$1.toLowerCase() &&
                  !identical(previous.$2, current.$2) &&
                  _samePrintedWordRegion(previous.$2, current.$2)
              ? ' / '
              : ' ',
        );
      }
      label.write(words[index].$1);
    }
    return label.toString();
  }

  bool _samePrintedWordRegion(OcrTextToken first, OcrTextToken second) {
    final overlapWidth =
        (first.right < second.right ? first.right : second.right) -
        (first.left > second.left ? first.left : second.left);
    final overlapHeight =
        (first.bottom < second.bottom ? first.bottom : second.bottom) -
        (first.top > second.top ? first.top : second.top);
    final intersection =
        (overlapWidth > 0 ? overlapWidth : 0) *
        (overlapHeight > 0 ? overlapHeight : 0);
    final firstArea = (first.right - first.left) * (first.bottom - first.top);
    final secondArea =
        (second.right - second.left) * (second.bottom - second.top);
    final smallerArea = firstArea < secondArea ? firstArea : secondArea;
    final maxHeight = (first.bottom - first.top) > (second.bottom - second.top)
        ? first.bottom - first.top
        : second.bottom - second.top;
    final maxWidth = (first.right - first.left) > (second.right - second.left)
        ? first.right - first.left
        : second.right - second.left;
    return smallerArea > 0 &&
        intersection / smallerArea >= .82 &&
        (first.centerY - second.centerY).abs() <= maxHeight * .25 &&
        (first.centerX - second.centerX).abs() <= maxWidth * .5;
  }

  bool _hasAmbiguousNameReading(List<OcrTextToken> source) {
    // One full-name box per source. Do not compare the PDF's last name
    // to the OCR's first name when both observed exactly the same phrase.
    bool samePrintedPhrase(OcrTextToken a, OcrTextToken b) {
      final pdf = a.source == RecognitionSource.pdfText ? a : b;
      final scan = identical(pdf, a) ? b : a;
      if (pdf.source != RecognitionSource.pdfText ||
          pdf.geometryOrigin != RecognitionGeometryOrigin.pdfCharacterBounds ||
          (scan.source != RecognitionSource.fullPageOcr &&
              scan.source != RecognitionSource.regionOcr) ||
          scan.geometryOrigin != RecognitionGeometryOrigin.ocrElementBounds ||
          pdf.page != scan.page ||
          pdf.text.trim() != scan.text.trim()) {
        return false;
      }
      final width = math.min(pdf.right, scan.right) - math.max(pdf.left, scan.left);
      final height = math.min(pdf.bottom, scan.bottom) - math.max(pdf.top, scan.top);
      return width > 0 && height > 0 &&
          width >= .8 * math.max(pdf.right - pdf.left, scan.right - scan.left) &&
          height >= .8 * math.max(pdf.bottom - pdf.top, scan.bottom - scan.top);
    }

    final words = <(String, OcrTextToken)>[];
    for (final token in source) {
      for (final rawWord in token.text.split(RegExp(r'\s+'))) {
        final word = rawWord
            .replaceAll(RegExp(r'^[!$|]+|[!$|]+$'), '')
            .replaceAll(RegExp(r'[*†‡]+$'), '')
            .trim();
        if (word.isEmpty || _looksLikeRosterMarker((word, token))) continue;
        for (final previous in words) {
          if (identical(previous.$2, token) ||
              previous.$1.toLowerCase() == word.toLowerCase() ||
              samePrintedPhrase(previous.$2, token)) {
            continue;
          }
          final verticallyAligned =
              (previous.$2.centerY - token.centerY).abs() <= .015;
          final horizontalGap = previous.$2.right <= token.left
              ? token.left - previous.$2.right
              : token.right <= previous.$2.left
              ? previous.$2.left - token.right
              : 0.0;
          if (_samePrintedWordRegion(previous.$2, token) ||
              (verticallyAligned &&
                  horizontalGap <= .005 &&
                  (_isShortOcrFragment(previous.$1, word) ||
                      _isRepeatedLetterVariant(previous.$1, word) ||
                      _isOneLetterExtension(previous.$1, word)))) {
            return true;
          }
        }
        words.add((word, token));
      }
    }
    return false;
  }

  bool _hasRepeatedNameComponent(List<OcrTextToken> source) {
    final seen = <(String, OcrTextToken)>[];
    for (final token in source) {
      for (final rawWord in token.text.split(RegExp(r'\s+'))) {
        final word = rawWord
            .replaceAll(RegExp(r'^[!$|]+|[!$|]+$'), '')
            .replaceAll(RegExp(r'[*†‡]+$'), '')
            .trim()
            .toLowerCase();
        if (word.isEmpty || _looksLikeRosterMarker((word, token))) continue;
        for (final previous in seen) {
          if (previous.$1 != word) continue;
          // Preserve a repeated component from one OCR line, but do not let
          // it pass as a confirmed identity. The words share the line box,
          // so geometry cannot establish whether it is a real double name or
          // an OCR duplication; the user must review it.
          if (identical(previous.$2, token)) return true;
          final overlapWidth =
              (previous.$2.right < token.right
                  ? previous.$2.right
                  : token.right) -
              (previous.$2.left > token.left ? previous.$2.left : token.left);
          final overlapHeight =
              (previous.$2.bottom < token.bottom
                  ? previous.$2.bottom
                  : token.bottom) -
              (previous.$2.top > token.top ? previous.$2.top : token.top);
          final previousArea =
              (previous.$2.right - previous.$2.left) *
              (previous.$2.bottom - previous.$2.top);
          final tokenArea =
              (token.right - token.left) * (token.bottom - token.top);
          final smallerArea = previousArea < tokenArea
              ? previousArea
              : tokenArea;
          if (smallerArea > 0 &&
              overlapWidth > 0 &&
              overlapHeight > 0 &&
              overlapWidth * overlapHeight / smallerArea >= .1) {
            continue;
          }
          return true;
        }
        seen.add((word, token));
      }
    }
    return false;
  }

  List<String> _rowMarkers(Iterable<OcrTextToken> source) {
    final markers = <String>[];
    for (final token in source) {
      for (final rawWord in token.text.split(RegExp(r'\s+'))) {
        final match = RegExp(r'[!#$*†‡]+$').firstMatch(rawWord);
        final marker = match?.group(0);
        if (marker != null && !markers.contains(marker)) markers.add(marker);
      }
    }
    return markers;
  }

  bool _isShortOcrFragment(String first, String second) {
    final firstLetters = first.toLowerCase().replaceAll(RegExp('[^a-z]'), '');
    final secondLetters = second.toLowerCase().replaceAll(RegExp('[^a-z]'), '');
    if (firstLetters.isEmpty || secondLetters.isEmpty) return false;
    final shorter = firstLetters.length <= secondLetters.length
        ? firstLetters
        : secondLetters;
    final longer = firstLetters.length > secondLetters.length
        ? firstLetters
        : secondLetters;
    // Two-letter tail fragments occur when OCR returns the end of a longer
    // name word as a second, nearly touching box (for example, Anthony + ny).
    // The geometry gate in the caller keeps real separated name parts intact.
    return shorter.length >= 2 &&
        longer.length >= 6 &&
        shorter.length * 2 <= longer.length &&
        (longer.startsWith(shorter) || longer.endsWith(shorter));
  }

  bool _isRepeatedLetterVariant(String first, String second) {
    final firstLetters = first.toLowerCase().replaceAll(RegExp('[^a-z]'), '');
    final secondLetters = second.toLowerCase().replaceAll(RegExp('[^a-z]'), '');
    if ((firstLetters.length - secondLetters.length).abs() != 1) return false;
    final longer = firstLetters.length > secondLetters.length
        ? firstLetters
        : secondLetters;
    final shorter = firstLetters.length < secondLetters.length
        ? firstLetters
        : secondLetters;
    if (longer.length < 6) return false;
    for (var index = 0; index < longer.length - 1; index++) {
      if (longer[index] == longer[index + 1] &&
          longer.replaceRange(index, index + 1, '') == shorter) {
        return true;
      }
    }
    return false;
  }

  bool _isOneLetterExtension(String first, String second) {
    final firstLetters = first.toLowerCase().replaceAll(RegExp('[^a-z]'), '');
    final secondLetters = second.toLowerCase().replaceAll(RegExp('[^a-z]'), '');
    if ((firstLetters.length - secondLetters.length).abs() != 1) return false;
    final shorter = firstLetters.length < secondLetters.length
        ? firstLetters
        : secondLetters;
    final longer = firstLetters.length > secondLetters.length
        ? firstLetters
        : secondLetters;
    // OCR can split one printed name into a near-complete token and its
    // one-letter-longer reading (for example, "Chandle" + "Chandler").
    // The caller also requires the boxes to nearly touch on the same line.
    return shorter.length >= 6 && longer.startsWith(shorter);
  }

  bool _looksLikeRosterMarker((String, OcrTextToken) candidate) {
    final text = candidate.$1.toLowerCase();
    final token = candidate.$2;
    final width = token.right - token.left;
    final height = token.bottom - token.top;
    if (RegExp(r'^[il1|]{1,2}s$').hasMatch(text)) {
      return height > 0 && width / height <= 1;
    }
    if (!RegExp(r'^[il1|]{1,2}$').hasMatch(text)) return false;
    return height > 0 && width / height <= .65;
  }

  OcrTextToken? _nearestWeekday(
    List<List<OcrTextToken>> rows,
    OcrTextToken dateToken, {
    required int dateRowIndex,
    required double maxHorizontalDistance,
  }) {
    final matches = <(OcrTextToken, double)>[];
    for (var rowIndex = 0; rowIndex < rows.length; rowIndex++) {
      if ((rowIndex - dateRowIndex).abs() > 1) continue;
      for (final token in rows[rowIndex]) {
        if (_weekdayFromText(token.text) != null &&
            (token.centerX - dateToken.centerX).abs() < maxHorizontalDistance &&
            (token.centerY - dateToken.centerY).abs() < .055) {
          matches.add((token, (token.centerY - dateToken.centerY).abs()));
        }
      }
    }
    if (matches.isEmpty) return null;
    matches.sort((a, b) => a.$2.compareTo(b.$2));
    return matches.first.$1;
  }

  _RosterDateHeader? _dateHeader(String text) {
    final iso = _isoDatePattern.firstMatch(text);
    if (iso != null) {
      final year = int.tryParse(iso.group(1)!);
      final month = int.tryParse(iso.group(2)!);
      final day = int.tryParse(iso.group(3)!);
      if (year != null && month != null && day != null) {
        return _RosterDateHeader(day: day, month: month, year: year);
      }
      return null;
    }
    final monthDate = _monthDateHeader(text.trim());
    if (monthDate != null) return monthDate;
    final match = _dayPattern.firstMatch(text.trim());
    if (match == null) return null;
    final day = int.tryParse(
      match.group(1) ?? match.group(2) ?? match.group(3)!,
    );
    return day == null ? null : _RosterDateHeader(day: day);
  }

  // A single PDF token can contain a weekday and a complete date. Parse
  // only the date part, keeping the original token for weekday validation.
  // Never borrow a weekday from an adjacent date when joining OCR words.
  _RosterDateHeader? _weekdayDateHeader(String raw) {
    final text = raw.trim();
    final prefix = _weekdayDatePrefix.matchAsPrefix(text);
    if (prefix == null) return null;
    final date = _dateHeader(text.substring(prefix.end));
    return date?.month == null ? null : date;
  }

  List<_RosterHeaderToken> _dateTokens(List<OcrTextToken> row) {
    final ordered = [...row]..sort((a, b) => a.left.compareTo(b.left));
    final result = <_RosterHeaderToken>[];
    for (var start = 0; start < ordered.length; start++) {
      final token = ordered[start];
      final single = _dateHeader(token.text) ?? _weekdayDateHeader(token.text);
      if (single != null) result.add(_RosterHeaderToken(token, single));
      for (
        var end = start + 1;
        end < ordered.length && end <= start + 2;
        end++
      ) {
        final next = ordered[end];
        if (next.left - ordered[end - 1].right > .025) break;
        final text = ordered
            .skip(start)
            .take(end - start + 1)
            .map((part) => part.text)
            .join(' ');
        final header = _dateHeader(text);
        if (header == null) continue;
        result.add(
          _RosterHeaderToken(
            OcrTextToken(
              text: text,
              left: token.left,
              top: token.top,
              right: next.right,
              bottom: token.bottom,
              page: token.page,
              source: token.source,
            ),
            header,
          ),
        );
      }
    }
    final compoundBounds = result
        .where(
          (entry) =>
              entry.token.text.contains(' ') && entry.header.month != null,
        )
        .map((entry) => (entry.token.left, entry.token.right))
        .toList();
    final explicitYearHeaders = result
        .where(
          (entry) => entry.header.month != null && entry.header.year != null,
        )
        .toList(growable: false);
    result.removeWhere((entry) {
      final isDayOnly = entry.header.month == null && entry.header.year == null;
      final isMonthDayPrefix =
          entry.header.month != null &&
          entry.header.year == null &&
          explicitYearHeaders.any(
            (moreSpecific) =>
                moreSpecific.header.month == entry.header.month &&
                moreSpecific.header.day == entry.header.day &&
                moreSpecific.header.year != null &&
                entry.token.centerX >= moreSpecific.token.left &&
                entry.token.centerX <= moreSpecific.token.right,
          );
      return isMonthDayPrefix ||
          (isDayOnly &&
              compoundBounds.any(
                (bounds) =>
                    entry.token.centerX >= bounds.$1 &&
                    entry.token.centerX <= bounds.$2,
              ));
    });
    String headerIdentity(_RosterDateHeader header) =>
        '${header.year}-${header.month}-${header.day}';

    final distinctHeaderSpacings = <double>[];
    for (final entry in result) {
      final nearestDifferentHeader = result
          .where(
            (other) =>
                headerIdentity(other.header) != headerIdentity(entry.header),
          )
          .map((other) => (other.token.centerX - entry.token.centerX).abs())
          .where((distance) => distance > 0)
          .fold<double?>(null, (nearest, distance) {
            if (nearest == null || distance < nearest) return distance;
            return nearest;
          });
      if (nearestDifferentHeader != null) {
        distinctHeaderSpacings.add(nearestDifferentHeader);
      }
    }
    distinctHeaderSpacings.sort();
    final medianHeaderSpacing = distinctHeaderSpacings.isEmpty
        ? 0.0
        : distinctHeaderSpacings[distinctHeaderSpacings.length ~/ 2];
    // PDF text and OCR often locate the same printed date a few pixels apart.
    // Merge only observations that are close relative to this row's column
    // spacing; a repeated date in a separate table remains ambiguous.
    final duplicateHeaderTolerance = math.min(.02, medianHeaderSpacing * .3);
    final unique = <String, _RosterHeaderToken>{};
    for (final entry in result) {
      final headerKey = headerIdentity(entry.header);
      final nearbyDuplicate = unique.entries.any((existing) {
        if (!existing.key.startsWith('$headerKey@')) return false;
        return (existing.value.token.centerX - entry.token.centerX).abs() <=
            duplicateHeaderTolerance;
      });
      if (nearbyDuplicate) continue;
      final key = '$headerKey@${entry.token.centerX.toStringAsFixed(6)}';
      unique[key] = entry;
    }
    return unique.values.toList();
  }

  _RosterDateHeader? _monthDateHeader(String text) {
    final monthFirst = RegExp(
      r'^([a-z]+)[,./ -]+([1-9]|[12]\d|3[01])(?:st|nd|rd|th)?(?:[,./ -]+(\d{4}))?$',
      caseSensitive: false,
    ).firstMatch(text);
    final dayFirst = RegExp(
      r'^([1-9]|[12]\d|3[01])(?:st|nd|rd|th)?[,./ -]+([a-z]+)(?:[,./ -]+(\d{4}))?$',
      caseSensitive: false,
    ).firstMatch(text);
    final match = monthFirst ?? dayFirst;
    if (match == null) return null;
    final monthText = monthFirst == null ? match.group(2)! : match.group(1)!;
    final dayText = monthFirst == null ? match.group(1)! : match.group(2)!;
    if (!_monthNamePattern.hasMatch(monthText) ||
        _monthNamePattern.firstMatch(monthText)!.start != 0 ||
        _monthNamePattern.firstMatch(monthText)!.end != monthText.length) {
      return null;
    }
    final month = _monthNumber(monthText);
    final day = int.tryParse(dayText.replaceAll(RegExp(r'(st|nd|rd|th)$'), ''));
    final year = int.tryParse(match.group(3) ?? '');
    if (month == null || day == null) return null;
    return _RosterDateHeader(day: day, month: month, year: year);
  }

  static final _headingMonth = RegExp(
    '\\b(${_monthNamePattern.pattern})\\b',
    caseSensitive: false,
  );
  static final _namedDateRange = RegExp(
    '\\b(${_monthNamePattern.pattern})'
    r'\s+([1-9]|[12]\d|3[01])(?:st|nd|rd|th)?\s*(?:to|till?|through|until|[-–—])\s*'
    '(?:(${_monthNamePattern.pattern})\\s*)?'
    r'([1-9]|[12]\d|3[01])(?:st|nd|rd|th)?\b',
    caseSensitive: false,
  );

  /// A filename can supply a missing year for review only. Never use it
  /// to fill missing cells, resolve conflicting evidence or select a person.
  DateTime? suggestedStartFromPdf(
    RosterGridCandidate grid,
    List<OcrTextToken> tokens,
    String name,
  ) {
    final columns = grid.columns;
    if (grid.isManualRecovery ||
        columns.length < 3 ||
        columns.length > 31 ||
        columns.any(
          (c) => c.needsDateConfirmation || c.weekday == null || c.year != null,
        )) {
      return null;
    }
    final match = RegExp(
      r'^([a-z]+)\s+(\d{1,2})(?:st|nd|rd|th)?\s*(?:to|till|through|until|[-–—])\s*(\d{1,2})(?:st|nd|rd|th)?\s+((?:19|20)\d{2})\.pdf$',
      caseSensitive: false,
    ).firstMatch(name.trim());
    if (match == null) return null;
    if (!_headingMonth.hasMatch(match[1]!)) return null;
    final month = _monthNumber(match[1]!);
    if (month == null) return null;
    final start = int.parse(match[2]!);
    final end = int.parse(match[3]!);
    final year = int.parse(match[4]!);
    if (end - start + 1 != columns.length ||
        start < 1 ||
        DateTime.utc(year, month, end).month != month) {
      return null;
    }
    final heading = tokens
        .where(
          (t) =>
              t.page == grid.page &&
              t.centerY < grid.headerTop &&
              grid.headerTop - t.centerY <= .25,
        )
        .map((t) => t.text)
        .join(' ');
    final months = _headingMonth
        .allMatches(heading)
        .map((m) => _monthNumber(m[1]!))
        .toSet();
    if (months.length != 1 ||
        !months.contains(month) ||
        RegExp(r'\b(?:19|20)\d{2}\b').hasMatch(heading)) {
      return null;
    }
    // A month can agree even when a printed range covers another week.
    // Do not suggest a year if any named range contradicts the date grid.
    for (final range in _namedDateRange.allMatches(heading)) {
      if (_monthNumber(range[1]!) != month ||
          int.parse(range[2]!) != start ||
          (range[3] != null && _monthNumber(range[3]!) != month) ||
          int.parse(range[4]!) != end) {
        return null;
      }
    }
    for (final (i, column) in columns.indexed) {
      if (column.dayNumber != start + i ||
          (column.month != null && column.month != month) ||
          column.weekday != DateTime.utc(year, month, start + i).weekday) {
        return null;
      }
    }
    return DateTime(year, month, start);
  }

  _RosterDateHeader? _monthYearContext(
    List<List<OcrTextToken>> rows,
    int dateRowIndex,
  ) {
    final text = _dateContextText(rows, dateRowIndex);
    final months = _headingMonth.allMatches(text).toList();
    final years = RegExp(r'\b(?:19|20)\d{2}\b').allMatches(text).toList();
    if (months.isEmpty || years.isEmpty) return null;
    final pair = [
      for (final month in months)
        for (final year in years)
          (
            month,
            year,
            (month.end <= year.start
                    ? year.start - month.end
                    : month.start - year.end)
                .abs(),
          ),
    ].reduce((left, right) => left.$3 <= right.$3 ? left : right);
    // Month and year may be separated by a roster date range such as
    // "December 1st till 15th 2026", but should remain part of the same
    // nearby heading rather than unrelated page text.
    if (pair.$3 > 80) return null;
    final month = _monthNumber(pair.$1.group(1)!);
    final year = int.tryParse(pair.$2.group(0)!);
    return month == null || year == null
        ? null
        : _RosterDateHeader(day: 1, month: month, year: year);
  }

  _RosterDateRange? _explicitDateRangeContext(
    List<List<OcrTextToken>> rows,
    int dateRowIndex,
    _RosterDateHeader? monthYear,
  ) {
    if (monthYear?.year == null) return null;
    final text = _dateContextText(
      rows,
      dateRowIndex,
    ).replaceAll(RegExp(r'\s+'), ' ').trim();
    final match = _namedDateRange.firstMatch(text);
    if (match == null) return null;
    final startMonth = _monthNumber(match.group(1)!);
    final endMonth = match.group(3) == null
        ? startMonth
        : _monthNumber(match.group(3)!);
    final startDay = int.tryParse(match.group(2)!);
    final endDay = int.tryParse(match.group(4)!);
    if (startMonth == null ||
        endMonth == null ||
        startDay == null ||
        endDay == null) {
      return null;
    }
    final contextualYear = monthYear!.year!;
    // When a year is printed beside one month in a cross-year range, attach
    // it to that month. If the context cannot distinguish the endpoints, do
    // not guess which calendar year the printed year describes.
    final yearIsForStart = monthYear.month == startMonth;
    final yearIsForEnd = monthYear.month == endMonth;
    if (startMonth != endMonth &&
        startMonth > endMonth &&
        yearIsForStart == yearIsForEnd) {
      return null;
    }
    final startYear = startMonth > endMonth
        ? (yearIsForStart ? contextualYear : contextualYear - 1)
        : contextualYear;
    final endYear = startMonth > endMonth ? startYear + 1 : contextualYear;
    final startDate = DateTime(startYear, startMonth, startDay);
    final endDate = DateTime(endYear, endMonth, endDay);
    if (startDate.year != startYear ||
        startDate.month != startMonth ||
        startDate.day != startDay ||
        endDate.year != endYear ||
        endDate.month != endMonth ||
        endDate.day != endDay ||
        endDate.isBefore(startDate)) {
      return null;
    }
    final span = _rosterDayDistance(startDate, endDate) + 1;
    if (span < 3 || span > 31) return null;
    return _RosterDateRange(start: startDate, end: endDate);
  }

  String _dateContextText(List<List<OcrTextToken>> rows, int dateRowIndex) {
    final start = (dateRowIndex - 2).clamp(0, dateRowIndex);
    final nearby = rows
        .skip(start)
        .take(dateRowIndex - start)
        .map((row) => row.map((token) => token.text).join(' '))
        .join(' ');
    if (_namedDateRange.hasMatch(nearby)) return nearby;

    // PDF text and OCR can split a title, subtitle and schedule heading into
    // separate physical rows. If the nearest two rows omit the title, look
    // back within a small page-height window for one unambiguous month/year
    // date range instead of dropping the document's explicit date anchor.
    double rowCenter(List<OcrTextToken> row) =>
        (row.map((token) => token.top).reduce(math.min) +
            row.map((token) => token.bottom).reduce(math.max)) /
        2;
    final headerY = rowCenter(rows[dateRowIndex]);
    final preceding = rows
        .take(dateRowIndex)
        .where((row) => headerY - rowCenter(row) <= .25)
        .toList(growable: false);
    final maxWindow = math.min(4, preceding.length);
    for (var count = 1; count <= maxWindow; count++) {
      final text = preceding
          .skip(preceding.length - count)
          .map((row) => row.map((token) => token.text).join(' '))
          .join(' ');
      if (_namedDateRange.hasMatch(text) &&
          _monthNamePattern.hasMatch(text) &&
          RegExp(r'\b(?:19|20)\d{2}\b').hasMatch(text)) {
        return text;
      }
    }
    return nearby;
  }

  int? _monthNumber(String text) {
    final value = text.toLowerCase().substring(0, 3);
    const months = {
      'jan': 1,
      'feb': 2,
      'mar': 3,
      'apr': 4,
      'may': 5,
      'jun': 6,
      'jul': 7,
      'aug': 8,
      'sep': 9,
      'oct': 10,
      'nov': 11,
      'dec': 12,
    };
    return months[value];
  }

  int? _weekdayFromText(String text) {
    final match = _weekdayInTextPattern.firstMatch(text.trim());
    if (match == null) return null;
    final value = match.group(1)!.toLowerCase();
    if (value.startsWith('mon')) return DateTime.monday;
    if (value.startsWith('tue')) return DateTime.tuesday;
    if (value.startsWith('wed')) return DateTime.wednesday;
    if (value.startsWith('thu')) return DateTime.thursday;
    if (value.startsWith('fri')) return DateTime.friday;
    if (value.startsWith('sat')) return DateTime.saturday;
    if (value.startsWith('sun')) return DateTime.sunday;
    return null;
  }

  bool _reasonableColumns(List<double> centers) {
    final gaps = [
      for (var i = 1; i < centers.length; i++) centers[i] - centers[i - 1],
    ];
    if (gaps.isEmpty) return false;
    final orderedGaps = [...gaps]..sort();
    final typicalGap = orderedGaps[orderedGaps.length ~/ 2];
    return gaps.every(
      (gap) => gap >= .025 && gap <= .25 && gap <= typicalGap * 1.6,
    );
  }

  bool _potentiallyRecoverableDateRun(List<_RosterHeaderToken> dateTokens) {
    final ordinarySpacings = <double>[];
    for (var index = 1; index < dateTokens.length; index++) {
      final difference = _sameMonthDayDifference(
        dateTokens[index - 1].header,
        dateTokens[index].header,
      );
      final spacing =
          dateTokens[index].token.centerX - dateTokens[index - 1].token.centerX;
      if (difference == 1 && spacing > 0 && spacing <= .25) {
        ordinarySpacings.add(spacing);
      }
    }
    if (ordinarySpacings.isEmpty) return false;
    ordinarySpacings.sort();
    final typicalSpacing = ordinarySpacings[ordinarySpacings.length ~/ 2];
    for (var index = 1; index < dateTokens.length; index++) {
      final difference = _sameMonthDayDifference(
        dateTokens[index - 1].header,
        dateTokens[index].header,
      );
      final spacing =
          dateTokens[index].token.centerX - dateTokens[index - 1].token.centerX;
      if (difference == 1) {
        final ratio = spacing / typicalSpacing;
        if (ratio < .65 || ratio > 1.6) return false;
        continue;
      }
      if (difference < 2 || difference > 3) return false;
      final expectedRatio = difference.toDouble();
      final ratio = spacing / typicalSpacing;
      if ((ratio - expectedRatio).abs() > expectedRatio * .20) return false;
    }
    return true;
  }

  /// Inserts a missing middle column only when neighboring dates uniquely
  /// imply it, measured spacing supports the slot, and multiple staff rows
  /// contain aligned content. Edge dates are never inferred here.
  _PhysicalHeaderRecovery _recoverPhysicalHeaders(
    List<_RosterHeaderToken> dateTokens,
    List<List<OcrTextToken>> followingRows,
  ) {
    if (dateTokens.isEmpty) {
      return const _PhysicalHeaderRecovery([], <int>{});
    }
    final ordinarySpacings = <double>[];
    for (var index = 1; index < dateTokens.length; index++) {
      final dayDifference = _sameMonthDayDifference(
        dateTokens[index - 1].header,
        dateTokens[index].header,
      );
      final spacing =
          dateTokens[index].token.centerX - dateTokens[index - 1].token.centerX;
      if (dayDifference == 1 && spacing > 0 && spacing <= .25) {
        ordinarySpacings.add(spacing);
      }
    }
    ordinarySpacings.sort();
    final typicalSpacing = ordinarySpacings.isEmpty
        ? null
        : ordinarySpacings[ordinarySpacings.length ~/ 2];

    final headers = <_PhysicalRosterHeader>[];
    final recoveredGaps = <int>{};
    for (var index = 0; index < dateTokens.length; index++) {
      final current = dateTokens[index];
      headers.add(
        _PhysicalRosterHeader(
          header: current.header,
          centerX: current.token.centerX,
          token: current.token,
        ),
      );
      if (index + 1 >= dateTokens.length || typicalSpacing == null) continue;

      final next = dateTokens[index + 1];
      final dayDifference = _sameMonthDayDifference(
        current.header,
        next.header,
      );
      final missingCount = dayDifference - 1;
      if (missingCount < 1 || missingCount > 2) continue;
      final expectedSlots = missingCount + 1;
      final observedGap = next.token.centerX - current.token.centerX;
      final expectedGap = typicalSpacing * expectedSlots;
      if ((observedGap - expectedGap).abs() > expectedGap * .20) continue;

      final proposed = <_PhysicalRosterHeader>[];
      var supported = true;
      for (var missingIndex = 1; missingIndex <= missingCount; missingIndex++) {
        final centerX =
            current.token.centerX + observedGap * missingIndex / expectedSlots;
        if (_alignedContentRows(followingRows, centerX, typicalSpacing * .30) <
            2) {
          supported = false;
          break;
        }
        final currentDate =
            current.header.year != null && current.header.month != null
            ? DateTime(
                current.header.year!,
                current.header.month!,
                current.header.day,
              )
            : null;
        final inferredDate = currentDate == null
            ? null
            : DateTime(
                currentDate.year,
                currentDate.month,
                currentDate.day + missingIndex,
              );
        proposed.add(
          _PhysicalRosterHeader(
            header: _RosterDateHeader(
              // Use calendar arithmetic for explicitly dated columns so a
              // recovered date crossing a month or year boundary remains a
              // valid civil date. Keep partial headings unconfirmed and
              // conservative; the review flow can map those dates later.
              day: inferredDate?.day ?? current.header.day + missingIndex,
              month:
                  inferredDate?.month ??
                  current.header.month ??
                  next.header.month,
              year:
                  inferredDate?.year ?? current.header.year ?? next.header.year,
            ),
            centerX: centerX,
            // Cross-month/year recovery needs an explicit check. Preserve the
            // existing geometry-based acceptance for within-month gaps.
            needsDateConfirmation:
                inferredDate != null &&
                (inferredDate.year != current.header.year ||
                    inferredDate.month != current.header.month),
          ),
        );
      }
      if (supported) {
        headers.addAll(proposed);
        recoveredGaps.add(index);
      }
    }
    return _PhysicalHeaderRecovery(
      List.unmodifiable(headers),
      Set.unmodifiable(recoveredGaps),
    );
  }

  List<_PhysicalRosterHeader>? _recoverExplicitRangeColumns(
    List<_RosterHeaderToken> dateTokens,
    _RosterDateRange range,
    List<List<OcrTextToken>> followingRows,
  ) {
    if (dateTokens.length < 2) {
      return null;
    }
    final expectedDays = _rosterDayDistance(range.start, range.end) + 1;
    if (expectedDays < 3 || expectedDays > 31) return null;

    final expectedDates = [
      for (var offset = 0; offset < expectedDays; offset++)
        DateTime(range.start.year, range.start.month, range.start.day + offset),
    ];
    final observed = <int, OcrTextToken>{};
    for (final entry in dateTokens) {
      final header = entry.header;
      final matches = [
        for (var index = 0; index < expectedDates.length; index++)
          if (expectedDates[index].day == header.day &&
              (header.month == null ||
                  expectedDates[index].month == header.month) &&
              (header.year == null || expectedDates[index].year == header.year))
            index,
      ];
      if (matches.length != 1 || observed.containsKey(matches.single)) {
        return null;
      }
      observed[matches.single] = entry.token;
    }
    if (observed.length < 2) return null;

    final spacingEstimates = <double>[];
    final observedIndexes = observed.keys.toList()..sort();
    for (var leftIndex = 0; leftIndex < observedIndexes.length; leftIndex++) {
      for (
        var rightIndex = leftIndex + 1;
        rightIndex < observedIndexes.length;
        rightIndex++
      ) {
        final leftDay = observedIndexes[leftIndex];
        final rightDay = observedIndexes[rightIndex];
        final distance =
            observed[rightDay]!.centerX - observed[leftDay]!.centerX;
        if (distance <= 0) return null;
        spacingEstimates.add(distance / (rightDay - leftDay));
      }
    }
    spacingEstimates.sort();
    final spacing = spacingEstimates[spacingEstimates.length ~/ 2];
    if (spacing < .025 || spacing > .25) return null;

    final origins = [
      for (final index in observedIndexes)
        observed[index]!.centerX - index * spacing,
    ]..sort();
    final origin = origins[origins.length ~/ 2];
    for (final index in observedIndexes) {
      final expectedCenter = origin + index * spacing;
      if ((expectedCenter - observed[index]!.centerX).abs() > spacing * .20) {
        return null;
      }
    }

    final centers = [
      for (var offset = 0; offset < expectedDays; offset++)
        origin + offset * spacing,
    ];
    final firstBoundary = centers.first - spacing / 2;
    final lastBoundary = centers.last + spacing / 2;
    if (firstBoundary < 0 || lastBoundary > 1) return null;

    final staffRows = <List<OcrTextToken>>[];
    for (final row in followingRows) {
      final labelTokens = row
          .where((token) => token.centerX < firstBoundary)
          .toList(growable: false);
      final label = _rowLabel(labelTokens);
      if (label.length < 2 || _isRosterReferenceSection(label)) continue;
      if (row.any(
        (token) =>
            token.centerX >= firstBoundary && token.centerX <= lastBoundary,
      )) {
        staffRows.add(row);
      }
    }
    if (staffRows.length < 2) return null;

    for (var offset = 0; offset < expectedDays; offset++) {
      if (observed.containsKey(offset)) continue;
      final center = centers[offset];
      final supportedRows = staffRows.where((row) {
        return row.any(
          (token) => (token.centerX - center).abs() <= spacing * .30,
        );
      }).length;
      if (supportedRows < 2) return null;
    }

    return List.unmodifiable([
      for (var offset = 0; offset < expectedDays; offset++)
        () {
          final date = expectedDates[offset];
          final token = observed[offset];
          return _PhysicalRosterHeader(
            header: _RosterDateHeader(
              day: date.day,
              month: date.month,
              year: date.year,
            ),
            centerX: token?.centerX ?? centers[offset],
            token: token,
            // Even when cell geometry strongly supports reconstructing a
            // missing header, the date itself was not printed in the
            // document. Keep that recovered date visible for confirmation
            // instead of treating the inferred column as fully verified.
            needsDateConfirmation: token == null,
          );
        }(),
    ]);
  }

  int _sameMonthDayDifference(_RosterDateHeader left, _RosterDateHeader right) {
    if (left.month != null &&
        right.month != null &&
        left.year != null &&
        right.year != null) {
      final leftDate = DateTime(left.year!, left.month!, left.day);
      final rightDate = DateTime(right.year!, right.month!, right.day);
      if (leftDate.year != left.year ||
          leftDate.month != left.month ||
          leftDate.day != left.day ||
          rightDate.year != right.year ||
          rightDate.month != right.month ||
          rightDate.day != right.day) {
        return 0;
      }
      return _rosterDayDistance(leftDate, rightDate);
    }
    if ((left.month == null ||
            right.month == null ||
            left.month == right.month) &&
        (left.year == null || right.year == null || left.year == right.year)) {
      return right.day - left.day;
    }
    return 0;
  }

  int _alignedContentRows(
    List<List<OcrTextToken>> rows,
    double centerX,
    double tolerance,
  ) {
    var supportedRows = 0;
    for (final row in rows) {
      final hasAlignedContent = row.any(
        (token) => (token.centerX - centerX).abs() <= tolerance,
      );
      if (hasAlignedContent) supportedRows++;
    }
    return supportedRows;
  }

  /// Keeps a date run visible when a gap is suspicious but cannot be safely
  /// reconstructed. The neighboring parsed cells remain marked for review.
  bool _reasonableColumnsWithUncertainHeaders(
    List<_RosterHeaderToken> dateTokens,
  ) => _missingHeaderGapIndexes(dateTokens).isNotEmpty;

  Set<int> _missingHeaderGapIndexes(List<_RosterHeaderToken> dateTokens) {
    if (dateTokens.length < 4) return const {};
    final gaps = [
      for (var index = 1; index < dateTokens.length; index++)
        dateTokens[index].token.centerX - dateTokens[index - 1].token.centerX,
    ];
    if (gaps.any((gap) => gap < .025 || gap > .25)) return const {};
    final sortedGaps = [...gaps]..sort();
    final typicalGap = sortedGaps[sortedGaps.length ~/ 2];
    if (typicalGap <= 0) return const {};
    final missing = <int>[];
    for (var index = 0; index < gaps.length; index++) {
      if (gaps[index] <= typicalGap * 1.6) continue;
      final dayDifference =
          dateTokens[index + 1].header.day - dateTokens[index].header.day;
      final ratio = gaps[index] / typicalGap;
      if (dayDifference != 2 || ratio < 1.7 || ratio > 2.3) {
        return const {};
      }
      missing.add(index);
    }
    if (missing.isEmpty || missing.length > 2) return const {};
    for (var index = 0; index < gaps.length; index++) {
      if (missing.contains(index)) continue;
      if (gaps[index] < typicalGap * .65 || gaps[index] > typicalGap * 1.6) {
        return const {};
      }
    }
    return missing.toSet();
  }

  bool _reasonableSparseTwoColumns(List<double> centers) {
    if (centers.length != 2) return false;
    final gap = (centers.last - centers.first).abs();
    return gap >= .025 && gap <= .95;
  }

  bool _hasEmbeddedStaffLabel(
    List<OcrTextToken> row,
    double firstDateBoundary,
    double lastDateBoundary,
  ) {
    final insideDateColumns =
        row
            .where(
              (token) =>
                  token.centerX >= firstDateBoundary &&
                  token.centerX <= lastDateBoundary,
            )
            .toList()
          ..sort((a, b) => a.left.compareTo(b.left));
    for (var index = 0; index < insideDateColumns.length; index++) {
      final token = insideDateColumns[index];
      final text = token.text.trim();
      final isTitleCaseWord = RegExp(r'^[A-Z][a-z]{2,}$').hasMatch(text);
      if (isTitleCaseWord) {
        if (index + 1 < insideDateColumns.length) {
          final next = insideDateColumns[index + 1];
          final nextIsTitleCaseWord = RegExp(r'^[A-Z][a-z]{2,}$')
              .hasMatch(next.text.trim());
          final gap = next.left - token.right;
          if (nextIsTitleCaseWord && gap >= -.01 && gap <= .025) {
            // A pair of adjacent name-like words is stronger evidence of a
            // second staff label than one descriptor token (for example,
            // "Shared") aligned beside the roster table on the same OCR row.
            return true;
          }
        }
        continue;
      }
      final isUppercaseWord = RegExp(r'^[A-Z]{3,}$').hasMatch(text);
      final isInitial = RegExp(r'^[A-Z]$').hasMatch(text);
      if ((!isUppercaseWord && !isInitial) ||
          index + 1 >= insideDateColumns.length) {
        continue;
      }
      final next = insideDateColumns[index + 1];
      final nextText = next.text.trim();
      final gap = next.left - token.right;
      final nextIsSurname = RegExp(r'^[A-Z]{5,}$').hasMatch(nextText);
      final nextIsUppercaseWord = RegExp(r'^[A-Z]{3,}$').hasMatch(nextText);
      final initialPlusSurname =
          RegExp(r'^[A-Z]$').hasMatch(text) && nextIsSurname;
      if (((isUppercaseWord &&
                  nextIsUppercaseWord &&
                  text.length + nextText.length >= 12) ||
              initialPlusSurname) &&
          gap >= -.01 &&
          gap <= .025) {
        // OCR may preserve an all-caps or title-case staff name as two
        // adjacent word boxes. Treat it as another row label; all codes on
        // this visual line remain unresolved until the user reviews them.
        return true;
      }
    }
    return false;
  }

  List<RosterGridCandidate> _deduplicate(List<RosterGridCandidate> items) {
    final seen = <String>{};
    return items.where((item) {
      final columnsKey = item.columns
          .map((column) {
            return '${column.year ?? ''}-${column.month ?? ''}-${column.dayNumber}';
          })
          .join(',');
      final key =
          '${item.page}:$columnsKey:${item.headerTop.toStringAsFixed(3)}';
      return seen.add(key);
    }).toList();
  }
}
