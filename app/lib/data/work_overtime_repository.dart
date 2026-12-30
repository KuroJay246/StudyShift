import 'package:drift/drift.dart';

import '../domain/schedule.dart';
import '../domain/schedule_engine.dart';
import '../domain/work_overtime.dart';
import 'schedule_database.dart';
import 'schedule_repository.dart';

class WorkOvertimeRepository {
  const WorkOvertimeRepository(this.database);

  final ScheduleDatabase database;

  /// Completes a timed shift or Call-out and stores its finish instant.
  /// Planned intervals remain unchanged; [overtimeMinutes] is the total extra
  /// time for a shift occurrence, including work during a split-shift gap.
  /// Call-outs keep a zero-minute completion record unless the user separately
  /// records overtime; finishing one never assigns overtime automatically.
  Future<void> completeOccurrence(
    ScheduleItem shift,
    CivilDate date, {
    int? overtimeMinutes,
  }) async {
    _validateTrackedOccurrence(shift, date);
    await database.transaction(
      () => completeOccurrenceInTransaction(
        shift,
        date,
        overtimeMinutes: overtimeMinutes,
      ),
    );
  }

  /// Completes a shift from a transaction that also saves actual work-session
  /// data. Keeping both writes together prevents partial completion state.
  Future<void> completeOccurrenceInTransaction(
    ScheduleItem shift,
    CivilDate date, {
    int? overtimeMinutes,
    DateTime? completedAt,
  }) async {
    _validateTrackedOccurrence(shift, date);
    if (completedAt != null && !completedAt.isUtc) {
      throw ArgumentError.value(completedAt, 'completedAt');
    }
    final current = await getForOccurrence(shift.id, date);
    final adjustment = WorkOvertimeAdjustment(
      shiftItemId: shift.id,
      occurrenceDate: date,
      minutes: overtimeMinutes ?? current?.minutes ?? 0,
      isCompleted: true,
      completedAt:
          completedAt ?? current?.completedAt ?? DateTime.now().toUtc(),
      mealAllowanceReceived: current?.mealAllowanceReceived ?? false,
      doubleDay: current?.doubleDay ?? false,
      actualWorkingTimes: current?.actualWorkingTimes,
      flightAssignment: current?.flightAssignment,
      supervisorName: current?.supervisorName,
      submissionStatus:
          current?.submissionStatus ?? WorkOvertimeSubmissionStatus.draft,
      notes: current?.notes,
    );
    await ScheduleRepository(database)
        .save(shift.copyWith(isCompleted: shift.recurrence == null));
    await _writeAdjustment(adjustment);
  }

  void _validateTrackedOccurrence(ScheduleItem shift, CivilDate date) {
    if (shift.kind != ScheduleKind.work ||
        (shift.workCategory != WorkCategory.shift &&
            shift.workCategory != WorkCategory.callOut) ||
        shift.hasNoTime ||
        !_isOccurrence(shift, date)) {
      throw const FormatException(
        'Choose a scheduled shift occurrence before completing it.',
      );
    }
  }

  /// Clears the completion state for one shift or Call-out occurrence. Logged extra
  /// hours remain available for correction until the user clears them.
  Future<void> undoOccurrenceCompletion(
    ScheduleItem shift,
    CivilDate date,
  ) async {
    _validateTrackedOccurrence(shift, date);
    await database.transaction(
      () => undoOccurrenceCompletionInTransaction(shift, date),
    );
  }

  /// Undo half of the legacy completion projection while sharing the
  /// transaction used to reopen its corresponding actual-work session.
  Future<void> undoOccurrenceCompletionInTransaction(
    ScheduleItem shift,
    CivilDate date,
  ) async {
    _validateTrackedOccurrence(shift, date);
    if (shift.recurrence == null) {
      await ScheduleRepository(database)
          .save(shift.copyWith(isCompleted: false, actualIntervals: null));
    }
    final current = await getForOccurrence(shift.id, date);
    if (current == null || !current.isCompleted) return;
    if (current.minutes == 0 &&
        !current.doubleDay &&
        !current.mealAllowanceReceived) {
      await _deleteOccurrence(shift.id, date);
    } else {
      await _writeAdjustment(
        WorkOvertimeAdjustment(
          shiftItemId: current.shiftItemId,
          occurrenceDate: current.occurrenceDate,
          minutes: current.minutes,
          isCompleted: false,
          completedAt: null,
          mealAllowanceReceived: current.mealAllowanceReceived,
          doubleDay: current.doubleDay,
          actualWorkingTimes: current.actualWorkingTimes,
          flightAssignment: current.flightAssignment,
          supervisorName: current.supervisorName,
          submissionStatus: current.submissionStatus,
          notes: current.notes,
        ),
      );
    }
  }

  /// Corrects the recorded finish instant for a completed shift or Call-out.
  /// Overtime and the rest of the occurrence record are preserved.
  Future<void> correctCompletionTime(
    ScheduleItem shift,
    CivilDate date,
    DateTime completedAt, {
    DateTime? expectedCompletedAt,
  }) async {
    if (!completedAt.isUtc) {
      throw const FormatException(
        'Choose a completed shift occurrence and a UTC finish time.',
      );
    }
    _validateTrackedOccurrence(shift, date);
    // Only the untracked marker uses a roster boundary. Tracked finishes
    // are validated against the actual intervals by WorkSessionRepository.
    final plan = const ScheduleEngine().resolveOccurrence(
      EventOccurrence(item: shift, date: date),
    );
    if (plan.issues.isEmpty &&
        plan.intervals.isNotEmpty &&
        completedAt.isBefore(plan.intervals.first.start)) {
      throw const FormatException(
        'This time is before the scheduled start. Check the date and AM or PM.',
      );
    }
    await database.transaction(() async {
      if (expectedCompletedAt != null) {
        final current = await getForOccurrence(shift.id, date);
        if (current?.completedAt != expectedCompletedAt) {
          throw const FormatException(
            'This completion changed. Check the saved time and try again.',
          );
        }
      }
      await correctCompletionTimeInTransaction(shift, date, completedAt);
    });
  }

  Future<void> correctCompletionTimeInTransaction(
    ScheduleItem shift,
    CivilDate date,
    DateTime completedAt,
  ) async {
    _validateTrackedOccurrence(shift, date);
    if (!completedAt.isUtc) {
      throw ArgumentError.value(completedAt, 'completedAt');
    }
    final current = await getForOccurrence(shift.id, date);
    if (current == null || !current.isCompleted) {
      throw const FormatException(
        'Finish the shift before correcting its finish time.',
      );
    }
    final previousCompletedAt = current.completedAt;
    if (previousCompletedAt != null && previousCompletedAt != completedAt) {
      final correctedAt = DateTime.now().toUtc();
      final correction = WorkFinishTimeCorrection(
        id: _correctionId(
          shift.id,
          date,
          previousCompletedAt,
          completedAt,
          correctedAt,
        ),
        shiftItemId: shift.id,
        occurrenceDate: date,
        previousCompletedAt: previousCompletedAt,
        correctedCompletedAt: completedAt,
        correctedAt: correctedAt,
      );
      await database
          .into(database.workFinishTimeCorrectionRows)
          .insert(
            WorkFinishTimeCorrectionRowsCompanion.insert(
              id: correction.id,
              shiftItemId: correction.shiftItemId,
              occurrenceDate: correction.occurrenceDate.toString(),
              previousCompletedAt: correction.previousCompletedAt
                  .toIso8601String(),
              correctedCompletedAt: correction.correctedCompletedAt
                  .toIso8601String(),
              correctedAt: correction.correctedAt.toIso8601String(),
            ),
          );
    }
    await _writeAdjustment(
      WorkOvertimeAdjustment(
        shiftItemId: current.shiftItemId,
        occurrenceDate: current.occurrenceDate,
        minutes: current.minutes,
        isCompleted: true,
        completedAt: completedAt,
        mealAllowanceReceived: current.mealAllowanceReceived,
        doubleDay: current.doubleDay,
        actualWorkingTimes: current.actualWorkingTimes,
        flightAssignment: current.flightAssignment,
        supervisorName: current.supervisorName,
        submissionStatus: current.submissionStatus,
        notes: current.notes,
      ),
    );
  }

  Stream<List<WorkOvertimeAdjustment>> watchAll() => database
      .select(database.workOvertimeRows)
      .watch()
      .map((rows) => rows.map(_fromRow).toList(growable: false));

  Future<List<WorkOvertimeAdjustment>> getAll() async =>
      (await database.select(database.workOvertimeRows).get())
          .map(_fromRow)
          .toList(growable: false);

  Future<WorkOvertimeAdjustment?> getForOccurrence(
    String shiftItemId,
    CivilDate date,
  ) async {
    final row =
        await (database.select(database.workOvertimeRows)..where(
              (record) =>
                  record.shiftItemId.equals(shiftItemId) &
                  record.occurrenceDate.equals(date.toString()),
            ))
            .getSingleOrNull();
    return row == null ? null : _fromRow(row);
  }

  Future<List<WorkFinishTimeCorrection>> getFinishTimeCorrectionsForOccurrence(
    String shiftItemId,
    CivilDate date,
  ) async {
    final rows =
        await (database.select(database.workFinishTimeCorrectionRows)
              ..where(
                (row) =>
                    row.shiftItemId.equals(shiftItemId) &
                    row.occurrenceDate.equals(date.toString()),
              )
              ..orderBy([(row) => OrderingTerm.asc(row.correctedAt)]))
            .get();
    return rows.map(_correctionFromRow).toList(growable: false);
  }

  Future<List<WorkFinishTimeCorrection>> getFinishTimeCorrections() async {
    final rows = await (database.select(
      database.workFinishTimeCorrectionRows,
    )..orderBy([(row) => OrderingTerm.asc(row.correctedAt)])).get();
    return rows.map(_correctionFromRow).toList(growable: false);
  }

  /// Restores finish-time correction history alongside its referenced shifts.
  Future<void> replaceFinishTimeCorrections(
    List<WorkFinishTimeCorrection> corrections,
  ) async {
    final ids = <String>{};
    final scheduleItems = await ScheduleRepository(database).getItems();
    final shifts = {for (final item in scheduleItems) item.id: item};
    for (final correction in corrections) {
      final shift = shifts[correction.shiftItemId];
      if (!ids.add(correction.id) ||
          shift == null ||
          shift.kind != ScheduleKind.work ||
          (shift.workCategory != WorkCategory.shift &&
              shift.workCategory != WorkCategory.callOut) ||
          shift.hasNoTime ||
          !_isOccurrence(shift, correction.occurrenceDate)) {
        throw const FormatException(
          'Backup finish-time corrections are invalid.',
        );
      }
    }
    await database.transaction(() async {
      await database.delete(database.workFinishTimeCorrectionRows).go();
      for (final correction in corrections) {
        final companion = WorkFinishTimeCorrectionRowsCompanion.insert(
          id: correction.id,
          shiftItemId: correction.shiftItemId,
          occurrenceDate: correction.occurrenceDate.toString(),
          previousCompletedAt: correction.previousCompletedAt.toIso8601String(),
          correctedCompletedAt: correction.correctedCompletedAt
              .toIso8601String(),
          correctedAt: correction.correctedAt.toIso8601String(),
        );
        await database
            .into(database.workFinishTimeCorrectionRows)
            .insert(companion, onConflict: DoNothing());
      }
    });
  }

  /// Replaces the total extra time logged for one shift or call-out occurrence.
  ///
  /// The shift intervals are never modified. A duration can therefore account
  /// for extra work during a split gap or after the planned finish time.
  Future<void> setForOccurrence(
    ScheduleItem shift,
    CivilDate date,
    int minutes,
  ) async {
    if (shift.kind != ScheduleKind.work ||
        (shift.workCategory != WorkCategory.shift &&
            shift.workCategory != WorkCategory.callOut) ||
        shift.hasNoTime ||
        !_isOccurrence(shift, date)) {
      throw const FormatException(
        'Choose a scheduled shift occurrence before adding overtime.',
      );
    }
    final current = await getForOccurrence(shift.id, date);
    final adjustment = WorkOvertimeAdjustment(
      shiftItemId: shift.id,
      occurrenceDate: date,
      minutes: minutes,
      isCompleted: current?.isCompleted ?? false,
      completedAt: current?.completedAt,
      mealAllowanceReceived: current?.mealAllowanceReceived ?? false,
      doubleDay: current?.doubleDay ?? false,
      actualWorkingTimes: current?.actualWorkingTimes,
      flightAssignment: current?.flightAssignment,
      supervisorName: current?.supervisorName,
      submissionStatus:
          current?.submissionStatus ?? WorkOvertimeSubmissionStatus.draft,
      notes: current?.notes,
    );
    await _writeAdjustment(adjustment);
  }

  /// Saves the complete submission form for one existing shift or call-out.
  /// Rostered details remain linked to the shift so later shift edits are
  /// reflected in totals instead of leaving a stale snapshot.
  Future<void> saveSubmissionForOccurrence(
    ScheduleItem shift,
    CivilDate date, {
    required int minutes,
    bool? mealAllowanceReceived,
    bool? doubleDay,
    String? actualWorkingTimes,
    String? flightAssignment,
    String? supervisorName,
    required WorkOvertimeSubmissionStatus submissionStatus,
    String? notes,
  }) async {
    if (shift.kind != ScheduleKind.work ||
        (shift.workCategory != WorkCategory.shift &&
            shift.workCategory != WorkCategory.callOut) ||
        shift.hasNoTime ||
        !_isOccurrence(shift, date)) {
      throw const FormatException(
        'Choose a scheduled shift occurrence before adding overtime.',
      );
    }
    final current = await getForOccurrence(shift.id, date);
    await _writeAdjustment(
      WorkOvertimeAdjustment(
        shiftItemId: shift.id,
        occurrenceDate: date,
        minutes: minutes,
        isCompleted: current?.isCompleted ?? false,
        completedAt: current?.completedAt,
        mealAllowanceReceived:
            mealAllowanceReceived ?? current?.mealAllowanceReceived ?? false,
        doubleDay: doubleDay ?? current?.doubleDay ?? false,
        actualWorkingTimes: _optionalText(actualWorkingTimes),
        flightAssignment: _optionalText(flightAssignment),
        supervisorName: _optionalText(supervisorName),
        submissionStatus: submissionStatus,
        notes: _optionalText(notes),
      ),
    );
  }

  Future<void> clearForOccurrence(String shiftItemId, CivilDate date) async {
    final current = await getForOccurrence(shiftItemId, date);
    if (current?.isCompleted == true) {
      await _writeAdjustment(
        WorkOvertimeAdjustment(
          shiftItemId: shiftItemId,
          occurrenceDate: date,
          minutes: 0,
          isCompleted: true,
          completedAt: current?.completedAt,
        ),
      );
      return;
    }
    await _deleteOccurrence(shiftItemId, date);
  }

  Future<void> _deleteOccurrence(String shiftItemId, CivilDate date) async {
    await (database.delete(database.workOvertimeRows)..where(
          (record) =>
              record.shiftItemId.equals(shiftItemId) &
              record.occurrenceDate.equals(date.toString()),
        ))
        .go();
  }

  Future<void> _writeAdjustment(WorkOvertimeAdjustment adjustment) async {
    await database
        .into(database.workOvertimeRows)
        .insertOnConflictUpdate(
          WorkOvertimeRowsCompanion.insert(
            shiftItemId: adjustment.shiftItemId,
            occurrenceDate: adjustment.occurrenceDate.toString(),
            minutes: adjustment.minutes,
            isCompleted: Value(adjustment.isCompleted),
            completedAt: Value(
              adjustment.completedAt?.toUtc().toIso8601String(),
            ),
            mealAllowanceReceived: Value(adjustment.mealAllowanceReceived),
            doubleDay: Value(adjustment.doubleDay),
            actualWorkingTimes: Value(adjustment.actualWorkingTimes),
            flightAssignment: Value(adjustment.flightAssignment),
            supervisorName: Value(adjustment.supervisorName),
            submissionStatus: Value(adjustment.submissionStatus.name),
            notes: Value(adjustment.notes),
          ),
        );
  }

  Future<void> restoreItems(
    List<WorkOvertimeAdjustment> adjustments, {
    required bool replaceExisting,
  }) async {
    final keys = <String>{};
    final scheduleItems = await ScheduleRepository(database).getItems();
    final shifts = {for (final item in scheduleItems) item.id: item};
    for (final adjustment in adjustments) {
      final key = '${adjustment.shiftItemId}|${adjustment.occurrenceDate}';
      final shift = shifts[adjustment.shiftItemId];
      if (!keys.add(key) ||
          shift == null ||
          shift.kind != ScheduleKind.work ||
          (shift.workCategory != WorkCategory.shift &&
              shift.workCategory != WorkCategory.callOut) ||
          shift.hasNoTime ||
          !_isOccurrence(shift, adjustment.occurrenceDate)) {
        throw const FormatException('Backup overtime entries are invalid.');
      }
    }
    await database.transaction(() async {
      if (replaceExisting) {
        await database.delete(database.workOvertimeRows).go();
      }
      for (final adjustment in adjustments) {
        final companion = WorkOvertimeRowsCompanion.insert(
          shiftItemId: adjustment.shiftItemId,
          occurrenceDate: adjustment.occurrenceDate.toString(),
          minutes: adjustment.minutes,
          isCompleted: Value(adjustment.isCompleted),
          completedAt: Value(adjustment.completedAt?.toUtc().toIso8601String()),
          mealAllowanceReceived: Value(adjustment.mealAllowanceReceived),
          doubleDay: Value(adjustment.doubleDay),
          actualWorkingTimes: Value(adjustment.actualWorkingTimes),
          flightAssignment: Value(adjustment.flightAssignment),
          supervisorName: Value(adjustment.supervisorName),
          submissionStatus: Value(adjustment.submissionStatus.name),
          notes: Value(adjustment.notes),
        );
        if (replaceExisting) {
          await database
              .into(database.workOvertimeRows)
              .insertOnConflictUpdate(companion);
        } else {
          await database
              .into(database.workOvertimeRows)
              .insert(companion, onConflict: DoNothing());
        }
      }
    });
  }

  bool _isOccurrence(ScheduleItem item, CivilDate date) {
    final recurrence = item.recurrence;
    if (recurrence == null) return date == item.startDate;
    return date.compareTo(item.startDate) >= 0 &&
        (recurrence.until == null || date.compareTo(recurrence.until!) <= 0) &&
        recurrence.weekdays.contains(date.weekday) &&
        !recurrence.exceptionDates.contains(date);
  }

  WorkOvertimeAdjustment _fromRow(WorkOvertimeRow row) =>
      WorkOvertimeAdjustment(
        shiftItemId: row.shiftItemId,
        occurrenceDate: _readDate(row.occurrenceDate),
        minutes: row.minutes,
        isCompleted: row.isCompleted,
        completedAt: row.completedAt == null
            ? null
            : DateTime.parse(row.completedAt!).toUtc(),
        mealAllowanceReceived: row.mealAllowanceReceived,
        doubleDay: row.doubleDay,
        actualWorkingTimes: row.actualWorkingTimes,
        flightAssignment: row.flightAssignment,
        supervisorName: row.supervisorName,
        submissionStatus: _readSubmissionStatus(row.submissionStatus),
        notes: row.notes,
      );

  WorkFinishTimeCorrection _correctionFromRow(
    WorkFinishTimeCorrectionRow row,
  ) => WorkFinishTimeCorrection(
    id: row.id,
    shiftItemId: row.shiftItemId,
    occurrenceDate: _readDate(row.occurrenceDate),
    previousCompletedAt: DateTime.parse(row.previousCompletedAt).toUtc(),
    correctedCompletedAt: DateTime.parse(row.correctedCompletedAt).toUtc(),
    correctedAt: DateTime.parse(row.correctedAt).toUtc(),
  );

  String _correctionId(
    String shiftItemId,
    CivilDate date,
    DateTime previous,
    DateTime corrected,
    DateTime recordedAt,
  ) =>
      '$shiftItemId|$date|${previous.microsecondsSinceEpoch}|${corrected.microsecondsSinceEpoch}|${recordedAt.microsecondsSinceEpoch}';

  WorkOvertimeSubmissionStatus _readSubmissionStatus(String value) =>
      WorkOvertimeSubmissionStatus.values.firstWhere(
        (status) => status.name == value,
        orElse: () => throw const FormatException(
          'Saved overtime submission status is invalid.',
        ),
      );

  String? _optionalText(String? value) {
    final normalized = value?.trim();
    return normalized == null || normalized.isEmpty ? null : normalized;
  }

  CivilDate _readDate(String value) {
    final parts = value.split('-');
    if (parts.length != 3) {
      throw const FormatException('Invalid overtime date.');
    }
    final date = CivilDate(
      int.parse(parts[0]),
      int.parse(parts[1]),
      int.parse(parts[2]),
    );
    if (!date.isValid || date.toString() != value) {
      throw const FormatException('Invalid overtime date.');
    }
    return date;
  }
}
