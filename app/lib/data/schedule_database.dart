import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:flutter/foundation.dart';

import '../domain/schedule.dart';
import '../domain/work_occurrence_coworkers.dart';
import '../platform/web_preview_environment.dart';

part 'schedule_database.g.dart';

class AcademicTermRows extends Table {
  TextColumn get id => text()();
  TextColumn get institution => text()();
  TextColumn get name => text()();
  TextColumn get startDate => text()();
  TextColumn get endDate => text()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

class ScheduleImportHistoryRows extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get sourceType => text()();
  TextColumn get importedAt => text()();
  TextColumn get parserVersion => text()();
  IntColumn get proposedCount => integer()();
  IntColumn get acceptedCount => integer()();
  IntColumn get rejectedCount => integer()();
  IntColumn get skippedCount => integer()();
  IntColumn get warningsCount => integer()();
}

class ScheduleRows extends Table {
  TextColumn get id => text()();
  IntColumn get kind => integer()();
  TextColumn get title => text()();
  TextColumn get startDate => text()();
  TextColumn get timeZoneId => text().nullable()();
  TextColumn get code => text().nullable()();
  TextColumn get codeMeaning => text().nullable()();
  TextColumn get employerName => text().nullable()();
  TextColumn get departmentName => text().nullable()();
  TextColumn get jobRole => text().nullable()();
  TextColumn get location => text().nullable()();
  TextColumn get notes => text().nullable()();
  TextColumn get reportingInstruction => text().nullable()();
  TextColumn get supervisorName => text().nullable()();
  TextColumn get supervisorPhone => text().nullable()();
  TextColumn get contactName => text().nullable()();
  TextColumn get contactPhone => text().nullable()();
  TextColumn get coworkersJson => text().withDefault(const Constant('[]'))();
  TextColumn get academicTermId => text().nullable().references(
    AcademicTermRows,
    #id,
    onDelete: KeyAction.setNull,
  )();
  TextColumn get weekdays => text().nullable()();
  TextColumn get untilDate => text().nullable()();
  TextColumn get exceptionDates => text().nullable()();
  BoolColumn get isDayOff => boolean().withDefault(const Constant(false))();
  IntColumn get workCategory => integer().nullable()();
  IntColumn get deadlineType => integer().nullable()();
  BoolColumn get allDay => boolean().withDefault(const Constant(false))();
  TextColumn get importFormat => text().nullable()();
  TextColumn get importUid => text().nullable()();
  TextColumn get importSourceName => text().nullable()();
  TextColumn get importSourceText => text().nullable()();
  TextColumn get importedAt => text().nullable()();
  IntColumn get reminderMinutesBefore => integer().nullable()();
  BoolColumn get isCompleted => boolean().withDefault(const Constant(false))();
  TextColumn get actualIntervalsJson => text().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

class IntervalRows extends Table {
  IntColumn get rowId => integer().autoIncrement()();
  TextColumn get itemId =>
      text().references(ScheduleRows, #id, onDelete: KeyAction.cascade)();
  IntColumn get startDayOffset => integer()();
  IntColumn get startMinute => integer()();
  IntColumn get endDayOffset => integer()();
  IntColumn get endMinute => integer()();
  TextColumn get startFoldChoice => text().nullable()();
  TextColumn get endFoldChoice => text().nullable()();
}

class WorkOvertimeRows extends Table {
  TextColumn get shiftItemId =>
      text().references(ScheduleRows, #id, onDelete: KeyAction.cascade)();
  TextColumn get occurrenceDate => text()();
  IntColumn get minutes => integer()();
  BoolColumn get isCompleted => boolean().withDefault(const Constant(false))();
  TextColumn get completedAt => text().nullable()();
  BoolColumn get mealAllowanceReceived =>
      boolean().withDefault(const Constant(false))();
  BoolColumn get doubleDay => boolean().withDefault(const Constant(false))();
  TextColumn get actualWorkingTimes => text().nullable()();
  TextColumn get flightAssignment => text().nullable()();
  TextColumn get supervisorName => text().nullable()();
  TextColumn get submissionStatus =>
      text().withDefault(const Constant('draft'))();
  TextColumn get notes => text().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {shiftItemId, occurrenceDate};
}

class WorkFinishTimeCorrectionRows extends Table {
  TextColumn get id => text()();
  TextColumn get shiftItemId =>
      text().references(ScheduleRows, #id, onDelete: KeyAction.cascade)();
  TextColumn get occurrenceDate => text()();
  TextColumn get previousCompletedAt => text()();
  TextColumn get correctedCompletedAt => text()();
  TextColumn get correctedAt => text()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

class WorkOccurrenceCoworkerRows extends Table {
  TextColumn get shiftItemId =>
      text().references(ScheduleRows, #id, onDelete: KeyAction.cascade)();
  TextColumn get occurrenceDate => text()();
  TextColumn get rosterCode => text()();
  TextColumn get employerName => text().nullable()();
  TextColumn get coworkersJson => text()();

  @override
  Set<Column<Object>> get primaryKey => {shiftItemId, occurrenceDate};
}

class WorkSessionRows extends Table {
  TextColumn get id => text()();
  TextColumn get scheduleItemId => text().nullable().references(
    ScheduleRows,
    #id,
    onDelete: KeyAction.setNull,
  )();
  TextColumn get occurrenceDate => text()();
  TextColumn get title => text()();
  IntColumn get category => integer()();
  TextColumn get employerName => text().nullable()();
  TextColumn get code => text().nullable()();
  TextColumn get timeZoneId => text().nullable()();
  TextColumn get supervisorName => text().nullable()();
  TextColumn get coworkersJson => text().withDefault(const Constant('[]'))();
  TextColumn get intervalsJson => text()();
  TextColumn get completedAt => text().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

class WorkCodeLegendRows extends Table {
  TextColumn get id => text()();
  TextColumn get employer => text()();
  TextColumn get code => text()();
  TextColumn get meaning => text()();
  IntColumn get startMinute => integer().nullable()();
  IntColumn get endMinute => integer().nullable()();
  TextColumn get flightIdsJson => text().withDefault(const Constant('[]'))();
  TextColumn get timeWindowsJson => text().withDefault(const Constant('[]'))();
  TextColumn get effectiveStartDate => text().nullable()();
  TextColumn get effectiveEndDate => text().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

class SupervisorProfileRows extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get type => text()();
  TextColumn get phone => text().nullable()();
  TextColumn get notes => text().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

class PreferenceRows extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();
  @override
  Set<Column<Object>> get primaryKey => {key};
}

@DriftDatabase(
  tables: [
    ScheduleRows,
    IntervalRows,
    PreferenceRows,
    WorkCodeLegendRows,
    AcademicTermRows,
    ScheduleImportHistoryRows,
    SupervisorProfileRows,
    WorkOvertimeRows,
    WorkFinishTimeCorrectionRows,
    WorkOccurrenceCoworkerRows,
    WorkSessionRows,
  ],
)
class ScheduleDatabase extends _$ScheduleDatabase {
  ScheduleDatabase()
    : super(
        kIsWeb
            ? driftDatabase(
                name: WebPreviewEnvironment.databaseName,
                web: DriftWebOptions(
                  sqlite3Wasm: Uri.parse('sqlite3.wasm'),
                  driftWorker: Uri.parse('drift_worker.js'),
                ),
              )
            : driftDatabase(name: 'shift_study'),
      );
  ScheduleDatabase.forTesting(super.executor);

  @override
  int get schemaVersion => 35;

  // Assignment revisions pin an immutable profile revision. Removing a
  // schedule entry must not cascade to user-owned estimate inputs.
  Future<void> _createPayHistory() async {
    await customStatement('''
      CREATE TABLE IF NOT EXISTS pay_profile_rows (
        profile_id TEXT NOT NULL,
        revision INTEGER NOT NULL CHECK (revision > 0),
        payload TEXT NOT NULL,
        PRIMARY KEY (profile_id, revision)
      )
    ''');
    await customStatement('''
      CREATE TABLE IF NOT EXISTS pay_assignment_rows (
        link TEXT NOT NULL,
        revision INTEGER NOT NULL CHECK (revision > 0),
        profile_id TEXT NOT NULL,
        profile_revision INTEGER NOT NULL,
        payload TEXT NOT NULL,
        PRIMARY KEY (link, revision),
        FOREIGN KEY (profile_id, profile_revision)
          REFERENCES pay_profile_rows (profile_id, revision)
      )
    ''');
  }

  // Independent evidence, deliberately without a cascading schedule FK.
  // A removed or edited shift must not rewrite the original transcription.
  Future<void> _createHourHistory() => customStatement('''
    CREATE TABLE IF NOT EXISTS hour_document_rows (
      document_id TEXT NOT NULL,
      revision INTEGER NOT NULL CHECK (revision > 0),
      payload TEXT NOT NULL,
      PRIMARY KEY (document_id, revision)
    )
  ''');

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
      await _createHourHistory();
      await _createPayHistory();
      await customStatement('''
        CREATE UNIQUE INDEX IF NOT EXISTS work_session_schedule_occurrence_uq
        ON work_session_rows (schedule_item_id, occurrence_date)
        WHERE schedule_item_id IS NOT NULL
      ''');
    },
    onUpgrade: (m, from, to) async {
      if (from < 2) await m.addColumn(scheduleRows, scheduleRows.timeZoneId);
      if (from < 3) {
        await m.addColumn(intervalRows, intervalRows.startFoldChoice);
        await m.addColumn(intervalRows, intervalRows.endFoldChoice);
      }
      if (from < 4) {
        await m.addColumn(scheduleRows, scheduleRows.exceptionDates);
      }
      if (from < 5) {
        await m.addColumn(scheduleRows, scheduleRows.workCategory);
        await customStatement('''
          UPDATE schedule_rows
          SET work_category = CASE
            WHEN kind = 0 AND is_day_off = 1 THEN 4
            WHEN kind = 0 THEN 0
            ELSE NULL
          END
        ''');
      }
      if (from < 6) {
        await m.addColumn(scheduleRows, scheduleRows.deadlineType);
        await customStatement('''
          UPDATE schedule_rows
          SET deadline_type = 1
          WHERE kind = 3
        ''');
      }
      if (from < 7) {
        await m.addColumn(scheduleRows, scheduleRows.allDay);
        await m.addColumn(scheduleRows, scheduleRows.importFormat);
        await m.addColumn(scheduleRows, scheduleRows.importUid);
        await m.addColumn(scheduleRows, scheduleRows.importSourceName);
        await m.addColumn(scheduleRows, scheduleRows.importSourceText);
        await m.addColumn(scheduleRows, scheduleRows.importedAt);
      }
      if (from < 8) {
        await m.addColumn(scheduleRows, scheduleRows.reminderMinutesBefore);
      }
      if (from < 9) {
        await m.addColumn(scheduleRows, scheduleRows.reportingInstruction);
      }
      if (from < 10) {
        await m.addColumn(scheduleRows, scheduleRows.codeMeaning);
      }
      if (from < 11) {
        await m.addColumn(scheduleRows, scheduleRows.isCompleted);
      }
      if (from < 12) {
        await m.addColumn(scheduleRows, scheduleRows.supervisorName);
        await m.addColumn(scheduleRows, scheduleRows.supervisorPhone);
        await m.addColumn(scheduleRows, scheduleRows.contactName);
        await m.addColumn(scheduleRows, scheduleRows.contactPhone);
      }
      if (from < 13) {
        await m.addColumn(scheduleRows, scheduleRows.employerName);
        await m.createTable(workCodeLegendRows);
      }
      if (from < 14) {
        await m.createTable(academicTermRows);
        await m.addColumn(scheduleRows, scheduleRows.academicTermId);
      }
      // A work-code table first appears in v13. When creating it from an older
      // schema, Drift uses the current table declaration (already v16), so
      // only add these columns to databases that already had the table.
      if (from >= 13 && from < 15) {
        await m.addColumn(workCodeLegendRows, workCodeLegendRows.startMinute);
        await m.addColumn(workCodeLegendRows, workCodeLegendRows.endMinute);
      }
      if (from < 16) {
        await m.addColumn(scheduleRows, scheduleRows.departmentName);
        await m.addColumn(scheduleRows, scheduleRows.jobRole);
      }
      if (from < 17) {
        await m.addColumn(scheduleRows, scheduleRows.actualIntervalsJson);
      }
      if (from >= 13 && from < 18) {
        await m.addColumn(workCodeLegendRows, workCodeLegendRows.flightIdsJson);
      }
      if (from < 19) {
        await m.createTable(scheduleImportHistoryRows);
      }
      if (from < 20) {
        await m.createTable(supervisorProfileRows);
      }
      if (from >= 13 && from < 21) {
        await m.addColumn(
          workCodeLegendRows,
          workCodeLegendRows.timeWindowsJson,
        );
      }
      if (from < 22) {
        await m.addColumn(scheduleRows, scheduleRows.coworkersJson);
      }
      if (from < 23) await m.createTable(workOvertimeRows);
      if (from >= 23 && from < 24) {
        await m.addColumn(workOvertimeRows, workOvertimeRows.isCompleted);
      }
      if (from < 25) await m.createTable(workOccurrenceCoworkerRows);
      if (from >= 13 && from < 26) {
        await m.addColumn(
          workCodeLegendRows,
          workCodeLegendRows.effectiveStartDate,
        );
        await m.addColumn(
          workCodeLegendRows,
          workCodeLegendRows.effectiveEndDate,
        );
      }
      if (from >= 23 && from < 27) {
        await m.addColumn(
          workOvertimeRows,
          workOvertimeRows.actualWorkingTimes,
        );
        await m.addColumn(workOvertimeRows, workOvertimeRows.flightAssignment);
        await m.addColumn(workOvertimeRows, workOvertimeRows.supervisorName);
        await m.addColumn(workOvertimeRows, workOvertimeRows.submissionStatus);
        await m.addColumn(workOvertimeRows, workOvertimeRows.notes);
      }
      if (from >= 23 && from < 28) {
        await m.addColumn(workOvertimeRows, workOvertimeRows.completedAt);
      }
      if (from < 29) await m.createTable(workFinishTimeCorrectionRows);
      if (from < 30) {
        await m.createTable(workSessionRows);
        await customStatement('''
          CREATE UNIQUE INDEX IF NOT EXISTS work_session_schedule_occurrence_uq
          ON work_session_rows (schedule_item_id, occurrence_date)
          WHERE schedule_item_id IS NOT NULL
        ''');
      }
      if (from < 31) await _backfillLegacyWorkOccurrenceCoworkers();
      if (from >= 23 && from < 33) {
        final columns = await customSelect(
          'PRAGMA table_info(work_overtime_rows)',
        ).get();
        if (columns.isEmpty) {
          await m.createTable(workOvertimeRows);
        } else {
          for (final column in [
            workOvertimeRows.mealAllowanceReceived,
            workOvertimeRows.doubleDay,
          ]) {
            if (!columns.any((c) => c.read<String>('name') == column.$name)) {
              await m.addColumn(workOvertimeRows, column);
            }
          }
        }
      }
      if (from < 34) await _createHourHistory();
      if (from < 35) await _createPayHistory();
    },
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
      // Include existing v32 databases, which need no table migration.
      // Partial legacy schemas may not contain the interval table.
      final intervals = await customSelect(
        "SELECT 1 FROM sqlite_master WHERE type='table' AND name='interval_rows'",
      ).getSingleOrNull();
      if (intervals != null) {
        await customStatement('''
          CREATE INDEX IF NOT EXISTS interval_item_start_idx
          ON interval_rows (item_id, start_day_offset, start_minute)
        ''');
      }
    },
  );

  /// Moves legacy item-level coworker links to the occurrence table for the
  /// original record date only. The existing list has no per-recurrence dates,
  /// so later occurrences must remain untouched unless they have explicit
  /// occurrence assignments already.
  Future<void> _backfillLegacyWorkOccurrenceCoworkers() async {
    // onUpgrade runs inside Drift's migration transaction. The table's
    // (shift_item_id, occurrence_date) primary key and INSERT OR IGNORE make
    // this safe to rerun and preserve any already-recorded assignment.
    final existingTables = await customSelect('''
      SELECT name
      FROM sqlite_master
      WHERE type = 'table'
        AND name IN (
          'schedule_rows',
          'interval_rows',
          'work_occurrence_coworker_rows'
        )
    ''').get();
    final tableNames = existingTables.map((row) => row.read<String>('name'));
    if (!tableNames.contains('schedule_rows') ||
        !tableNames.contains('interval_rows') ||
        !tableNames.contains('work_occurrence_coworker_rows')) {
      // A partial legacy schema has no safe source from which to recreate
      // occurrence links. Keep migration idempotent and leave those records
      // untouched instead of preventing the database from opening.
      return;
    }

    final legacyRows = await customSelect(
      '''
      SELECT s.id, s.start_date, s.code, s.employer_name, s.coworkers_json
      FROM schedule_rows AS s
      WHERE s.kind = ${ScheduleKind.work.index}
        AND s.work_category = ${WorkCategory.shift.index}
        AND s.code IS NOT NULL
        AND LENGTH(TRIM(s.code)) BETWEEN 1 AND 128
        AND EXISTS (
          SELECT 1 FROM interval_rows AS i WHERE i.item_id = s.id
        )
    ''',
      readsFrom: {scheduleRows, intervalRows},
    ).get();

    for (final row in legacyRows) {
      final shiftItemId = row.read<String>('id');
      final date = _legacyOccurrenceDate(row.read<String>('start_date'));
      final rosterCode = row.read<String>('code');
      final employerName = row.readNullable<String>('employer_name');
      if (shiftItemId.trim().isEmpty ||
          shiftItemId.length > 256 ||
          date == null ||
          (employerName?.length ?? 0) > 512) {
        continue;
      }

      final coworkers = _legacyCoworkers(row.read<String>('coworkers_json'));
      if (coworkers == null || coworkers.isEmpty) continue;

      final assignment = WorkOccurrenceCoworkers(
        shiftItemId: shiftItemId,
        occurrenceDate: date,
        rosterCode: rosterCode,
        employerName: employerName,
        coworkers: coworkers,
      );
      await into(workOccurrenceCoworkerRows).insert(
        WorkOccurrenceCoworkerRowsCompanion.insert(
          shiftItemId: assignment.shiftItemId,
          occurrenceDate: assignment.occurrenceDate.toString(),
          rosterCode: assignment.rosterCode,
          employerName: Value(assignment.employerName),
          coworkersJson: jsonEncode(assignment.coworkers),
        ),
        mode: InsertMode.insertOrIgnore,
      );
    }
  }

  CivilDate? _legacyOccurrenceDate(String value) {
    final parts = value.split('-');
    if (parts.length != 3) return null;
    final date = CivilDate(
      int.tryParse(parts[0]) ?? 0,
      int.tryParse(parts[1]) ?? 0,
      int.tryParse(parts[2]) ?? 0,
    );
    return date.isValid ? date : null;
  }

  List<String>? _legacyCoworkers(String value) {
    final Object? decoded;
    try {
      decoded = jsonDecode(value);
    } on FormatException {
      return null;
    }
    if (decoded is! List ||
        decoded.length > 100 ||
        decoded.any((name) => name is! String)) {
      return null;
    }
    final names = decoded.cast<String>();
    if (names.any((name) => name.length > 256)) return null;
    return names;
  }

  Stream<List<ScheduleRow>> watchItems() => select(scheduleRows).watch();

  Future<List<ScheduleRow>> getItems() => select(scheduleRows).get();

  Future<List<IntervalRow>> getIntervals(String itemId) =>
      (select(intervalRows)
            ..where((row) => row.itemId.equals(itemId))
            ..orderBy([
              (row) => OrderingTerm.asc(row.startDayOffset),
              (row) => OrderingTerm.asc(row.startMinute),
            ]))
          .get();

  /// Full schedule reads need no IN list or per-shift SQLite bind parameters.
  Future<Map<String, List<IntervalRow>>> getAllIntervalsByItem() =>
      _groupIntervals(null);

  Future<Map<String, List<IntervalRow>>> getIntervalsForItems(
    Iterable<String> itemIds,
  ) => _groupIntervals(itemIds.toSet());

  Future<Map<String, List<IntervalRow>>> _groupIntervals(Set<String>? ids) async {
    if (ids != null && ids.isEmpty) return const {};

    final query = select(intervalRows);
    if (ids != null) query.where((row) => row.itemId.isIn(ids));
    query.orderBy([
      (row) => OrderingTerm.asc(row.itemId),
      (row) => OrderingTerm.asc(row.startDayOffset),
      (row) => OrderingTerm.asc(row.startMinute),
    ]);
    final rows = await query.get();
    final intervalsByItem = <String, List<IntervalRow>>{};
    for (final row in rows) {
      intervalsByItem.putIfAbsent(row.itemId, () => []).add(row);
    }
    return intervalsByItem;
  }

  Future<void> saveItem(
    ScheduleRowsCompanion item,
    List<IntervalRowsCompanion> intervals,
  ) async {
    await transaction(() async {
      await into(scheduleRows).insertOnConflictUpdate(item);
      await (delete(
        intervalRows,
      )..where((row) => row.itemId.equals(item.id.value))).go();
      for (final part in intervals) {
        await into(intervalRows)
            .insert(part.copyWith(itemId: Value(item.id.value)));
      }
    });
  }

  Future<void> deleteItem(String id) async {
    await transaction(() async {
      await (delete(intervalRows)..where((row) => row.itemId.equals(id))).go();
      await (delete(scheduleRows)..where((row) => row.id.equals(id))).go();
    });
  }

  Future<Map<String, String>> getPreferences() async {
    final rows = await select(preferenceRows).get();
    return {for (final row in rows) row.key: row.value};
  }

  Future<void> setPreference(String key, String value) => into(preferenceRows)
      .insertOnConflictUpdate(
        PreferenceRowsCompanion.insert(key: key, value: value),
      );

  Future<void> deletePreference(String key) =>
      (delete(preferenceRows)..where((row) => row.key.equals(key))).go();

  Future<void> resetLocalData() => transaction(() async {
    await customStatement('DELETE FROM pay_assignment_rows');
    await customStatement('DELETE FROM pay_profile_rows');
    await customStatement('DELETE FROM hour_document_rows');
    // Normal shift deletion preserves work history via SET NULL. Only the
    // explicitly confirmed reset also clears linked and standalone sessions.
    await delete(workSessionRows).go();
    await delete(intervalRows).go();
    await delete(scheduleRows).go();
    await delete(academicTermRows).go();
    await delete(workCodeLegendRows).go();
    await delete(supervisorProfileRows).go();
    await delete(scheduleImportHistoryRows).go();
    await delete(preferenceRows).go();
  });
}
