import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';

import '../../application/dependencies.dart';
import '../../data/schedule_backup.dart';
import '../../data/schedule_backup_metadata_repository.dart';
import '../../data/schedule_backup_restore_service.dart';
import '../../data/schedule_repository.dart';
import '../../domain/schedule.dart';
import '../../platform/app_owned_state_reset_bridge.dart';
import '../../platform/schedule_backup_file_bridge.dart';
import '../design/studyshift_spacing.dart';

enum _RestoreChoice { merge, replace, linkEmployers }

// A second activation during a dialog's exit animation must not pop the
// backup page or another confirmation that has just opened.
void _closeDialog<T>(BuildContext context, [T? result]) {
  if (context.mounted && ModalRoute.of(context)?.isCurrent == true) {
    Navigator.pop(context, result);
  }
}

class BackupRestorePage extends ConsumerStatefulWidget {
  const BackupRestorePage({super.key});

  @override
  ConsumerState<BackupRestorePage> createState() => _BackupRestorePageState();
}

class _BackupRestorePageState extends ConsumerState<BackupRestorePage>
    with WidgetsBindingObserver {
  final _codec = const ScheduleBackupCodec();
  final _files = const ScheduleBackupFileBridge();
  bool _working = false;
  bool _committing = false;
  // A page stays mounted during the pop animation. A late file response
  // must not open a passphrase or restore dialog above the next screen.
  bool get _isCurrentPage => mounted && ModalRoute.of(context)?.isCurrent == true;
  bool get _canBegin => !_working && _isCurrentPage;
  String? _message;
  bool _messageIsError = false;
  ScheduleBackupMetadata? _backupMetadata;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_loadBackupMetadata());
    unawaited(_restorePendingSaveOutcome());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_working) {
      unawaited(_restorePendingSaveOutcome());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _restorePendingSaveOutcome() async {
    final outcome = await _takePendingSaveOutcome();
    if (!mounted || outcome == null) return;
    await _showSaveOutcome(outcome);
  }

  Future<String?> _takePendingSaveOutcome() async {
    try {
      return await _files.consumePendingSaveOutcome();
    } on Object catch (_) {
      // A stale or unavailable recovery status must not block backup access.
      return null;
    }
  }

  Future<void> _showSaveOutcome(String outcome) async {
    switch (outcome) {
      case 'saved':
        await _recordBackupOutcome(saved: true);
        _showMessage(
          'Encrypted backup saved. Keep the passphrase safe; it cannot be recovered.',
        );
      case 'cancelled':
        _showMessage('Backup save cancelled.');
      case 'failed':
        await _recordBackupOutcome(saved: false);
        _showMessage('Backup could not be saved. Try again.', isError: true);
    }
  }

  Future<void> _loadBackupMetadata() async {
    try {
      final database = ref.read(scheduleDatabaseProvider);
      final metadata = await ScheduleBackupMetadataRepository(database).load();
      if (mounted && _backupMetadata == null) {
        setState(() => _backupMetadata = metadata);
      }
    } on Object catch (_) {
      // Backup history is informative only; it must never block manual backup.
    }
  }

  Future<void> _recordBackupOutcome({required bool saved}) async {
    try {
      final database = ref.read(scheduleDatabaseProvider);
      final repository = ScheduleBackupMetadataRepository(database);
      final now = DateTime.now();
      if (saved) {
        await repository.recordSuccess(now);
      } else {
        await repository.recordFailure(now);
      }
      // A recovered picker outcome can arrive before the initial history
      // read. Preserve the other timestamp even when the UI has no cache.
      if (!mounted) return;
      final metadata = await repository.load();
      if (mounted) setState(() => _backupMetadata = metadata);
    } on Object catch (_) {
      // A history write failure must not turn a completed backup into a failure.
    }
  }

  String _formatBackupTime(DateTime value) {
    final local = value.toLocal();
    final date = MaterialLocalizations.of(context).formatMediumDate(local);
    final time = MaterialLocalizations.of(context)
        .formatTimeOfDay(TimeOfDay.fromDateTime(local));
    return '$date at $time';
  }

  Widget _backupHistory() {
    final metadata = _backupMetadata;
    if (metadata == null) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Last successful backup save: ${metadata.lastSuccessAt == null ? 'None yet' : _formatBackupTime(metadata.lastSuccessAt!)}',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        if (metadata.lastFailureAt case final failedAt?) ...[
          const SizedBox(height: 4),
          Text(
            'Last failed backup attempt: ${_formatBackupTime(failedAt)}',
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: Theme.of(context).colorScheme.error),
          ),
        ],
      ],
    );
  }

  Future<void> _createBackup() async {
    if (!_canBegin) return;
    final passphrase = await _askForPassphrase(confirm: true);
    if (passphrase == null || !mounted) return;
    setState(() {
      _working = true;
      _message = null;
    });
    var saveRequested = false;
    try {
      final bytes = await const ScheduleBackupRestoreService().createBackup(
        ref.read(scheduleDatabaseProvider),
        passphrase: passphrase,
      );
      if (!mounted) return;
      final now = DateTime.now();
      saveRequested = true;
      final saved = await _files.save(
        bytes,
        fileName:
            'shift-study-${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}.ssbackup',
      );
      if (!mounted) return;
      final recoveredOutcome = await _takePendingSaveOutcome();
      if (!mounted) return;
      if (recoveredOutcome != null) {
        await _showSaveOutcome(recoveredOutcome);
      } else if (saved) {
        await _recordBackupOutcome(saved: true);
        _showMessage(
          'Encrypted backup saved. Keep the passphrase safe; it cannot be recovered.',
        );
      } else {
        _showMessage('Backup save cancelled.');
      }
    } on Object catch (error) {
      if (!mounted) return;
      // A failure preparing this backup cannot have a picker result. Leave
      // any earlier outcome for the normal page-load or resume recovery.
      final recoveredOutcome = saveRequested
          ? await _takePendingSaveOutcome()
          : null;
      if (!mounted) return;
      if (recoveredOutcome != null) {
        await _showSaveOutcome(recoveredOutcome);
      } else {
        await _recordBackupOutcome(saved: false);
        _showMessage(_safeError(error), isError: true);
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _restoreBackup() async {
    if (!_canBegin) return;
    setState(() {
      _working = true;
      _message = null;
    });
    final scope = ProviderScope.containerOf(context, listen: false);
    Uint8List? bytes;
    try {
      bytes = await _files.open();
      if (bytes == null || !_isCurrentPage) return;
    } catch (error) {
      if (_isCurrentPage) _showMessage(_safeError(error), isError: true);
      return;
    } finally {
      if (mounted) setState(() => _working = false);
    }

    final passphrase = await _askForPassphrase(confirm: false);
    if (passphrase == null || !_isCurrentPage) return;
    setState(() => _working = true);
    try {
      final backup = await _codec.decode(bytes, passphrase: passphrase);
      if (!_isCurrentPage) return;
      const service = ScheduleBackupRestoreService();
      final database = scope.read(scheduleDatabaseProvider);
      List<ScheduleItem> links;
      try {
        links = await service.missingEmployers(database, backup);
      } catch (_) {
        // Local damage must not prevent an ordinary recovery from backup.
        links = const [];
      }
      if (!_isCurrentPage) return;
      final choice = await _chooseRestore(
        backup.items.length,
        backup.workCodeLegends.length,
        backup.academicTerms.length,
        backup.supervisors.length,
        // Finishing a shift also creates an adjustment with zero extra time.
        backup.overtimeAdjustments.where((entry) => entry.minutes > 0).length,
        backup.finishTimeCorrections.length,
        backup.occurrenceCoworkers.length,
        backup.occurrenceCoworkers.where((entry) => entry.historical).length,
        backup.workSessions.length,
        backup.hourDocuments.map((doc) => doc.id).toSet().length,
        backup.payProfiles.map((profile) => profile.id).toSet().length,
        backup.payAssignments
            .map((assignment) => assignment.link)
            .toSet()
            .length,
        backup.createdAt,
        links.isNotEmpty,
      );
      if (choice == null || !_isCurrentPage) return;
      if (choice == _RestoreChoice.linkEmployers) {
        if (await _confirmLinks(links) != true || !_isCurrentPage) return;
        setState(() => _committing = true);
        await service.linkMissingEmployers(database, backup, links);
        scope.invalidate(scheduleItemsProvider);
        scope.invalidate(workOccurrenceCoworkersProvider);
        _showMessage(
          'Employer links updated for ${links.length} ${links.length == 1 ? "shift" : "shifts"}.',
        );
        return;
      }
      setState(() => _committing = true);
      final result = await service.restore(
        database,
        backup,
        replaceExisting: choice == _RestoreChoice.replace,
      );
      if (choice == _RestoreChoice.replace) {
        // Retire the old notice before the new schedule can report repairs.
        scope.invalidate(shiftRefreshNoticeProvider);
      }
      scope.invalidate(scheduleItemsProvider);
      scope.invalidate(workCodeLegendsProvider);
      scope.invalidate(academicTermsProvider);
      scope.invalidate(supervisorProfilesProvider);
      scope.invalidate(workOvertimeAdjustmentsProvider);
      scope.invalidate(workOccurrenceCoworkersProvider);
      scope.invalidate(workSessionsProvider);
      if (mounted) {
        final count = backup.hourDocuments.map((doc) => doc.id).toSet().length;
        final detail = count == 0
            ? ''
            : " $count hour ${count == 1 ? 'record' : 'records'} processed with revision history.";
        _showMessage('${_restoreSummary(result, choice)}$detail');
      }
    } on Object catch (error) {
      if (mounted) _showMessage(_safeError(error), isError: true);
    } finally {
      _finishOperation();
    }
  }

  void _finishOperation() {
    if (!mounted) return;
    setState(() {
      _working = false;
      _committing = false;
    });
  }

  Future<void> _resetAppData() async {
    if (!_canBegin) return;
    final firstConfirmation = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        icon: Icon(
          Icons.warning_amber_rounded,
          color: Theme.of(context).colorScheme.error,
        ),
        title: const Text('Reset StudyShift?'),
        content: const Text(
          'This permanently clears your StudyShift schedule, hour records and revisions, pay profiles and assignments, overtime, coworkers, shift codes, supervisors, terms, import history, preferences and widget settings. Android permission grants, home-screen widget placements, Clock and Calendar entries, and backup files you saved are kept. Create a backup first if you may need this data.',
        ),
        actions: [
          TextButton(
            onPressed: () => _closeDialog(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            onPressed: () => _closeDialog(context, true),
            child: const Text('Continue'),
          ),
        ],
      ),
    );
    if (firstConfirmation != true || !mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => const _FactoryResetConfirmDialog(),
    );
    if (confirmed != true || !mounted) return;
    // A confirmed reset belongs to the live app scope, even if navigation
    // removes this route while Android is clearing the app's own reminders.
    final scope = ProviderScope.containerOf(context, listen: false);
    setState(() {
      _working = true;
      _committing = true;
      _message = null;
    });
    var existingSchedule = const <ScheduleItem>[];
    var scheduleSnapshotLoaded = false;
    var nativeSettingsCleared = false;
    var cleaningReminders = false;
    var scheduleDataCleared = false;
    try {
      existingSchedule = await scope
          .read(scheduleRepositoryProvider)
          .getItems();
      scheduleSnapshotLoaded = true;
      scope.read(widgetSnapshotStoreProvider).invalidatePending();
      final nativeStateCleared = await const AppOwnedStateResetBridge().clear();
      if (!nativeStateCleared) {
        final remindersRestored = await _resyncReminders(
          scope,
          existingSchedule,
        );
        if (mounted) {
          _showMessage(
            remindersRestored
                ? 'Android settings could not be fully cleared. Your schedule was kept and its reminders were re-synced.'
                : 'Android settings could not be fully cleared. Your schedule was kept, but reminder status could not be restored.',
            isError: true,
          );
        }
        return;
      }
      nativeSettingsCleared = true;
      cleaningReminders = true;
      await scope
          .read(localReminderServiceProvider)
          .reconcile(const <ScheduleItem>[]);
      cleaningReminders = false;
      scope.read(widgetSnapshotStoreProvider).invalidatePending();
      await scope.read(scheduleDatabaseProvider).resetLocalData();
      scheduleDataCleared = true;
      scope.invalidate(shiftRefreshNoticeProvider);
      scope.invalidate(appPreferencesProvider);
      scope.invalidate(scheduleItemsProvider);
      scope.invalidate(workCodeLegendsProvider);
      scope.invalidate(supervisorProfilesProvider);
      scope.invalidate(workOvertimeAdjustmentsProvider);
      scope.invalidate(workOccurrenceCoworkersProvider);
      scope.invalidate(workSessionsProvider);
      scope.invalidate(academicTermsProvider);
      scope.invalidate(scheduleImportHistoryProvider);
      if (mounted) {
        _showMessage(
          'StudyShift data and settings were reset. Home-screen widgets remain in place with default settings. Android permissions, external calendar entries and saved backup files were kept.',
        );
      }
    } on Object catch (_) {
      final remindersRestored =
          scheduleSnapshotLoaded &&
          !scheduleDataCleared &&
          await _resyncReminders(scope, existingSchedule);
      if (mounted) {
        final message = switch ((
          scheduleSnapshotLoaded,
          nativeSettingsCleared,
          cleaningReminders,
          scheduleDataCleared,
          remindersRestored,
        )) {
          (false, _, _, _, _) =>
            'StudyShift could not read your saved schedule. Nothing was reset.',
          (true, false, _, false, true) => 'Android settings could not be cleared. Your schedule was kept and its reminders were re-synced.',
          (true, false, _, false, false) => 'Android settings could not be cleared. Your schedule was kept, but reminder status could not be restored.',
          (true, true, true, false, true) => 'Reminder cleanup failed before schedule deletion. Your schedule was kept and its reminders were re-synced.',
          (true, true, true, false, false) => 'Reminder cleanup failed before schedule deletion. Your schedule was kept, but reminder status could not be restored.',
          (true, true, false, false, true) => 'StudyShift could not clear saved schedule data. Your schedule remains and its reminders were re-synced; Android settings were reset.',
          (true, true, false, false, false) => 'StudyShift could not clear saved schedule data. Your schedule remains, but reminder status could not be restored; Android settings were reset.',
          _ => 'StudyShift could not complete the reset.',
        };
        _showMessage(message, isError: true);
      }
    } finally {
      _finishOperation();
    }
  }

  Future<bool> _resyncReminders(
    ProviderContainer scope,
    List<ScheduleItem> schedule,
  ) async {
    try {
      await scope.read(localReminderServiceProvider).reconcile(schedule);
      return true;
    } on Object {
      return false;
    }
  }

  Future<String?> _askForPassphrase({required bool confirm}) =>
      showDialog<String>(
        context: context,
        barrierDismissible: false,
        builder: (context) => _PassphraseDialog(confirm: confirm),
      );

  Future<bool?> _confirmLinks(List<ScheduleItem> shifts) => showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Link missing employers?'),
      scrollable: true,
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${shifts.length == 1 ? "One matching shift" : "${shifts.length} matching shifts"}. Times, extra hours and saved corrections stay as they are.',
          ),
          const SizedBox(height: 12),
          const Text(
            'Employer filters and estimates may change. No schedule will be restored.',
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.maxFinite,
            height: MediaQuery.sizeOf(context).height * .3,
            child: Scrollbar(
              child: ListView.builder(
                primary: false,
                itemCount: shifts.length,
                itemBuilder: (context, index) {
                  final item = shifts[index];
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Text(
                      '${item.startDate} · ${item.title}\n${item.employerName}',
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => _closeDialog(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => _closeDialog(context, true),
          child: Text(
            shifts.map((s) => s.employerName).toSet().length == 1
                ? 'Link employer'
                : 'Link employers',
          ),
        ),
      ],
    ),
  );

  Future<_RestoreChoice?> _chooseRestore(
    int count,
    int legendCount,
    int termCount,
    int supervisorCount,
    int overtimeCount,
    int correctionCount,
    int coworkerCount,
    int historicalCount,
    int workSessionCount,
    int hourRecordCount,
    int profileCount,
    int assignmentCount,
    DateTime createdAt,
    bool canLink,
  ) => showDialog<_RestoreChoice>(
    context: context,
    builder: (context) {
      final date = MaterialLocalizations.of(context)
          .formatMediumDate(createdAt.toLocal());
      return AlertDialog(
        title: const Text('Review this backup'),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Created $date · $count ${count == 1 ? 'event' : 'events'} · $termCount ${termCount == 1 ? 'academic term' : 'academic terms'} · $legendCount ${legendCount == 1 ? 'roster code' : 'roster codes'} · $supervisorCount ${supervisorCount == 1 ? 'supervisor' : 'supervisors'} · $overtimeCount ${overtimeCount == 1 ? 'overtime entry' : 'overtime entries'} · $correctionCount ${correctionCount == 1 ? 'finish-time correction' : 'finish-time corrections'} · $coworkerCount ${coworkerCount == 1 ? 'shift coworker list' : 'shift coworker lists'} · $workSessionCount ${workSessionCount == 1 ? 'tracked shift time' : 'tracked shift times'}.',
            ),
            const SizedBox(height: StudyShiftSpacing.x3),
            if (historicalCount > 0) ...[
              Text(
                'Previous roster lists kept as history: $historicalCount. These names won’t be assigned to changed shifts.',
              ),
              const SizedBox(height: StudyShiftSpacing.x3),
            ],
            if (profileCount > 0) ...[
              Text(
                '$profileCount ${profileCount == 1 ? 'pay profile' : 'pay profiles'} '
                'and $assignmentCount ${assignmentCount == 1 ? 'assignment' : 'assignments'}. '
                'Replace schedule also replaces all pay profiles, assignments '
                'and their history. Choose Merge schedules to keep existing records.',
              ),
              const SizedBox(height: StudyShiftSpacing.x3),
            ],
            if (hourRecordCount > 0) ...[
              Text(
                '$hourRecordCount ${hourRecordCount == 1 ? 'hour record' : 'hour records'} with revision history. '
                'Replace schedule also replaces all saved hour records and their history. '
                'Choose Merge schedules to keep existing records.',
              ),
              const SizedBox(height: StudyShiftSpacing.x3),
            ],
            const Text(
              'This device keeps its settings and widget setup. '
              'Check your pay period and overtime rules before comparing totals.',
            ),
            const SizedBox(height: StudyShiftSpacing.x3),
            const Text('Nothing changes until you choose.'),
            if (canLink)
              OutlinedButton.icon(
                onPressed: () =>
                    _closeDialog(context, _RestoreChoice.linkEmployers),
                icon: const Icon(Icons.link_rounded),
                label: const Text('Review missing employers'),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => _closeDialog(context),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => _closeDialog(context, _RestoreChoice.merge),
            child: const Text('Merge schedules'),
          ),
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: () => _closeDialog(context, _RestoreChoice.replace),
            child: const Text('Replace schedule'),
          ),
        ],
      );
    },
  );

  void _showMessage(String message, {bool isError = false}) {
    if (!mounted) return;
    setState(() {
      _message = message;
      _messageIsError = isError;
    });
  }

  String _safeError(Object error) {
    if (error is FormatException) return error.message;
    if (error is PlatformException) {
      return error.message ?? 'The backup file could not be accessed.';
    }
    return 'The backup could not be completed. Your saved schedule is unchanged.';
  }

  String _restoreSummary(ScheduleRestoreResult result, _RestoreChoice choice) {
    if (choice == _RestoreChoice.replace) {
      return 'Schedules replaced: ${result.inserted} ${result.inserted == 1 ? 'event' : 'events'}. Your app settings were kept.';
    }
    return 'Schedules restored: ${result.inserted} added; ${result.skipped} already saved and kept. Your app settings were kept.';
  }

  @override
  Widget build(BuildContext context) =>
      PopScope(canPop: !_committing, child: _page(context));

  Widget _page(BuildContext context) {
    final palette = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: !_committing,
        title: const Text('Backup & restore'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
        children: [
          Text(
            'Back up or restore your schedule.',
            style: Theme.of(context).textTheme.headlineSmall
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 18),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(StudyShiftSpacing.cardPadding),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.lock_outline_rounded, size: 26),
                  const SizedBox(height: 12),
                  Text(
                    'Encrypted schedule backup',
                    style: Theme.of(context).textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Includes schedules, tracked shift times, training, overtime, hour records and revisions, roster codes, and course terms. App settings are not included.',
                  ),
                  const Text(
                    'Saved pay profiles, rates and assignment history are also encrypted in the backup.',
                  ),
                  const SizedBox(height: 16),
                  _backupHistory(),
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    onPressed: _working ? null : _createBackup,
                    icon: const Icon(Icons.save_alt_rounded),
                    label: const Text('Create backup'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(StudyShiftSpacing.cardPadding),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.restore_rounded, size: 26),
                  const SizedBox(height: 12),
                  Text(
                    'Restore a backup',
                    style: Theme.of(context).textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Restore schedules and their linked details. Your fresh app settings stay as you chose them.',
                  ),
                  const SizedBox(height: 16),
                  OutlinedButton.icon(
                    onPressed: _working ? null : _restoreBackup,
                    icon: const Icon(Icons.folder_open_rounded),
                    label: const Text('Choose backup file'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          const Divider(),
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: StudyShiftSpacing.cardPadding,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Clear all saved schedules and app settings on this device.',
                ),
                TextButton.icon(
                  onPressed: _working ? null : _resetAppData,
                  icon: const Icon(Icons.delete_outline_rounded),
                  label: const Text('Reset app data'),
                  style: TextButton.styleFrom(
                    foregroundColor: palette.error,
                    minimumSize: const Size(48, 48),
                  ),
                ),
              ],
            ),
          ),
          if (_working) ...[
            const SizedBox(height: 20),
            const LinearProgressIndicator(),
            const SizedBox(height: 8),
            const Text('Working with your local backup…'),
          ],
          if (_message != null) ...[
            const SizedBox(height: 16),
            Semantics(
              liveRegion: true,
              child: Card(
                color: _messageIsError
                    ? palette.errorContainer
                    : palette.secondaryContainer,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(_message!),
                ),
              ),
            ),
          ],
          const SizedBox(height: 12),
          const ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.key_outlined),
            title: Text('Keep the passphrase safe'),
            subtitle: Text(
              'It cannot be recovered. A backup file without its passphrase cannot be restored.',
            ),
          ),
        ],
      ),
    );
  }
}

class _FactoryResetConfirmDialog extends StatefulWidget {
  const _FactoryResetConfirmDialog();

  @override
  State<_FactoryResetConfirmDialog> createState() =>
      _FactoryResetConfirmDialogState();
}

class _FactoryResetConfirmDialogState
    extends State<_FactoryResetConfirmDialog> {
  final _confirmation = TextEditingController();

  @override
  void dispose() {
    _confirmation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Confirm factory reset'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Type StudyShift to confirm.'),
        const SizedBox(height: 12),
        TextField(
          controller: _confirmation,
          autofocus: true,
          autocorrect: false,
          enableSuggestions: false,
          decoration: const InputDecoration(
            labelText: 'Type StudyShift to confirm',
          ),
          onChanged: (_) => setState(() {}),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => _closeDialog(context, false),
        child: const Text('Cancel'),
      ),
      FilledButton(
        style: FilledButton.styleFrom(
          backgroundColor: Theme.of(context).colorScheme.error,
          foregroundColor: Theme.of(context).colorScheme.onError,
        ),
        onPressed: _confirmation.text == 'StudyShift'
            ? () => _closeDialog(context, true)
            : null,
        child: const Text('Reset permanently'),
      ),
    ],
  );
}

class _PassphraseDialog extends StatefulWidget {
  const _PassphraseDialog({required this.confirm});

  final bool confirm;

  @override
  State<_PassphraseDialog> createState() => _PassphraseDialogState();
}

class _PassphraseDialogState extends State<_PassphraseDialog> {
  final _formKey = GlobalKey<FormState>();
  final _passphrase = TextEditingController();
  final _confirmation = TextEditingController();

  @override
  void dispose() {
    _passphrase.dispose();
    _confirmation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text(widget.confirm ? 'Protect your backup' : 'Unlock your backup'),
    content: Form(
      key: _formKey,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextFormField(
            controller: _passphrase,
            autofocus: true,
            obscureText: true,
            enableSuggestions: false,
            autocorrect: false,
            decoration: InputDecoration(
              labelText: 'Passphrase',
              helperText: widget.confirm ? 'Use at least 12 characters.' : null,
            ),
            validator: (value) {
              final length = value?.trim().length ?? 0;
              if (length < 12) return 'Use at least 12 characters.';
              if ((value?.length ?? 0) > 256) {
                return 'Use 256 characters or fewer.';
              }
              return null;
            },
            onFieldSubmitted: (_) {
              if (!widget.confirm && _formKey.currentState!.validate()) {
                _closeDialog(context, _passphrase.text);
              }
            },
          ),
          if (widget.confirm) ...[
            const SizedBox(height: 12),
            TextFormField(
              controller: _confirmation,
              obscureText: true,
              enableSuggestions: false,
              autocorrect: false,
              decoration: const InputDecoration(
                labelText: 'Confirm passphrase',
              ),
              validator: (value) => value != _passphrase.text
                  ? 'Passphrases do not match.'
                  : null,
              onFieldSubmitted: (_) {
                if (_formKey.currentState!.validate()) {
                  _closeDialog(context, _passphrase.text);
                }
              },
            ),
          ],
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => _closeDialog(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () {
          if (_formKey.currentState!.validate()) {
            _closeDialog(context, _passphrase.text);
          }
        },
        child: Text(widget.confirm ? 'Create encrypted file' : 'Unlock'),
      ),
    ],
  );
}
