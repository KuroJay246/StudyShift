import 'roster_association.dart';
import 'schedule.dart';

/// A table rule extracted as punctuation is not an assignment description.
bool isRosterSeparator(String text) => RegExp(r'^[=–—\s-]+$').hasMatch(text);

/// A roster legend may define a non-working day without a time window.
/// Keep this classification shared by review and persistence validation.
WorkCategory? nonTimedRosterCategory(WorkCodeLegend legend) {
  if (legend.timeWindows.isNotEmpty) return null;
  final description = legend.assignmentDetails.toUpperCase();
  if (RegExp(
    r'\b(?:PERSONAL\s+DAY|DAY\s+OFF|OFF\s+DAY|REST(?:ING)?\s+DAY|HOLIDAY)\b',
  ).hasMatch(description)) {
    return WorkCategory.dayOff;
  }
  if (RegExp(
    r'\b(?:LEAVE|SICK(?:NESS)?(?:\s+LEAVE)?|ABSENCE|CONTRACT\s+BREAK)\b',
  ).hasMatch(description)) {
    return WorkCategory.leave;
  }
  return null;
}

class WorkCodeTimeWindow {
  const WorkCodeTimeWindow({
    required this.startMinute,
    required this.endMinute,
    this.endDayOffset = 0,
  });

  final int startMinute;
  final int endMinute;
  final int endDayOffset;

  bool get isValid =>
      startMinute >= 0 &&
      startMinute < 1440 &&
      endMinute >= 0 &&
      endMinute < 1440 &&
      endDayOffset >= 0 &&
      endDayOffset <= 1 &&
      (endDayOffset > 0 || endMinute > startMinute);

  @override
  bool operator ==(Object other) =>
      other is WorkCodeTimeWindow &&
      other.startMinute == startMinute &&
      other.endMinute == endMinute &&
      other.endDayOffset == endDayOffset;

  @override
  int get hashCode => Object.hash(startMinute, endMinute, endDayOffset);
}

class WorkCodeLegend {
  const WorkCodeLegend({
    required this.id,
    this.employer = '',
    required this.code,
    String? assignmentDetails,
    String? meaning,
    int? startMinute,
    int? endMinute,
    this.flightIds = const [],
    this.assignmentRole,
    List<WorkCodeTimeWindow> timeWindows = const [],
    this.effectiveStartDate,
    this.effectiveEndDate,
  }) : assignmentDetails = assignmentDetails ?? meaning ?? '',
       _legacyStartMinute = startMinute,
       _legacyEndMinute = endMinute,
       // Keep the public parameter name while retaining derived legacy ranges.
       // ignore: prefer_initializing_formals
       _timeWindows = timeWindows;

  final String id;
  final String employer;
  final String code;
  final CivilDate? effectiveStartDate;
  final CivilDate? effectiveEndDate;

  /// Flight, movement, crew or other roster assignment described by the code.
  final String assignmentDetails;

  /// Typical work references unless the user explicitly confirms this period.
  final List<String> flightIds;
  final AssignmentRole? assignmentRole;

  void validateAssignmentRole() {
    final role = assignmentRole;
    if (role == null) return;
    role.validate();
    if (employer.trim().isEmpty) {
      throw const FormatException('Enter an employer for this role.');
    }
    if (!role.explicitAssignments) return;
    if (!flightIds.any((id) => id.trim().isNotEmpty)) {
      throw const FormatException('Enter at least one assignment reference.');
    }
    final first = effectiveStartDate;
    final last = effectiveEndDate;
    if (first == null ||
        last == null ||
        !first.isValid ||
        !last.isValid ||
        last.compareTo(first) < 0) {
      throw const FormatException('Choose the dates these assignments cover.');
    }
  }

  final int? _legacyStartMinute;
  final int? _legacyEndMinute;
  final List<WorkCodeTimeWindow> _timeWindows;

  /// Time windows for this code. Old single-range records are exposed as one
  /// window and remain readable without a data rewrite.
  List<WorkCodeTimeWindow> get timeWindows {
    if (_timeWindows.isNotEmpty) return _timeWindows;
    final start = _legacyStartMinute;
    final end = _legacyEndMinute;
    if (start == null || end == null) return const [];
    return [
      WorkCodeTimeWindow(
        startMinute: start,
        endMinute: end,
        endDayOffset: end <= start ? 1 : 0,
      ),
    ];
  }

  bool appliesOn(CivilDate date) =>
      (effectiveStartDate == null ||
          effectiveStartDate!.compareTo(date) <= 0) &&
      (effectiveEndDate == null || effectiveEndDate!.compareTo(date) >= 0);

  /// A roster tied to a workplace must not borrow a code from another named
  /// workplace. Older definitions without an employer remain reusable.
  bool matchesWorkplace(String? workplace) {
    final rosterWorkplace = workplace?.trim().toLowerCase() ?? '';
    final definitionWorkplace = employer.trim().toLowerCase();
    return rosterWorkplace.isEmpty ||
        definitionWorkplace.isEmpty ||
        definitionWorkplace == rosterWorkplace;
  }

  bool coversPeriod(CivilDate first, CivilDate last) =>
      appliesOn(first) && appliesOn(last);

  /// A definition without date bounds is a reusable fallback. A dated
  /// definition may coexist with it as a roster-period-specific override.
  bool get isGlobalFallback =>
      effectiveStartDate == null && effectiveEndDate == null;

  bool canCoexistAsGeneralAndDatedVariant(WorkCodeLegend other) =>
      isGlobalFallback != other.isGlobalFallback;

  bool overlapsEffectivePeriod(WorkCodeLegend other) =>
      !(effectiveEndDate != null &&
          other.effectiveStartDate != null &&
          effectiveEndDate!.compareTo(other.effectiveStartDate!) < 0) &&
      !(other.effectiveEndDate != null &&
          effectiveStartDate != null &&
          other.effectiveEndDate!.compareTo(effectiveStartDate!) < 0);

  /// Compatibility with older single-window call sites and backups.
  int? get startMinute => timeWindows.length == 1
      ? timeWindows.single.startMinute
      : _timeWindows.isEmpty
      ? _legacyStartMinute
      : null;

  /// Compatibility with older single-window call sites and backups.
  int? get endMinute => timeWindows.length == 1
      ? timeWindows.single.endMinute
      : _timeWindows.isEmpty
      ? _legacyEndMinute
      : null;

  /// Legacy backups can contain only one endpoint. Preserve that source value
  /// for correction without treating it as a usable shift interval.
  bool get hasValidLegacyTimeEndpoints =>
      (startMinute == null || (startMinute! >= 0 && startMinute! < 1440)) &&
      (endMinute == null || (endMinute! >= 0 && endMinute! < 1440));

  /// Compatibility with schema-v14 code and existing encrypted backups.
  @Deprecated('Use assignmentDetails, which describes the operation.')
  String get meaning => assignmentDetails;

  WorkCodeLegend copyWith({
    String? employer,
    String? code,
    String? assignmentDetails,
    String? meaning,
    int? startMinute,
    int? endMinute,
    List<String>? flightIds,
    AssignmentRole? assignmentRole,
    bool clearAssignmentRole = false,
    List<WorkCodeTimeWindow>? timeWindows,
    CivilDate? effectiveStartDate,
    CivilDate? effectiveEndDate,
    bool clearEffectivePeriod = false,
    bool clearTimeRange = false,
  }) => WorkCodeLegend(
    id: id,
    employer: employer ?? this.employer,
    code: code ?? this.code,
    effectiveStartDate: clearEffectivePeriod
        ? null
        : effectiveStartDate ?? this.effectiveStartDate,
    effectiveEndDate: clearEffectivePeriod
        ? null
        : effectiveEndDate ?? this.effectiveEndDate,
    assignmentDetails: assignmentDetails ?? meaning ?? this.assignmentDetails,
    startMinute: clearTimeRange ? null : startMinute ?? this.startMinute,
    endMinute: clearTimeRange ? null : endMinute ?? this.endMinute,
    flightIds: flightIds ?? this.flightIds,
    assignmentRole: clearAssignmentRole
        ? null
        : assignmentRole ?? this.assignmentRole,
    timeWindows: clearTimeRange ? const [] : timeWindows ?? this.timeWindows,
  );
}

/// Selects the most specific applicable definition for a roster occurrence.
/// A dated definition takes precedence over a global fallback. If equally
/// specific definitions disagree, the caller must leave the occurrence for
/// review instead of guessing.
WorkCodeLegend? selectEffectiveWorkCodeDefinition(
  Iterable<WorkCodeLegend> definitions,
  CivilDate date,
) {
  final matches = definitions.where((entry) => entry.appliesOn(date)).toList();
  if (matches.isEmpty) return null;
  if (matches.length == 1) return matches.single;

  final ranked = matches.map((entry) {
    final start = entry.effectiveStartDate?.toDateTime() ?? DateTime(1);
    final end = entry.effectiveEndDate?.toDateTime() ?? DateTime(9999, 12, 31);
    return (entry, end.difference(start).inDays);
  }).toList()..sort((a, b) => a.$2.compareTo(b.$2));

  if (ranked.length > 1 && ranked[0].$2 == ranked[1].$2) return null;
  return ranked.first.$1;
}

/// Import a later roster with the most recent saved meaning of a code when
/// that roster does not provide a replacement. Old date bounds describe the
/// source roster, not an instruction to forget the code after its last day.
/// Never borrow a future definition or choose between equally recent ones.
WorkCodeLegend? selectCurrentRosterWorkCodeDefinition(
  Iterable<WorkCodeLegend> definitions,
  CivilDate date,
) {
  final entries = definitions.toList();
  final applicable = entries.where((entry) => entry.appliesOn(date)).toList();
  if (applicable.isNotEmpty) {
    return selectEffectiveWorkCodeDefinition(applicable, date);
  }
  final earlier = entries.where((entry) {
    final start = entry.effectiveStartDate;
    final end = entry.effectiveEndDate;
    return start != null &&
        end != null &&
        start.compareTo(date) <= 0 &&
        end.compareTo(date) < 0;
  }).toList();
  if (earlier.isEmpty) return null;
  earlier.sort((left, right) {
    final endOrder = right.effectiveEndDate!.compareTo(left.effectiveEndDate!);
    if (endOrder != 0) return endOrder;
    return right.effectiveStartDate!.compareTo(left.effectiveStartDate!);
  });
  if (earlier.length > 1 &&
      earlier[0].effectiveEndDate == earlier[1].effectiveEndDate &&
      earlier[0].effectiveStartDate == earlier[1].effectiveStartDate) {
    return null;
  }
  return earlier.first;
}
