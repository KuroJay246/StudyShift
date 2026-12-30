import 'dart:convert';

import 'package:drift/drift.dart';

import '../domain/schedule.dart';
import '../domain/work_occurrence_coworkers.dart';
import 'schedule_database.dart';
import 'schedule_repository.dart';

class WorkOccurrenceCoworkerRepository {
  const WorkOccurrenceCoworkerRepository(this.database);

  final ScheduleDatabase database;

  Stream<List<WorkOccurrenceCoworkers>> watchAll() => database
      .select(database.workOccurrenceCoworkerRows)
      .watch()
      .map((rows) => rows.map(_fromRow).toList(growable: false));

  Future<List<WorkOccurrenceCoworkers>> getAll() async =>
      (await database.select(database.workOccurrenceCoworkerRows).get())
          .map(_fromRow)
          .toList(growable: false);

  Future<WorkOccurrenceCoworkers?> getForOccurrence(
    String shiftItemId,
    CivilDate date,
  ) async {
    final row =
        await (database.select(database.workOccurrenceCoworkerRows)..where(
              (record) =>
                  record.shiftItemId.equals(shiftItemId) &
                  record.occurrenceDate.equals(date.toString()),
            ))
            .getSingleOrNull();
    return row == null ? null : _fromRow(row);
  }

  /// Recover only the original dated, source-identified shift from a legacy
  /// backup. Existing dated assignments, including empty ones, take precedence.
  Future<void> restoreLegacyItemCoworkers(List<ScheduleItem> items) async {
    await database.transaction(() async {
      for (final item in items) {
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
                        (source.uid.startsWith('roster-correction-') &&
                            item.id == source.uid))));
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
          continue;
        }
        final assignment = WorkOccurrenceCoworkers(
          shiftItemId: item.id,
          occurrenceDate: item.startDate,
          rosterCode: code,
          employerName: item.employerName,
          coworkers: item.coworkers,
        );
        await _insertIgnoringExisting(assignment);
      }
    });
  }

  Future<void> _insertIgnoringExisting(
    WorkOccurrenceCoworkers assignment,
  ) async {
    await database
        .into(database.workOccurrenceCoworkerRows)
        .insert(
          WorkOccurrenceCoworkerRowsCompanion.insert(
            shiftItemId: assignment.shiftItemId,
            occurrenceDate: assignment.occurrenceDate.toString(),
            rosterCode: assignment.rosterCode,
            employerName: Value(assignment.employerName),
            coworkersJson: jsonEncode(assignment.payload),
          ),
          mode: InsertMode.insertOrIgnore,
        );
  }

  Future<void> restoreItems(
    List<WorkOccurrenceCoworkers> assignments, {
    required bool replaceExisting,
  }) async {
    final keys = assignments
        .map((entry) => '${entry.shiftItemId}|${entry.occurrenceDate}')
        .toSet();
    if (keys.length != assignments.length) {
      throw const FormatException('Backup shift coworkers are invalid.');
    }
    await database.transaction(() async {
      if (replaceExisting) {
        await database.delete(database.workOccurrenceCoworkerRows).go();
      }
      final shifts = {
        for (final item in await ScheduleRepository(database).getItems())
          item.id: item,
      };
      for (final assignment in assignments) {
        final shift = shifts[assignment.shiftItemId];
        // A merge can legitimately skip a shift whose ID already belongs to a
        // different local event. Never attach that roster data to another row.
        if (shift == null && !replaceExisting) continue;
        if (shift == null ||
            (!assignment.historical && !assignment.belongsTo(shift))) {
          throw const FormatException('Backup shift coworkers are invalid.');
        }
        if (!replaceExisting) {
          final current = await getForOccurrence(
            assignment.shiftItemId,
            assignment.occurrenceDate,
          );
          if (current != null) {
            if (assignment.historical || current.historical) {
              final previous = current.asHistory();
              if (current.rosterCode != assignment.rosterCode ||
                  current.employerName != assignment.employerName ||
                  jsonEncode(previous.payload) !=
                      jsonEncode(assignment.asHistory().payload) ||
                  (current.historical != assignment.historical &&
                      current.belongsTo(shift))) {
                throw const FormatException(
                  'Saved coworker history conflicts with this backup. No changes were made.',
                );
              }
              continue;
            }
            // Older backups have no authority to remove assignment evidence.
            if (current.associations.isNotEmpty &&
                assignment.associations.isEmpty) {
              continue;
            }
            if (assignment.associations.isNotEmpty &&
                (jsonEncode(current.coworkers) !=
                        jsonEncode(assignment.coworkers) ||
                    (current.associations.isNotEmpty &&
                        jsonEncode(current.payload) !=
                            jsonEncode(assignment.payload)))) {
              throw const FormatException(
                'A roster assignment conflicts with saved coworkers. '
                'Review the shift before restoring this backup.',
              );
            }
          }
        }
        await database
            .into(database.workOccurrenceCoworkerRows)
            .insertOnConflictUpdate(
              WorkOccurrenceCoworkerRowsCompanion.insert(
                shiftItemId: assignment.shiftItemId,
                occurrenceDate: assignment.occurrenceDate.toString(),
                rosterCode: assignment.rosterCode,
                employerName: Value(assignment.employerName),
                coworkersJson: jsonEncode(assignment.payload),
              ),
            );
      }
    });
  }

  WorkOccurrenceCoworkers _fromRow(WorkOccurrenceCoworkerRow row) {
    final decoded = WorkOccurrenceCoworkers.readPayload(
      jsonDecode(row.coworkersJson),
    );
    return WorkOccurrenceCoworkers(
      shiftItemId: row.shiftItemId,
      occurrenceDate: _parseDate(row.occurrenceDate),
      rosterCode: row.rosterCode,
      employerName: row.employerName,
      coworkers: decoded.names,
      historical: decoded.historical,
      associations: decoded.associations,
      originalRosterCode: decoded.originalRosterCode,
      originalEmployerName: decoded.originalEmployerName,
    );
  }

  CivilDate _parseDate(String value) {
    final parts = value.split('-');
    if (parts.length != 3) {
      throw const FormatException('Stored occurrence date is invalid.');
    }
    final date = CivilDate(
      int.tryParse(parts[0]) ?? 0,
      int.tryParse(parts[1]) ?? 0,
      int.tryParse(parts[2]) ?? 0,
    );
    if (!date.isValid) {
      throw const FormatException('Stored occurrence date is invalid.');
    }
    return date;
  }
}
