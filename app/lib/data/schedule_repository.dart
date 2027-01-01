import 'dart:convert';

import 'package:drift/drift.dart';

import '../domain/academic_term.dart';
import '../domain/roster_association.dart';
import '../domain/schedule.dart';
import '../domain/shift_refresh.dart';
import '../domain/work_occurrence_coworkers.dart';
import '../domain/work_code_legend.dart';
import '../domain/supervisor_profile.dart';
import 'roster_review_snapshot.dart';
import 'schedule_database.dart';
import 'schedule_import_history_repository.dart';
import 'work_code_legend_repository.dart';
import 'supervisor_repository.dart';

class ScheduleRepository {
  const ScheduleRepository(this.database);
  final ScheduleDatabase database;

  Stream<List<ScheduleItem>> watchItems({
    void Function(Set<String> updatedIds)? onShiftRefresh,
  }) {
    // Repair older generated labels and missing dated links once when this schedule opens.
    // Ordinary edits and later emissions must never trigger a rewrite loop.
    var initial = true;
    return database.watchItems().asyncMap((rows) async {
      final items = await _load(rows);
      if (!initial) return items;
      initial = false;
      final pairs = shiftRefreshSuggestions(items);
      final checkLinks = items.any(
        (item) =>
            item.coworkers.isNotEmpty &&
            WorkOccurrenceCoworkers.isCorrectedCell(item),
      );
      if (pairs.isEmpty && !checkLinks) return items;
      final updated = {for (final row in pairs) row.before.id};
      try {
        await database.transaction(() async {
          await applyShiftRefresh(pairs);
          if (checkLinks) updated.addAll(await _restoreCorrectedLinks());
        });
      } on Exception {
        // A competing edit or storage failure rolls back the entire batch.
        onShiftRefresh?.call(const {});
        return getItems();
      }
      if (updated.isNotEmpty) onShiftRefresh?.call(Set.unmodifiable(updated));
      return pairs.isEmpty ? items : getItems();
    });
  }

  /// Before dated links were written for corrected roster cells, the accepted
  /// names lived on the one-off shift itself. Read again under the write lock.
  /// A link on ANY date, including an empty list or history, wins.
  Future<Set<String>> _restoreCorrectedLinks() async {
    final shifts = database.scheduleRows;
    final links = database.workOccurrenceCoworkerRows;
    final missing =
        await (database.select(shifts)..where(
              (s) =>
                  s.id.like('roster-correction-%') &
                  s.id.equalsExp(s.importUid) &
                  s.coworkersJson.equals('[]').not() &
                  notExistsQuery(
                    database.select(links)
                      ..where((l) => l.shiftItemId.equalsExp(s.id)),
                  ),
            ))
            .get();
    final restored = <String>{};
    for (final item in await _load(missing)) {
      if (!WorkOccurrenceCoworkers.isCorrectedCell(item)) continue;
      final link = WorkOccurrenceCoworkers.fromLegacyItem(item);
      if (link == null || !link.belongsTo(item)) continue;
      await database
          .into(links)
          .insert(
            WorkOccurrenceCoworkerRowsCompanion.insert(
              shiftItemId: link.shiftItemId,
              occurrenceDate: link.occurrenceDate.toString(),
              rosterCode: link.rosterCode,
              employerName: Value(link.employerName),
              coworkersJson: jsonEncode(link.payload),
            ),
          );
      restored.add(item.id);
    }
    return restored;
  }

  Future<List<ScheduleItem>> getItems() async =>
      _load(await database.getItems());

  Future<List<ScheduleItem>> _load(List<ScheduleRow> rows) async {
    if (rows.isEmpty) return <ScheduleItem>[];
    final intervalsByItem = await database.getAllIntervalsByItem();
    final items = <ScheduleItem>[];
    for (final row in rows) {
      final parts = intervalsByItem[row.id] ?? const <IntervalRow>[];
      final kind = ScheduleKind.values[row.kind];
      final categoryIndex =
          row.workCategory ??
          (row.isDayOff ? WorkCategory.dayOff.index : WorkCategory.shift.index);
      final workCategory = kind == ScheduleKind.work
          ? categoryIndex >= 0 && categoryIndex < WorkCategory.values.length
                ? WorkCategory.values[categoryIndex]
                : throw FormatException('Invalid stored work category.')
          : null;
      final weekdays = row.weekdays
          ?.split(',')
          .where((s) => s.isNotEmpty)
          .map(int.parse)
          .toSet();
      final exceptionDates = row.exceptionDates
          ?.split(',')
          .where((value) => value.isNotEmpty)
          .map(_date)
          .toSet();
      items.add(
        ScheduleItem(
          id: row.id,
          kind: kind,
          title: row.title,
          startDate: _date(row.startDate),
          timeZoneId: row.timeZoneId,
          intervals: parts
              .map(
                (part) => EventInterval(
                  startDayOffset: part.startDayOffset,
                  startMinute: part.startMinute,
                  endDayOffset: part.endDayOffset,
                  endMinute: part.endMinute,
                  startFoldChoice: _foldChoice(part.startFoldChoice),
                  endFoldChoice: _foldChoice(part.endFoldChoice),
                ),
              )
              .toList(),
          code: row.code,
          codeMeaning: row.codeMeaning,
          coworkers: _decodeCoworkers(row.coworkersJson),
          employerName: row.employerName,
          departmentName: row.departmentName,
          jobRole: row.jobRole,
          location: row.location,
          notes: row.notes,
          reportingInstruction: row.reportingInstruction,
          supervisorName: row.supervisorName,
          supervisorPhone: row.supervisorPhone,
          contactName: row.contactName,
          contactPhone: row.contactPhone,
          academicTermId: row.academicTermId,
          recurrence: weekdays == null
              ? null
              : WeeklyRecurrence(
                  weekdays: weekdays,
                  until: row.untilDate == null ? null : _date(row.untilDate!),
                  exceptionDates: exceptionDates ?? const {},
                ),
          workCategory: workCategory,
          deadlineType: kind == ScheduleKind.deadline
              ? _deadlineType(row.deadlineType)
              : null,
          allDay: row.allDay,
          isCompleted: row.isCompleted,
          actualIntervals: _decodeActualIntervals(row.actualIntervalsJson),
          importProvenance: _importProvenance(row),
          reminderMinutesBefore: row.reminderMinutesBefore,
        ),
      );
    }
    return items;
  }

  Future<void> save(ScheduleItem item) async {
    await _validateAcademicTerm(item);
    if ((item.departmentName?.length ?? 0) > 512 ||
        (item.jobRole?.length ?? 0) > 512) {
      throw const FormatException('A work department or role is too long.');
    }
    final weekdays = item.recurrence?.weekdays.toList();
    weekdays?.sort();
    final exceptionDates = item.recurrence?.exceptionDates.toList();
    exceptionDates?.sort();
    final row = ScheduleRowsCompanion.insert(
      id: item.id,
      kind: item.kind.index,
      title: item.title,
      startDate: item.startDate.toString(),
      timeZoneId: Value(item.timeZoneId),
      code: Value(item.code),
      codeMeaning: Value(item.codeMeaning),
      coworkersJson: Value(jsonEncode(item.coworkers)),
      employerName: Value(item.employerName),
      departmentName: Value(item.departmentName),
      jobRole: Value(item.jobRole),
      location: Value(item.location),
      notes: Value(item.notes),
      reportingInstruction: Value(item.reportingInstruction),
      supervisorName: Value(item.supervisorName),
      supervisorPhone: Value(item.supervisorPhone),
      contactName: Value(item.contactName),
      contactPhone: Value(item.contactPhone),
      academicTermId: Value(item.academicTermId),
      weekdays: Value(weekdays?.join(',')),
      untilDate: Value(item.recurrence?.until?.toString()),
      exceptionDates: Value(exceptionDates?.join(',')),
      isDayOff: Value(item.isDayOff),
      workCategory: Value(item.workCategory?.index),
      deadlineType: Value(item.deadlineType?.index),
      allDay: Value(item.allDay),
      isCompleted: Value(item.isCompleted),
      actualIntervalsJson: Value(_encodeActualIntervals(item.actualIntervals)),
      importFormat: Value(item.importProvenance?.format),
      importUid: Value(item.importProvenance?.uid),
      importSourceName: Value(item.importProvenance?.sourceName),
      importSourceText: Value(item.importProvenance?.sourceText),
      importedAt: Value(
        item.importProvenance?.importedAt.toUtc().toIso8601String(),
      ),
      reminderMinutesBefore: Value(item.reminderMinutesBefore),
    );
    final intervals = item.intervals
        .map(
          (part) => IntervalRowsCompanion.insert(
            itemId: item.id,
            startDayOffset: part.startDayOffset,
            startMinute: part.startMinute,
            endDayOffset: part.endDayOffset,
            endMinute: part.endMinute,
            startFoldChoice: Value(part.startFoldChoice?.name),
            endFoldChoice: Value(part.endFoldChoice?.name),
          ),
        )
        .toList();
    // A manual code/employer edit must leave the dated record restorable.
    // Keep the original assignment scope in the evidence envelope.
    await database.transaction(() async {
      await _reconcileOccurrenceCoworkers(item, evidenceOnly: true);
      await database.saveItem(row, intervals);
    });
  }

  Future<void> _validateAcademicTerm(ScheduleItem item) async {
    final termId = item.academicTermId;
    if (termId == null) return;
    final row = await (database.select(
      database.academicTermRows,
    )..where((term) => term.id.equals(termId))).getSingleOrNull();
    if (row == null) {
      throw const FormatException('Choose an existing academic term.');
    }
    final term = AcademicTerm(
      id: row.id,
      institution: row.institution,
      name: row.name,
      startDate: _date(row.startDate),
      endDate: _date(row.endDate),
    );
    if (!term.contains(item.startDate)) {
      throw const FormatException(
        'The study event date must fall within its academic term.',
      );
    }
    final recurrence = item.recurrence;
    if (item.kind == ScheduleKind.classSession &&
        recurrence != null &&
        (recurrence.until == null ||
            recurrence.until!.compareTo(term.endDate) > 0)) {
      throw const FormatException(
        'Weekly classes linked to a term must end by the term end date.',
      );
    }
  }

  /// A suggestion is a review snapshot, never authority to write arbitrary
  /// shift data. Recheck both halves and write only their two display fields.
  Future<void> applyShiftRefresh(List<ShiftRefresh> selected) async {
    if (selected.isEmpty) return;
    final changes = List<ShiftRefresh>.of(selected);
    const stale = FormatException(
      'The saved shifts changed. No older shift details were updated.',
    );
    await database.transaction(() async {
      final grouped = changes.map((e) => e.groupKey).toSet();
      final current = {
        for (final row in shiftRefreshSuggestions(await getItems()))
          if (grouped.contains(row.groupKey)) row.before.id: row,
      };
      if (current.length != changes.length) throw stale;
      for (final review in changes) {
        final row = current.remove(review.before.id);
        if (row == null ||
            row.groupKey != review.groupKey ||
            jsonEncode(encodeReviewedItem(row.before)) !=
                jsonEncode(encodeReviewedItem(review.before)) ||
            row.after.title != review.after.title ||
            row.after.codeMeaning != review.after.codeMeaning) {
          throw stale;
        }
        final count =
            await (database.update(
              database.scheduleRows,
            )..where((e) => e.id.equals(row.before.id))).write(
              ScheduleRowsCompanion(
                title: Value(row.after.title),
                codeMeaning: Value(row.after.codeMeaning),
              ),
            );
        if (count != 1) throw stale;
      }
    });
  }

  Future<void> delete(String id) => database.deleteItem(id);

  /// Applies reviewed coworker-only roster changes as one database change.
  ///
  /// Rows are reloaded and validated inside the transaction so a removed or
  /// changed shift cannot leave a partially applied roster update.
  Future<void> updateCoworkersAtomically(
    List<ScheduleItem> reviewedItems, {
    List<WorkOccurrenceCoworkers> occurrenceUpdates = const [],
  }) async {
    if (reviewedItems.isEmpty && occurrenceUpdates.isEmpty) return;
    final ids = reviewedItems.map((item) => item.id).toSet();
    if (ids.length != reviewedItems.length) {
      throw const FormatException(
        'The coworker roster contains a duplicate shift match.',
      );
    }
    final occurrenceKeys = occurrenceUpdates
        .map((update) => '${update.shiftItemId}|${update.occurrenceDate}')
        .toSet();
    if (occurrenceKeys.length != occurrenceUpdates.length ||
        ids.any(
          (id) => occurrenceUpdates.any((update) => update.shiftItemId == id),
        )) {
      throw const FormatException(
        'The coworker roster contains a duplicate shift occurrence match.',
      );
    }
    await database.transaction(() async {
      final currentItems = await getItems();
      final byId = {for (final item in currentItems) item.id: item};
      final updates = <ScheduleItem>[];
      for (final reviewed in reviewedItems) {
        final current = byId[reviewed.id];
        if (current == null || !_sameCoworkerTarget(current, reviewed)) {
          throw const FormatException(
            'A matched shift changed after review. Reopen the roster preview and try again.',
          );
        }
        updates.add(current.copyWith(coworkers: reviewed.coworkers));
      }
      for (final updated in updates) {
        await save(updated);
      }
      for (final update in occurrenceUpdates) {
        final current = byId[update.shiftItemId];
        final currentEmployer = current?.employerName?.trim().toLowerCase();
        final reviewedEmployer = update.employerName?.trim().toLowerCase();
        if (current == null ||
            current.kind != ScheduleKind.work ||
            (current.workCategory != WorkCategory.shift &&
                current.workCategory != WorkCategory.callOut) ||
            current.hasNoTime ||
            !_isOccurrence(current, update.occurrenceDate) ||
            current.code?.trim().toUpperCase() !=
                update.rosterCode.trim().toUpperCase() ||
            currentEmployer != reviewedEmployer) {
          throw const FormatException(
            'A matched shift occurrence changed after review. Reopen the roster preview and try again.',
          );
        }
        await _writeOccurrence(update);
      }
    });
  }

  /// Confirm only the reviewed occurrence. Neither the employee profile nor
  /// subsequent dates inherit this decision.
  Future<void> setCrewDecision({
    required WorkOccurrenceCoworkers occurrence,
    required RosterAssociation link,
    required CrewDecision decision,
  }) => database.transaction(() async {
    final date = occurrence.occurrenceDate;
    final id = occurrence.shiftItemId;
    final item = (await getItems()).where((v) => v.id == id).firstOrNull;
    if (item == null ||
        !occurrence.belongsTo(item) ||
        occurrence.historical ||
        !occurrence.matchesCurrentScope ||
        !occurrence.associations.contains(link)) {
      throw const FormatException(
        'This shift changed. Reopen the shift to review the crew.',
      );
    }
    final links = [
      for (final row in occurrence.associations)
        row == link ? row.withDecision(decision) : row,
    ];
    String key(String s) => s.trim().toLowerCase();
    final direct = links.any(
      (row) =>
          key(row.name) == key(link.name) &&
          row.isDirectFor(occurrence.rosterCode),
    );
    List<String> apply(List<String> saved) {
      final names = [...saved];
      if (direct && !names.any((n) => key(n) == key(link.name))) {
        names.add(link.name);
      }
      if (!direct && link.isDirectFor(occurrence.rosterCode)) {
        names.removeWhere((n) => key(n) == key(link.name));
      }
      return names;
    }

    await _writeOccurrence(
      WorkOccurrenceCoworkers(
        shiftItemId: id,
        occurrenceDate: date,
        rosterCode: occurrence.rosterCode,
        employerName: occurrence.employerName,
        coworkers: apply(occurrence.coworkers),
      ),
      proposed: links,
      reviewed: occurrence.associations,
      reviewedEventNames: {(id, date): occurrence.coworkers},
    );
    if (item.recurrence == null && !link.isService) {
      await (database.update(
        database.scheduleRows,
      )..where((r) => r.id.equals(id))).write(
        ScheduleRowsCompanion(
          coworkersJson: Value(jsonEncode(apply(item.coworkers))),
        ),
      );
    }
  });

  Future<void> _writeOccurrence(
    WorkOccurrenceCoworkers update, {
    List<RosterAssociation>? proposed,
    List<RosterAssociation>? reviewed,
    Map<(String, CivilDate), List<String>?>? reviewedEventNames,
  }) async {
    final table = database.workOccurrenceCoworkerRows;
    final date = update.occurrenceDate.toString();
    final prior =
        await (database.select(table)..where(
              (row) =>
                  row.shiftItemId.equals(update.shiftItemId) &
                  row.occurrenceDate.equals(date),
            ))
            .getSingleOrNull();
    final payload = prior == null
        ? null
        : WorkOccurrenceCoworkers.readPayload(jsonDecode(prior.coworkersJson));
    if (payload?.historical == true ||
        (prior != null &&
            (prior.rosterCode.trim().toUpperCase() !=
                    update.rosterCode.trim().toUpperCase() ||
                prior.employerName?.trim().toLowerCase() !=
                    update.employerName?.trim().toLowerCase()))) {
      throw const FormatException(
        'This date has a previous roster list. Keep the original shift and review the new entry separately.',
      );
    }
    // A full event replacement may also write a dated staff list. The
    // schedule snapshot alone cannot authorize replacing independent edits.
    // Replaying an unchanged list or backfilling a missing link is safe.
    if (reviewedEventNames != null) {
      final key = (update.shiftItemId, update.occurrenceDate);
      final seen = reviewedEventNames[key];
      final stale = reviewedEventNames.containsKey(key)
          ? jsonEncode(payload?.names) != jsonEncode(seen)
          : payload != null &&
                jsonEncode(payload.names) != jsonEncode(update.coworkers);
      if (stale) {
        throw const FormatException(
          'Coworkers changed after review. Preview the roster again before saving.',
        );
      }
    }
    final existing = payload?.associations ?? const <RosterAssociation>[];
    final next =
        proposed ?? (update.associations.isEmpty ? null : update.associations);
    if (next != null && !_sameAssociations(existing, reviewed ?? const [])) {
      throw const FormatException(
        'Shift assignments changed after review. Preview the roster again before saving.',
      );
    }
    final record = next == null
        ? update.retaining(
            existing,
            originalRosterCode: payload?.originalRosterCode,
            originalEmployerName: payload?.originalEmployerName,
          )
        : WorkOccurrenceCoworkers(
            shiftItemId: update.shiftItemId,
            occurrenceDate: update.occurrenceDate,
            rosterCode: update.rosterCode,
            employerName: update.employerName,
            coworkers: update.coworkers,
            associations: next,
          );
    await database
        .into(table)
        .insertOnConflictUpdate(
          WorkOccurrenceCoworkerRowsCompanion.insert(
            shiftItemId: update.shiftItemId,
            occurrenceDate: date,
            rosterCode: update.rosterCode,
            employerName: Value(update.employerName),
            coworkersJson: jsonEncode(record.payload),
          ),
        );
  }

  bool _sameAssociations(List<RosterAssociation> a, List<RosterAssociation> b) {
    if (a.length != b.length) return false;
    for (var index = 0; index < a.length; index++) {
      if (a[index] != b[index]) return false;
    }
    return true;
  }

  bool _isOccurrence(ScheduleItem item, CivilDate date) {
    final recurrence = item.recurrence;
    if (recurrence == null) return date == item.startDate;
    return date.compareTo(item.startDate) >= 0 &&
        (recurrence.until == null || date.compareTo(recurrence.until!) <= 0) &&
        recurrence.weekdays.contains(date.weekday) &&
        !recurrence.exceptionDates.contains(date);
  }

  /// Keeps occurrence-level coworker links aligned with a source-identified
  /// event when the owner confirms replacing that event from an import.
  ///
  /// The event ID is the persisted source identity. Retain links for dates that
  /// still occur, updating their copied code/employer labels to the replacement
  /// event, and remove only links whose dated occurrence no longer exists.
  Future<void> _reconcileOccurrenceCoworkers(
    ScheduleItem replacement, {
    bool evidenceOnly = false,
  }) async {
    final table = database.workOccurrenceCoworkerRows;
    final rows = await (database.select(
      table,
    )..where((row) => row.shiftItemId.equals(replacement.id))).get();
    final replacementIsTimedShift =
        replacement.kind == ScheduleKind.work &&
        (replacement.workCategory == WorkCategory.shift ||
            replacement.workCategory == WorkCategory.callOut) &&
        !replacement.hasNoTime &&
        (replacement.code?.trim().isNotEmpty ?? false);
    for (final row in rows) {
      final hasEvidence = row.coworkersJson.startsWith('{');
      if (evidenceOnly && !hasEvidence) continue;
      if (hasEvidence &&
          WorkOccurrenceCoworkers.readPayload(jsonDecode(row.coworkersJson))
              .historical) {
        continue;
      }
      final occurrenceDate = _parseOccurrenceDate(row.occurrenceDate);
      if (!replacementIsTimedShift ||
          occurrenceDate == null ||
          !_isOccurrence(replacement, occurrenceDate)) {
        if (hasEvidence) {
          throw const FormatException(
            'This change would remove dated roster assignments. Keep the original shift and add a separate entry for the new date or type.',
          );
        }
        await (database.delete(table)..where(
              (candidate) =>
                  candidate.shiftItemId.equals(row.shiftItemId) &
                  candidate.occurrenceDate.equals(row.occurrenceDate),
            ))
            .go();
        continue;
      }

      // These fields validate the link against its current event. Keep the
      // coworker evidence intact while refreshing only its copied labels.
      if (row.rosterCode != replacement.code ||
          row.employerName != replacement.employerName) {
        await (database.update(table)..where(
              (candidate) =>
                  candidate.shiftItemId.equals(row.shiftItemId) &
                  candidate.occurrenceDate.equals(row.occurrenceDate),
            ))
            .write(
              WorkOccurrenceCoworkerRowsCompanion(
                rosterCode: Value(replacement.code!),
                employerName: Value(replacement.employerName),
              ),
            );
      }
    }
  }

  CivilDate? _parseOccurrenceDate(String value) {
    final parts = value.split('-');
    if (parts.length != 3) return null;
    final date = CivilDate(
      int.tryParse(parts[0]) ?? 0,
      int.tryParse(parts[1]) ?? 0,
      int.tryParse(parts[2]) ?? 0,
    );
    return date.isValid ? date : null;
  }

  Future<ScheduleRestoreResult> restoreItems(
    List<ScheduleItem> items, {
    required bool replaceExisting,
  }) async {
    final incomingIds = <String>{};
    for (final item in items) {
      if (!incomingIds.add(item.id)) {
        throw const FormatException('The backup contains duplicate event IDs.');
      }
    }
    var inserted = 0;
    var skipped = 0;
    var removed = 0;
    await database.transaction(() async {
      final existingRows = await database.getItems();
      final existingIds = existingRows.map((row) => row.id).toSet();
      if (replaceExisting) {
        removed = existingRows.length;
        await database.delete(database.scheduleRows).go();
        existingIds.clear();
      }
      for (final item in items) {
        if (!existingIds.add(item.id)) {
          skipped++;
          continue;
        }
        await save(item);
        inserted++;
      }
    });
    return ScheduleRestoreResult(
      inserted: inserted,
      skipped: skipped,
      removed: removed,
    );
  }

  Future<ScheduleImportResult> importItems(
    List<ScheduleItem> items, {
    required bool replaceExisting,
    ScheduleImportHistoryDraft? historyDraft,
  }) async {
    final incomingIds = <String>{};
    if (items.any(
      (item) => item.importProvenance == null || !incomingIds.add(item.id),
    )) {
      throw const FormatException(
        'The import contains an event without source provenance or a duplicate identifier.',
      );
    }
    var inserted = 0;
    var replaced = 0;
    var skipped = 0;
    await database.transaction(() async {
      final existingIds = (await database.getItems())
          .map((row) => row.id)
          .toSet();
      for (final item in items) {
        if (existingIds.contains(item.id)) {
          if (!replaceExisting) {
            skipped++;
            continue;
          }
          replaced++;
        } else {
          inserted++;
        }
        await save(item);
      }
      if (historyDraft != null) {
        await ScheduleImportHistoryRepository(database).recordWithinTransaction(
          historyDraft,
          acceptedCount: inserted + replaced,
          additionalSkippedCount: skipped,
        );
      }
    });
    return ScheduleImportResult(
      inserted: inserted,
      replaced: replaced,
      skipped: skipped,
    );
  }

  // A single local draft slot needs only its last successful commit receipt.
  // This opaque value is independent of history trimming and schedule backups.
  static const _receiptKey = 'import.lastCommittedDraft';

  Future<bool> wasImportDraftCommitted(String draftId) async {
    final row = await (database.select(database.preferenceRows)
          ..where((row) => row.key.equals(_receiptKey)))
        .getSingleOrNull();
    return row?.value == draftId;
  }

  /// Commits a reviewed roster's owned events and coworker-only updates
  /// together, without turning coworker rows into new calendar entries.
  /// With a directory snapshot, approvals cover the reviewed dates only.
  /// Legacy callers without a snapshot replace the current code as before.
  Future<ScheduleImportResult> applyRosterImport({
    required List<ScheduleItem> eventItems,
    Set<String> automaticPlanIds = const {},
    Set<String> confirmedTrackedPlanIds = const {},
    Set<String> confirmedDayOffIds = const {},
    Set<String> confirmedCodeChangeIds = const {},
    Map<String, String> reviewedSessionIds = const {},
    Map<String, ScheduleItem?>? reviewedItems,
    Map<(String, CivilDate), List<String>?>? reviewedOccurrenceNames,
    Map<(String, CivilDate), List<RosterAssociation>> rosterAssociations =
        const {},
    Map<(String, CivilDate), List<RosterAssociation>> reviewedAssociations =
        const {},
    required List<ScheduleItem> coworkerUpdates,
    List<WorkOccurrenceCoworkers> occurrenceCoworkerUpdates = const [],
    List<WorkCodeLegend> codeDefinitions = const [],
    List<WorkCodeLegend>? reviewedCodeDefinitions,
    Map<(String, CivilDate), String> reviewedDirectory = const {},
    Map<String, SupervisorProfile?> reviewedSupervisors = const {},
    String? draftId,
    List<SupervisorProfile> supervisorProfiles = const [],
    required bool replaceExisting,
    ScheduleImportHistoryDraft? historyDraft,
  }) async {
    final eventIds = <String>{};
    if (eventItems.any(
      (item) => item.importProvenance == null || !eventIds.add(item.id),
    )) {
      throw const FormatException(
        'The roster import contains a shift without source information or a duplicate shift.',
      );
    }
    final revisionIds = {
      ...automaticPlanIds,
      ...confirmedTrackedPlanIds,
      ...confirmedDayOffIds,
      ...confirmedCodeChangeIds,
    };
    if (!eventIds.containsAll(revisionIds) ||
        revisionIds.length !=
            automaticPlanIds.length +
                confirmedTrackedPlanIds.length +
                confirmedDayOffIds.length +
                confirmedCodeChangeIds.length ||
        revisionIds.any((id) => reviewedItems?[id] == null) ||
        confirmedTrackedPlanIds.any((id) => reviewedSessionIds[id] == null) ||
        occurrenceCoworkerUpdates.any(
          (row) => revisionIds.contains(row.shiftItemId),
        ) ||
        rosterAssociations.entries.any(
          (entry) =>
              revisionIds.contains(entry.key.$1) && entry.value.isNotEmpty,
        )) {
      throw const FormatException(
        'The roster change no longer matches its reviewed shift. Review it again.',
      );
    }
    final coworkerIds = coworkerUpdates.map((item) => item.id).toSet();
    if (coworkerIds.length != coworkerUpdates.length ||
        coworkerIds.any(eventIds.contains)) {
      throw const FormatException(
        'The roster import contains a duplicate or conflicting shift update.',
      );
    }
    // A one-off coworker correction may be represented only at item level.
    // Rich links still belong to one exact occurrence, never an entire series.
    final dated = [...occurrenceCoworkerUpdates];
    final targets = <(String, CivilDate)>{
      for (final item in eventItems) (item.id, item.startDate),
      for (final row in dated) (row.shiftItemId, row.occurrenceDate),
    };
    for (final item in coworkerUpdates) {
      final key = (item.id, item.startDate);
      if (item.recurrence == null &&
          rosterAssociations.containsKey(key) &&
          targets.add(key)) {
        dated.add(
          WorkOccurrenceCoworkers(
            shiftItemId: item.id,
            occurrenceDate: item.startDate,
            rosterCode: item.code ?? '',
            employerName: item.employerName,
            coworkers: item.coworkers,
          ),
        );
      }
    }
    if (!targets.containsAll(rosterAssociations.keys)) {
      throw const FormatException(
        'Select the exact shift for each assignment.',
      );
    }
    final occurrenceKeys = dated
        .map((item) => '${item.shiftItemId}|${item.occurrenceDate}')
        .toSet();
    if (occurrenceKeys.length != dated.length ||
        dated.any((item) => eventIds.contains(item.shiftItemId))) {
      throw const FormatException(
        'The roster import contains a duplicate or conflicting shift occurrence update.',
      );
    }
    final definitionIds = codeDefinitions.map((entry) => entry.id).toSet();
    if (definitionIds.length != codeDefinitions.length ||
        definitionIds.any((id) => id.trim().isEmpty)) {
      throw const FormatException(
        'The roster import contains duplicate or invalid shift-code definitions.',
      );
    }
    if (supervisorProfiles.any(
      (profile) => profile.id.trim().isEmpty || profile.name.trim().isEmpty,
    )) {
      throw const FormatException(
        'The roster import contains an incomplete supervisor profile.',
      );
    }
    final supervisorIds = supervisorProfiles
        .map((profile) => profile.id)
        .toSet();
    if (supervisorIds.length != supervisorProfiles.length) {
      throw const FormatException(
        'The roster import contains duplicate supervisor identities.',
      );
    }

    var inserted = 0;
    var replaced = 0;
    var skipped = 0;
    var supervisorsAdded = 0;
    var codeDefinitionsSaved = 0;
    var codeDefinitionsSkipped = 0;
    await database.transaction(() async {
      if (draftId != null) {
        if (!RegExp(r'^[a-f0-9]{32}$').hasMatch(draftId)) {
          throw const FormatException('This import draft ID is invalid.');
        }
        if (await wasImportDraftCommitted(draftId)) {
          throw const FormatException('This import was already saved.');
        }
        // Rolled back with every other write if validation or storage fails.
        await database.setPreference(_receiptKey, draftId);
      }
      final savedItems = await getItems();
      final byId = {for (final item in savedItems) item.id: item};
      _validateRosterScope(savedItems, eventItems, confirmedCodeChangeIds);
      // Resuming a draft can race edits, deletions and another import.
      // Check both shift snapshots and independent dated links before writes.
      if (reviewedItems != null) {
        for (final id in {
          ...eventIds,
          ...coworkerIds,
          for (final update in dated) update.shiftItemId,
        }) {
          final seen = reviewedItems[id];
          final current = byId[id];
          if (!reviewedItems.containsKey(id) ||
              (seen == null) != (current == null) ||
              (seen != null &&
                  current != null &&
                  jsonEncode(encodeReviewedItem(seen)) !=
                      jsonEncode(encodeReviewedItem(current)))) {
            throw const FormatException(
              'Your schedule changed after review. Preview the file again before saving.',
            );
          }
        }
        final links = database.workOccurrenceCoworkerRows;
        for (final update in dated) {
          final key = (update.shiftItemId, update.occurrenceDate);
          final current =
              await (database.select(links)..where(
                    (row) =>
                        row.shiftItemId.equals(key.$1) &
                        row.occurrenceDate.equals(key.$2.toString()),
                  ))
                  .getSingleOrNull();
          if (reviewedOccurrenceNames == null ||
              !reviewedOccurrenceNames.containsKey(key) ||
              jsonEncode(
                    current == null
                        ? null
                        : WorkOccurrenceCoworkers.readPayload(
                            jsonDecode(current.coworkersJson),
                          ).names,
                  ) !=
                  jsonEncode(reviewedOccurrenceNames[key])) {
            throw const FormatException(
              'Coworkers changed after review. Preview the roster again before saving.',
            );
          }
        }
      }
      final coworkerTargets = <ScheduleItem>[];
      final legendRepository = WorkCodeLegendRepository(database);
      final supervisorRepository = SupervisorRepository(database);
      final existingSupervisors = await supervisorRepository.getItems();
      final knownSupervisorIds = {
        for (final profile in existingSupervisors) profile.id,
      };
      final savedDefinitions = await legendRepository.getItems();
      if (reviewedSupervisors.isNotEmpty) {
        final current = {for (final profile in existingSupervisors) profile.id: profile};
        for (final entry in reviewedSupervisors.entries) {
          final saved = current[entry.key];
          if (saved?.name != entry.value?.name || saved?.type != entry.value?.type) {
            throw const FormatException(
              'A supervisor changed after review. Check the roster again.',
            );
          }
        }
      }
      if (reviewedCodeDefinitions != null || reviewedDirectory.isNotEmpty) {
        final affected = <(String, CivilDate), ScheduleItem>{
          for (final item in [...eventItems, ...coworkerUpdates])
            (item.id, item.startDate): item,
          for (final row in dated)
            (row.shiftItemId, row.occurrenceDate): ?byId[row.shiftItemId],
        };
        for (final entry in affected.entries) {
          final key = entry.key;
          final item = entry.value;
          final links = rosterAssociations[key] ?? const <RosterAssociation>[];
          final snapshot = reviewedDirectory[key];
          if (snapshot == null &&
              (reviewedCodeDefinitions == null ||
                  item.importProvenance?.uid.startsWith('roster-cell-') != true ||
                  item.workCategory == WorkCategory.dayOff)) {
            continue;
          }
          final expected = snapshot ?? reviewedDirectoryDigest(
            item, key.$2, links, reviewedCodeDefinitions!,
          );
          if (expected != reviewedDirectoryDigest(item, key.$2, links, savedDefinitions)) {
            throw const FormatException(
              'Work Directory changed after review. Check the affected roster code before saving.',
            );
          }
        }
      }
      final definitionsToSave = <WorkCodeLegend>[];
      for (var index = 0; index < codeDefinitions.length; index++) {
        final definition = codeDefinitions[index];
        definition.validateAssignmentRole();
        final windows = definition.timeWindows;
        final code = definition.code.trim();
        if (code.isEmpty) {
          throw const FormatException(
            'A roster shift-code definition has no code. Correct or exclude it before saving.',
          );
        }
        if (windows.isEmpty && nonTimedRosterCategory(definition) == null) {
          throw FormatException(
            'Code $code has no working times or recognized non-working meaning. Correct or exclude this code before saving.',
          );
        }
        if (windows.length > 2) {
          throw FormatException(
            'Code $code has ${windows.length} time blocks; review its pattern grouping before saving.',
          );
        }
        if (windows.any((window) => !window.isValid)) {
          throw FormatException(
            'Code $code has an invalid working time. Correct or exclude this code before saving.',
          );
        }
        if (definition.effectiveStartDate == null ||
            definition.effectiveEndDate == null ||
            definition.effectiveStartDate!.compareTo(
                  definition.effectiveEndDate!,
                ) >
                0) {
          throw FormatException(
            'Code $code has an invalid roster date range. Review this definition before saving.',
          );
        }
        final related = savedDefinitions.where(
          (saved) => _sameExactRosterCodeIdentity(saved, definition),
        );
        if (reviewedCodeDefinitions != null) {
          for (final saved in [...related, ...definitionsToSave]) {
            if (!_sameExactRosterCodeIdentity(saved, definition)) continue;
            if (_sameRosterCodePeriod(saved, definition)) continue;
            if (saved.id == definition.id) {
              throw FormatException(
                'Code $code reuses a saved ID for another period. Review its dates.',
              );
            }
            if (saved.effectiveStartDate != null &&
                saved.effectiveEndDate != null &&
                saved.overlapsEffectivePeriod(definition)) {
              throw FormatException(
                'Code $code overlaps another roster period. Check its dates '
                'in Work Directory or exclude this definition.',
              );
            }
          }
        }
        final roleScoped =
            related.any((saved) => saved.assignmentRole != null) ||
            codeDefinitions.any(
              (peer) =>
                  peer.assignmentRole != null &&
                  _sameExactRosterCodeIdentity(peer, definition),
            );
        if (roleScoped) {
          for (final saved in [...related, ...definitionsToSave]) {
            if (!_sameExactRosterCodeIdentity(saved, definition)) continue;
            if (_sameRosterCodePeriod(saved, definition) &&
                _sameRosterCodeContent(saved, definition)) {
              continue;
            }
            if (saved.id == definition.id ||
                saved.overlapsEffectivePeriod(definition)) {
              throw FormatException(
                'Code $code conflicts with an existing assignment role. '
                'Review its dates and role in Work directory or exclude this definition.',
              );
            }
          }
        }
        if (related.any(
          (saved) => roleScoped || reviewedCodeDefinitions != null
              ? _sameRosterCodePeriod(saved, definition) &&
                    _sameRosterCodeContent(saved, definition)
              : _isNewerRosterDefinition(saved, definition),
        )) {
          codeDefinitionsSkipped++;
          continue;
        }
        if (savedDefinitions.any(
          (saved) =>
              saved.id == definition.id &&
              !_sameExactRosterCodeIdentity(saved, definition),
        )) {
          throw FormatException(
            'Code $code shares a saved ID with another code or employer.',
          );
        }
        var duplicateIncoming = false;
        for (final peer in definitionsToSave) {
          if (!_sameExactRosterCodeIdentity(definition, peer)) continue;
          if (_sameRosterCodeContent(definition, peer) &&
              _sameRosterCodePeriod(definition, peer)) {
            duplicateIncoming = true;
            break;
          }
        }
        if (duplicateIncoming) continue;

        definitionsToSave.add(definition);
      }
      // A disjoint dated edit cannot be replaced by this reviewed import.
      if (reviewedCodeDefinitions != null && definitionsToSave.isNotEmpty) {
        final scopes = <(String, String), List<WorkCodeLegend>>{};
        for (final entry in definitionsToSave) {
          scopes.putIfAbsent(_rosterCodeIdentity(entry), () => []).add(entry);
        }
        String snapshot(List<WorkCodeLegend> entries) {
          final affected =
              entries
                  .where((entry) =>
                      scopes[_rosterCodeIdentity(entry)]?.any(
                        entry.overlapsEffectivePeriod,
                      ) ?? false)
                  .toList()
                ..sort((a, b) => a.id.compareTo(b.id));
          return jsonEncode(affected.map(encodeReviewedLegend).toList());
        }

        if (snapshot(reviewedCodeDefinitions) != snapshot(savedDefinitions)) {
          throw const FormatException(
            'Work Directory changed after review. Preview the roster again '
            'before replacing shift codes.',
          );
        }
      }
      for (final reviewed in coworkerUpdates) {
        final current = byId[reviewed.id];
        if (current == null || !_sameCoworkerTarget(current, reviewed)) {
          throw const FormatException(
            'A matched shift changed after review. Reopen the roster preview and try again.',
          );
        }
        coworkerTargets.add(current.copyWith(coworkers: reviewed.coworkers));
      }

      final existingIds = byId.keys.toSet();
      // A newly reviewed roster is authoritative for each code it contains.
      // Keep other codes and historical occurrence snapshots intact.
      for (final definition in definitionsToSave) {
        final previous = savedDefinitions
            .where((saved) =>
                _sameExactRosterCodeIdentity(saved, definition) &&
                (reviewedCodeDefinitions == null ||
                    saved.overlapsEffectivePeriod(definition)))
            .toList();
        if (previous.isEmpty && reviewedCodeDefinitions != null) continue;
        if (definitionsToSave.any(
              (peer) =>
                  peer.assignmentRole != null &&
                  _sameExactRosterCodeIdentity(peer, definition),
            ) ||
            previous.any((saved) => saved.assignmentRole != null)) {
          // New dated roles never replace previously recorded windows.
          continue;
        }
        // Reviewed imports replace directory rows only. Even a missing
        // meaning on an old or future shift is part of its saved snapshot.
        if (reviewedCodeDefinitions != null) {
          for (final saved in previous) {
            await legendRepository.delete(saved.id);
          }
          continue;
        }
        for (final item in savedItems) {
          if (item.kind != ScheduleKind.work ||
              item.codeMeaning?.trim().isNotEmpty == true ||
              _normalizeRosterCode(item.code) !=
                  _normalizeRosterCode(definition.code) ||
              item.employerName?.trim().toLowerCase() !=
                  definition.employer.trim().toLowerCase()) {
            continue;
          }
          if (item.recurrence != null) {
            throw FormatException(
              'Code ${definition.code} is used by an older repeating shift without a saved meaning. Save that meaning before replacing this code.',
            );
          }
          final applicable = previous.where(
            (saved) => saved.appliesOn(item.startDate),
          );
          if (applicable.isEmpty) continue;
          final historical = selectEffectiveWorkCodeDefinition(
            applicable,
            item.startDate,
          );
          if (historical == null) {
            throw FormatException(
              'Code ${definition.code} has conflicting saved meanings for an older shift. Resolve that history before replacing this code.',
            );
          }
          final meaning = historical.assignmentDetails.trim();
          if (meaning.isNotEmpty) {
            await save(item.copyWith(codeMeaning: meaning));
          }
        }
        for (final saved in previous) {
          await legendRepository.delete(saved.id);
        }
      }
      for (final definition in definitionsToSave) {
        await legendRepository.save(definition);
      }
      codeDefinitionsSaved = definitionsToSave.length;
      for (final profile in supervisorProfiles) {
        if (!knownSupervisorIds.add(profile.id)) continue;
        await supervisorRepository.save(profile);
        supervisorsAdded++;
      }
      for (final item in eventItems) {
        if (existingIds.contains(item.id)) {
          final revisePlan = revisionIds.contains(item.id);
          if (!replaceExisting && !revisePlan) {
            skipped++;
            continue;
          }
          final previous = byId[item.id]!;
          final convertToDayOff = confirmedDayOffIds.contains(item.id);
          final changeCode = confirmedCodeChangeIds.contains(item.id);
          if (!changeCode &&
              !convertToDayOff &&
              previous.workCategory == WorkCategory.shift &&
              previous.code != item.code &&
              (rosterPersonDayKey(previous) != null ||
                  rosterPersonDayKey(item) != null)) {
            throw const FormatException(
              'A different roster code needs separate confirmation.',
            );
          }
          if (previous.isDayOff != item.isDayOff && !convertToDayOff) {
            throw const FormatException(
              'A day off and a work shift cannot replace each other without a separate review.',
            );
          }
          final employer = previous.employerName?.trim().toLowerCase();
          if (previous.kind == ScheduleKind.work &&
              ((employer != null &&
                      employer.isNotEmpty &&
                      employer != item.employerName?.trim().toLowerCase()) ||
                  rosterStaffConflict(previous, item))) {
            throw const FormatException(
              'This shift belongs to a different employer or employee. Review the roster match.',
            );
          }
          final linkedSessions =
              await (database.select(database.workSessionRows)
                    ..where((row) => row.scheduleItemId.equals(item.id))
                    ..limit(2))
                  .get();
          final hasHistory =
              previous.isCompleted ||
              (previous.kind == ScheduleKind.work &&
                  await _hasRecordedShiftEvidence(item.id));
          if (revisePlan) {
            final tracked = confirmedTrackedPlanIds.contains(item.id);
            final sessionMatches = tracked
                ? linkedSessions.length == 1 &&
                      linkedSessions.single.id == reviewedSessionIds[item.id] &&
                      linkedSessions.single.completedAt == null &&
                      linkedSessions.single.occurrenceDate ==
                          previous.startDate.toString()
                : linkedSessions.isEmpty;
            final datedLink =
                await (database.select(database.workOccurrenceCoworkerRows)
                      ..where((row) => row.shiftItemId.equals(item.id))
                      ..limit(1))
                    .getSingleOrNull();
            final allowed = switch ((convertToDayOff, changeCode)) {
              (true, false) => canConvertRosterPlanToDayOff(previous, item),
              (false, true) => canChangeRosterCode(previous, item),
              (false, false) => canReviseRosterPlan(previous, item),
              (true, true) => false,
            };
            if (hasHistory || !sessionMatches || datedLink != null || !allowed) {
              throw const FormatException(
                'This shift or its linked records changed. Review the planned hours again.',
              );
            }
            // A roster revision owns neither the worker's annotations nor
            // the recorded facts. Use the saved item as the base.
            final replacement = convertToDayOff
                ? rosterDayOffReplacement(previous, item)
                : changeCode
                ? rosterCodeReplacement(previous, item)
                : previous.copyWith(
                    intervals: item.intervals,
                    importProvenance: item.importProvenance,
                  );
            await save(replacement);
            replaced++;
            continue;
          }
          if (hasHistory || linkedSessions.isNotEmpty) {
            if (!_sameImportedOccurrence(previous, item)) {
              throw const FormatException(
                'This saved shift has completed or tracked work. Keep its recorded hours and review the roster change separately.',
              );
            }
            // The source can be imported again without resetting completion,
            // actual intervals, active work or verified historical details.
            skipped++;
            continue;
          }
          replaced++;
          await _reconcileOccurrenceCoworkers(item);
        } else {
          inserted++;
        }
        await save(item);
        // Only an accepted, source-identified roster event may establish its
        // own dated coworker history. Physical grid cells have a distinct
        // importer UID; generic OCR text and manual events do not qualify.
        final provenance = item.importProvenance;
        final code = item.code?.trim();
        final sourceBackedRow =
            provenance != null &&
            (provenance.format == 'Shift & Study CSV v1' ||
                (const {
                      'pdf-ocr',
                      'csv-roster-table',
                      'xlsx-roster-table',
                      'image-ocr',
                    }.contains(provenance.format) &&
                    ((provenance.uid.startsWith('roster-cell-') &&
                            item.id.startsWith('roster-ocr-') &&
                            provenance.sourceText.startsWith('Roster cell ')) ||
                        (provenance.uid.startsWith('roster-correction-') &&
                            item.id == provenance.uid &&
                            provenance.sourceText.startsWith(
                              'Roster cell ',
                            )))));
        if (provenance != null &&
            sourceBackedRow &&
            provenance.sourceText.trim().isNotEmpty &&
            item.kind == ScheduleKind.work &&
            (item.workCategory == WorkCategory.shift ||
                item.workCategory == WorkCategory.callOut) &&
            item.recurrence == null &&
            !item.hasNoTime &&
            code != null &&
            code.isNotEmpty &&
            (item.coworkers.isNotEmpty ||
                rosterAssociations.containsKey((item.id, item.startDate)))) {
          final key = (item.id, item.startDate);
          await _writeOccurrence(
            WorkOccurrenceCoworkers(
              shiftItemId: item.id,
              occurrenceDate: item.startDate,
              rosterCode: code,
              employerName: item.employerName,
              coworkers: item.coworkers,
            ),
            proposed: rosterAssociations[key],
            reviewed: reviewedAssociations[key],
            reviewedEventNames: reviewedItems == null
                ? null
                : reviewedOccurrenceNames ?? const {},
          );
        } else if (rosterAssociations[(item.id, item.startDate)]?.isNotEmpty ==
            true) {
          throw const FormatException(
            'Assignments require a dated roster shift.',
          );
        }
      }
      for (final updated in coworkerTargets) {
        await save(updated);
      }
      for (final update in dated) {
        final current = byId[update.shiftItemId];
        final currentEmployer = current?.employerName?.trim().toLowerCase();
        final reviewedEmployer = update.employerName?.trim().toLowerCase();
        if (current == null ||
            current.kind != ScheduleKind.work ||
            (current.workCategory != WorkCategory.shift &&
                current.workCategory != WorkCategory.callOut) ||
            current.hasNoTime ||
            !_isOccurrence(current, update.occurrenceDate) ||
            _normalizeRosterCode(current.code) !=
                _normalizeRosterCode(update.rosterCode) ||
            currentEmployer != reviewedEmployer) {
          throw const FormatException(
            'A matched shift occurrence changed after review. Reopen the roster preview and try again.',
          );
        }
        final key = (update.shiftItemId, update.occurrenceDate);
        await _writeOccurrence(
          update,
          proposed: rosterAssociations[key],
          reviewed: reviewedAssociations[key],
        );
      }
      if (historyDraft != null) {
        await ScheduleImportHistoryRepository(database).recordWithinTransaction(
          historyDraft,
          acceptedCount:
              inserted +
              replaced +
              coworkerTargets.length +
              dated
                  .where((update) => !coworkerIds.contains(update.shiftItemId))
                  .length +
              definitionsToSave.length +
              supervisorsAdded,
          // Include repeated definitions and already saved supervisors.
          additionalSkippedCount:
              skipped +
              (codeDefinitions.length - definitionsToSave.length) +
              (supervisorProfiles.length - supervisorsAdded),
        );
      }
    });
    return ScheduleImportResult(
      inserted: inserted,
      replaced: replaced,
      skipped: skipped,
      supervisorsAdded: supervisorsAdded,
      codeDefinitionsSaved: codeDefinitionsSaved,
      codeDefinitionsSkipped: codeDefinitionsSkipped,
    );
  }

  bool _sameCoworkerTarget(ScheduleItem current, ScheduleItem reviewed) {
    if (current.kind != ScheduleKind.work ||
        current.hasNoTime ||
        current.workCategory == WorkCategory.dayOff ||
        current.workCategory == WorkCategory.restDay ||
        current.workCategory == WorkCategory.leave) {
      return false;
    }
    final currentEmployer = current.employerName?.trim().toLowerCase();
    final reviewedEmployer = reviewed.employerName?.trim().toLowerCase();
    return reviewed.kind == ScheduleKind.work &&
        current.startDate == reviewed.startDate &&
        _normalizeRosterCode(current.code) ==
            _normalizeRosterCode(reviewed.code) &&
        currentEmployer == reviewedEmployer &&
        current.workCategory == reviewed.workCategory &&
        current.timeZoneId == reviewed.timeZoneId &&
        current.intervals.length == reviewed.intervals.length &&
        List.generate(current.intervals.length, (index) => index).every(
          (index) => current.intervals[index] == reviewed.intervals[index],
        );
  }

  // A second task may appear between review and save, or arrive in the
  // same batch. Index only affected staff-days, including the original
  // identity of a shift that is being converted. Never infer a cancellation
  // from other missing rows or from a name alone.
  void _validateRosterScope(
    List<ScheduleItem> saved,
    List<ScheduleItem> incoming,
    Set<String> confirmedCodeChangeIds,
  ) {
    final keys = <String, Set<String>>{};
    final daysOff = <String>{};
    final changedDays = <String>{};
    final incomingShifts = <String, Set<String>>{};
    for (final item in incoming) {
      final key = rosterPersonDayKey(item);
      if (key == null) continue;
      (keys[key] ??= {}).add(item.id);
      if (confirmedCodeChangeIds.contains(item.id)) changedDays.add(key);
      if (item.workCategory == WorkCategory.shift) {
        (incomingShifts[key] ??= {}).add(item.id);
      }
      if (item.isDayOff) daysOff.add(key);
    }
    if (keys.isEmpty) return;
    final savedShiftDays = <String>{};
    for (final item in saved) {
      final key = rosterPersonDayKey(item);
      if (key == null || !keys.containsKey(key)) continue;
      keys[key]!.add(item.id);
      if (item.workCategory == WorkCategory.shift) {
        savedShiftDays.add(key);
        incomingShifts[key]?.remove(item.id);
      }
      if (item.isDayOff) daysOff.add(key);
    }
    // A fresh document may give an existing assignment a different code
    // and therefore a new proposed ID. Don't append it as a second shift.
    // Existing independent tasks remain eligible for ordinary reimport.
    if (changedDays.any((key) => keys[key]!.length > 1) ||
        savedShiftDays.any((key) => incomingShifts[key]?.isNotEmpty == true)) {
      throw const FormatException(
        'Another shift matches this employee and date. Review the roster before changing the code.',
      );
    }
    if (daysOff.any((key) => keys[key]!.length > 1)) {
      throw const FormatException(
        'A day off conflicts with another entry for this person and date. Review the roster again.',
      );
    }
  }

  // Occurrence-level completion, submitted time and corrections can all
  // exist independently of the event's completion flag and timer session.
  Future<bool> _hasRecordedShiftEvidence(String id) async {
    final overtime =
        await (database.select(database.workOvertimeRows)
              ..where((row) => row.shiftItemId.equals(id))
              ..limit(1))
            .getSingleOrNull();
    if (overtime != null) return true;
    final correction =
        await (database.select(database.workFinishTimeCorrectionRows)
              ..where((row) => row.shiftItemId.equals(id))
              ..limit(1))
            .getSingleOrNull();
    return correction != null;
  }

  bool _sameImportedOccurrence(ScheduleItem saved, ScheduleItem incoming) {
    if (saved.kind != incoming.kind ||
        saved.workCategory != incoming.workCategory ||
        saved.startDate != incoming.startDate ||
        saved.timeZoneId != incoming.timeZoneId ||
        saved.deadlineType != incoming.deadlineType ||
        saved.employerName?.trim().toLowerCase() !=
            incoming.employerName?.trim().toLowerCase() ||
        _normalizeRosterCode(saved.code) !=
            _normalizeRosterCode(incoming.code) ||
        !_sameRecurrence(saved.recurrence, incoming.recurrence) ||
        saved.intervals.length != incoming.intervals.length) {
      return false;
    }
    for (var index = 0; index < saved.intervals.length; index++) {
      if (saved.intervals[index] != incoming.intervals[index]) return false;
    }
    return true;
  }

  bool _sameRecurrence(WeeklyRecurrence? left, WeeklyRecurrence? right) {
    if (left == null || right == null) return left == null && right == null;
    return left.until == right.until &&
        left.weekdays.length == right.weekdays.length &&
        left.weekdays.containsAll(right.weekdays) &&
        left.exceptionDates.length == right.exceptionDates.length &&
        left.exceptionDates.containsAll(right.exceptionDates);
  }

  bool _isNewerRosterDefinition(
    WorkCodeLegend other,
    WorkCodeLegend incoming,
  ) {
    final end = other.effectiveEndDate;
    final start = other.effectiveStartDate;
    if (end == null ||
        start == null ||
        !_sameExactRosterCodeIdentity(other, incoming)) {
      return false;
    }
    final order = end.compareTo(incoming.effectiveEndDate!);
    return order > 0 ||
        (order == 0 && start.compareTo(incoming.effectiveStartDate!) > 0);
  }

  bool _sameExactRosterCodeIdentity(
    WorkCodeLegend left,
    WorkCodeLegend right,
  ) => _rosterCodeIdentity(left) == _rosterCodeIdentity(right);

  (String, String) _rosterCodeIdentity(WorkCodeLegend entry) =>
      (_normalizeRosterCode(entry.code), entry.employer.trim().toLowerCase());

  bool _sameRosterCodeTimes(WorkCodeLegend left, WorkCodeLegend right) {
    final leftWindows = _normalizedWindows(left);
    final rightWindows = _normalizedWindows(right);
    return leftWindows.length == rightWindows.length &&
        List.generate(
          leftWindows.length,
          (index) => index,
        ).every((index) => leftWindows[index] == rightWindows[index]);
  }

  bool _sameRosterCodePeriod(WorkCodeLegend left, WorkCodeLegend right) =>
      left.effectiveStartDate == right.effectiveStartDate &&
      left.effectiveEndDate == right.effectiveEndDate;

  bool _sameRosterCodeContent(WorkCodeLegend left, WorkCodeLegend right) {
    if (left.assignmentRole != right.assignmentRole ||
        !_sameRosterCodeTimes(left, right) ||
        left.assignmentDetails.trim() != right.assignmentDetails.trim()) {
      return false;
    }
    final leftReferences = left.flightIds
        .map((id) => id.trim().toUpperCase())
        .toSet();
    final rightReferences = right.flightIds
        .map((id) => id.trim().toUpperCase())
        .toSet();
    return leftReferences.length == rightReferences.length &&
        leftReferences.containsAll(rightReferences);
  }

  List<WorkCodeTimeWindow> _normalizedWindows(WorkCodeLegend definition) =>
      [...definition.timeWindows]..sort((left, right) {
        final start = left.startMinute.compareTo(right.startMinute);
        if (start != 0) return start;
        final end = left.endMinute.compareTo(right.endMinute);
        if (end != 0) return end;
        return left.endDayOffset.compareTo(right.endDayOffset);
      });

  String _normalizeRosterCode(String? code) =>
      (code ?? '').trim().replaceAll(RegExp(r'\s+'), '').toUpperCase();

  CivilDate _date(String raw) {
    final pieces = raw.split('-').map(int.parse).toList();
    if (pieces.length != 3) throw FormatException('Invalid stored civil date.');
    return CivilDate(pieces[0], pieces[1], pieces[2]);
  }

  CivilTimeFoldChoice? _foldChoice(String? raw) => switch (raw) {
    null => null,
    'earlier' => CivilTimeFoldChoice.earlier,
    'later' => CivilTimeFoldChoice.later,
    _ => throw FormatException('Invalid stored civil-time fold choice.'),
  };

  ScheduleImportProvenance? _importProvenance(ScheduleRow row) {
    final values = [
      row.importFormat,
      row.importUid,
      row.importSourceName,
      row.importSourceText,
      row.importedAt,
    ];
    if (values.every((value) => value == null)) return null;
    if (values.any((value) => value == null)) {
      throw const FormatException('Stored import provenance is incomplete.');
    }
    final importedAt = DateTime.tryParse(row.importedAt!);
    if (importedAt == null || !importedAt.isUtc) {
      throw const FormatException('Stored import date is invalid.');
    }
    return ScheduleImportProvenance(
      format: row.importFormat!,
      uid: row.importUid!,
      sourceName: row.importSourceName!,
      sourceText: row.importSourceText!,
      importedAt: importedAt,
    );
  }
}

CivilTimeFoldChoice? _decodeFoldChoice(String? raw) => switch (raw) {
  null => null,
  'earlier' => CivilTimeFoldChoice.earlier,
  'later' => CivilTimeFoldChoice.later,
  _ => throw const FormatException('Invalid stored civil-time fold choice.'),
};

String? _encodeActualIntervals(List<EventInterval>? intervals) =>
    intervals == null
    ? null
    : jsonEncode([
        for (final interval in intervals)
          {
            'startDayOffset': interval.startDayOffset,
            'startMinute': interval.startMinute,
            'endDayOffset': interval.endDayOffset,
            'endMinute': interval.endMinute,
            'startFoldChoice': interval.startFoldChoice?.name,
            'endFoldChoice': interval.endFoldChoice?.name,
          },
      ]);

List<EventInterval>? _decodeActualIntervals(String? value) {
  if (value == null) return null;
  try {
    final decoded = jsonDecode(value);
    if (decoded is! List) {
      throw const FormatException('Invalid actual intervals.');
    }
    return [
      for (final item in decoded)
        if (item is Map<String, dynamic>)
          EventInterval(
            startDayOffset: item['startDayOffset'] as int,
            startMinute: item['startMinute'] as int,
            endDayOffset: item['endDayOffset'] as int,
            endMinute: item['endMinute'] as int,
            startFoldChoice: _decodeFoldChoice(
              item['startFoldChoice'] as String?,
            ),
            endFoldChoice: _decodeFoldChoice(item['endFoldChoice'] as String?),
          )
        else
          throw const FormatException('Invalid actual interval.'),
    ];
  } on FormatException {
    rethrow;
  } on Object {
    throw const FormatException('Invalid actual intervals.');
  }
}

List<String> _decodeCoworkers(String value) {
  try {
    final decoded = jsonDecode(value);
    if (decoded is! List ||
        decoded.length > 100 ||
        decoded.any((name) => name is! String)) {
      throw const FormatException('Invalid stored coworkers.');
    }
    return decoded.cast<String>();
  } on FormatException {
    rethrow;
  } on Object {
    throw const FormatException('Invalid stored coworkers.');
  }
}

class ScheduleRestoreResult {
  const ScheduleRestoreResult({
    required this.inserted,
    required this.skipped,
    required this.removed,
  });

  final int inserted;
  final int skipped;
  final int removed;
}

class ScheduleImportResult {
  const ScheduleImportResult({
    required this.inserted,
    required this.replaced,
    required this.skipped,
    this.supervisorsAdded = 0,
    this.codeDefinitionsSaved = 0,
    this.codeDefinitionsSkipped = 0,
  });

  final int inserted;
  final int replaced;
  final int skipped;
  final int supervisorsAdded;
  final int codeDefinitionsSaved;
  final int codeDefinitionsSkipped;
}

DeadlineType _deadlineType(int? index) {
  if (index == null || index < 0 || index >= DeadlineType.values.length) {
    throw const FormatException('Invalid stored deadline type.');
  }
  return DeadlineType.values[index];
}
