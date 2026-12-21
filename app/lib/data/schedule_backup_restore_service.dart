import 'academic_term_repository.dart';
import 'schedule_backup.dart';
import 'schedule_database.dart';
import 'schedule_repository.dart';
import 'supervisor_repository.dart';
import 'work_code_legend_repository.dart';
import 'work_occurrence_coworker_repository.dart';
import 'work_overtime_repository.dart';
import 'work_session_repository.dart';
import '../domain/work_overtime.dart';

/// Restores saved schedules and the reference records needed to understand
/// them, without changing the device's app preferences or widget setup.
class ScheduleBackupRestoreService {
  const ScheduleBackupRestoreService();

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
    });
    return result;
  }
}
