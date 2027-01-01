import 'roster_association.dart';
import 'schedule.dart';

/// Coworkers assigned to one dated occurrence of a work shift.
///
/// Recurring shifts keep occurrence assignments separately so importing a
/// roster date never changes coworker names across the whole series.
class WorkOccurrenceCoworkers {
  WorkOccurrenceCoworkers({
    required this.shiftItemId,
    required this.occurrenceDate,
    required this.rosterCode,
    this.employerName,
    required Iterable<String> coworkers,
    this.historical = false,
    Iterable<RosterAssociation> associations = const [],
    String? originalRosterCode,
    String? originalEmployerName,
  }) : coworkers = List.unmodifiable(_normalizeCoworkers(coworkers)),
       originalRosterCode = originalRosterCode ?? rosterCode,
       originalEmployerName = originalEmployerName ?? employerName ?? '',
       associations = List.unmodifiable(associations) {
    if (shiftItemId.trim().isEmpty ||
        shiftItemId.length > 256 ||
        rosterCode.trim().isEmpty ||
        rosterCode.length > 128 ||
        this.originalRosterCode.trim().isEmpty ||
        this.originalRosterCode.length > 128 ||
        this.originalEmployerName.length > 512 ||
        (employerName?.length ?? 0) > 512 ||
        !occurrenceDate.isValid ||
        this.coworkers.length > 500 ||
        this.coworkers.any((name) => name.length > 256)) {
      throw const FormatException('Occurrence coworkers are invalid.');
    }
    if (this.associations.length > 500) {
      throw const FormatException('Too many assignment links for one shift.');
    }
    final names = this.coworkers.map(_nameKey).toSet();
    final seen = <(String, String)>{};
    for (final row in this.associations) {
      row.validate();
      final needsName =
          row.isDirectFor(rosterCode) ||
          (row.confidence == AssociationConfidence.confirmed &&
              row.decision == CrewDecision.unreviewed &&
              row.rosterVersion.isEmpty);
      if ((needsName && !names.contains(_nameKey(row.name))) ||
          !seen.add((row.workerKey, row.code.trim().toUpperCase()))) {
        throw const FormatException('Invalid or duplicate worker assignment.');
      }
    }
  }

  /// An edited code must never inherit a prior correction's worker list.
  static bool isCorrectedCell(ScheduleItem item) {
    final source = item.importProvenance;
    final code = item.code?.trim();
    return source != null &&
        source.uid == item.id &&
        source.uid.startsWith('roster-correction-') &&
        source.sourceText.startsWith('Roster cell ') &&
        code != null &&
        code.isNotEmpty &&
        source.sourceText.endsWith(' corrected to $code');
  }

  /// The original one-off event is the only safe target. Used on both
  /// encrypted restore and first read of an installed schedule.
  static WorkOccurrenceCoworkers? fromLegacyItem(ScheduleItem item) {
    final source = item.importProvenance;
    final code = item.code?.trim();
    final isRosterSource =
        source != null &&
        (source.format == 'Shift & Study CSV v1' ||
            (const {
                  'pdf-ocr',
                  'csv-roster-table',
                  'xlsx-roster-table',
                  'image-ocr',
                }.contains(source.format) &&
                source.sourceText.startsWith('Roster cell ') &&
                ((source.uid.startsWith('roster-cell-') &&
                        item.id.startsWith('roster-ocr-')) ||
                    isCorrectedCell(item))));
    if (source == null ||
        !isRosterSource ||
        source.sourceText.trim().isEmpty ||
        item.kind != ScheduleKind.work ||
        (item.workCategory != WorkCategory.shift &&
            item.workCategory != WorkCategory.callOut) ||
        item.recurrence != null ||
        item.hasNoTime ||
        code == null ||
        code.isEmpty ||
        code.length > 128 ||
        item.id.trim().isEmpty ||
        item.id.length > 256 ||
        (item.employerName?.length ?? 0) > 512 ||
        item.coworkers.length > 500 ||
        item.coworkers.any((name) => name.length > 256) ||
        item.coworkers.isEmpty) {
      return null;
    }
    return WorkOccurrenceCoworkers(
      shiftItemId: item.id,
      occurrenceDate: item.startDate,
      rosterCode: code,
      employerName: item.employerName,
      coworkers: item.coworkers,
    );
  }

  final String shiftItemId;
  final CivilDate occurrenceDate;
  final String rosterCode;
  final String? employerName;
  final List<String> coworkers;
  final List<RosterAssociation> associations;
  final String originalRosterCode;
  final bool historical;

  /// A source ID alone does not establish that an edited shift still has
  /// this occurrence. Use the same check for capture, restore and display.
  bool belongsTo(ScheduleItem shift) {
    if (shift.id != shiftItemId ||
        shift.kind != ScheduleKind.work ||
        (shift.workCategory != WorkCategory.shift &&
            shift.workCategory != WorkCategory.callOut) ||
        shift.hasNoTime ||
        shift.intervals.isEmpty ||
        shift.code?.trim().toUpperCase() != rosterCode.trim().toUpperCase() ||
        shift.employerName?.trim().toLowerCase() !=
            employerName?.trim().toLowerCase()) {
      return false;
    }
    final repeat = shift.recurrence;
    final date = occurrenceDate;
    if (repeat == null) return date == shift.startDate;
    return date.compareTo(shift.startDate) >= 0 &&
        (repeat.until == null || date.compareTo(repeat.until!) <= 0) &&
        repeat.weekdays.contains(date.weekday) &&
        !repeat.exceptionDates.contains(date);
  }

  WorkOccurrenceCoworkers asHistory() => WorkOccurrenceCoworkers(
    shiftItemId: shiftItemId,
    occurrenceDate: occurrenceDate,
    rosterCode: rosterCode,
    employerName: employerName,
    coworkers: coworkers,
    associations: associations,
    originalRosterCode: originalRosterCode,
    originalEmployerName: originalEmployerName,
    historical: true,
  );
  final String originalEmployerName;

  /// A later shift edit may refresh copied labels, but is never evidence
  /// that a historical roster also applies to the edited scope.
  bool get matchesCurrentScope =>
      !historical &&
      originalRosterCode.trim().toUpperCase() ==
          rosterCode.trim().toUpperCase() &&
      originalEmployerName.trim() == (employerName ?? '').trim();

  static String _nameKey(String value) =>
      value.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();

  /// Existing rows are arrays of names. Rich records retain those names
  /// separately so same-name workers never collapse into one identity.
  Object get payload => associations.isEmpty && !historical
      ? coworkers
      : {
          'version': 1,
          if (historical) 'historical': true,
          'originalRosterCode': originalRosterCode,
          'originalEmployerName': originalEmployerName,
          'names': coworkers,
          if (associations.isNotEmpty)
            'associations': [for (final row in associations) row.toJson()],
        };

  static List<RosterAssociation> readAssociations(Object? raw) {
    if (raw is! List || raw.isEmpty || raw.length > 500) {
      throw const FormatException('Invalid worker assignments.');
    }
    return [
      for (final row in raw)
        if (row is Map<String, dynamic>)
          RosterAssociation.fromJson(row)
        else
          throw const FormatException('Invalid worker assignment.'),
    ];
  }

  static ({
    List<String> names,
    bool historical,
    List<RosterAssociation> associations,
    String? originalRosterCode,
    String? originalEmployerName,
  })
  readPayload(Object? value) {
    List<RosterAssociation> rows = const [];
    bool historical = false;
    String? originalRosterCode;
    String? originalEmployerName;
    if (value is Map<String, dynamic> && value['version'] == 1) {
      final code = value['originalRosterCode'];
      final employer = value['originalEmployerName'];
      if (code is! String || employer is! String) {
        throw const FormatException('Invalid assignment scope.');
      }
      originalRosterCode = code;
      originalEmployerName = employer;
      historical = value['historical'] == true;
      if (!historical || value.containsKey('associations')) {
        rows = readAssociations(value['associations']);
      }
      value = value['names'];
    }
    if (value is! List || value.any((name) => name is! String)) {
      throw const FormatException('Stored occurrence coworkers are invalid.');
    }
    return (
      names: value.cast<String>(),
      historical: historical,
      associations: rows,
      originalRosterCode: originalRosterCode,
      originalEmployerName: originalEmployerName,
    );
  }

  /// A name-only correction can retain already-linked workers still present.
  /// It must never assign historical evidence to a new or renamed worker.
  WorkOccurrenceCoworkers retaining(
    Iterable<RosterAssociation> previous, {
    String? originalRosterCode,
    String? originalEmployerName,
  }) {
    final names = coworkers.map(_nameKey).toSet();
    return WorkOccurrenceCoworkers(
      shiftItemId: shiftItemId,
      occurrenceDate: occurrenceDate,
      rosterCode: rosterCode,
      employerName: employerName,
      originalRosterCode: originalRosterCode,
      originalEmployerName: originalEmployerName,
      coworkers: coworkers,
      associations: previous.where(
        (row) =>
            !row.isDirectFor(rosterCode) || names.contains(_nameKey(row.name)),
      ),
    );
  }
}

List<String> _normalizeCoworkers(Iterable<String> coworkers) {
  final result = <String>[];
  for (final raw in coworkers) {
    final name = raw.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (name.isEmpty ||
        result.any((saved) => saved.toLowerCase() == name.toLowerCase())) {
      continue;
    }
    result.add(name);
  }
  return result;
}
