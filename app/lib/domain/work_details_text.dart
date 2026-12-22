import 'schedule.dart';

String scheduleDisplayTitle(ScheduleItem item) => item.kind == ScheduleKind.work
    ? displayWorkShiftTitle(
        title: item.title,
        code: item.code,
        employer: item.employerName,
        codeMeaning: item.codeMeaning,
      )
    : item.title;

/// Makes older aviation-specific labels readable as general work details.
///
/// The stored roster references remain unchanged for backup compatibility.
String generalizeWorkDetails(String value) => value
    .replaceAll(
      RegExp(r'\bpotential flight duties\s*:', caseSensitive: false),
      'Work details:',
    )
    .replaceAll(
      RegExp(r'\bflight references\s*:', caseSensitive: false),
      'References:',
    )
    .replaceAll(RegExp(r'\bflights?\s*:', caseSensitive: false), 'References:');

/// Builds a conservative title for a work shift from its roster code and a
/// confirmed code description. References and aviation-only assignment text
/// are not treated as the meaning of a shift.
String suggestWorkShiftTitle({
  required String code,
  required String confirmedDescription,
  String? employer,
  List<String> references = const [],
}) {
  final safeCode = code.trim();
  if (safeCode.isEmpty) return 'Work shift';

  var description = confirmedDescription;
  for (final reference in references) {
    final value = reference.trim();
    if (value.isNotEmpty) {
      description = description.replaceAll(
        RegExp(RegExp.escape(value), caseSensitive: false),
        ' ',
      );
    }
  }
  description = description.replaceAll(
    RegExp(r'\b[A-Z]{1,3}\s*\d{2,6}(?:/\d{1,4})?\b', caseSensitive: false),
    ' ',
  );
  if (safeCode.length > 1) {
    description = description.replaceAll(
      RegExp('\\b${RegExp.escape(safeCode)}\\b', caseSensitive: false),
      ' ',
    );
  }

  final meaningfulParts = <String>[];
  for (final rawPart in description.split(RegExp(r'[\n;|·]+'))) {
    var part = rawPart
        .replaceAll(RegExp(r'^[\s:,.\-/]+|[\s:,.\-/]+$'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (part.isEmpty || _isNonTitleWorkDetail(part)) continue;
    part = part.replaceAll(RegExp(r'^[\s:,.\-/]+|[\s:,.\-/]+$'), '').trim();
    if (part.isEmpty || _isNonTitleWorkDetail(part)) continue;
    meaningfulParts.add(part);
  }

  final meaning = meaningfulParts.join(' · ');
  final safeEmployer = employer?.trim();
  final prefix = safeEmployer == null || safeEmployer.isEmpty
      ? safeCode
      : '$safeEmployer $safeCode';
  if (meaning.isEmpty) return prefix;
  final conciseMeaning = meaning.length <= 64
      ? meaning
      : '${meaning.substring(0, 61).trimRight()}…';
  return '$prefix - $conciseMeaning';
}

/// Hides older automatically generated employer/assignment labels from the
/// user's schedule while preserving a title they entered themselves.
///
/// Earlier imports stored labels such as `Company CODE - assignment details`
/// directly as the event title. Roster code details remain available in the
/// event metadata, so the compact schedule title can safely use the code.
String displayWorkShiftTitle({
  required String title,
  required String? code,
  required String? employer,
  required String? codeMeaning,
}) {
  final original = title.trim();
  final safeCode = code?.trim() ?? '';
  final safeEmployer = employer?.trim() ?? '';
  final safeMeaning = codeMeaning?.trim() ?? '';
  if (original.isEmpty || safeCode.isEmpty) return original;

  final workplaceCode = safeEmployer.isEmpty
      ? safeCode
      : '$safeEmployer $safeCode';
  final codeLabel = RegExp(
    '^${RegExp.escape(safeCode)}\\s*[-–—:|·]\\s*(.*)',
    caseSensitive: false,
  );
  final codeSuffix = codeLabel.firstMatch(original)?.group(1)?.trim();
  if (codeSuffix != null &&
      (isWorkPlaceholder(codeSuffix) || _isNonTitleWorkDetail(codeSuffix))) {
    return workplaceCode;
  }
  if (safeEmployer.isEmpty) return original;

  final normalizedOriginal = original.toLowerCase().replaceAll(
    RegExp(r'\s+'),
    ' ',
  );
  final normalizedMeaning = safeMeaning.toLowerCase().replaceAll(
    RegExp(r'\s+'),
    ' ',
  );
  if (normalizedOriginal == safeCode.toLowerCase()) return workplaceCode;
  if (safeMeaning.isNotEmpty && normalizedOriginal == normalizedMeaning) {
    return '$workplaceCode - $safeMeaning';
  }

  final generatedLabel = RegExp(
    '^${RegExp.escape(safeEmployer)}\\s+${RegExp.escape(safeCode)}\\s*[-–—:|·]\\s*(.*)',
    caseSensitive: false,
  );
  final generatedSuffix = generatedLabel.firstMatch(original)?.group(1)?.trim();
  if (generatedSuffix != null &&
      (isWorkPlaceholder(generatedSuffix) ||
          _timeRange.hasMatch(generatedSuffix))) {
    return workplaceCode;
  }
  String normalize(String value) =>
      value.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();
  if (generatedSuffix != null &&
      normalize(generatedSuffix) == normalizedMeaning) {
    return '$workplaceCode - $safeMeaning';
  }

  if (safeMeaning.isNotEmpty &&
      codeSuffix != null &&
      normalize(codeSuffix) == normalizedMeaning) {
    return '$workplaceCode - $safeMeaning';
  }
  return original;
}

// OCR can split compact times. Match only the entire label.
final _timeRange = RegExp(
  r'^(?:[01]\d|2[0-3])\s*:?\s*[0-5]\d\s*[-–—]\s*'
  r'(?:[01]\d|2[0-3])\s*:?\s*[0-5]\d$',
);

final _workPlaceholder = RegExp(r'^[\s\-\u2013\u2014=:|\u00b7]*$');

bool isWorkPlaceholder(String value) => _workPlaceholder.hasMatch(value);

bool _isNonTitleWorkDetail(String value) {
  if (_timeRange.hasMatch(value)) return true;
  if (RegExp(
    r'\b(?:flights?|flt|airlines?|aircraft|airplanes?|aviation)\b',
    caseSensitive: false,
  ).hasMatch(value)) {
    return true;
  }
  final normalized = value
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
      .trim();
  return const {
    'assign where',
    'assign where needed',
    'assigned where',
    'assignment where needed',
    'assignment where',
    'assigned where needed',
    'as assigned',
    'as needed',
    'where needed',
  }.contains(normalized);
}
