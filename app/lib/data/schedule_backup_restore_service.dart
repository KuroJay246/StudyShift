import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart' show listEquals;

import '../domain/hour_evidence.dart'
    show HourDocument, occurrenceLink, sessionLink;
import '../domain/schedule.dart';
import '../domain/schedule_engine.dart';

import 'academic_term_repository.dart';
import 'hour_evidence_repository.dart';
import 'pay_profile_repository.dart';
import 'schedule_backup.dart';
import 'schedule_database.dart';
import 'schedule_repository.dart';
import 'supervisor_repository.dart';
import 'work_code_legend_repository.dart';
import 'work_occurrence_coworker_repository.dart';
import 'work_overtime_repository.dart';
import 'work_session_repository.dart';
import '../domain/pay_profile.dart' show PayAssignment;
import '../domain/work_occurrence_coworkers.dart';
import '../domain/work_overtime.dart';
import '../domain/work_code_legend.dart';

/// Restores saved schedules and the reference records needed to understand
/// them, without changing the device's app preferences or widget setup.
class ScheduleBackupRestoreService {
  const ScheduleBackupRestoreService();

  /// Capture linked events and hour revisions at the same database snapshot.
  /// Release the transaction before encryption and Android file selection.
  Future<Uint8List> createBackup(
    ScheduleDatabase database, {
    required String passphrase,
  }) async {
    final data = await database.transaction(() async {
      final List<WorkCodeLegend> legends;
      try {
        legends = await WorkCodeLegendRepository(database).getItems();
      } on FormatException {
        throw const FormatException(
          'A saved shift-code definition could not be read. No backup file was created. Check Work > Shift codes and try again.',
        );
      }
      final overtime = WorkOvertimeRepository(database);
      final pay = PayProfileRepository(database);
      final items = await ScheduleRepository(database).getItems();
      final byId = {for (final item in items) item.id: item};
      final links = await WorkOccurrenceCoworkerRepository(database).getAll();
      return ScheduleBackup(
        createdAt: DateTime.now().toUtc(),
        items: items,
        workCodeLegends: legends,
        academicTerms: await AcademicTermRepository(database).getItems(),
        supervisors: await SupervisorRepository(database).getItems(),
        overtimeAdjustments: await overtime.getAll(),
        finishTimeCorrections: await overtime.getFinishTimeCorrections(),
        // Earlier editors left dated links behind when a shift changed.
        // Preserve their original scope in the file without mutating the DB.
        occurrenceCoworkers: [
          for (final link in links)
            if (byId[link.shiftItemId] case final item?
                when !link.belongsTo(item))
              link.asHistory()
            else
              link,
        ],
        workSessions: await WorkSessionRepository(database).getAll(),
        hourDocuments: await HourEvidenceRepository(database)
            .getAll(includeHistory: true),
        payProfiles: await pay.profiles(),
        payAssignments: await pay.assignments(),
      );
    });
    return const ScheduleBackupCodec().encode(
      data.items,
      passphrase: passphrase,
      createdAt: data.createdAt,
      workCodeLegends: data.workCodeLegends,
      academicTerms: data.academicTerms,
      supervisors: data.supervisors,
      overtimeAdjustments: data.overtimeAdjustments,
      finishTimeCorrections: data.finishTimeCorrections,
      occurrenceCoworkers: data.occurrenceCoworkers,
      workSessions: data.workSessions,
      hourDocuments: data.hourDocuments,
      payProfiles: data.payProfiles,
      payAssignments: data.payAssignments,
    );
  }

  /// Recover only a missing employer from the same saved occurrence. Never
  /// infer identity from titles, codes, other employees or a matching date.
  Future<List<ScheduleItem>> missingEmployers(
    ScheduleDatabase db,
    ScheduleBackup backup,
  ) async {
    final source = {for (final s in backup.items) s.id: s};
    final candidates = <ScheduleItem>[];
    for (final item in await ScheduleRepository(db).getItems()) {
      final saved = source[item.id];
      final employer = saved?.employerName?.trim();
      if (saved == null ||
          employer == null ||
          employer.isEmpty ||
          employer != saved.employerName ||
          employer.length > 512 ||
          item.employerName?.trim().isNotEmpty == true ||
          item.kind != ScheduleKind.work ||
          item.workCategory != WorkCategory.shift ||
          item.recurrence != null ||
          item.actualIntervals != null ||
          item.intervals.isEmpty ||
          !ScheduleBackupCodec.eventContentsMatch(
            item.copyWith(employerName: employer),
            saved,
          )) {
        continue;
      }
      candidates.add(saved);
    }
    if (candidates.isEmpty) return const [];

    // A previously scoped session, pay rule, review or assignment requires a
    // separate edit. Do not move it into another employer's history.
    final blockedIds = {
      for (final row in await (db.selectOnly(
        db.workSessionRows,
      )..addColumns([db.workSessionRows.scheduleItemId])).get())
        row.read(db.workSessionRows.scheduleItemId),
      for (final session in backup.workSessions) session.scheduleItemId,
    };
    final scopedLinks = {
      for (final a in await PayProfileRepository(db).assignments()) a.link,
      for (final a in backup.payAssignments) a.link,
      for (final doc in [
        ...backup.hourDocuments,
        ...await HourEvidenceRepository(db).getAll(includeHistory: true),
      ])
        for (final line in doc.lines) line.link,
    };
    // Dated links are keyed by both shift and date. A current row must
    // never hide a moved shift's history, regardless of retrieval order.
    Map<String, WorkOccurrenceCoworkers> indexLinks(
      List<WorkOccurrenceCoworkers> rows,
    ) {
      final links = <String, WorkOccurrenceCoworkers>{};
      for (final row in rows) {
        if (links.containsKey(row.shiftItemId)) blockedIds.add(row.shiftItemId);
        links[row.shiftItemId] = row;
      }
      return links;
    }

    final currentLinks = indexLinks(
      await WorkOccurrenceCoworkerRepository(db).getAll(),
    );
    final priorLinks = indexLinks(backup.occurrenceCoworkers);
    return List.unmodifiable(
      candidates.where((item) {
        if (blockedIds.contains(item.id) ||
            scopedLinks.contains(occurrenceLink(item.id, item.startDate))) {
          return false;
        }
        final current = currentLinks[item.id], saved = priorLinks[item.id];
        if (current == null || saved == null) {
          return current == null && saved == null;
        }
        return !current.historical &&
            !saved.historical &&
            current.associations.isEmpty &&
            saved.associations.isEmpty &&
            current.employerName == null &&
            current.occurrenceDate == item.startDate &&
            current.rosterCode == saved.rosterCode &&
            saved.belongsTo(item) &&
            listEquals(current.coworkers, saved.coworkers);
      }),
    );
  }

  /// Recheck every displayed record under the same lock as the writes.
  /// All non-employer fields, including newer adjustments, remain local.
  Future<void> linkMissingEmployers(
    ScheduleDatabase db,
    ScheduleBackup backup,
    List<ScheduleItem> reviewed,
  ) async {
    const changed = FormatException(
      'These shifts changed. Review the backup again. No employers were linked.',
    );
    final selected = List<ScheduleItem>.of(reviewed);
    if (selected.isEmpty) return;
    await db.transaction(() async {
      final eligible = {
        for (final item in await missingEmployers(db, backup)) item.id: item,
      };
      if (eligible.length != selected.length) throw changed;
      final linked = {
        for (final row in backup.occurrenceCoworkers) row.shiftItemId,
      };
      for (final item in selected) {
        final current = eligible.remove(item.id);
        if (current == null ||
            !ScheduleBackupCodec.eventContentsMatch(item, current)) {
          throw changed;
        }
        final count =
            await (db.update(
              db.scheduleRows,
            )..where((s) => s.id.equals(item.id))).write(
              ScheduleRowsCompanion(employerName: Value(item.employerName)),
            );
        if (count != 1) throw changed;
        final updatedLinks =
            await (db.update(db.workOccurrenceCoworkerRows)..where(
                  (row) =>
                      row.shiftItemId.equals(item.id) &
                      row.occurrenceDate.equals(item.startDate.toString()) &
                      row.employerName.isNull(),
                ))
                .write(
                  WorkOccurrenceCoworkerRowsCompanion(
                    employerName: Value(item.employerName),
                  ),
                );
        if (updatedLinks != (linked.contains(item.id) ? 1 : 0)) throw changed;
      }
    });
  }

  /// Merge keeps local events on ID collisions. Do not silently attach
  /// evidence from one side to a different source on the other.
  Future<void> _checkHourLinks(
    ScheduleDatabase db,
    ScheduleBackup backup,
    List<ScheduleItem> restoredItems,
  ) async {
    final saved = {
      for (final doc in await HourEvidenceRepository(db).getAll()) doc.id: doc,
    };
    final incoming = HourEvidenceRepository.validateHistory(
      backup.hourDocuments,
    );
    // Only the winning revision participates in comparisons. Equal revisions
    // are checked for identical content by HourEvidenceRepository.restoreItems.
    final checks = <(HourDocument, bool)>[
      for (final doc in incoming.values)
        if (doc.revision > (saved[doc.id]?.revision ?? 0)) (doc, true),
      for (final doc in saved.values)
        if (doc.revision > (incoming[doc.id]?.revision ?? 0)) (doc, false),
    ];
    if (!checks.any((pair) => pair.$1.lines.any((l) => l.link != null))) return;
    final local = {
      for (final item in await ScheduleRepository(db).getItems()) item.id: item,
    };
    final imported = {for (final item in restoredItems) item.id: item};
    final sessions = {
      for (final session in await WorkSessionRepository(db).getAll())
        sessionLink(session.id): session,
    };
    final importedSessions = {
      for (final session in backup.workSessions)
        sessionLink(session.id): session,
    };
    const conflict = FormatException(
      'An hour record would link to different work. Nothing was restored. '
      'Check the linked shift or session before merging.',
    );
    for (final (doc, fromBackup) in checks) {
      for (final line in doc.lines) {
        final link = line.link;
        if (link == null) continue;
        bool inScope(CivilDate day, String? employer) =>
            doc.covers(day) &&
            (line.date == null || line.date == day) &&
            employer?.trim() == doc.employer.trim();
        if (link.startsWith('session:')) {
          // Conflicting session contents already fail session restore. Check
          // the remaining case of a previously missing standalone session.
          if (sessions.containsKey(link) &&
              importedSessions.containsKey(link)) {
            continue;
          }
          final other = (fromBackup ? sessions : importedSessions)[link];
          if (other != null &&
              other.scheduleItemId == null &&
              (other.category == WorkCategory.shift ||
                  other.category == WorkCategory.callOut) &&
              inScope(other.occurrenceDate, other.employerName)) {
            throw conflict;
          }
          continue;
        }
        if (!link.startsWith('occ:')) continue;
        final separator = link.indexOf(':', 4);
        if (separator < 0) continue;
        final parsed = DateTime.tryParse(
          '${link.substring(4, separator)}T00:00:00Z',
        );
        if (parsed == null) continue;
        final day = CivilDate.fromDateTime(parsed);
        final id = link.substring(separator + 1);
        if (link != occurrenceLink(id, day)) continue;
        final existing = local[id], restored = imported[id];
        if (!fromBackup && existing != null) continue;
        final other = fromBackup ? existing : restored;
        if (other == null ||
            other.kind != ScheduleKind.work ||
            !const {
              WorkCategory.shift,
              WorkCategory.callOut,
              WorkCategory.overtime,
            }.contains(other.workCategory) ||
            !inScope(day, other.employerName) ||
            const ScheduleEngine().expand([other], day, day).isEmpty) {
          continue;
        }
        if (existing == null ||
            restored == null ||
            !ScheduleBackupCodec.eventContentsMatch(existing, restored)) {
          throw conflict;
        }
      }
    }
  }

  Future<ScheduleRestoreResult> restore(
    ScheduleDatabase database,
    ScheduleBackup backup, {
    required bool replaceExisting,
  }) async {
    late final ScheduleRestoreResult result;
    await database.transaction(() async {
      final termIds = await AcademicTermRepository(database)
          .restoreItems(backup.academicTerms, replaceExisting: replaceExisting);
      final restoredItems = backup.items
          .map((item) {
            final termId = item.academicTermId;
            return termId == null
                ? item
                : item.copyWith(academicTermId: termIds[termId]);
          })
          .toList(growable: false);
      if (!replaceExisting) {
        await _checkHourLinks(database, backup, restoredItems);
      }
      // A legacy Replace keeps local pay history. A Merge can also
      // reintroduce work for a retained link whose source was deleted.
      final pay = PayProfileRepository(database);
      final retainsPins =
          !replaceExisting ||
          (backup.payProfiles.isEmpty && backup.payAssignments.isEmpty);
      final retained = retainsPins
          ? await pay.assignments()
          : const <PayAssignment>[];
      final importedPins = replaceExisting
          ? const <PayAssignment>[]
          : backup.payAssignments;
      if (retained.isNotEmpty || importedPins.isNotEmpty) {
        final local = {
          for (final item in await ScheduleRepository(database).getItems())
            item.id: item,
        };
        final incoming = {for (final item in restoredItems) item.id: item};
        final sessions = {
          for (final session in await WorkSessionRepository(database).getAll())
            session.id: session,
        };
        final imported = {for (final s in backup.workSessions) s.id: s};
        const conflict = FormatException(
          'A pay assignment conflicts with existing work. Nothing was restored.',
        );
        // An incoming pin must agree with any local work the merge keeps.
        // A local-only pin must agree with any newly installed source.
        // The repository checks the revision history of shared pins.
        final importedLinks = {for (final pin in importedPins) pin.link};
        for (final pin in [
          ...importedPins,
          for (final pin in retained)
            if (!importedLinks.contains(pin.link)) pin,
        ]) {
          pin.validate();
          bool needsMatch(bool hasLocal, bool hasIncoming) =>
              importedLinks.contains(pin.link)
              ? hasLocal
              : hasIncoming && (replaceExisting || !hasLocal);

          if (pin.link.startsWith('session:')) {
            final id = pin.link.substring('session:'.length);
            if (needsMatch(
                  sessions.containsKey(id),
                  imported.containsKey(id),
                ) &&
                sessions[id] != imported[id]) {
              throw conflict;
            }
          } else {
            final id = pin.link.substring('occ:${pin.date}:'.length);
            final saved = local[id];
            final restored = incoming[id];
            if (needsMatch(saved != null, restored != null) &&
                (saved == null ||
                    restored == null ||
                    !ScheduleBackupCodec.eventContentsMatch(saved, restored))) {
              throw conflict;
            }
          }
        }
      }
      if (backup.overtimeAdjustments.isNotEmpty ||
          backup.occurrenceCoworkers.isNotEmpty ||
          backup.finishTimeCorrections.isNotEmpty ||
          backup.workSessions.isNotEmpty) {
        final linkedItemIds = <String>{
          for (final adjustment in backup.overtimeAdjustments)
            adjustment.shiftItemId,
          for (final assignment in backup.occurrenceCoworkers)
            assignment.shiftItemId,
          for (final correction in backup.finishTimeCorrections)
            correction.shiftItemId,
          for (final session in backup.workSessions)
            if (session.scheduleItemId != null) session.scheduleItemId!,
        };
        final incomingIds = restoredItems.map((item) => item.id).toSet();
        if (!incomingIds.containsAll(linkedItemIds)) {
          throw const FormatException(
            'This backup has linked work details without their source shifts. No data was restored.',
          );
        }
        if (!replaceExisting) {
          final existingById = {
            for (final item in await ScheduleRepository(database).getItems())
              item.id: item,
          };
          for (final incoming in restoredItems) {
            if (!linkedItemIds.contains(incoming.id)) continue;
            final existing = existingById[incoming.id];
            if (existing != null &&
                !ScheduleBackupCodec.eventContentsMatch(existing, incoming)) {
              throw const FormatException(
                'This backup links work details to an event ID that already has different details on this device. No data was restored. Choose Replace or resolve the conflicting event first.',
              );
            }
          }
        }
      }
      result = await ScheduleRepository(database)
          .restoreItems(restoredItems, replaceExisting: replaceExisting);
      await WorkCodeLegendRepository(
        database,
      ).restoreItems(backup.workCodeLegends, replaceExisting: replaceExisting);
      await SupervisorRepository(database)
          .restoreItems(backup.supervisors, replaceExisting: replaceExisting);
      await WorkOvertimeRepository(database).restoreItems(
        backup.overtimeAdjustments,
        replaceExisting: replaceExisting,
      );
      final correctionRepository = WorkOvertimeRepository(database);
      final corrections = replaceExisting
          ? backup.finishTimeCorrections
          : [
              ...await correctionRepository.getFinishTimeCorrections(),
              ...backup.finishTimeCorrections,
            ];
      final uniqueCorrections = <String, WorkFinishTimeCorrection>{};
      for (final correction in corrections) {
        uniqueCorrections.putIfAbsent(correction.id, () => correction);
      }
      await correctionRepository.replaceFinishTimeCorrections(
        uniqueCorrections.values.toList(growable: false),
      );
      final coworkerRepository = WorkOccurrenceCoworkerRepository(database);
      await coworkerRepository.restoreItems(
        backup.occurrenceCoworkers,
        replaceExisting: replaceExisting,
      );
      // Older backups can contain dated roster events with item-level names
      // and no occurrence table. Recover only when the restored event is the
      // same portable record, including on a repeated merge.
      final storedById = {
        for (final item in await ScheduleRepository(database).getItems())
          item.id: item,
      };
      await coworkerRepository.restoreLegacyItemCoworkers([
        for (final incoming in restoredItems)
          if (incoming.coworkers.isNotEmpty &&
              storedById[incoming.id] != null &&
              ScheduleBackupCodec.eventContentsMatch(
                storedById[incoming.id]!,
                incoming,
              ))
            storedById[incoming.id]!,
      ]);
      await WorkSessionRepository(database)
          .restoreItems(backup.workSessions, replaceExisting: replaceExisting);
      await HourEvidenceRepository(database)
          .restoreItems(backup.hourDocuments, replaceExisting: replaceExisting);
      await pay.restoreItems(
        backup.payProfiles,
        backup.payAssignments,
        replaceExisting: replaceExisting,
      );
    });
    return result;
  }
}
