import 'dart:convert';
import 'dart:math';

import 'package:drift/drift.dart';

import '../domain/schedule.dart';
import '../domain/schedule_engine.dart';
import '../domain/work_session.dart';
import 'roster_review_snapshot.dart';
import 'schedule_database.dart';
import 'schedule_repository.dart';
import 'work_overtime_repository.dart';

/// Persists actual work periods independently from rostered schedule intervals.
class WorkSessionRepository {
  const WorkSessionRepository(this.database);

  final ScheduleDatabase database;

  Stream<List<WorkSession>> watchAll() =>
      (database.select(database.workSessionRows)
            ..orderBy([(row) => OrderingTerm.desc(row.occurrenceDate)]))
          .watch()
          .map((rows) => rows.map(_fromRow).toList(growable: false));

  Future<List<WorkSession>> getAll() async =>
      (await database.select(database.workSessionRows).get())
          .map(_fromRow)
          .toList(growable: false);

  Future<Map<String, String>> sessionIdsForPlans(Set<String> planIds) async {
    final result = <String, String>{};
    final table = database.workSessionRows;
    final ids = planIds.toList(growable: false);
    for (var start = 0; start < ids.length; start += 400) {
      final rows = await (database.selectOnly(table)
            ..addColumns([table.scheduleItemId, table.id])
            ..where(table.scheduleItemId.isIn(ids.skip(start).take(400))))
          .get();
      for (final row in rows) {
        final id = row.read(table.scheduleItemId)!;
        if (result.containsKey(id)) {
          throw const FormatException('Multiple sessions need review before changing this plan.');
        }
        result[id] = row.read(table.id)!;
      }
    }
    return result;
  }

  Future<WorkSession?> getById(String id) async {
    final row = await (database.select(
      database.workSessionRows,
    )..where((value) => value.id.equals(id))).getSingleOrNull();
    return row == null ? null : _fromRow(row);
  }

  Future<WorkSession?> getForOccurrence(
    String scheduleItemId,
    CivilDate date,
  ) async {
    final rows =
        await (database.select(database.workSessionRows)..where(
              (row) =>
                  row.scheduleItemId.equals(scheduleItemId) &
                  row.occurrenceDate.equals(date.toString()),
            ))
            .get();
    if (rows.length > 1) {
      throw StateError('More than one actual session is linked to this shift.');
    }
    return rows.isEmpty ? null : _fromRow(rows.single);
  }

  /// Normal repeat taps reuse the saved session. A reviewed continuous start
  /// must still refer to an unstarted, unchanged split occurrence.
  Future<WorkSession> startScheduled(
    ScheduleItem shift,
    CivilDate date, {
    required DateTime startedAt,
    DateTime? continuousThrough,
  }) async {
    if (shift.kind != ScheduleKind.work ||
        (shift.workCategory != WorkCategory.shift &&
            shift.workCategory != WorkCategory.callOut) ||
        shift.hasNoTime ||
        !_isOccurrence(shift, date) ||
        !startedAt.isUtc) {
      throw const FormatException(
        'Choose a valid timed shift occurrence before starting work.',
      );
    }
    return database.transaction(() async {
      final current = await getForOccurrence(shift.id, date);
      if (current != null) {
        if (continuousThrough != null) {
          throw const FormatException(
            'Work has already started for this shift. Review the saved session.',
          );
        }
        return current;
      }
      if (continuousThrough != null) {
        await _checkContinuousStart(shift, date, startedAt, continuousThrough);
      }
      await _ensureNoOtherActiveSession(
        continuousStart: startedAt,
        continuousThrough: continuousThrough,
      );
      final session = WorkSession(
        id: _newId(),
        scheduleItemId: shift.id,
        occurrenceDate: date,
        title: shift.title,
        category: shift.workCategory!,
        employerName: _optional(shift.employerName),
        code: _optional(shift.code),
        timeZoneId: _optional(shift.timeZoneId),
        supervisorName: _optional(shift.supervisorName),
        coworkers: shift.coworkers,
        intervals: [WorkSessionInterval(startedAt: startedAt)],
      );
      await _write(session);
      return session;
    });
  }

  /// Removes only the still-running session the user reviewed for this occurrence.
  /// Rostered intervals and separately recorded overtime remain authoritative.
  Future<void> undoScheduledStart(
    ScheduleItem shift,
    CivilDate date, {
    required String expectedSessionId,
  }) async {
    _validateScheduledShift(shift, date);
    await database.transaction(() async {
      final current = await getForOccurrence(shift.id, date);
      final completion = await WorkOvertimeRepository(database)
          .getForOccurrence(shift.id, date);
      if (current == null ||
          current.id != expectedSessionId ||
          !current.canUndoScheduledStart ||
          completion?.completedAt != null) {
        throw const FormatException(
          'This work session changed. Review its current status before undoing the start.',
        );
      }
      await (database.delete(
        database.workSessionRows,
      )..where((row) => row.id.equals(expectedSessionId))).go();
    });
  }

  Future<WorkSession> startUnscheduled({
    required String title,
    required WorkCategory category,
    required DateTime startedAt,
    required CivilDate occurrenceDate,
    String? employerName,
    String? code,
    String? timeZoneId,
    String? supervisorName,
    List<String> coworkers = const [],
  }) async {
    if ((category != WorkCategory.shift && category != WorkCategory.callOut) ||
        !startedAt.isUtc ||
        !occurrenceDate.isValid) {
      throw const FormatException('Enter valid details for this work session.');
    }
    return database.transaction(() async {
      await _ensureNoOtherActiveSession();
      final session = WorkSession(
        id: _newId(),
        occurrenceDate: occurrenceDate,
        title: title.trim(),
        category: category,
        employerName: _optional(employerName),
        code: _optional(code),
        timeZoneId: _optional(timeZoneId),
        supervisorName: _optional(supervisorName),
        coworkers: coworkers,
        intervals: [WorkSessionInterval(startedAt: startedAt)],
      );
      await _write(session);
      return session;
    });
  }

  Future<WorkSession> pause(String id, {required DateTime pausedAt}) async {
    if (!pausedAt.isUtc) throw ArgumentError.value(pausedAt, 'pausedAt');
    return database.transaction(() async {
      final current = await _requireActive(id);
      final intervals = [...current.intervals];
      final last = intervals.removeLast();
      if (pausedAt.isBefore(last.startedAt)) {
        throw const FormatException('Pause time cannot precede the start.');
      }
      intervals.add(last.copyWith(
        endedAt: pausedAt,
        endReason: WorkSessionIntervalEndReason.pause,
      ));
      return _write(current.copyWith(intervals: intervals));
    });
  }

  Future<WorkSession> resume(String id, {required DateTime resumedAt}) async {
    if (!resumedAt.isUtc) throw ArgumentError.value(resumedAt, 'resumedAt');
    return database.transaction(() async {
      final current = await getById(id);
      if (current == null || !current.isPaused) {
        throw const FormatException('Only a paused work session can resume.');
      }
      if (resumedAt.isBefore(current.intervals.last.endedAt!)) {
        throw const FormatException('Resume time cannot precede the pause.');
      }
      await _ensureNoOtherActiveSession();
      return _write(
        current.copyWith(
          intervals: [
            ...current.intervals,
            WorkSessionInterval(startedAt: resumedAt),
          ],
        ),
      );
    });
  }

  Future<WorkSession> finish(String id, {required DateTime finishedAt}) async {
    if (!finishedAt.isUtc) throw ArgumentError.value(finishedAt, 'finishedAt');
    return database.transaction(() async {
      final current = await getById(id);
      if (current == null) {
        throw const FormatException('Work session not found.');
      }
      if (current.scheduleItemId != null) {
        throw const FormatException(
          'Finish scheduled work from its shift details.',
        );
      }
      if (current.isCompleted) return current;
      return _write(_finishAt(current, finishedAt));
    });
  }

  /// Finishes a scheduled session and updates its shared schedule/completion
  /// projection atomically so neither representation can be left half-saved.
  Future<WorkSession> finishScheduledOccurrence(
    ScheduleItem shift,
    CivilDate date, {
    required DateTime finishedAt,
  }) async {
    if (!finishedAt.isUtc) throw ArgumentError.value(finishedAt, 'finishedAt');
    _validateScheduledShift(shift, date);
    return database.transaction(() async {
      final current = await getForOccurrence(shift.id, date);
      if (current == null) {
        throw const FormatException('Work session not found.');
      }
      if (current.isCompleted) {
        await WorkOvertimeRepository(database).completeOccurrenceInTransaction(
          shift,
          date,
          overtimeMinutes: null,
          completedAt: current.completedAt,
        );
        return current;
      }
      final completed = _finishAt(current, finishedAt);
      await _write(completed);
      await WorkOvertimeRepository(database).completeOccurrenceInTransaction(
        shift,
        date,
        overtimeMinutes: null,
        completedAt: finishedAt,
      );
      return completed;
    });
  }

  /// Reopens a scheduled session and clears the visible completion projection
  /// in one database transaction.
  Future<void> undoScheduledCompletion(
    ScheduleItem shift,
    CivilDate date,
  ) async {
    _validateScheduledShift(shift, date);
    await database.transaction(() async {
      await WorkOvertimeRepository(database)
          .undoOccurrenceCompletionInTransaction(shift, date);
      final current = await getForOccurrence(shift.id, date);
      if (current?.isCompleted == true) {
        final intervals = [...current!.intervals];
        intervals[intervals.length - 1] = intervals.last.copyWith(
          endReason: WorkSessionIntervalEndReason.pause,
        );
        await _write(current.copyWith(intervals: intervals, completedAt: null));
      }
    });
  }

  /// Corrects both persisted finish representations atomically. If the last
  /// work interval ended at a pause before the completion time, keep that pause
  /// boundary intact so correcting the later completion timestamp cannot turn
  /// the pause gap into worked time.
  Future<void> correctScheduledFinish(
    ScheduleItem shift,
    CivilDate date, {
    required DateTime correctedFinish,
  }) async {
    _validateScheduledShift(shift, date);
    if (!correctedFinish.isUtc) {
      throw ArgumentError.value(correctedFinish, 'correctedFinish');
    }
    await database.transaction(() async {
      await WorkOvertimeRepository(database)
          .correctCompletionTimeInTransaction(shift, date, correctedFinish);
      final current = await getForOccurrence(shift.id, date);
      if (current == null || !current.isCompleted) return;
      await _write(_correctFinishAt(current, correctedFinish));
    });
  }

  Future<WorkSession> correctStart(
    String id, {
    required DateTime correctedStart,
  }) async {
    if (!correctedStart.isUtc) {
      throw ArgumentError.value(correctedStart, 'correctedStart');
    }
    return database.transaction(() async {
      final current = await getById(id);
      if (current == null || !current.isCompleted) {
        throw const FormatException(
          'Finish the work session before correcting it.',
        );
      }
      final intervals = [...current.intervals];
      if (correctedStart.isAfter(intervals.first.endedAt!)) {
        throw const FormatException(
          'Start time must be before the first finish.',
        );
      }
      intervals[0] = intervals.first.copyWith(startedAt: correctedStart);
      return _write(current.copyWith(intervals: intervals));
    });
  }

  Future<WorkSession> correctFinish(
    String id, {
    required DateTime correctedFinish,
  }) async {
    if (!correctedFinish.isUtc) {
      throw ArgumentError.value(correctedFinish, 'correctedFinish');
    }
    return database.transaction(() async {
      final current = await getById(id);
      if (current == null || !current.isCompleted) {
        throw const FormatException(
          'Finish the work session before correcting it.',
        );
      }
      return _write(_correctFinishAt(current, correctedFinish));
    });
  }

  /// Reopens a completed occurrence as paused so the user can correct its
  /// actual finish or explicitly resume timing. It never alters roster times.
  Future<WorkSession> reopen(String id) async {
    return database.transaction(() async {
      final current = await getById(id);
      if (current == null || !current.isCompleted) {
        throw const FormatException(
          'Only a completed work session can reopen.',
        );
      }
      final intervals = [...current.intervals];
      intervals[intervals.length - 1] = intervals.last.copyWith(
        endReason: WorkSessionIntervalEndReason.pause,
      );
      return _write(current.copyWith(intervals: intervals, completedAt: null));
    });
  }

  Future<void> restoreItems(
    List<WorkSession> sessions, {
    required bool replaceExisting,
  }) async {
    await database.transaction(() async {
      final items = await ScheduleRepository(database).getItems();
      final byId = {for (final item in items) item.id: item};
      final ids = <String>{};
      final scheduledKeys = <String>{};
      for (final session in sessions) {
        if (!ids.add(session.id)) {
          throw const FormatException(
            'Backup work session IDs are duplicated.',
          );
        }
        final linkedId = session.scheduleItemId;
        if (linkedId == null) continue;
        final item = byId[linkedId];
        if (item == null ||
            item.kind != ScheduleKind.work ||
            item.workCategory != session.category ||
            item.hasNoTime ||
            !_isOccurrence(item, session.occurrenceDate) ||
            !scheduledKeys.add('$linkedId|${session.occurrenceDate}')) {
          throw const FormatException('Backup work session links are invalid.');
        }
      }

      final existing = replaceExisting ? <WorkSession>[] : await getAll();
      final existingById = {
        for (final session in existing) session.id: session,
      };
      final existingScheduledKeys = {
        for (final session in existing)
          if (session.scheduleItemId != null)
            '${session.scheduleItemId}|${session.occurrenceDate}': session,
      };
      for (final session in sessions) {
        final sameId = existingById[session.id];
        if (sameId != null && sameId != session) {
          throw const FormatException(
            'Backup work session conflicts with an existing record.',
          );
        }
        if (session.scheduleItemId != null) {
          final key = '${session.scheduleItemId}|${session.occurrenceDate}';
          final sameOccurrence = existingScheduledKeys[key];
          if (sameOccurrence != null && sameOccurrence != session) {
            throw const FormatException(
              'Backup contains a conflicting session for the same shift occurrence.',
            );
          }
        }
      }
      final resultingSessions = <WorkSession>[
        if (!replaceExisting) ...existing,
        for (final session in sessions)
          if (existingById[session.id] == null) session,
      ];
      if (resultingSessions.where((session) => session.isActive).length > 1) {
        throw const FormatException(
          'A backup cannot restore more than one active work session.',
        );
      }
      if (replaceExisting) await database.delete(database.workSessionRows).go();
      for (final session in sessions) {
        if (existingById.containsKey(session.id)) continue;
        await _write(session);
      }
    });
  }

  Future<WorkSession> _requireActive(String id) async {
    final session = await getById(id);
    if (session == null || !session.isActive) {
      throw const FormatException('This work session is not active.');
    }
    return session;
  }

  WorkSession _finishAt(WorkSession current, DateTime finishedAt) {
    final intervals = [...current.intervals];
    if (current.isActive) {
      final last = intervals.removeLast();
      if (finishedAt.isBefore(last.startedAt)) {
        throw const FormatException('Finish time cannot precede the start.');
      }
      intervals.add(last.copyWith(
        endedAt: finishedAt,
        endReason: WorkSessionIntervalEndReason.finish,
      ));
    } else if (finishedAt.isBefore(current.intervals.last.endedAt!)) {
      throw const FormatException('Finish time cannot precede the last pause.');
    }
    return current.copyWith(intervals: intervals, completedAt: finishedAt);
  }

  WorkSession _correctFinishAt(WorkSession current, DateTime correctedFinish) {
    final intervals = [...current.intervals];
    final last = intervals.last;
    // Only an explicitly finished interval can be shortened or extended.
    // Legacy intervals have no end provenance. In particular, equality with
    // the completion timestamp cannot distinguish a pause from a finish.
    final trackedFinish =
        last.endReason == WorkSessionIntervalEndReason.finish;
    final earliestFinish = trackedFinish ? last.startedAt : last.endedAt!;
    if (correctedFinish.isBefore(earliestFinish)) {
      throw const FormatException(
        'Finish time cannot precede the last worked interval.',
      );
    }
    if (trackedFinish) {
      intervals[intervals.length - 1] = last.copyWith(endedAt: correctedFinish);
    }
    return current.copyWith(intervals: intervals, completedAt: correctedFinish);
  }

  void _validateScheduledShift(ScheduleItem shift, CivilDate date) {
    if (shift.kind != ScheduleKind.work ||
        (shift.workCategory != WorkCategory.shift &&
            shift.workCategory != WorkCategory.callOut) ||
        shift.hasNoTime ||
        !_isOccurrence(shift, date)) {
      throw const FormatException(
        'Choose a valid timed shift occurrence before updating its session.',
      );
    }
  }

  static bool isTrackedScheduledShift(ScheduleItem shift) =>
      shift.kind == ScheduleKind.work &&
      (shift.workCategory == WorkCategory.shift ||
          shift.workCategory == WorkCategory.callOut) &&
      !shift.hasNoTime;

  Future<void> _checkContinuousStart(
    ScheduleItem shift,
    CivilDate date,
    DateTime start,
    DateTime through,
  ) async {
    final saved = (await ScheduleRepository(
      database,
    ).getItems()).where((item) => item.id == shift.id).singleOrNull;
    if (saved == null ||
        saved.isCompleted ||
        jsonEncode(encodeReviewedItem(saved)) !=
            jsonEncode(encodeReviewedItem(shift)) ||
        (await WorkOvertimeRepository(
              database,
            ).getForOccurrence(shift.id, date))?.isCompleted ==
            true) {
      throw const FormatException(
        'This shift has changed or is complete. Review it before starting work.',
      );
    }
    final resolved = const ScheduleEngine().resolveOccurrence(
      EventOccurrence(item: saved, date: date),
    );
    if (!through.isUtc ||
        !through.isAfter(start) ||
        resolved.issues.isNotEmpty ||
        resolved.intervals.length < 2 ||
        !resolved.intervals.first.start.isAtSameMomentAs(start) ||
        through.isAfter(resolved.intervals.last.end)) {
      throw const FormatException(
        'Check the start and current time for this split shift.',
      );
    }
  }

  Future<void> _ensureNoOtherActiveSession({
    DateTime? continuousStart,
    DateTime? continuousThrough,
  }) async {
    final sessions = await getAll();
    if (sessions.any((session) => session.isActive)) {
      throw const FormatException(
        'Finish or pause the active work session before starting another.',
      );
    }
    if (continuousStart == null || continuousThrough == null) return;
    for (final session in sessions) {
      for (final interval in session.intervals) {
        final end = interval.endedAt;
        if (end != null &&
            end.isAfter(interval.startedAt) &&
            end.isAfter(continuousStart) &&
            interval.startedAt.isBefore(continuousThrough)) {
          throw const FormatException(
            'Other recorded work overlaps this time. Check your work history.',
          );
        }
      }
    }
  }

  Future<WorkSession> _write(WorkSession session) async {
    await database
        .into(database.workSessionRows)
        .insertOnConflictUpdate(
          WorkSessionRowsCompanion.insert(
            id: session.id,
            scheduleItemId: Value(session.scheduleItemId),
            occurrenceDate: session.occurrenceDate.toString(),
            title: session.title,
            category: session.category.index,
            employerName: Value(session.employerName),
            code: Value(session.code),
            timeZoneId: Value(session.timeZoneId),
            supervisorName: Value(session.supervisorName),
            coworkersJson: Value(jsonEncode(session.coworkers)),
            intervalsJson: jsonEncode([
              for (final interval in session.intervals)
                {
                  'startedAt': interval.startedAt.toIso8601String(),
                  'endedAt': interval.endedAt?.toIso8601String(),
                   'endReason': interval.endReason?.name,
                },
            ]),
            completedAt: Value(session.completedAt?.toIso8601String()),
          ),
        );
    return session;
  }

  WorkSession _fromRow(WorkSessionRow row) {
    final category = row.category;
    if (category < 0 || category >= WorkCategory.values.length) {
      throw const FormatException('Saved work session category is invalid.');
    }
    final rawIntervals = jsonDecode(row.intervalsJson);
    final rawCoworkers = jsonDecode(row.coworkersJson);
    if (rawIntervals is! List || rawCoworkers is! List) {
      throw const FormatException('Saved work session data is invalid.');
    }
    return WorkSession(
      id: row.id,
      scheduleItemId: row.scheduleItemId,
      occurrenceDate: _parseDate(row.occurrenceDate),
      title: row.title,
      category: WorkCategory.values[category],
      employerName: row.employerName,
      code: row.code,
      timeZoneId: row.timeZoneId,
      supervisorName: row.supervisorName,
      coworkers: rawCoworkers.cast<String>(),
      intervals: [
        for (final value in rawIntervals)
          if (value is Map<String, dynamic>)
            WorkSessionInterval(
              startedAt: _utc(value['startedAt']),
              endedAt: value['endedAt'] == null ? null : _utc(value['endedAt']),
               endReason: value['endReason'] == null
                   ? null
                   : WorkSessionIntervalEndReason.values.byName(
                       value['endReason'] as String,
                     ),
            )
          else
            throw const FormatException(
              'Saved work session interval is invalid.',
            ),
      ],
      completedAt: row.completedAt == null
          ? null
          : DateTime.parse(row.completedAt!).toUtc(),
    );
  }

  DateTime _utc(Object? value) {
    if (value is! String) {
      throw const FormatException('Work session time is invalid.');
    }
    final parsed = DateTime.tryParse(value);
    if (parsed == null || !parsed.isUtc) {
      throw const FormatException('Work session time must be UTC.');
    }
    return parsed;
  }

  CivilDate _parseDate(String value) {
    final parts = value.split('-').map(int.tryParse).toList();
    if (parts.length != 3 || parts.any((part) => part == null)) {
      throw const FormatException('Saved work session date is invalid.');
    }
    final date = CivilDate(parts[0]!, parts[1]!, parts[2]!);
    if (!date.isValid) {
      throw const FormatException('Saved work session date is invalid.');
    }
    return date;
  }

  bool _isOccurrence(ScheduleItem item, CivilDate date) {
    final recurrence = item.recurrence;
    if (recurrence == null) return date == item.startDate;
    return date.compareTo(item.startDate) >= 0 &&
        (recurrence.until == null || date.compareTo(recurrence.until!) <= 0) &&
        recurrence.weekdays.contains(date.weekday) &&
        !recurrence.exceptionDates.contains(date);
  }

  String _newId() {
    final random = Random.secure();
    final suffix = List.generate(
      4,
      (_) => random.nextInt(0x10000),
    ).map((part) => part.toRadixString(16).padLeft(4, '0')).join();
    return 'work-session-${DateTime.now().toUtc().microsecondsSinceEpoch}-$suffix';
  }

  String? _optional(String? value) {
    final trimmed = value?.trim();
    return trimmed == null || trimmed.isEmpty ? null : trimmed;
  }
}
