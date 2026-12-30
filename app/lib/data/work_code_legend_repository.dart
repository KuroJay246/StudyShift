import 'dart:convert';

import 'package:drift/drift.dart' show Value;

import '../domain/roster_association.dart';
import '../domain/schedule.dart';
import '../domain/work_code_legend.dart';
import 'schedule_database.dart';

class WorkCodeLegendRepository {
  const WorkCodeLegendRepository(this.database);

  final ScheduleDatabase database;

  Stream<List<WorkCodeLegend>> watchItems() =>
      database.select(database.workCodeLegendRows).watch().map(_sorted);

  Future<List<WorkCodeLegend>> getItems() async =>
      _sorted(await database.select(database.workCodeLegendRows).get());

  Future<void> save(WorkCodeLegend entry) async {
    entry.validateAssignmentRole();
    final employer = entry.employer.trim();
    final code = entry.code.trim();
    final assignmentDetails = entry.assignmentDetails.trim();
    final windows = entry.timeWindows;
    if (entry.id.trim().isEmpty ||
        code.isEmpty ||
        windows.length > 2 ||
        windows.any((window) => !window.isValid) ||
        !_validEffectivePeriod(entry) ||
        (windows.isEmpty &&
            ((entry.startMinute == null) != (entry.endMinute == null)))) {
      throw const FormatException('Enter a code and check the time range.');
    }
    if (entry.id.length > 256 ||
        employer.length > 512 ||
        code.length > 128 ||
        assignmentDetails.length > 4000) {
      throw const FormatException('A shift legend field is too long.');
    }
    final flightIds = _normalizeFlightIds(entry.flightIds);

    final rows = await database.select(database.workCodeLegendRows).get();
    final existingItems = rows.map(_fromRow).toList(growable: false);
    final duplicate = existingItems.any(
      (existing) =>
          existing.id != entry.id &&
          existing.employer.trim().toLowerCase() == employer.toLowerCase() &&
          existing.code.trim().toUpperCase() == code.toUpperCase() &&
          existing.effectiveStartDate == entry.effectiveStartDate &&
          existing.effectiveEndDate == entry.effectiveEndDate &&
          (existing.timeWindows.isEmpty ||
              entry.timeWindows.isEmpty ||
              _sameDefinitionContent(existing, entry)),
    );
    if (duplicate) {
      throw const FormatException(
        'That code already exists for this employer.',
      );
    }
    await database
        .into(database.workCodeLegendRows)
        .insertOnConflictUpdate(
          WorkCodeLegendRowsCompanion.insert(
            id: entry.id,
            employer: employer,
            code: code,
            meaning: assignmentDetails,
            startMinute: Value(entry.startMinute),
            endMinute: Value(entry.endMinute),
            flightIdsJson: Value(
              _encodeReferences(flightIds, entry.assignmentRole),
            ),
            timeWindowsJson: Value(_encodeTimeWindows(windows)),
            effectiveStartDate: Value(entry.effectiveStartDate?.toString()),
            effectiveEndDate: Value(entry.effectiveEndDate?.toString()),
          ),
        );
  }

  Future<void> delete(String id) => (database.delete(
    database.workCodeLegendRows,
  )..where((row) => row.id.equals(id))).go();

  Future<void> restoreItems(
    List<WorkCodeLegend> entries, {
    required bool replaceExisting,
  }) async {
    // Validate the complete set before writing any restored rows.
    final seenIds = <String>{};
    for (final entry in entries) {
      entry.validateAssignmentRole();
      final code = entry.code.trim().toUpperCase();
      final windows = entry.timeWindows;
      if (entry.id.trim().isEmpty ||
          code.isEmpty ||
          entry.assignmentDetails.length > 4000 ||
          _normalizeFlightIds(entry.flightIds).length !=
              entry.flightIds.length ||
          windows.length > 2 ||
          windows.any((window) => !window.isValid) ||
          !entry.hasValidLegacyTimeEndpoints ||
          !_validEffectivePeriod(entry) ||
          !seenIds.add(entry.id)) {
        throw const FormatException('Backup roster codes are invalid.');
      }
    }
    await database.transaction(() async {
      if (replaceExisting) {
        await database.delete(database.workCodeLegendRows).go();
      }
      for (final entry in entries) {
        final windows = entry.timeWindows;
        final existingRows = await database
            .select(database.workCodeLegendRows)
            .get();
        final existing = existingRows.map(_fromRow).toList(growable: false);
        final sameId = existing.where((row) => row.id == entry.id);
        if (sameId.isNotEmpty && !_sameDefinitionContent(sameId.first, entry)) {
          throw const FormatException(
            'A backup roster code conflicts with a saved definition ID.',
          );
        }
        final duplicate = existing.any(
          (row) =>
              (row.id == entry.id && _sameDefinitionContent(row, entry)) ||
              (row.id != entry.id &&
                  row.employer.trim().toLowerCase() ==
                      entry.employer.trim().toLowerCase() &&
                  row.code.trim().toUpperCase() ==
                      entry.code.trim().toUpperCase() &&
                  _sameDefinitionContent(row, entry)),
        );
        if (duplicate) continue;
        await database
            .into(database.workCodeLegendRows)
            .insertOnConflictUpdate(
              WorkCodeLegendRowsCompanion.insert(
                id: entry.id,
                employer: entry.employer.trim(),
                code: entry.code.trim(),
                meaning: entry.assignmentDetails.trim(),
                startMinute: Value(entry.startMinute),
                endMinute: Value(entry.endMinute),
                flightIdsJson: Value(
                  _encodeReferences(
                    _normalizeFlightIds(entry.flightIds),
                    entry.assignmentRole,
                  ),
                ),
                timeWindowsJson: Value(_encodeTimeWindows(windows)),
                effectiveStartDate: Value(entry.effectiveStartDate?.toString()),
                effectiveEndDate: Value(entry.effectiveEndDate?.toString()),
              ),
            );
      }
    });
  }

  List<WorkCodeLegend> _sorted(List<WorkCodeLegendRow> rows) =>
      rows.map(_fromRow).toList()..sort((a, b) {
        final employer = a.employer.toLowerCase().compareTo(
          b.employer.toLowerCase(),
        );
        if (employer != 0) return employer;
        final code = a.code.toLowerCase().compareTo(b.code.toLowerCase());
        if (code != 0) return code;
        final aStart = a.effectiveStartDate;
        final bStart = b.effectiveStartDate;
        if (aStart == null) return bStart == null ? 0 : -1;
        if (bStart == null) return 1;
        return aStart.compareTo(bStart);
      });

  WorkCodeLegend _fromRow(WorkCodeLegendRow row) {
    final (references, role) = _decodeReferences(row.flightIdsJson);
    return WorkCodeLegend(
      id: row.id,
      employer: row.employer,
      code: row.code,
      assignmentDetails: row.meaning,
      startMinute: row.startMinute,
      endMinute: row.endMinute,
      flightIds: references,
      assignmentRole: role,
      timeWindows: _decodeTimeWindows(
        row.timeWindowsJson,
        canUseLegacyTimeRange:
            row.startMinute != null &&
            row.endMinute != null &&
            row.startMinute! >= 0 &&
            row.startMinute! < 1440 &&
            row.endMinute! >= 0 &&
            row.endMinute! < 1440,
      ),
      effectiveStartDate: _readDate(row.effectiveStartDate),
      effectiveEndDate: _readDate(row.effectiveEndDate),
    )..validateAssignmentRole();
  }

  static bool _validEffectivePeriod(WorkCodeLegend entry) {
    final start = entry.effectiveStartDate;
    final end = entry.effectiveEndDate;
    return (start == null || start.isValid) &&
        (end == null || end.isValid) &&
        (start == null || end == null || start.compareTo(end) <= 0);
  }

  static bool _sameDefinitionContent(
    WorkCodeLegend left,
    WorkCodeLegend right,
  ) {
    if (left.employer.trim().toLowerCase() !=
            right.employer.trim().toLowerCase() ||
        left.assignmentRole != right.assignmentRole ||
        left.code.trim().toUpperCase() != right.code.trim().toUpperCase() ||
        left.effectiveStartDate != right.effectiveStartDate ||
        left.effectiveEndDate != right.effectiveEndDate) {
      return false;
    }
    if (left.assignmentDetails.trim() != right.assignmentDetails.trim() ||
        left.flightIds
            .map((id) => id.trim().toUpperCase())
            .toSet()
            .difference(
              right.flightIds.map((id) => id.trim().toUpperCase()).toSet(),
            )
            .isNotEmpty ||
        right.flightIds
            .map((id) => id.trim().toUpperCase())
            .toSet()
            .difference(
              left.flightIds.map((id) => id.trim().toUpperCase()).toSet(),
            )
            .isNotEmpty) {
      return false;
    }
    int compareWindows(WorkCodeTimeWindow a, WorkCodeTimeWindow b) {
      final start = a.startMinute.compareTo(b.startMinute);
      if (start != 0) return start;
      final end = a.endMinute.compareTo(b.endMinute);
      if (end != 0) return end;
      return a.endDayOffset.compareTo(b.endDayOffset);
    }

    final leftWindows = [...left.timeWindows]..sort(compareWindows);
    final rightWindows = [...right.timeWindows]..sort(compareWindows);
    return leftWindows.length == rightWindows.length &&
        List.generate(
          leftWindows.length,
          (index) => index,
        ).every((index) => leftWindows[index] == rightWindows[index]);
  }

  CivilDate? _readDate(String? value) {
    if (value == null || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) {
      return null;
    }
    final parts = value.split('-').map(int.parse).toList(growable: false);
    final date = CivilDate(parts[0], parts[1], parts[2]);
    return date.isValid ? date : null;
  }

  static List<String> _normalizeFlightIds(List<String> values) {
    final result = <String>[];
    final seen = <String>{};
    for (final raw in values) {
      final id = raw.trim();
      if (id.isEmpty) continue;
      if (id.length > 32) {
        throw const FormatException('Check the associated work references.');
      }
      if (!seen.add(id.toUpperCase())) continue;
      result.add(id);
    }
    if (result.length > 100) {
      throw const FormatException(
        'A shift code can have up to 100 related references.',
      );
    }
    return result;
  }

  // Keep the original JSON array for legacy definitions. The optional role
  // and its references are committed atomically in the same legend row.
  static String _encodeReferences(List<String> ids, AssignmentRole? role) =>
      jsonEncode(
        role == null
            ? ids
            : {
                'version': 1,
                'references': ids,
                'assignmentRole': role.toJson(),
              },
      );

  static (List<String>, AssignmentRole?) _decodeReferences(String source) {
    Object? decoded;
    try {
      decoded = jsonDecode(source);
    } on FormatException {
      throw const FormatException(
        'Saved shift-code references are unreadable. No backup was created.',
      );
    }
    AssignmentRole? role;
    if (decoded is Map<String, dynamic>) {
      final payload = decoded['assignmentRole'];
      if (decoded['version'] != 1 || payload is! Map<String, dynamic>) {
        throw const FormatException('Unsupported assignment role format.');
      }
      role = AssignmentRole.fromJson(payload);
      decoded = decoded['references'];
    }
    if (decoded is! List || decoded.any((value) => value is! String)) {
      throw const FormatException(
        'Saved shift-code references have an unsupported format. No backup was created.',
      );
    }
    return (_normalizeFlightIds(decoded.cast<String>()), role);
  }

  static String _encodeTimeWindows(List<WorkCodeTimeWindow> windows) =>
      jsonEncode([
        for (final window in windows)
          {
            'startMinute': window.startMinute,
            'endMinute': window.endMinute,
            'endDayOffset': window.endDayOffset,
          },
      ]);

  static List<WorkCodeTimeWindow> _decodeTimeWindows(
    String source, {
    required bool canUseLegacyTimeRange,
  }) {
    dynamic decoded;
    try {
      decoded = jsonDecode(source);
    } on FormatException {
      if (canUseLegacyTimeRange) return const [];
      throw const FormatException(
        'Saved shift-code times are unreadable. No backup was created.',
      );
    }
    if (decoded is! List || decoded.length > 2) {
      throw const FormatException(
        'Saved shift-code times have an unsupported format. No backup was created.',
      );
    }
    final windows = <WorkCodeTimeWindow>[];
    for (final value in decoded) {
      if (value is! Map ||
          value['startMinute'] is! int ||
          value['endMinute'] is! int ||
          value['endDayOffset'] is! int) {
        throw const FormatException(
          'A saved shift-code time is incomplete. No backup was created.',
        );
      }
      final window = WorkCodeTimeWindow(
        startMinute: value['startMinute'] as int,
        endMinute: value['endMinute'] as int,
        endDayOffset: value['endDayOffset'] as int,
      );
      if (!window.isValid) {
        throw const FormatException(
          'A saved shift-code time is invalid. No backup was created.',
        );
      }
      windows.add(window);
    }
    return windows;
  }
}
