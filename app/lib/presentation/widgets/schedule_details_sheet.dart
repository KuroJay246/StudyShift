import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../application/dependencies.dart';
import '../../domain/hour_evidence.dart';
import '../screens/hour_reconciliation_page.dart';
import '../../domain/schedule.dart';
import '../../domain/schedule_engine.dart';
import '../../domain/supervisor_profile.dart';
import '../../domain/work_code_legend.dart';
import '../../domain/work_overtime.dart';
import '../../domain/work_session.dart';
import '../../domain/work_session_projection.dart';
import '../../domain/work_details_text.dart';
import '../../domain/work_occurrence_coworkers.dart';
import '../../platform/clock_alarm_bridge.dart';
import '../../platform/local_reminders.dart';
import '../schedule_format.dart';
import '../design/studyshift_spacing.dart';
import '../screens/event_editor_page.dart';
import '../screens/work_hours_page.dart';
import 'device_calendar_action.dart';
import 'clock_alarm_action.dart';
import 'roster_team.dart';
import 'shift_icon.dart';

// Query audit history only for a marker which needs review. An older
// correction is relevant only when it produced the current saved value.
final _previousMarker = FutureProvider.autoDispose
    .family<DateTime?, (String, CivilDate, DateTime)>((ref, key) async {
      final history = await ref
          .watch(workOvertimeRepositoryProvider)
          .getFinishTimeCorrectionsForOccurrence(key.$1, key.$2);
      final last = history.lastOrNull;
      return last?.correctedCompletedAt == key.$3
          ? last?.previousCompletedAt
          : null;
    });

String _deleteSubject(ScheduleItem item) => switch (item.kind) {
  ScheduleKind.classSession => 'class',
  ScheduleKind.deadline => switch (item.deadlineType) {
    DeadlineType.assignment => 'assignment',
    DeadlineType.examination => 'exam',
    null => 'deadline',
  },
  ScheduleKind.personal => 'event',
  ScheduleKind.work => switch (item.workCategory) {
    WorkCategory.callOut => 'shift',
    WorkCategory.training => 'training',
    WorkCategory.restDay => 'rest day',
    WorkCategory.leave => 'leave entry',
    WorkCategory.dayOff => 'day off',
    WorkCategory.overtime => 'overtime entry',
    WorkCategory.shift || null => 'shift',
  },
};

String? _detailAssignmentText(ScheduleItem item, {String? meaningOverride}) {
  final storedMeaning = meaningOverride ?? item.codeMeaning?.trim();
  final meaning = storedMeaning == null
      ? null
      : generalizeWorkDetails(storedMeaning);
  if (meaning == null || isWorkPlaceholder(meaning)) return null;
  final potentialDuties = RegExp(
    r'Potential flight duties:\s*([^.]+)',
    caseSensitive: false,
  ).firstMatch(item.notes ?? '');
  if (potentialDuties == null) return meaning;
  final flightCodes = RegExp(r'\b[A-Z]{2,3}\s?\d{3,4}\b', caseSensitive: false)
      .allMatches(potentialDuties.group(1)!)
      .map((match) {
        return match.group(0)!.replaceAll(RegExp(r'\s+'), '').toUpperCase();
      });
  final assignments = <String>{meaning, ...flightCodes};
  return generalizeWorkDetails(assignments.join(' · '));
}

String? _savedCodeMeaningForOccurrence(
  ScheduleItem item,
  CivilDate occurrenceDate,
  Iterable<WorkCodeLegend> definitions,
) {
  final storedMeaning = item.codeMeaning?.trim();
  if (storedMeaning?.isNotEmpty == true) return storedMeaning;
  final employer = item.employerName?.trim().toLowerCase() ?? '';
  final code = item.code?.replaceAll(RegExp(r'\s+'), '').toUpperCase() ?? '';
  if (item.kind != ScheduleKind.work || employer.isEmpty || code.isEmpty) {
    return null;
  }
  final applicable = definitions.where(
    (entry) =>
        entry.employer.trim().toLowerCase() == employer &&
        entry.code.replaceAll(RegExp(r'\s+'), '').toUpperCase() == code,
  );
  final selected = selectEffectiveWorkCodeDefinition(
    applicable,
    occurrenceDate,
  );
  final meaning = selected?.assignmentDetails.trim();
  return meaning == null || meaning.isEmpty ? null : meaning;
}

String _supervisorRoleLabel(SupervisorProfile profile) =>
    profile.type == SupervisorType.acting
    ? 'Acting supervisor'
    : 'Permanent supervisor';

String? _detailWorkNotes(ScheduleItem item) {
  final notes = item.notes?.trim();
  if (notes == null || notes.isEmpty) return null;
  if (item.codeMeaning?.trim().isNotEmpty != true) return notes;
  final remainder = notes
      .replaceFirst(
        RegExp(r'Potential flight duties:\s*[^.]+\.?\s*', caseSensitive: false),
        '',
      )
      .trim();
  return remainder.isEmpty ? null : remainder;
}

Future<void> showScheduleDetails(
  BuildContext context,
  WidgetRef ref,
  ScheduleItem item, {
  CivilDate? occurrenceDate,
  DateTime Function()? clock,
}) => Navigator.of(context).push<void>(
  MaterialPageRoute(
    builder: (_) => _ScheduleDetailsPage(
      item: item,
      occurrenceDate: occurrenceDate,
      clock: clock,
    ),
  ),
);

class _ScheduleDetailsPage extends ConsumerStatefulWidget {
  const _ScheduleDetailsPage({
    required this.item,
    this.occurrenceDate,
    this.clock,
  });
  final ScheduleItem item;
  final CivilDate? occurrenceDate;
  final DateTime Function()? clock;

  @override
  ConsumerState<_ScheduleDetailsPage> createState() => _ScheduleDetailsPageState();
}

class _ScheduleDetailsPageState extends ConsumerState<_ScheduleDetailsPage> {
  ScheduleItem get item => widget.item;
  CivilDate? get occurrenceDate => widget.occurrenceDate;
  DateTime Function()? get clock => widget.clock;

  // The footer and More actions share the same in-flight occurrence command.
  bool _changingShift = false;

  Future<void> _editOvertimeHours(
    BuildContext context,
    WidgetRef ref,
    ScheduleItem shift,
    CivilDate date,
    WorkOvertimeAdjustment? current,
    int? standardDayMinutes,
    double overtimeMultiplier,
    int dailyScheduledMinutes,
    int otherDailyOvertimeMinutes,
    int doubleDayMinutes,
    int? trackedMinutes,
    bool pendingHours, {
    required bool fromSavedIntervals,
    required String dateLabel,
    required bool use24Hour,
  }) async {
    final draft = await showDialog<_OvertimeSubmissionDraft>(
      context: context,
      builder: (context) => _OvertimeHoursDialog(
        shift: shift,
        dateLabel: dateLabel,
        use24Hour: use24Hour,
        current: current,
        standardDayMinutes: standardDayMinutes,
        overtimeMultiplier: overtimeMultiplier,
        dailyScheduledMinutes: dailyScheduledMinutes,
        otherDailyOvertimeMinutes: otherDailyOvertimeMinutes,
        doubleDayMinutes: doubleDayMinutes,
        trackedMinutes: trackedMinutes,
        fromSavedIntervals: fromSavedIntervals,
        pendingHours: pendingHours,
      ),
    );
    if (draft == null || !context.mounted) return;
    try {
      final repository = ref.read(workOvertimeRepositoryProvider);
      if (draft.clear) {
        await repository.clearForOccurrence(shift.id, date);
      } else {
        await repository.saveSubmissionForOccurrence(
          shift,
          date,
          minutes: draft.minutes,
          mealAllowanceReceived: draft.mealAllowanceReceived,
          doubleDay: draft.doubleDay,
          actualWorkingTimes: draft.actualWorkingTimes,
          flightAssignment: draft.flightAssignment,
          supervisorName: draft.supervisorName,
          submissionStatus: draft.submissionStatus,
          notes: draft.notes,
        );
      }
      ref.invalidate(workOvertimeAdjustmentsProvider);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              draft.clear
                  ? 'Overtime hours cleared'
                  : draft.minutes == 0
                  ? 'Shift details saved'
                  : 'Overtime hours saved for this shift',
            ),
          ),
        );
      }
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not save overtime hours: $error')),
        );
      }
    }
  }

  Future<void> _setOccurrenceCancelled(
    BuildContext context,
    WidgetRef ref,
    ScheduleItem sourceItem,
    CivilDate date,
    bool cancelled,
  ) async {
    final recurrence = sourceItem.recurrence;
    if (recurrence == null) return;
    final exceptions = {...recurrence.exceptionDates};
    final changed = cancelled ? exceptions.add(date) : exceptions.remove(date);
    if (!changed) return;
    try {
      await ref
          .read(scheduleRepositoryProvider)
          .save(
            ScheduleItem(
              id: sourceItem.id,
              kind: sourceItem.kind,
              title: sourceItem.title,
              startDate: sourceItem.startDate,
              intervals: sourceItem.intervals,
              timeZoneId: sourceItem.timeZoneId,
              code: sourceItem.code,
              employerName: sourceItem.employerName,
              codeMeaning: sourceItem.codeMeaning,
              location: sourceItem.location,
              notes: sourceItem.notes,
              reportingInstruction: sourceItem.reportingInstruction,
              supervisorName: sourceItem.supervisorName,
              supervisorPhone: sourceItem.supervisorPhone,
              contactName: sourceItem.contactName,
              contactPhone: sourceItem.contactPhone,
              coworkers: sourceItem.coworkers,
              workCategory: sourceItem.workCategory,
              deadlineType: sourceItem.deadlineType,
              allDay: sourceItem.allDay,
              importProvenance: sourceItem.importProvenance,
              recurrence: WeeklyRecurrence(
                weekdays: recurrence.weekdays,
                until: recurrence.until,
                exceptionDates: exceptions,
              ),
            ),
          );
      ref.invalidate(scheduleItemsProvider);
      if (context.mounted) {
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              cancelled ? 'Occurrence skipped' : 'Occurrence restored',
            ),
          ),
        );
      }
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not update occurrence: $error')),
        );
      }
    }
  }

  Future<void> _toggleOccurrence(
    BuildContext context,
    WidgetRef ref,
    ScheduleItem sourceItem,
  ) async {
    final date = occurrenceDate;
    if (date == null || sourceItem.recurrence == null) return;
    await _setOccurrenceCancelled(
      context,
      ref,
      sourceItem,
      date,
      !sourceItem.recurrence!.exceptionDates.contains(date),
    );
  }

  Future<void> _toggleCompletion(
    BuildContext context,
    WidgetRef ref,
    ScheduleItem sourceItem,
  ) async {
    try {
      await ref
          .read(scheduleRepositoryProvider)
          .save(sourceItem.copyWith(isCompleted: !sourceItem.isCompleted));
      ref.invalidate(scheduleItemsProvider);
      if (context.mounted) {
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              sourceItem.isCompleted
                  ? 'Marked not completed'
                  : 'Deadline completed',
            ),
          ),
        );
      }
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not update completion: $error')),
        );
      }
    }
  }

  Future<void> _finishShift(
    BuildContext context,
    WidgetRef ref,
    ScheduleItem sourceItem,
    CivilDate occurrenceDate,
    WorkSession? workSession,
  ) async {
    if (_changingShift) return;
    setState(() => _changingShift = true);
    final recordsOvertime = sourceItem.workCategory == WorkCategory.shift;
    final recordsFinishTime =
        recordsOvertime || sourceItem.workCategory == WorkCategory.callOut;
    try {
      if (workSession != null && sourceItem.workCategory != null) {
        await ref
            .read(workSessionRepositoryProvider)
            .finishScheduledOccurrence(
              sourceItem,
              occurrenceDate,
              finishedAt: DateTime.now().toUtc(),
            );
        ref.invalidate(workSessionsProvider);
      } else if (recordsFinishTime) {
        await ref
            .read(workOvertimeRepositoryProvider)
            .completeOccurrence(
              sourceItem,
              occurrenceDate,
              overtimeMinutes: null,
            );
      } else {
        await ref
            .read(scheduleRepositoryProvider)
            .save(sourceItem.copyWith(isCompleted: true));
      }
      ref.invalidate(scheduleItemsProvider);
      ref.invalidate(workOvertimeAdjustmentsProvider);
      if (recordsFinishTime) {
        try {
          await refreshWidgetSnapshot(ref).timeout(const Duration(seconds: 3));
        } catch (error, stackTrace) {
          // Keep the saved completion even if Android cannot refresh a launcher
          // widget. The next app/OS refresh can repair the widget projection.
          FlutterError.reportError(
            FlutterErrorDetails(
              exception: error,
              stack: stackTrace,
              library: 'widget snapshot refresh after work completion',
            ),
          );
        }
      }
      if (!context.mounted || ModalRoute.of(context)?.isCurrent != true) return;
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(switch (sourceItem.workCategory) {
            WorkCategory.training => 'Training completed',
            _ => 'Shift completed',
          }),
        ),
      );
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not save shift wrap-up: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _changingShift = false);
    }
  }

  Future<void> _startShiftSession(
    BuildContext context,
    WidgetRef ref,
    ScheduleItem shift,
    CivilDate occurrenceDate, {
    required bool use24Hour,
  }) async {
    if (_changingShift) return;
    setState(() => _changingShift = true);
    try {
      final resolved = ref.read(scheduleQueriesProvider).resolveOccurrence(
        EventOccurrence(item: shift, date: occurrenceDate),
      );
      final parts = resolved.intervals;
      final now = clock?.call() ?? DateTime.now();
      DateTime? continuousStart;
      // A gap on the roster says nothing about a break actually taken.
      // Backdate only after an explicit choice and an unambiguous start.
      if (parts.length > 1 &&
          parts.length == shift.intervals.length &&
          resolved.issues.isEmpty &&
          !now.isBefore(parts.first.end) &&
          now.isBefore(parts.last.end) &&
          parts.indexed.any((e) =>
              e.$1 > 0 &&
              parts[e.$1 - 1].end.isBefore(e.$2.start) &&
              !now.isBefore(parts[e.$1 - 1].end))) {
        final minute = shift.intervals.first.startMinute;
        final time = MaterialLocalizations.of(context).formatTimeOfDay(
          TimeOfDay(hour: minute ~/ 60, minute: minute % 60),
          alwaysUse24HourFormat: use24Hour,
        );
        final through = await showDialog<bool>(
          context: context,
          builder: (dialog) => AlertDialog(
            scrollable: true,
            title: const Text('Working through the split?'),
            content: Text(
              'Choose Worked through only if you have worked continuously since $time. '
              'This counts the gap as work and keeps your roster unchanged. '
              'Choose Start now to track only from this moment.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog),
                child: const Text('Cancel'),
              ),
              OutlinedButton(
                onPressed: () => Navigator.pop(dialog, false),
                child: const Text('Start now'),
              ),
              FilledButton(
                key: const ValueKey('work-through-split'),
                onPressed: () => Navigator.pop(dialog, true),
                child: const Text('Worked through'),
              ),
            ],
          ),
        );
        if (!context.mounted || through == null) return;
        if (through) continuousStart = parts.first.start.toUtc();
      }
      final started = (clock?.call() ?? DateTime.now()).toUtc();
      await ref
          .read(workSessionRepositoryProvider)
          .startScheduled(
            shift,
            occurrenceDate,
            startedAt: continuousStart ?? started,
            continuousThrough: continuousStart == null ? null : started,
          );
      ref.invalidate(workSessionsProvider);
      // Do not leave the start action visible while the refreshed stream is
      // still carrying the pre-start value. The refreshed first emission is
      // the authoritative session state for this occurrence.
      try {
        await ref.read(workSessionsProvider.future);
      } catch (_) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Shift started, but its status could not refresh. Retry the status check.',
              ),
            ),
          );
        }
        return;
      }
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Shift started')));
      }
    } catch (error) {
      if (context.mounted) {
        final message = error is FormatException
            ? error.message
            : 'Could not start tracking. Check the shift details and try again.';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(message)),
        );
      }
    } finally {
      if (mounted) setState(() => _changingShift = false);
    }
  }

  Future<void> _undoShiftStart(
    BuildContext context,
    WidgetRef ref,
    ScheduleItem shift,
    CivilDate date,
    WorkSession session,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Undo start?'),
        content: const Text(
          'Remove the actual time tracked for this start and return the shift to its scheduled state?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Undo start'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    try {
      await ref
          .read(workSessionRepositoryProvider)
          .undoScheduledStart(shift, date, expectedSessionId: session.id);
      ref.invalidate(workSessionsProvider);
      await ref.read(workSessionsProvider.future);
      try {
        await refreshWidgetSnapshot(ref).timeout(const Duration(seconds: 3));
      } catch (error, stackTrace) {
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: error,
            stack: stackTrace,
            library: 'widget snapshot refresh after undoing work start',
          ),
        );
      }
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Start undone')));
      }
    } catch (error) {
      ref.invalidate(workSessionsProvider);
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Could not undo start: $error')));
      }
    }
  }

  Future<void> _toggleShiftPause(
    BuildContext context,
    WidgetRef ref,
    WorkSession session,
  ) async {
    try {
      final repository = ref.read(workSessionRepositoryProvider);
      final now = DateTime.now().toUtc();
      if (session.isActive) {
        await repository.pause(session.id, pausedAt: now);
      } else if (session.isPaused) {
        await repository.resume(session.id, resumedAt: now);
      }
      ref.invalidate(workSessionsProvider);
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not update shift: $error')),
        );
      }
    }
  }

  Future<void> _undoShiftWrapUp(
    BuildContext context,
    WidgetRef ref,
    ScheduleItem sourceItem,
    CivilDate occurrenceDate,
  ) async {
    try {
      if (sourceItem.kind == ScheduleKind.work &&
          (sourceItem.workCategory == WorkCategory.shift ||
              sourceItem.workCategory == WorkCategory.callOut)) {
        final completedSession = await ref
            .read(workSessionRepositoryProvider)
            .getForOccurrence(sourceItem.id, occurrenceDate);
        if (completedSession != null) {
          await ref
              .read(workSessionRepositoryProvider)
              .undoScheduledCompletion(sourceItem, occurrenceDate);
          ref.invalidate(workSessionsProvider);
        } else {
          await ref
              .read(workOvertimeRepositoryProvider)
              .undoOccurrenceCompletion(sourceItem, occurrenceDate);
        }
        ref.invalidate(workOvertimeAdjustmentsProvider);
      } else {
        await ref
            .read(scheduleRepositoryProvider)
            .save(
              sourceItem.copyWith(isCompleted: false, actualIntervals: null),
            );
      }
      ref.invalidate(scheduleItemsProvider);
      if (!context.mounted) return;
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            sourceItem.workCategory == WorkCategory.training
                ? 'Training completion cleared'
                : 'Shift wrap-up cleared',
          ),
        ),
      );
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not clear shift wrap-up: $error')),
        );
      }
    }
  }

  Future<void> _correctWorkFinishTime(
    BuildContext context,
    WidgetRef ref,
    ScheduleItem shift,
    CivilDate date,
    DateTime currentFinish,
  ) async {
    final localFinish = currentFinish.toLocal();
    final selectedDate = await showDatePicker(
      context: context,
      initialDate: DateTime(
        localFinish.year,
        localFinish.month,
        localFinish.day,
      ),
      firstDate: DateTime(1900),
      lastDate: DateTime(2100),
      helpText: 'Choose the day you finished',
    );
    if (selectedDate == null || !context.mounted) return;
    final selectedTime = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(localFinish),
      helpText: 'Choose when you finished',
      initialEntryMode: TimePickerEntryMode.input,
    );
    if (selectedTime == null || !context.mounted) return;
    final correctedAt = DateTime(
      selectedDate.year,
      selectedDate.month,
      selectedDate.day,
      selectedTime.hour,
      selectedTime.minute,
    ).toUtc();
    try {
      final session = await ref
          .read(workSessionRepositoryProvider)
          .getForOccurrence(shift.id, date);
      if (session?.isCompleted == true) {
        await ref
            .read(workSessionRepositoryProvider)
            .correctScheduledFinish(shift, date, correctedFinish: correctedAt);
        ref.invalidate(workSessionsProvider);
      } else {
        await ref
            .read(workOvertimeRepositoryProvider)
            .correctCompletionTime(
              shift,
              date,
              correctedAt,
              expectedCompletedAt: currentFinish,
            );
      }
      ref.invalidate(workOvertimeAdjustmentsProvider);
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Finish time updated')));
      }
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not update finish time: $error')),
        );
      }
    }
  }

  Future<void> _correctWorkStartTime(
    BuildContext context,
    WidgetRef ref,
    WorkSession session,
  ) async {
    final localStart = session.startedAt.toLocal();
    final selectedDate = await showDatePicker(
      context: context,
      initialDate: DateTime(localStart.year, localStart.month, localStart.day),
      firstDate: DateTime(1900),
      lastDate: DateTime(2100),
      helpText: 'Choose the day you started',
    );
    if (selectedDate == null || !context.mounted) return;
    final selectedTime = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(localStart),
      helpText: 'Choose when you started',
      initialEntryMode: TimePickerEntryMode.input,
    );
    if (selectedTime == null || !context.mounted) return;
    final correctedAt = DateTime(
      selectedDate.year,
      selectedDate.month,
      selectedDate.day,
      selectedTime.hour,
      selectedTime.minute,
    ).toUtc();
    try {
      await ref
          .read(workSessionRepositoryProvider)
          .correctStart(session.id, correctedStart: correctedAt);
      ref.invalidate(workSessionsProvider);
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Start time updated')));
      }
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not update start time: $error')),
        );
      }
    }
  }

  Future<void> _delete(
    BuildContext context,
    WidgetRef ref,
    ScheduleItem sourceItem,
  ) async {
    final subject = _deleteSubject(sourceItem);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        icon: const Icon(Icons.delete_outline_rounded),
        title: Text(
          sourceItem.recurrence == null
              ? 'Delete this $subject?'
              : 'Delete this repeating $subject?',
        ),
        content: Text(
          sourceItem.recurrence == null
              ? '“${sourceItem.title}” will be removed from your schedule.'
              : '“${sourceItem.title}” and all of its weekly occurrences will be removed.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text('Keep $subject'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    try {
      await ref.read(scheduleRepositoryProvider).delete(sourceItem.id);
      if (context.mounted) {
        Navigator.pop(context);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$subject deleted')));
      }
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not delete event: $error')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final savedItems = ref.watch(scheduleItemsProvider).asData?.value;
    var detailItem = item;
    for (final savedItem in savedItems ?? const <ScheduleItem>[]) {
      if (savedItem.id == item.id) {
        detailItem = savedItem;
        break;
      }
    }
    final preferences = ref.watch(appPreferencesProvider).value;
    final academicTerms =
        ref.watch(academicTermsProvider).asData?.value ?? const [];
    final academicTerm = detailItem.academicTermId == null
        ? null
        : academicTerms
              .where((term) => term.id == detailItem.academicTermId)
              .firstOrNull;
    final recurrence = detailItem.recurrence;
    final detailDate = recurrence == null
        ? detailItem.startDate
        : occurrenceDate ?? detailItem.startDate;
    final codeDefinitions =
        ref.watch(workCodeLegendsProvider).asData?.value ??
        const <WorkCodeLegend>[];
    final effectiveCodeMeaning = _savedCodeMeaningForOccurrence(
      detailItem,
      detailDate,
      codeDefinitions,
    );
    final displayTitle = detailItem.kind == ScheduleKind.work
        ? displayWorkShiftTitle(
            title: detailItem.title,
            code: detailItem.code,
            employer:
                detailItem.employerName ??
                preferences?.personalization.work.workplace,
            codeMeaning: effectiveCodeMeaning ?? detailItem.codeMeaning,
          )
        : detailItem.title;
    final use24Hour = preferenceUses24Hour(preferences, context);
    final localizations = MaterialLocalizations.of(context);
    final actualFinish = detailItem.actualIntervals?.last;
    final actualFinishDate = actualFinish == null
        ? null
        : detailItem.startDate.addDays(actualFinish.endDayOffset);
    final occurrenceCoworkerRows =
        ref.watch(workOccurrenceCoworkersProvider).asData?.value ??
        const <WorkOccurrenceCoworkers>[];
    final rosterLink = occurrenceCoworkerRows
        .where(
          (entry) =>
              entry.shiftItemId == detailItem.id &&
              entry.occurrenceDate == detailDate,
        )
        .singleOrNull;
    // Legacy item-level links have no occurrence date. Treat them as belonging
    // to the original record date, matching Work Directory; later recurrence
    // dates must use only their explicit occurrence-level links.
    final legacyCoworkers =
        detailItem.recurrence == null || detailDate == detailItem.startDate
        ? detailItem.coworkers
        : const <String>[];
    final rosterTeam = RosterTeam.forShift(
      detailItem,
      detailDate,
      rosterLink,
      legacy: legacyCoworkers,
    );
    final displayedCoworkers = rosterTeam.names;
    final rosterLabel = rosterTeam.assignments.isEmpty
        ? 'Matching coworkers'
        : 'Roster assignments';
    final savedSupervisorProfiles =
        ref.watch(supervisorProfilesProvider).asData?.value ??
        const <SupervisorProfile>[];
    SupervisorProfile? matchedSupervisorFor(String coworker) {
      final key = normalizeSupervisorName(coworker);
      if (key.isEmpty) return null;
      final matches = savedSupervisorProfiles
          .where((profile) => normalizeSupervisorName(profile.name) == key)
          .toList(growable: false);
      return matches.length == 1 ? matches.single : null;
    }

    final assignedSupervisorName = detailItem.supervisorName?.trim();
    final savedAssignedSupervisor =
        assignedSupervisorName == null || assignedSupervisorName.isEmpty
        ? null
        : matchedSupervisorFor(assignedSupervisorName);

    final matchedSupervisorsByName = <String, SupervisorProfile>{};
    for (final coworker in displayedCoworkers) {
      final profile = matchedSupervisorFor(coworker);
      if (profile != null) {
        matchedSupervisorsByName[normalizeSupervisorName(coworker)] = profile;
      }
    }
    final matchedSupervisors = matchedSupervisorsByName.values.toList(
      growable: false,
    );
    final adjustmentsSnapshot = ref.watch(workOvertimeAdjustmentsProvider);
    final overtimeAdjustments =
        adjustmentsSnapshot.asData?.value ?? const <WorkOvertimeAdjustment>[];
    final workSessionsSnapshot = ref.watch(workSessionsProvider);
    // A missing query result cannot tell us whether this shift was tracked
    // or whether the user recorded additional hours.
    final hoursReady =
        workSessionsSnapshot.asData != null &&
        adjustmentsSnapshot.asData != null;
    final workSessions =
        workSessionsSnapshot.asData?.value ?? const <WorkSession>[];
    WorkSession? workSession;
    for (final session in workSessions) {
      if (session.scheduleItemId == detailItem.id &&
          session.occurrenceDate == detailDate) {
        workSession = session;
        break;
      }
    }
    final anotherShiftIsActive = workSessions.any(
      (session) => session.isActive && session.id != workSession?.id,
    );
    WorkOvertimeAdjustment? overtimeAdjustment;
    for (final adjustment in overtimeAdjustments) {
      if (adjustment.shiftItemId == detailItem.id &&
          adjustment.occurrenceDate == detailDate) {
        overtimeAdjustment = adjustment;
        break;
      }
    }
    final overtimeMinutes = overtimeAdjustment?.minutes ?? 0;
    String? overtimeEmployerFor(ScheduleItem item) =>
        preferences?.overtimeEmployerFor(
          employer: item.employerName,
          title: item.title,
        ) ??
        item.employerName?.trim();
    final detailEmployer = overtimeEmployerFor(detailItem);
    final callOutRate = preferences?.callOutMultiplierForEmployer(detailEmployer) ??
        callOutOvertimeMultiplier;
    final overtimeMultiplier = detailEmployer == null
        ? 1.5
        : preferences?.overtimeMultiplierForEmployer(detailEmployer) ?? 1.5;
    final overtimeThreshold = preferences?.overtimeThresholdForEmployer(
      detailEmployer,
    );
    final occurrenceCompleted =
        detailItem.isCompleted ||
        overtimeAdjustment?.isCompleted == true ||
        workSession?.isCompleted == true;
    final refreshWork =
        detailItem.kind == ScheduleKind.work && !occurrenceCompleted;
    final tick = refreshWork ? ref.watch(workMinuteClock) : DateTime.now();
    final now = clock?.call() ?? tick;
    final sameDateWork = ref
        .read(scheduleQueriesProvider)
        .forRange(savedItems ?? const <ScheduleItem>[], detailDate, detailDate);
    final preview = DailyShiftPreview.forOccurrence(
      item: detailItem,
      date: detailDate,
      rows: sameDateWork,
      employerFor: overtimeEmployerFor,
      adjustments: overtimeAdjustments,
      sessions: workSessions,
      threshold: overtimeThreshold,
      now: now,
    );
    final trackedView =
        workSession != null && detailItem.workCategory == WorkCategory.shift
        ? watchShiftEstimate(ref, detailItem.id, detailDate, now)
        : null;
    final dailyRosteredMinutes = preview.editBaseMinutes;
    final otherDailyOvertimeMinutes = preview.otherExtraMinutes;
    final dailyHoursSummary = overtimeThreshold == null ? null : preview.summary;
    final callOutActualMinutes =
        WorkOccurrenceHoursProjection.actualMinutesForOccurrence(
          item: detailItem,
          occurrenceDate: detailDate,
          sessions: workSessions,
          now: now.toUtc(),
        );
    // The projection also reads saved actual intervals on older one-off
    // records. They establish duration even when no timer session exists.
    final callOutHasTrackedTime = callOutActualMinutes != null;
    final fromSavedIntervals = callOutHasTrackedTime && workSession == null;
    final pendingHours = !occurrenceCompleted && !callOutHasTrackedTime;
    final callOutScheduledMinutes = WorkHoursSummary.sumIntervalMinutes(
      detailItem.intervals,
    );
    final doubleDayMinutes = doubleDayBaseMinutes(
      scheduledMinutes: callOutScheduledMinutes,
      actualMinutes: callOutActualMinutes,
    );
    final hasOvertimeDetails = overtimeAdjustment?.hasOvertimeDetails == true;
    final callOutHours = CallOutHours(
      doubleDay: overtimeAdjustment?.doubleDay == true,
      scheduledMinutes: callOutScheduledMinutes,
      loggedExtraMinutes: overtimeMinutes,
      actualMinutes: callOutActualMinutes,
    );
    final callOutWorkedMinutes = callOutHours.totalMinutes;
    final callOutHoursLabel = !pendingHours
        ? callOutWorkedMinutes == 0
              ? '0m'
              : _hoursText(callOutWorkedMinutes)
        : overtimeMinutes > 0
        ? '${_hoursText(callOutScheduledMinutes)} · ${_hoursText(overtimeMinutes)} extra logged'
        : _hoursText(callOutScheduledMinutes);
    final hoursSummary = detailItem.workCategory == WorkCategory.shift
        ? dailyHoursSummary ??
              WorkHoursSummary.forIntervals(
                intervals: overtimeMinutes > 0
                    ? detailItem.intervals
                    : detailItem.actualIntervals ?? detailItem.intervals,
                overtimeMinutes: overtimeMinutes,
              )
        : null;
    final estimatedMinutes = occurrenceCompleted && !callOutHasTrackedTime
        ? callOutScheduledMinutes + overtimeMinutes
        : null;
    final displayMinutes = callOutActualMinutes ?? estimatedMinutes;
    final callOutSourceLabel = callOutHours.doubleDayMinutes > 0
        ? (callOutHasTrackedTime ? 'Extension' : 'Estimated extension')
        : fromSavedIntervals
        ? 'Recorded'
        : (callOutHasTrackedTime ? 'Tracked' : 'Estimated');
    final trainingMinutes = sameDateWork
        .where((entry) {
          final item = entry.item;
          return item.kind == ScheduleKind.work &&
              item.workCategory == WorkCategory.training &&
              overtimeEmployerFor(item)?.toLowerCase() ==
                  detailEmployer?.toLowerCase();
        })
        .fold<int>(
          0,
          (total, entry) =>
              total +
              WorkHoursSummary.sumIntervalMinutes(
                entry.item.actualIntervals ?? entry.item.intervals,
              ),
        );
    final startDate = DateTime(
      detailDate.year,
      detailDate.month,
      detailDate.day,
    );
    String displayDate(DateTime date) =>
        detailItem.kind == ScheduleKind.work && date.year != now.year
            ? localizations.formatFullDate(date)
            : localizations.formatMediumDate(date);
    final dateLabel = displayDate(startDate);
    final actualFinishDateLabel =
        actualFinishDate == null || actualFinishDate == detailItem.startDate
        ? ''
        : ' · ${displayDate(actualFinishDate.toDateTime())}';
    final timeResolution = ref
        .read(scheduleQueriesProvider)
        .resolveOccurrence(EventOccurrence(item: detailItem, date: detailDate));
    final marker =
        workSession == null &&
            workSessionsSnapshot.asData != null &&
            occurrenceCompleted
        ? overtimeAdjustment?.completedAt
        : null;
    final earlyMarker =
        marker != null &&
        timeResolution.issues.isEmpty &&
        timeResolution.intervals.isNotEmpty &&
        marker.isBefore(timeResolution.intervals.first.start);
    final previousMarker = earlyMarker
        ? ref
              .watch(_previousMarker((detailItem.id, detailDate, marker)))
              .asData
              ?.value
        : null;
    String deviceTime(DateTime instant) {
      final local = instant.toLocal();
      final time = localizations.formatTimeOfDay(
        TimeOfDay.fromDateTime(local),
        alwaysUse24HourFormat: use24Hour,
      );
      return '${displayDate(local)} · $time';
    }

    final timeIssues = timeResolution.issues
        .where((issue) => issue.kind != ScheduleTimeIssueKind.missingTimeZone)
        .toList(growable: false);
    final canFinishShift =
        occurrenceCompleted ||
        workSession?.isActive == true ||
        workSession?.isPaused == true ||
        (timeResolution.intervals.isNotEmpty &&
            !timeResolution.intervals.first.start.isAfter(now));
    final canAddToDeviceCalendar =
        detailItem.hasNoTime ||
        (detailItem.timeZoneId != null &&
            timeResolution.issues.isEmpty &&
            timeResolution.intervals.length == detailItem.intervals.length);
    final activeInterval =
        !occurrenceCompleted &&
            detailItem.kind == ScheduleKind.work &&
            (detailItem.workCategory == null ||
                detailItem.workCategory == WorkCategory.shift ||
                detailItem.workCategory == WorkCategory.callOut)
        ? timeResolution.intervals
              .where(
                (interval) =>
                    !now.isBefore(interval.start) && now.isBefore(interval.end),
              )
              .firstOrNull
        : null;
    final totalScheduledDuration = timeResolution.intervals.fold<Duration>(
      Duration.zero,
      (total, interval) => total + interval.end.difference(interval.start),
    );
    final elapsedScheduledDuration = timeResolution.intervals.fold<Duration>(
      Duration.zero,
      (elapsed, interval) {
        if (!now.isAfter(interval.start)) return elapsed;
        final end = now.isBefore(interval.end) ? now : interval.end;
        return elapsed + end.difference(interval.start);
      },
    );
    final trackedProgressSession =
        !occurrenceCompleted &&
            detailItem.kind == ScheduleKind.work &&
            detailItem.workCategory == WorkCategory.shift &&
            (workSession?.isActive == true || workSession?.isPaused == true)
        ? workSession
        : null;
    final actualElapsedDuration = trackedProgressSession?.workedDurationAt(
      now.toUtc(),
    );
    // Progress follows the roster clock, including only scheduled blocks.
    // Working through a gap adds actual time without advancing the next block.
    final remaining = totalScheduledDuration - elapsedScheduledDuration;
    final showRosterProgress =
        timeIssues.isEmpty && totalScheduledDuration > Duration.zero;
    final shiftProgress = showRosterProgress
        ? elapsedScheduledDuration.inMicroseconds /
              totalScheduledDuration.inMicroseconds
        : 0.0;
    final remainingLabel = remaining == Duration.zero
        ? 'Roster ended'
        : remaining.inMinutes == 0
        ? 'Less than 1m left on roster'
        : '${_hoursText(remaining.inMinutes)} left on roster';
    ResolvedInterval? nextClockAlarm;
    if (!detailItem.hasNoTime) {
      for (final interval in timeResolution.intervals) {
        if (canOfferClockAlarm(interval.start)) {
          nextClockAlarm = interval;
          break;
        }
      }
    }
    final occurrenceSkipped =
        occurrenceDate != null &&
        (recurrence?.exceptionDates.contains(occurrenceDate) ?? false);
    final today = DateTime(now.year, now.month, now.day);
    final occurrenceDay = DateTime(
      detailDate.year,
      detailDate.month,
      detailDate.day,
    );
    // The last block can extend into tomorrow or follow a split-shift gap.
    final shiftEnded = timeResolution.intervals.isEmpty
        ? occurrenceDay.isBefore(today)
        : !now.isBefore(timeResolution.intervals.last.end);
    final isTrackedShift =
        detailItem.kind == ScheduleKind.work &&
        (detailItem.workCategory == null ||
            detailItem.workCategory == WorkCategory.shift ||
            detailItem.workCategory == WorkCategory.callOut);
    // Keep shift actions in one adaptive, persistent footer. Action priority is
    // derived from the saved occurrence/session state, never viewport height.
    final showShiftActionBar = isTrackedShift;
    final canMarkComplete = isTrackedShift &&
        hoursReady &&
        !_changingShift &&
        !workSessionsSnapshot.isLoading &&
        !adjustmentsSnapshot.isLoading &&
        workSession == null &&
        canFinishShift &&
        !occurrenceCompleted;
    final isTrackedWork =
        isTrackedShift ||
        (detailItem.kind == ScheduleKind.work &&
            detailItem.workCategory == WorkCategory.training);
    final assignmentText = _detailAssignmentText(
      detailItem,
      meaningOverride: effectiveCodeMeaning,
    );
    final workNotes = _detailWorkNotes(detailItem);
    final hasWorkDetails =
        assignmentText != null ||
        (detailItem.employerName?.isNotEmpty ?? false) ||
        (detailItem.departmentName?.isNotEmpty ?? false) ||
        (detailItem.jobRole?.isNotEmpty ?? false) ||
        (detailItem.location?.isNotEmpty ?? false) ||
        (detailItem.notes?.isNotEmpty ?? false) ||
        (detailItem.reportingInstruction?.isNotEmpty ?? false) ||
        (detailItem.supervisorName?.isNotEmpty ?? false) ||
        (detailItem.supervisorPhone?.isNotEmpty ?? false) ||
        (detailItem.contactName?.isNotEmpty ?? false) ||
        (detailItem.contactPhone?.isNotEmpty ?? false) ||
        !rosterTeam.isEmpty;
    final detailStatusLabel = occurrenceCompleted
        ? 'Completed'
        : workSession?.isActive == true
        ? 'Working'
        : workSession?.isPaused == true
        ? 'Paused'
        : isTrackedWork
        ? activeInterval != null
              ? 'Current'
              : shiftEnded
              ? 'Past'
              : timeResolution.intervals.isEmpty
              ? (occurrenceDay.isAfter(today) ? 'Upcoming' : 'Today')
              : now.isBefore(timeResolution.intervals.first.start)
              ? 'Upcoming'
              : 'Between blocks'
        : 'Not completed';
    final detailStatusIcon = switch (detailStatusLabel) {
      'Completed' => Icons.check_circle_outline_rounded,
      'Current' || 'Working' => Icons.play_circle_outline_rounded,
      'Upcoming' => Icons.schedule_rounded,
      'Between blocks' || 'Paused' => Icons.pause_circle_outline_rounded,
      _ => Icons.radio_button_unchecked_rounded,
    };
    final finishActionLabel =
        detailItem.kind == ScheduleKind.work &&
            detailItem.workCategory == WorkCategory.callOut
        ? 'Finish call-out'
        : 'Finish shift';

    final actionsCard = Card(
      key: const ValueKey('schedule-details-actions'),
      color: Theme.of(context).colorScheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(StudyShiftSpacing.cardRadius),
        side: BorderSide.none,
      ),
      child: Padding(
        padding: const EdgeInsets.all(StudyShiftSpacing.x2),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (detailItem.supportsCompletionTracking &&
                !occurrenceCompleted &&
                (!isTrackedShift || !showShiftActionBar) &&
                (!isTrackedShift || canFinishShift))
              FilledButton.icon(
                onPressed: detailItem.kind == ScheduleKind.deadline
                    ? () => _toggleCompletion(context, ref, detailItem)
                    : canFinishShift
                    ? () => _finishShift(
                        context,
                        ref,
                        detailItem,
                        detailDate,
                        workSession,
                      )
                    : null,
                icon: const Icon(Icons.check_rounded),
                label: Text(
                  detailItem.kind == ScheduleKind.deadline
                      ? 'Complete'
                      : detailItem.workCategory == WorkCategory.training
                      ? 'Complete training'
                      : finishActionLabel,
                ),
              )
            else if (detailItem.kind == ScheduleKind.deadline)
              const SizedBox.shrink(),
            if (detailItem.kind == ScheduleKind.work &&
                (detailItem.workCategory == WorkCategory.shift ||
                    detailItem.workCategory == WorkCategory.callOut) &&
                !showShiftActionBar)
              OutlinedButton.icon(
                onPressed: canFinishShift
                    ? () => _editOvertimeHours(
                        context,
                        ref,
                        detailItem,
                        detailDate,
                        overtimeAdjustment,
                        detailItem.workCategory == WorkCategory.callOut
                            ? null
                            : hoursSummary?.standardDayMinutes,
                        detailItem.workCategory == WorkCategory.callOut
                            ? callOutRate
                            : overtimeMultiplier,
                        detailItem.workCategory == WorkCategory.callOut
                            ? WorkHoursSummary.sumIntervalMinutes(
                                detailItem.intervals,
                              )
                            : dailyRosteredMinutes,
                        detailItem.workCategory == WorkCategory.callOut
                            ? 0
                            : otherDailyOvertimeMinutes,
                        doubleDayMinutes,
                        callOutActualMinutes,
                        pendingHours,
                        fromSavedIntervals: fromSavedIntervals,
                        dateLabel: dateLabel,
                        use24Hour: use24Hour,
                      )
                    : null,
                icon: const Icon(Icons.more_time_rounded),
                label: Text(
                  !hasOvertimeDetails
                      ? 'Add overtime hours'
                      : 'Edit overtime hours',
                ),
              ),
            if (detailItem.kind == ScheduleKind.work &&
                detailItem.supportsCompletionTracking &&
                !occurrenceCompleted &&
                !canFinishShift)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  'You can finish this shift once it starts.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            const SizedBox(height: StudyShiftSpacing.x1),
            LayoutBuilder(
              builder: (context, constraints) {
                const spacing = StudyShiftSpacing.x1;
                final actionWidth = constraints.maxWidth;
                final textScale =
                    MediaQuery.textScalerOf(context).scale(14) / 14;
                final useTwoColumns = actionWidth >= 380 && textScale < 1.2;
                final actions = <Widget>[
                  if (!showShiftActionBar)
                    _DetailActionButton(
                      icon: const ShiftIcon('square-pen'),
                      label: recurrence == null ? 'Edit' : 'Edit series',
                      onPressed: () => Navigator.of(context).push<void>(
                        MaterialPageRoute(
                          builder: (_) => EventEditorPage(
                            kind: detailItem.kind,
                            existing: detailItem,
                          ),
                        ),
                      ),
                    ),
                  if (!showShiftActionBar &&
                      defaultTargetPlatform == TargetPlatform.android &&
                      canAddToDeviceCalendar &&
                      !occurrenceSkipped)
                    DeviceCalendarAction(
                      item: detailItem,
                      occurrenceDate: detailDate,
                      resolvedIntervals: timeResolution.intervals,
                      use24Hour: use24Hour,
                      compact: true,
                      vertical: false,
                    ),
                  if (!showShiftActionBar &&
                      defaultTargetPlatform == TargetPlatform.android &&
                      nextClockAlarm != null)
                    ClockAlarmAction(
                      eventStart: nextClockAlarm.start,
                      label: displayTitle,
                      compact: true,
                      vertical: false,
                    ),
                  _DetailMoreActionButton(
                    occurrenceCompleted: occurrenceCompleted,
                    extraActions: showShiftActionBar
                        ? [
                            if (workSession?.canUndoScheduledStart == true) ...[
                              ListTile(
                                leading: const Icon(Icons.undo_rounded),
                                title: const Text('Undo start'),
                                onTap: () {
                                  Navigator.of(context).pop();
                                  _undoShiftStart(
                                    context,
                                    ref,
                                    detailItem,
                                    detailDate,
                                    workSession!,
                                  );
                                },
                              ),
                            ],
                            ListTile(
                              leading: const Icon(Icons.more_time_rounded),
                              title: Text(
                                !hasOvertimeDetails
                                    ? 'Add overtime hours'
                                    : 'Edit overtime hours',
                              ),
                              enabled: canFinishShift,
                              onTap: canFinishShift
                                  ? () {
                                      Navigator.of(context).pop();
                                      _editOvertimeHours(
                                        context,
                                        ref,
                                        detailItem,
                                        detailDate,
                                        overtimeAdjustment,
                                        detailItem.workCategory ==
                                                WorkCategory.callOut
                                            ? null
                                            : hoursSummary?.standardDayMinutes,
                                        detailItem.workCategory == WorkCategory.callOut
                                            ? callOutRate
                                            : overtimeMultiplier,
                                        detailItem.workCategory ==
                                                WorkCategory.callOut
                                            ? WorkHoursSummary.sumIntervalMinutes(
                                                detailItem.intervals,
                                              )
                                            : dailyRosteredMinutes,
                                        detailItem.workCategory ==
                                                WorkCategory.callOut
                                            ? 0
                                            : otherDailyOvertimeMinutes,
                                        doubleDayMinutes,
                                        callOutActualMinutes,
                                        pendingHours,
                                        fromSavedIntervals: fromSavedIntervals,
                                        dateLabel: dateLabel,
                                        use24Hour: use24Hour,
                                      );
                                    }
                                  : null,
                            ),
                            if (defaultTargetPlatform ==
                                    TargetPlatform.android &&
                                canAddToDeviceCalendar &&
                                !occurrenceSkipped)
                              DeviceCalendarAction(
                                item: detailItem,
                                occurrenceDate: detailDate,
                                resolvedIntervals: timeResolution.intervals,
                                use24Hour: use24Hour,
                                compact: true,
                                vertical: false,
                              ),
                            if (defaultTargetPlatform ==
                                    TargetPlatform.android &&
                                nextClockAlarm != null)
                              ClockAlarmAction(
                                eventStart: nextClockAlarm.start,
                                label: displayTitle,
                                compact: true,
                                vertical: false,
                              ),
                          ]
                        : const [],
                    editFromOverflow:
                        showShiftActionBar &&
                            (workSession?.isActive == true ||
                                workSession?.isPaused == true ||
                                anotherShiftIsActive)
                        ? () => Navigator.of(context).push<void>(
                            MaterialPageRoute(
                              builder: (_) => EventEditorPage(
                                kind: detailItem.kind,
                                existing: detailItem,
                              ),
                            ),
                          )
                        : null,
                    finishBeforeTracking:
                        canMarkComplete
                        ? () => _finishShift(
                            context,
                            ref,
                            detailItem,
                            detailDate,
                            null,
                          )
                        : null,
                    finishActionLabel: finishActionLabel,
                    undoDescription: detailItem.kind == ScheduleKind.deadline
                        ? 'Mark as incomplete'
                        : 'Mark as unfinished',
                    deleteLabel: 'Delete ${_deleteSubject(detailItem)}',
                    onUndo: () => detailItem.kind == ScheduleKind.deadline
                        ? _toggleCompletion(context, ref, detailItem)
                        : _undoShiftWrapUp(
                            context,
                            ref,
                            detailItem,
                            detailDate,
                          ),
                    onDelete: () => _delete(context, ref, detailItem),
                  ),
                ];
                if (useTwoColumns) {
                  final itemWidth = (actionWidth - spacing) / 2;
                  return Wrap(
                    spacing: spacing,
                    runSpacing: spacing,
                    children: [
                      for (var index = 0; index < actions.length; index++)
                        SizedBox(
                          width:
                              index == actions.length - 1 &&
                                  actions.length.isOdd
                              ? actionWidth
                              : itemWidth,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 48),
                            child: actions[index],
                          ),
                        ),
                    ],
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var index = 0; index < actions.length; index++) ...[
                      if (index > 0) const SizedBox(height: spacing),
                      ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 48),
                        child: actions[index],
                      ),
                    ],
                  ],
                );
              },
            ),
            if (recurrence != null && occurrenceDate != null)
              OutlinedButton.icon(
                onPressed: () => _toggleOccurrence(context, ref, detailItem),
                icon: Icon(
                  occurrenceSkipped
                      ? Icons.event_available_outlined
                      : Icons.event_busy_outlined,
                ),
                label: Text(
                  occurrenceSkipped
                      ? 'Restore this occurrence'
                      : 'Skip this occurrence',
                ),
              ),
          ],
        ),
      ),
    );
    final weekdays = recurrence == null
        ? null
        : (recurrence.weekdays.toList()..sort());
    final detailPageTitle = switch (detailItem.kind) {
      ScheduleKind.work => switch (detailItem.workCategory) {
        null || WorkCategory.shift => 'Shift detail',
        WorkCategory.training => 'Training detail',
        WorkCategory.restDay => 'Rest day detail',
        WorkCategory.leave => 'Leave detail',
        WorkCategory.dayOff => 'Day off detail',
        WorkCategory.overtime => 'Overtime detail',
        WorkCategory.callOut => 'Shift detail',
      },
      ScheduleKind.classSession => 'Class detail',
      ScheduleKind.deadline => switch (detailItem.deadlineType) {
        DeadlineType.assignment => 'Assignment detail',
        DeadlineType.examination => 'Exam detail',
        null => 'Study item detail',
      },
      ScheduleKind.personal => 'Event detail',
    };
    return Scaffold(
      appBar: AppBar(title: Text(detailPageTitle)),
      bottomNavigationBar: showShiftActionBar
          ? SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  StudyShiftSpacing.pageMargin,
                  StudyShiftSpacing.x2,
                  StudyShiftSpacing.pageMargin,
                  StudyShiftSpacing.x2,
                ),
                child: _changingShift
                    ? const FilledButton(
                        onPressed: null,
                        child: Text('Saving shift…'),
                      )
                    : _ShiftContextualActionBar(
                  canMarkComplete: canMarkComplete,
                  item: detailItem,
                  scheduledNow: activeInterval != null,
                  workSession: workSession,
                  anotherShiftIsActive: anotherShiftIsActive,
                  sessionStateKnown:
                      workSessionsSnapshot.hasValue &&
                      !workSessionsSnapshot.isLoading &&
                      !workSessionsSnapshot.hasError,
                  sessionStateFailed: workSessionsSnapshot.hasError,
                  onRetrySessionState: () =>
                      ref.invalidate(workSessionsProvider),
                  occurrenceCompleted: occurrenceCompleted,
                  canFinishShift: canFinishShift,
                  finishActionLabel: finishActionLabel,
                  correctedFinish:
                      workSession?.completedAt ??
                      overtimeAdjustment?.completedAt,
                  onStart: shiftEnded
                      ? null
                      : () => _startShiftSession(
                          context,
                          ref,
                          detailItem,
                          detailDate,
                          use24Hour: use24Hour,
                        ),
                  onPauseOrResume: workSession == null
                      ? null
                      : () => _toggleShiftPause(context, ref, workSession!),
                  onFinish: () => _finishShift(
                    context,
                    ref,
                    detailItem,
                    detailDate,
                    workSession,
                  ),
                  onCorrectFinish: (finish) => _correctWorkFinishTime(
                    context,
                    ref,
                    detailItem,
                    detailDate,
                    finish,
                  ),
                  onCorrectStart: workSession?.isCompleted == true
                      ? () => _correctWorkStartTime(context, ref, workSession!)
                      : null,
                  onEdit: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) => EventEditorPage(
                        kind: detailItem.kind,
                        existing: detailItem,
                      ),
                    ),
                  ),
                ),
              ),
            )
          : SafeArea(
              key: const ValueKey('schedule-details-action-footer'),
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  StudyShiftSpacing.pageMargin,
                  StudyShiftSpacing.x1,
                  StudyShiftSpacing.pageMargin,
                  StudyShiftSpacing.x2,
                ),
                child: actionsCard,
              ),
            ),
      body: SafeArea(
        child: CustomScrollView(
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(
                StudyShiftSpacing.pageMargin,
                4,
                StudyShiftSpacing.pageMargin,
                StudyShiftSpacing.x3,
              ),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Card(
                      key: const ValueKey('schedule-details-overview'),
                      child: Padding(
                        padding: const EdgeInsets.all(
                          StudyShiftSpacing.cardPadding,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                ShiftIcon(
                                  scheduleKindIconAsset(detailItem.kind),
                                  size: 24,
                                ),
                                const SizedBox(width: StudyShiftSpacing.x3),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        displayTitle,
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleMedium
                                            ?.copyWith(
                                              fontWeight: FontWeight.w700,
                                            ),
                                      ),
                                      const SizedBox(
                                        height: StudyShiftSpacing.x1,
                                      ),
                                      Text(
                                        detailItem.kind != ScheduleKind.work
                                            ? scheduleKindName(detailItem.kind)
                                            : detailItem.workCategory == null ||
                                                  detailItem.workCategory ==
                                                      WorkCategory.shift
                                            ? 'Work shift'
                                            : workCategoryName(
                                                detailItem.workCategory!,
                                              ),
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodySmall
                                            ?.copyWith(
                                              color: Theme.of(context)
                                                  .colorScheme
                                                  .onSurfaceVariant,
                                            ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            if (detailItem.kind != ScheduleKind.work &&
                                detailItem.workCategory != null)
                              _DetailRow(
                                icon: Icons.badge_outlined,
                                text: workCategoryName(
                                  detailItem.workCategory!,
                                ),
                              ),
                            if (detailItem.kind != ScheduleKind.work &&
                                (detailItem.employerName?.isNotEmpty ?? false))
                              _DetailRow(
                                icon: Icons.business_outlined,
                                text: detailItem.employerName!,
                              ),
                            if (detailItem.deadlineType != null)
                              _DetailRow(
                                icon: Icons.flag_outlined,
                                text: deadlineTypeName(
                                  detailItem.deadlineType!,
                                ),
                              ),
                            _DetailRow(
                              icon: Icons.calendar_today_outlined,
                              text: dateLabel,
                              trailing: detailItem.supportsCompletionTracking
                                  ? _StatusPill(
                                      label: detailStatusLabel,
                                      icon: detailStatusIcon,
                                    )
                                  : null,
                            ),
                            if (isTrackedShift &&
                                workSessionsSnapshot.asData != null &&
                                !occurrenceCompleted &&
                                timeResolution.intervals.length > 1 &&
                                activeInterval == null &&
                                !now.isBefore(timeResolution.intervals.first.end) &&
                                now.isBefore(timeResolution.intervals.last.end))
                              _DetailRow(
                                icon: Icons.more_time_rounded,
                                text: workSession?.isActive == true
                                    ? 'Still tracking through the split. Pause only if you take a break.'
                                    : workSession?.isPaused == true
                                    ? 'Break time is excluded. Resume when you return to work.'
                                    : timeResolution.issues.isEmpty
                                    ? 'Working through the gap? Tap Start shift to record it.'
                                    : 'No time is being tracked for this gap.',
                              ),
                            if (workSession != null) ...[
                              _DetailRow(
                                icon: Icons.play_circle_outline_rounded,
                                text:
                                    'Actual start · ${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(workSession.startedAt.toLocal()), alwaysUse24HourFormat: use24Hour)} · device time',
                              ),
                              if (workSession.completedAt != null)
                                _DetailRow(
                                  icon: Icons.task_alt_rounded,
                                  text:
                                      'Actual finish · ${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(workSession.completedAt!.toLocal()), alwaysUse24HourFormat: use24Hour)} · device time',
                                  trailing:
                                      detailItem.kind == ScheduleKind.work &&
                                          (detailItem.workCategory ==
                                                  WorkCategory.shift ||
                                              detailItem.workCategory ==
                                                  WorkCategory.callOut) &&
                                          !showShiftActionBar
                                      ? IconButton(
                                          key: const ValueKey(
                                            'edit-shift-finish-time',
                                          ),
                                          tooltip: 'Edit finish time',
                                          onPressed: () =>
                                              _correctWorkFinishTime(
                                                context,
                                                ref,
                                                detailItem,
                                                detailDate,
                                                workSession!.completedAt!,
                                              ),
                                          icon: const Icon(
                                            Icons.edit_outlined,
                                            size: 20,
                                          ),
                                        )
                                      : null,
                                ),
                              if ((workSession.isCompleted ||
                                      workSession.isPaused) &&
                                  detailItem.workCategory !=
                                      WorkCategory.callOut)
                                _DetailRow(
                                  icon: Icons.timer_outlined,
                                  text:
                                      'Actual time worked · ${_hoursText(workSession.workedDurationAt(workSession.completedAt ?? now.toUtc()).inMinutes)}',
                                ),
                            ],
                            if (academicTerm != null &&
                                (detailItem.kind == ScheduleKind.classSession ||
                                    detailItem.kind == ScheduleKind.deadline))
                              _DetailRow(
                                icon: Icons.school_outlined,
                                text: 'Academic term · ${academicTerm.name}',
                                secondaryText: academicTerm.institution,
                              ),
                            if (marker != null)
                              _DetailRow(
                                icon: earlyMarker
                                    ? Icons.warning_amber_rounded
                                    : Icons.task_alt_rounded,
                                text: earlyMarker
                                    ? 'Completion marked at ${deviceTime(marker)} · device time'
                                    : 'Finished at ${deviceTime(marker)} · device time',
                                secondaryText: [
                                  'Completed without tracking',
                                  if (earlyMarker) 'This time is before the scheduled start. Check the date and time in Edit.',
                                  if (previousMarker != null)
                                    'Previous time · ${deviceTime(previousMarker)}',
                                ].join('\n'),
                                trailing:
                                    detailItem.kind == ScheduleKind.work &&
                                        (detailItem.workCategory ==
                                                WorkCategory.shift ||
                                            detailItem.workCategory ==
                                                WorkCategory.callOut) &&
                                        !showShiftActionBar
                                    ? IconButton(
                                        key: const ValueKey(
                                          'edit-shift-finish-time',
                                        ),
                                        tooltip: 'Edit finish time',
                                        onPressed: () => _correctWorkFinishTime(
                                          context,
                                          ref,
                                          detailItem,
                                          occurrenceDate ??
                                              detailItem.startDate,
                                          marker,
                                        ),
                                        icon: const Icon(
                                          Icons.edit_outlined,
                                          size: 20,
                                        ),
                                      )
                                    : null,
                              ),
                            if (detailItem.kind == ScheduleKind.work &&
                                (detailItem.code?.isNotEmpty ?? false))
                              _DetailRow(
                                icon: Icons.sell_outlined,
                                text: 'Roster code: ${detailItem.code!}',
                              ),
                            if (detailItem.hasNoTime)
                              _DetailRow(
                                icon: Icons.weekend_outlined,
                                text: 'All day',
                              )
                            else if (detailItem.intervals.isNotEmpty)
                              _DetailRow(
                                icon: Icons.schedule_rounded,
                                text: detailItem.intervals
                                    .map(
                                      (interval) => formatInterval(
                                        interval,
                                        use24Hour: use24Hour,
                                        relativeToOccurrence:
                                            detailItem.kind == ScheduleKind.work,
                                      ),
                                    )
                                    .join(' / '),
                                secondaryText:
                                    detailItem.kind == ScheduleKind.work &&
                                        (detailItem.timeZoneId?.isNotEmpty ??
                                            false)
                                    ? 'Time zone · ${detailItem.timeZoneId}'
                                    : null,
                              ),
                            if (hoursReady &&
                                detailItem.kind == ScheduleKind.work &&
                                detailItem.workCategory ==
                                    WorkCategory.callOut &&
                                (callOutHasTrackedTime || callOutWorkedMinutes > 0))
                              _DetailRow(
                                icon: Icons.timelapse_rounded,
                                text: !pendingHours
                                    ? 'Time worked'
                                    : 'Scheduled time',
                                secondaryText: callOutHoursLabel,
                                source: fromSavedIntervals
                                    ? 'Saved actual intervals'
                                    : estimatedMinutes != null
                                    ? _callOutEstimateSource(overtimeMinutes)
                                    : null,
                              ),
                            if (detailItem.kind == ScheduleKind.work &&
                                !detailItem.hasNoTime &&
                                detailItem.intervals.isEmpty &&
                                (detailItem.timeZoneId?.isNotEmpty ?? false))
                              _DetailRow(
                                icon: Icons.public_rounded,
                                text: 'Time zone: ${detailItem.timeZoneId!}',
                              ),
                            if (detailItem.kind == ScheduleKind.work &&
                                detailItem.timeZoneId == null)
                              const _DetailRow(
                                icon: Icons.public_off_outlined,
                                text: 'Time zone not saved. Edit this event to review or set one.',
                              ),
                            if (detailItem.kind == ScheduleKind.work &&
                                detailItem.reminderMinutesBefore != null)
                              _DetailRow(
                                icon: Icons.notifications_active_outlined,
                                text: reminderOffsetLabel(
                                  detailItem.reminderMinutesBefore!,
                                ),
                              ),
                            if (occurrenceCompleted &&
                                actualFinish != null &&
                                detailItem.kind == ScheduleKind.work)
                              _DetailRow(
                                icon: Icons.more_time_rounded,
                                text:
                                    'Actual finish: ${formatMinute(actualFinish.endMinute, use24Hour: use24Hour)}$actualFinishDateLabel',
                              ),
                            if (detailItem.kind != ScheduleKind.work &&
                                (detailItem.code?.isNotEmpty ?? false))
                              _DetailRow(
                                icon: Icons.sell_outlined,
                                text: switch (detailItem.kind) {
                                  ScheduleKind.work =>
                                    'Roster code: ${detailItem.code!}',
                                  ScheduleKind.classSession ||
                                  ScheduleKind.deadline =>
                                    'Course code: ${detailItem.code!}',
                                  ScheduleKind.personal =>
                                    'Code: ${detailItem.code!}',
                                },
                              ),
                            if (detailItem.kind != ScheduleKind.work &&
                                (detailItem.location?.isNotEmpty ?? false))
                              _DetailRow(
                                icon: Icons.place_outlined,
                                text: detailItem.location!,
                              ),
                            if (detailItem.kind != ScheduleKind.work &&
                                (detailItem.timeZoneId?.isNotEmpty ?? false))
                              _DetailRow(
                                icon: Icons.public_rounded,
                                text: detailItem.timeZoneId!,
                              ),
                            if (detailItem.kind != ScheduleKind.work &&
                                detailItem.timeZoneId == null)
                              const _DetailRow(
                                icon: Icons.public_off_outlined,
                                text: 'Time zone not saved. Edit this event to review or set one.',
                              ),
                            if (detailItem.kind != ScheduleKind.work &&
                                detailItem.reminderMinutesBefore != null)
                              _DetailRow(
                                icon: Icons.notifications_active_outlined,
                                text: reminderOffsetLabel(
                                  detailItem.reminderMinutesBefore!,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: StudyShiftSpacing.x3),
                    if (activeInterval != null ||
                        trackedProgressSession != null) ...[
                      Card(
                        key: const ValueKey('schedule-details-progress'),
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Wrap(
                                alignment: WrapAlignment.spaceBetween,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                spacing: 12,
                                runSpacing: 4,
                                children: [
                                  Text(
                                    trackedProgressSession?.isPaused == true
                                        ? 'Shift paused'
                                        : trackedProgressSession != null
                                        ? 'Working'
                                        : 'Scheduled now',
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleSmall,
                                  ),
                                  if (showRosterProgress)
                                    Text(
                                      remainingLabel,
                                      style: Theme.of(context)
                                          .textTheme
                                          .labelLarge
                                          ?.copyWith(
                                            color: Theme.of(context)
                                                .colorScheme
                                                .primary,
                                          ),
                                    ),
                                ],
                              ),
                              if (showRosterProgress) ...[
                                const SizedBox(height: 10),
                                LinearProgressIndicator(
                                  value: shiftProgress,
                                  minHeight: 6,
                                  borderRadius: BorderRadius.circular(6),
                                  semanticsLabel: 'Rostered time elapsed',
                                ),
                              ],
                              const SizedBox(height: 8),
                              Text(
                                actualElapsedDuration == null
                                    ? '${_hoursText(elapsedScheduledDuration.inMinutes)} of ${_hoursText(totalScheduledDuration.inMinutes)} rostered time elapsed'
                                    : '${_hoursText(actualElapsedDuration.inMinutes)} worked · ${_hoursText(totalScheduledDuration.inMinutes)} rostered',
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: StudyShiftSpacing.x3),
                    ],
                    if (timeIssues.isNotEmpty) ...[
                      Card(
                        color: Theme.of(context).colorScheme.errorContainer,
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Icon(
                                    Icons.warning_amber_rounded,
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onErrorContainer,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      'Time needs review',
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleSmall
                                          ?.copyWith(
                                            color: Theme.of(context)
                                                .colorScheme
                                                .onErrorContainer,
                                            fontWeight: FontWeight.w700,
                                          ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              for (final issue in timeIssues)
                                Padding(
                                  padding: const EdgeInsets.only(top: 5),
                                  child: Text(
                                    _timeIssueMessage(issue),
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodyMedium
                                        ?.copyWith(
                                          color: Theme.of(context)
                                              .colorScheme
                                              .onErrorContainer,
                                        ),
                                  ),
                                ),
                              if (recurrence != null &&
                                  occurrenceDate != null) ...[
                                const SizedBox(height: 8),
                                Text(
                                  'Change the series time for every week, or skip this date to leave the other occurrences unchanged.',
                                  style: Theme.of(context).textTheme.bodySmall
                                      ?.copyWith(
                                        color: Theme.of(context)
                                            .colorScheme
                                            .onErrorContainer,
                                      ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: StudyShiftSpacing.x3),
                    ],
                    if (isTrackedShift && adjustmentsSnapshot.hasError) ...[
                      TextButton.icon(
                        onPressed: () =>
                            ref.invalidate(workOvertimeAdjustmentsProvider),
                        icon: const Icon(Icons.refresh_rounded),
                        label: const Text('Retry extra hours'),
                      ),
                      const SizedBox(height: StudyShiftSpacing.x3),
                    ],
                    if (hoursReady && hoursSummary != null) ...[
                      Card(
                        key: const ValueKey('schedule-details-hours'),
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: InkWell(
                            key: const ValueKey('open-work-hours'),
                            borderRadius: BorderRadius.circular(8),
                            onTap: () => Navigator.of(context).push<void>(
                              MaterialPageRoute(
                                builder: (_) => WorkHoursPage(
                                  trackedItemId: workSession == null
                                      ? null
                                      : detailItem.id,
                                  clock: clock,
                                  shiftTitle: displayTitle,
                                  date: detailDate,
                                  rosteredMinutes: callOutScheduledMinutes,
                                  extraMinutes: overtimeMinutes,
                                  totalMinutes: callOutActualMinutes,
                                  estimatedMinutes: estimatedMinutes,
                                  trainingMinutes: trainingMinutes,
                                  dailySummary: dailyHoursSummary,
                                  pendingMinutes: preview.pendingMinutes,
                                  overtimeMultiplier: overtimeMultiplier,
                                ),
                              ),
                            ),
                            child: Column(
                              children: [
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 4,
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          'Hours',
                                          style: Theme.of(context)
                                              .textTheme
                                              .titleSmall
                                              ?.copyWith(
                                                fontWeight: FontWeight.w700,
                                              ),
                                        ),
                                      ),
                                      Icon(
                                        Icons.chevron_right_rounded,
                                        color: Theme.of(context)
                                            .colorScheme
                                            .onSurfaceVariant,
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: StudyShiftSpacing.x2),
                                LayoutBuilder(
                                  builder: (context, constraints) {
                                    final metrics = [
                                      _HoursMetric(
                                        label: 'Rostered',
                                        value: _hoursText(callOutScheduledMinutes),
                                      ),
                                      _HoursMetric(
                                        label: pendingHours && overtimeMinutes > 0
                                            ? 'Pending extra'
                                            : 'Logged extra',
                                        value: _hoursText(overtimeMinutes),
                                      ),
                                      _HoursMetric(
                                        label: estimatedMinutes == null
                                            ? 'Actual'
                                            : 'Estimated',
                                        value: displayMinutes == null
                                            ? 'Pending'
                                            : _hoursText(displayMinutes),
                                      ),
                                    ];
                                    if (constraints.maxWidth < 280 ||
                                        MediaQuery.textScalerOf(context)
                                                .scale(14) >
                                            17) {
                                      return Column(
                                        children: [
                                          for (
                                            var i = 0;
                                            i < metrics.length;
                                            i++
                                          ) ...[
                                            metrics[i],
                                            if (i < metrics.length - 1)
                                              const Divider(
                                                height: StudyShiftSpacing.x4,
                                              ),
                                          ],
                                        ],
                                      );
                                    }
                                    return Row(
                                      children: [
                                        for (
                                          var i = 0;
                                          i < metrics.length;
                                          i++
                                        ) ...[
                                          Expanded(child: metrics[i]),
                                          if (i < metrics.length - 1)
                                            Container(
                                              width: 1,
                                              height: 44,
                                              color: Theme.of(context)
                                                  .colorScheme
                                                  .outlineVariant,
                                            ),
                                        ],
                                      ],
                                    );
                                  },
                                ),
                                if (trackedView != null)
                                  TrackedHoursCaption(trackedView),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: StudyShiftSpacing.x3),
                    ],
                    if (detailItem.kind == ScheduleKind.work &&
                        const {
                          WorkCategory.shift,
                          WorkCategory.callOut,
                          WorkCategory.overtime,
                        }.contains(detailItem.workCategory))
                      ListTile(
                        leading: const Icon(Icons.compare_arrows),
                        title: const Text('Reconcile hours'),
                        subtitle: const Text('Manual records and statements'),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => Navigator.of(context).push<void>(
                          MaterialPageRoute(
                            builder: (_) => HourReconciliationPage(
                              start: detailDate,
                              end: detailDate,
                              initialEmployer: detailItem.employerName?.trim(),
                              initialLink: occurrenceLink(detailItem.id, detailDate),
                              clock: clock,
                            ),
                          ),
                        ),
                      ),
                    if (hoursReady &&
                        overtimeAdjustment != null &&
                        hasOvertimeDetails) ...[
                      Card(
                        key: const ValueKey('overtime-details'),
                        clipBehavior: Clip.antiAlias,
                        child: ExpansionTile(
                          leading: const Icon(Icons.receipt_long_outlined),
                          title: const Text('Overtime details'),
                          subtitle: Text(
                            [
                              if (overtimeAdjustment.doubleDay)
                                'Double day \u00b7 ${_hoursText(doubleDayMinutes)} at 2\u00d7',
                              if (overtimeAdjustment.minutes > 0)
                                '${_hoursText(overtimeAdjustment.minutes)} extra',
                              if (detailItem.workCategory == WorkCategory.callOut &&
                                  overtimeMinutes > 0 &&
                                  callOutHours.atCallOutRate > 0)
                                '$callOutSourceLabel: '
                                    '${_hoursText(callOutHours.atCallOutRate)} at ${workRateText(callOutRate)}',
                              if (!overtimeAdjustment.doubleDay &&
                                  overtimeAdjustment.minutes == 0)
                                'Meal allowance received',
                            ].join(' \u00b7 '),
                          ),
                          childrenPadding: const EdgeInsets.fromLTRB(
                            16,
                            0,
                            16,
                            16,
                          ),
                          children: [
                            if (hoursSummary != null &&
                                overtimeAdjustment.minutes > 0) ...[
                              Text(
                                dailyHoursSummary == null
                                    ? 'Shift credit preview'
                                    : 'Daily credit preview for this employer',
                                style: Theme.of(context).textTheme.titleSmall,
                              ),
                              if (dailyHoursSummary != null &&
                                  preview.pendingMinutes > 0)
                                Text(
                                  'Daily preview includes ${_hoursText(preview.pendingMinutes)} awaiting confirmation',
                                ),
                              _OvertimeDetailLine(
                                label: 'Additional hours credited',
                                value: _hoursText(
                                  hoursSummary.creditedAdditionalMinutes,
                                ),
                              ),
                              if (hoursSummary.standardDayMinutes != null) ...[
                                _OvertimeDetailLine(
                                  label: 'Standard-rate top-up',
                                  value: _hoursText(
                                    hoursSummary.standardRateTopUpMinutes,
                                  ),
                                ),
                                _OvertimeDetailLine(
                                  label: overtimeRateHoursLabel(
                                    overtimeMultiplier,
                                  ),
                                  value: _hoursText(
                                    hoursSummary.premiumEligibleMinutes,
                                  ),
                                ),
                                _OvertimeDetailLine(
                                  label: 'Total credited working hours',
                                  value: _hoursText(
                                    hoursSummary.totalCreditedMinutes,
                                  ),
                                ),
                              ],
                            ],
                            if (overtimeAdjustment.doubleDay)
                              _OvertimeDetailLine(
                                label: 'Equivalent at normal pay',
                                value: _hoursText(
                                  doubleDayPayMinutes(doubleDayMinutes),
                                ),
                              ),
                            if (overtimeAdjustment.mealAllowanceReceived)
                              const _OvertimeDetailLine(
                                label: 'Meal allowance',
                                value: 'Received',
                              ),
                            _OvertimeDetailLine(
                              label: 'Supervisor',
                              value: overtimeAdjustment.supervisorName,
                            ),
                            _OvertimeDetailLine(
                              label: 'Notes',
                              value: overtimeAdjustment.notes,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: StudyShiftSpacing.x3),
                    ],
                    if (detailItem.kind == ScheduleKind.work &&
                        hasWorkDetails) ...[
                      Card(
                        key: const ValueKey('schedule-details-work-info'),
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                isTrackedShift
                                    ? 'Shift details'
                                    : 'Work details',
                                style: Theme.of(context).textTheme.titleSmall
                                    ?.copyWith(fontWeight: FontWeight.w700),
                              ),
                              if (isTrackedShift) ...[
                                const SizedBox(height: StudyShiftSpacing.x1),
                                if (assignmentText != null)
                                  _DetailInfoRow(
                                    icon: Icons.sell_outlined,
                                    title: 'Work details',
                                    value: assignmentText,
                                  ),
                                if (detailItem.supervisorName?.isNotEmpty ==
                                    true)
                                  _DetailInfoRow(
                                    icon: Icons.badge_outlined,
                                    title: 'Assigned supervisor',
                                    value: [
                                      detailItem.supervisorName!,
                                      if (savedAssignedSupervisor != null)
                                        _supervisorRoleLabel(
                                          savedAssignedSupervisor,
                                        ),
                                      if (detailItem
                                              .supervisorPhone
                                              ?.isNotEmpty ==
                                          true)
                                        detailItem.supervisorPhone!,
                                    ].join(' · '),
                                  ),
                                if (detailItem.supervisorName?.isNotEmpty !=
                                        true &&
                                    matchedSupervisors.isNotEmpty)
                                  _DetailInfoRow(
                                    icon: Icons.star_rounded,
                                    title: matchedSupervisors.length == 1
                                        ? 'Matched supervisor'
                                        : 'Matched supervisors',
                                    value: matchedSupervisors
                                        .map(
                                          (profile) =>
                                              '${profile.name} · ${_supervisorRoleLabel(profile)}',
                                        )
                                        .join(', '),
                                  ),
                                if (!rosterTeam.isEmpty)
                                  _DetailInfoRow(
                                    icon: Icons.groups_outlined,
                                    title: rosterLabel,
                                    value: rosterTeam.summary,
                                    onTap: () => showDialog<void>(
                                      context: context,
                                      builder: (context) => AlertDialog(
                                        scrollable: true,
                                        title: Text(rosterLabel),
                                        content: SizedBox(
                                          width: 420,
                                          child: Column(
                                            mainAxisSize: MainAxisSize.min,
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              for (final a
                                                  in rosterTeam.assignments)
                                                RosterAssignmentRow(
                                                  a,
                                                  use24Hour: use24Hour,
                                                ),
                                              for (final coworker
                                                  in displayedCoworkers)
                                                Padding(
                                                  padding:
                                                      const EdgeInsets.only(
                                                        bottom:
                                                            StudyShiftSpacing
                                                                .x2,
                                                      ),
                                                  child: Column(
                                                    crossAxisAlignment:
                                                        CrossAxisAlignment
                                                            .start,
                                                    children: [
                                                      Text(coworker),
                                                      if (matchedSupervisorFor(
                                                            coworker,
                                                          )
                                                          case final profile?)
                                                        Padding(
                                                          padding:
                                                              const EdgeInsets.only(
                                                                top:
                                                                    StudyShiftSpacing
                                                                        .x1,
                                                              ),
                                                          child: Row(
                                                            mainAxisSize:
                                                                MainAxisSize
                                                                    .min,
                                                            children: [
                                                              const Icon(
                                                                Icons
                                                                    .star_rounded,
                                                                size: 16,
                                                              ),
                                                              const SizedBox(
                                                                width:
                                                                    StudyShiftSpacing
                                                                        .x1,
                                                              ),
                                                              Flexible(
                                                                child: Text(
                                                                  _supervisorRoleLabel(
                                                                    profile,
                                                                  ),
                                                                  softWrap:
                                                                      true,
                                                                ),
                                                              ),
                                                            ],
                                                          ),
                                                        ),
                                                    ],
                                                  ),
                                                ),
                                            ],
                                          ),
                                        ),
                                        actions: [
                                          TextButton(
                                            onPressed: () =>
                                                Navigator.pop(context),
                                            child: const Text('Close'),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                if ((detailItem.location?.isNotEmpty ??
                                        false) ||
                                    workNotes != null)
                                  _DetailInfoRow(
                                    icon: Icons.place_outlined,
                                    title:
                                        detailItem.location?.isNotEmpty == true
                                        ? 'Location / notes'
                                        : 'Notes',
                                    value: [
                                      if (detailItem.location?.isNotEmpty ??
                                          false)
                                        detailItem.location!,
                                      ?workNotes,
                                    ].join(' · '),
                                  ),
                                if ((detailItem.employerName?.isNotEmpty ??
                                        false) ||
                                    (detailItem.departmentName?.isNotEmpty ??
                                        false) ||
                                    (detailItem.jobRole?.isNotEmpty ?? false))
                                  _DetailInfoRow(
                                    icon: Icons.business_outlined,
                                    title: 'Employer / team',
                                    value: [
                                      if (detailItem.employerName?.isNotEmpty ??
                                          false)
                                        detailItem.employerName!,
                                      if (detailItem
                                              .departmentName
                                              ?.isNotEmpty ??
                                          false)
                                        detailItem.departmentName!,
                                      if (detailItem.jobRole?.isNotEmpty ??
                                          false)
                                        detailItem.jobRole!,
                                    ].join(' · '),
                                  ),
                                if (detailItem
                                        .reportingInstruction
                                        ?.isNotEmpty ??
                                    false)
                                  _DetailInfoRow(
                                    icon: Icons.info_outline_rounded,
                                    title: 'Reporting instructions',
                                    value: detailItem.reportingInstruction!,
                                  ),
                                if ((detailItem.contactName?.isNotEmpty ??
                                        false) ||
                                    (detailItem.contactPhone?.isNotEmpty ??
                                        false))
                                  _DetailInfoRow(
                                    icon: Icons.support_agent_outlined,
                                    title: 'Shift contact',
                                    value: [
                                      if (detailItem.contactName?.isNotEmpty ??
                                          false)
                                        detailItem.contactName!,
                                      if (detailItem.contactPhone?.isNotEmpty ??
                                          false)
                                        detailItem.contactPhone!,
                                    ].join(' · '),
                                  ),
                              ] else ...[
                                if (detailItem.kind != ScheduleKind.work &&
                                    detailItem.workCategory != null)
                                  _DetailRow(
                                    icon: Icons.badge_outlined,
                                    text: workCategoryName(
                                      detailItem.workCategory!,
                                    ),
                                  ),
                                if (detailItem.employerName?.isNotEmpty ??
                                    false)
                                  _DetailRow(
                                    icon: Icons.business_outlined,
                                    text: detailItem.employerName!,
                                  ),
                                if (detailItem.kind != ScheduleKind.work &&
                                    (detailItem.code?.isNotEmpty ?? false))
                                  _DetailRow(
                                    icon: Icons.sell_outlined,
                                    text: 'Roster code: ${detailItem.code!}',
                                  ),
                                if (detailItem.location?.isNotEmpty ?? false)
                                  _DetailRow(
                                    icon: Icons.place_outlined,
                                    text: detailItem.location!,
                                  ),
                                if (assignmentText != null && effectiveCodeMeaning != null)
                                  _DetailRow(
                                    icon: Icons.assignment_outlined,
                                    text:
                                        'Work details: ${generalizeWorkDetails(effectiveCodeMeaning)}',
                                  ),
                                if (detailItem
                                        .reportingInstruction
                                        ?.isNotEmpty ??
                                    false)
                                  _DetailRow(
                                    icon: Icons.info_outline_rounded,
                                    text:
                                        'Reporting instructions: ${detailItem.reportingInstruction!}',
                                  ),
                                if (detailItem.departmentName?.isNotEmpty ??
                                    false)
                                  _DetailRow(
                                    icon: Icons.apartment_outlined,
                                    text:
                                        'Department or team: ${detailItem.departmentName}',
                                  ),
                                if (detailItem.jobRole?.isNotEmpty ?? false)
                                  _DetailRow(
                                    icon: Icons.work_outline_rounded,
                                    text: 'Job role: ${detailItem.jobRole}',
                                  ),
                                if (detailItem.supervisorName?.isNotEmpty ??
                                    false)
                                  _DetailRow(
                                    icon: Icons.badge_outlined,
                                    text:
                                        'Supervisor: ${detailItem.supervisorName}',
                                  ),
                                if (detailItem.supervisorPhone?.isNotEmpty ??
                                    false)
                                  _DetailRow(
                                    icon: Icons.phone_outlined,
                                    text:
                                        'Supervisor phone: ${detailItem.supervisorPhone}',
                                  ),
                                if (detailItem.contactName?.isNotEmpty ?? false)
                                  _DetailRow(
                                    icon: Icons.support_agent_outlined,
                                    text:
                                        'Shift contact: ${detailItem.contactName}',
                                  ),
                                if (detailItem.contactPhone?.isNotEmpty ??
                                    false)
                                  _DetailRow(
                                    icon: Icons.phone_outlined,
                                    text:
                                        'Contact phone: ${detailItem.contactPhone}',
                                  ),
                                if (displayedCoworkers.isNotEmpty)
                                  _DetailRow(
                                    icon: Icons.groups_outlined,
                                    text:
                                        'Working with: ${displayedCoworkers.join(', ')}',
                                  ),
                              ],
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: StudyShiftSpacing.x3),
                    ],
                    if ((detailItem.notes?.isNotEmpty ?? false) &&
                        !isTrackedShift) ...[
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Notes',
                                style: Theme.of(context).textTheme.titleSmall
                                    ?.copyWith(fontWeight: FontWeight.w700),
                              ),
                              const SizedBox(height: 4),
                              Text(detailItem.notes!),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: StudyShiftSpacing.x3),
                    ],
                    if (recurrence != null) ...[
                      const SizedBox(height: 12),
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Repeat schedule',
                                style: Theme.of(context).textTheme.titleSmall
                                    ?.copyWith(fontWeight: FontWeight.w700),
                              ),
                              _DetailRow(
                                icon: Icons.repeat_rounded,
                                text:
                                    'Repeats ${weekdays!.map((day) => ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'][day - 1]).join(', ')}${recurrence.until == null ? '' : ' until ${localizations.formatMediumDate(DateTime(recurrence.until!.year, recurrence.until!.month, recurrence.until!.day))}'}',
                              ),
                              if (recurrence.exceptionDates.isNotEmpty)
                                _DetailRow(
                                  icon: Icons.event_busy_outlined,
                                  text:
                                      '${recurrence.exceptionDates.length} cancelled ${recurrence.exceptionDates.length == 1 ? 'date' : 'dates'}',
                                ),
                              if (recurrence.exceptionDates.isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.only(
                                    left: 32,
                                    top: 4,
                                  ),
                                  child: Text(
                                    (recurrence.exceptionDates.toList()..sort())
                                        .map(
                                          (date) =>
                                              localizations.formatShortDate(
                                                DateTime(
                                                  date.year,
                                                  date.month,
                                                  date.day,
                                                ),
                                              ),
                                        )
                                        .join(' · '),
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodySmall,
                                  ),
                                ),
                              for (final cancelledDate
                                  in (recurrence.exceptionDates.toList()
                                    ..sort()))
                                Align(
                                  alignment: Alignment.centerLeft,
                                  child: TextButton.icon(
                                    onPressed: () => _setOccurrenceCancelled(
                                      context,
                                      ref,
                                      detailItem,
                                      cancelledDate,
                                      false,
                                    ),
                                    icon: const Icon(
                                      Icons.event_available_outlined,
                                    ),
                                    label: Text(
                                      'Restore ${localizations.formatShortDate(DateTime(cancelledDate.year, cancelledDate.month, cancelledDate.day))}',
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ],
                    if (detailItem.importProvenance case final provenance?) ...[
                      const SizedBox(height: 12),
                      Card(
                        child: ExpansionTile(
                          leading: const Icon(Icons.file_open_outlined),
                          title: const Text('Import source'),
                          childrenPadding: const EdgeInsets.fromLTRB(
                            16,
                            0,
                            16,
                            12,
                          ),
                          children: [
                            Align(
                              alignment: Alignment.centerLeft,
                              child: Text(provenance.sourceName),
                            ),
                            Align(
                              alignment: Alignment.centerLeft,
                              child: TextButton.icon(
                                onPressed: () => showDialog<void>(
                                  context: context,
                                  builder: (context) => AlertDialog(
                                    title: const Text(
                                      'Original calendar entry',
                                    ),
                                    content: SizedBox(
                                      width: 520,
                                      child: SingleChildScrollView(
                                        child: SelectableText(
                                          provenance.sourceText,
                                        ),
                                      ),
                                    ),
                                    actions: [
                                      TextButton(
                                        onPressed: () => Navigator.pop(context),
                                        child: const Text('Close'),
                                      ),
                                    ],
                                  ),
                                ),
                                icon: const Icon(Icons.visibility_outlined),
                                label: const Text('View original source'),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            if (showShiftActionBar)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    StudyShiftSpacing.pageMargin,
                    0,
                    StudyShiftSpacing.pageMargin,
                    StudyShiftSpacing.x2,
                  ),
                  child: actionsCard,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

String _timeIssueMessage(ScheduleTimeIssue issue) {
  final part = issue.intervalIndex < 0
      ? ''
      : 'Part ${issue.intervalIndex + 1}: ';
  return switch (issue.kind) {
    ScheduleTimeIssueKind.ambiguousStart =>
      '${part}the start time occurs twice on this date. Choose earlier or later in the event editor.',
    ScheduleTimeIssueKind.ambiguousEnd =>
      '${part}the end time occurs twice on this date. Choose earlier or later in the event editor.',
    ScheduleTimeIssueKind.nonexistentStart =>
      '${part}the start time falls in a daylight-saving clock gap on this date.',
    ScheduleTimeIssueKind.nonexistentEnd =>
      '${part}the end time falls in a daylight-saving clock gap on this date.',
    ScheduleTimeIssueKind.invalidTimeZone => 'The saved time zone is not recognized. Edit this event and choose a valid time zone.',
    ScheduleTimeIssueKind.invalidResolvedInterval =>
      '${part}the resolved end is not after the start. Edit the event times.',
    ScheduleTimeIssueKind.missingTimeZone => 'This older event has no saved time zone. Edit it and choose a time zone.',
  };
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({
    required this.icon,
    required this.text,
    this.trailing,
    this.secondaryText,
    this.source,
  });
  final IconData icon;
  final String text;
  final Widget? trailing;
  final String? secondaryText;
  final String? source;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final stackStatus =
        trailing is _StatusPill &&
        (MediaQuery.sizeOf(context).width < 360 ||
            MediaQuery.textScalerOf(context).scale(14) > 17);
    final secondaryStyle = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: StudyShiftSpacing.x1),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: theme.colorScheme.primary),
          const SizedBox(width: StudyShiftSpacing.x3),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(text, style: theme.textTheme.bodyMedium),
                if (stackStatus) ...[
                  const SizedBox(height: StudyShiftSpacing.x1),
                  trailing!,
                ],
                if (source != null) ...[
                  const SizedBox(height: StudyShiftSpacing.x1),
                  Text(source!, style: secondaryStyle),
                ],
                if (secondaryText != null) ...[
                  const SizedBox(height: StudyShiftSpacing.x1),
                  Text(
                    secondaryText!,
                    style: source == null
                        ? secondaryStyle
                        : theme.textTheme.titleMedium,
                  ),
                ],
              ],
            ),
          ),
          if (trailing != null && !stackStatus) ...[
            const SizedBox(width: StudyShiftSpacing.x2),
            trailing!,
          ],
        ],
      ),
    );
  }
}

class _DetailInfoRow extends StatelessWidget {
  const _DetailInfoRow({
    required this.icon,
    required this.title,
    required this.value,
    this.onTap,
  });

  final IconData icon;
  final String title;
  final String value;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final largeText = MediaQuery.textScalerOf(context).scale(14) > 17;
      final stacked = constraints.maxWidth < 360 || largeText;
      final valueStyle = Theme.of(context).textTheme.bodySmall
          ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant);
      return InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(StudyShiftSpacing.x2),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: StudyShiftSpacing.x2),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                icon,
                size: 20,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(width: StudyShiftSpacing.x3),
              Expanded(
                child: stacked
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: Theme.of(context).textTheme.bodyMedium,
                          ),
                          const SizedBox(height: StudyShiftSpacing.x1),
                          Text(value, style: valueStyle),
                        ],
                      )
                    : Row(
                        children: [
                          Expanded(
                            child: Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodyMedium,
                            ),
                          ),
                          const SizedBox(width: StudyShiftSpacing.x2),
                          Flexible(
                            child: Text(
                              value,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.end,
                              style: valueStyle,
                            ),
                          ),
                        ],
                      ),
              ),
              if (onTap != null) ...[
                const SizedBox(width: StudyShiftSpacing.x1),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 20,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ],
            ],
          ),
        ),
      );
    },
  );
}

class _HoursMetric extends StatelessWidget {
  const _HoursMetric({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: StudyShiftSpacing.x1),
        Text(
          value,
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }
}

class _DetailActionButton extends StatelessWidget {
  const _DetailActionButton({
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final Widget icon;
  final String label;
  final VoidCallback onPressed;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Tooltip(
      message: label,
      child: OutlinedButton(
        onPressed: onPressed,
        style: OutlinedButton.styleFrom(
          minimumSize: const Size.fromHeight(48),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.max,
          children: [
            IconTheme(
              key: label == 'Edit' || label == 'Edit series'
                  ? const ValueKey('schedule-details-edit-icon-theme')
                  : null,
              data: IconThemeData(size: 20, color: theme.colorScheme.primary),
              child: icon,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.start,
                style: theme.textTheme.labelMedium,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ShiftContextualActionBar extends StatelessWidget {
  const _ShiftContextualActionBar({
    required this.item,
    required this.scheduledNow,
    required this.workSession,
    required this.anotherShiftIsActive,
    required this.sessionStateKnown,
    required this.sessionStateFailed,
    required this.onRetrySessionState,
    required this.occurrenceCompleted,
    required this.canFinishShift,
    required this.canMarkComplete,
    required this.finishActionLabel,
    required this.correctedFinish,
    required this.onStart,
    required this.onPauseOrResume,
    required this.onFinish,
    required this.onCorrectFinish,
    required this.onCorrectStart,
    required this.onEdit,
  });

  final ScheduleItem item;
  final bool scheduledNow;
  final WorkSession? workSession;
  final bool anotherShiftIsActive;
  final bool sessionStateKnown;
  final bool sessionStateFailed;
  final VoidCallback onRetrySessionState;
  final bool occurrenceCompleted;
  final bool canFinishShift;
  final bool canMarkComplete;
  final String finishActionLabel;
  final DateTime? correctedFinish;
  final VoidCallback? onStart;
  final VoidCallback? onPauseOrResume;
  final VoidCallback onFinish;
  final ValueChanged<DateTime> onCorrectFinish;
  final VoidCallback? onCorrectStart;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final session = workSession;
    final isActive = session?.isActive == true;
    final isPaused = session?.isPaused == true;
    final isCompleted = occurrenceCompleted || session?.isCompleted == true;
    final canCorrectFinish =
        correctedFinish != null &&
        (item.workCategory == WorkCategory.shift ||
            item.workCategory == WorkCategory.callOut);

    Widget primary;
    Widget? secondary;
    if (!sessionStateKnown && sessionStateFailed) {
      primary = OutlinedButton.icon(
        onPressed: onRetrySessionState,
        icon: const Icon(Icons.refresh_rounded),
        label: const Text('Retry shift status'),
      );
    } else if (!sessionStateKnown) {
      primary = FilledButton.icon(
        onPressed: null,
        icon: SizedBox.square(
          dimension: 18,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
        label: Text('Checking shift status'),
      );
    } else if (isPaused || isActive) {
      primary = FilledButton.icon(
        key: ValueKey(isPaused ? 'work-session-resume' : 'work-session-pause'),
        onPressed: onPauseOrResume,
        icon: Icon(isPaused ? Icons.play_arrow_rounded : Icons.pause_rounded),
        label: Text(isPaused ? 'Resume shift' : 'Pause shift'),
      );
      if (canFinishShift) {
        secondary = OutlinedButton.icon(
          key: const ValueKey('schedule-details-fixed-finish'),
          onPressed: onFinish,
          icon: const Icon(Icons.check_rounded),
          label: Text(finishActionLabel),
        );
      }
    } else if (isCompleted && canCorrectFinish) {
      primary = FilledButton.icon(
        key: const ValueKey('schedule-details-edit'),
        onPressed: () => _openEditOptions(context),
        icon: const Icon(Icons.edit_outlined),
        label: const Text('Edit'),
      );
    } else if (isCompleted) {
      primary = FilledButton.icon(
        key: const ValueKey('schedule-details-edit'),
        onPressed: onEdit,
        icon: const Icon(Icons.edit_calendar_outlined),
        label: const Text('Edit shift'),
      );
    } else if (onStart == null) {
      primary = FilledButton.icon(
        key: const ValueKey('schedule-details-edit'),
        onPressed: onEdit,
        icon: const Icon(Icons.edit_outlined),
        label: const Text('Edit'),
      );
    } else if (anotherShiftIsActive) {
      primary = Tooltip(
        message: 'Finish or pause your active shift before starting another.',
        child: FilledButton.icon(
          key: const ValueKey('schedule-details-other-shift-active'),
          onPressed: null,
          icon: const Icon(Icons.work_history_outlined),
          label: const Text('Shift in progress'),
        ),
      );
      secondary = OutlinedButton.icon(
        key: const ValueKey('schedule-details-edit'),
        onPressed: onEdit,
        icon: const Icon(Icons.edit_outlined),
        label: const Text('Edit'),
      );
    } else {
      final start = canMarkComplete ? FilledButton.tonalIcon : FilledButton.icon;
      primary = start(
        key: const ValueKey('work-session-start'),
        onPressed: onStart,
        icon: const Icon(Icons.play_circle_outline_rounded),
        label: Text(scheduledNow ? 'Record start' : 'Start shift'),
      );
      secondary = OutlinedButton.icon(
        key: const ValueKey('schedule-details-edit'),
        onPressed: onEdit,
        icon: const Icon(Icons.edit_outlined),
        label: const Text('Edit'),
      );
    }

    Widget? completion;
    if (canMarkComplete && !anotherShiftIsActive) {
      final button = FilledButton.icon(
        key: const ValueKey('schedule-details-mark-complete'),
        onPressed: onFinish,
        icon: const Icon(Icons.check_circle_outline_rounded),
        label: const Text('Mark complete'),
      );
      if (onStart == null) {
        secondary = OutlinedButton.icon(
          key: const ValueKey('schedule-details-edit'),
          onPressed: onEdit,
          icon: const Icon(Icons.edit_outlined),
          label: const Text('Edit'),
        );
        primary = button;
      } else {
        completion = button;
      }
    }
    // Keep the actions in one row on wide screens. Reserve enough width
    // for the longest label after system text scaling.
    final wide = completion != null &&
        MediaQuery.sizeOf(context).width >=
            600 * MediaQuery.textScalerOf(context).scale(14) / 14;
    final controls = Row(
      children: [
        if (secondary != null) ...[
          Expanded(
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: secondary,
            ),
          ),
          const SizedBox(width: StudyShiftSpacing.x1),
        ],
        Expanded(
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 52),
            child: primary,
          ),
        ),
        if (wide) ...[
          const SizedBox(width: StudyShiftSpacing.x1),
          Expanded(
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 52),
              child: completion,
            ),
          ),
        ],
      ],
    );
    if (completion == null || wide) return controls;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        controls,
        const SizedBox(height: StudyShiftSpacing.x1),
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 52),
          child: completion,
        ),
      ],
    );
  }

  Future<void> _openEditOptions(BuildContext context) =>
      showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        useSafeArea: true,
        builder: (sheetContext) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.edit_calendar_outlined),
                title: const Text('Edit shift'),
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  onEdit();
                },
              ),
              if (correctedFinish != null && onCorrectStart != null)
                ListTile(
                  leading: const Icon(Icons.access_time_outlined),
                  title: const Text('Edit start time'),
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    onCorrectStart!();
                  },
                ),
              if (correctedFinish != null)
                ListTile(
                  leading: const Icon(Icons.schedule_outlined),
                  title: const Text('Edit finish time'),
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    onCorrectFinish(correctedFinish!);
                  },
                ),
            ],
          ),
        ),
      );
}

class _DetailMoreActionButton extends StatelessWidget {
  const _DetailMoreActionButton({
    required this.occurrenceCompleted,
    required this.extraActions,
    required this.editFromOverflow,
    required this.finishBeforeTracking,
    required this.finishActionLabel,
    required this.undoDescription,
    required this.deleteLabel,
    required this.onUndo,
    required this.onDelete,
  });

  final bool occurrenceCompleted;
  final List<Widget> extraActions;
  final VoidCallback? editFromOverflow;
  final VoidCallback? finishBeforeTracking;
  final String finishActionLabel;
  final String undoDescription;
  final String deleteLabel;
  final VoidCallback onUndo;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    Future<void> openActions() => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (sheetContext) => SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetContext).height * .8,
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                  child: Text(
                    'More actions',
                    style: Theme.of(sheetContext).textTheme.titleMedium,
                  ),
                ),
                ...extraActions,
                if (finishBeforeTracking != null)
                  ListTile(
                    key: const ValueKey('finish-without-tracking'),
                    leading: const Icon(Icons.check_rounded),
                    title: Text(finishActionLabel),
                    subtitle: const Text(
                      'Mark this scheduled shift finished without a tracked start.',
                    ),
                    onTap: () {
                      Navigator.of(sheetContext).pop();
                      finishBeforeTracking?.call();
                    },
                  ),
                if (editFromOverflow != null)
                  ListTile(
                    leading: const Icon(Icons.edit_outlined),
                    title: const Text('Edit shift'),
                    onTap: () {
                      Navigator.of(sheetContext).pop();
                      editFromOverflow?.call();
                    },
                  ),
                if (occurrenceCompleted)
                  ListTile(
                    leading: const Icon(Icons.undo_rounded),
                    title: const Text('Undo completion'),
                    subtitle: Text(undoDescription),
                    onTap: () {
                      Navigator.of(sheetContext).pop();
                      onUndo();
                    },
                  ),
                ListTile(
                  leading: Icon(
                    Icons.delete_outline_rounded,
                    color: Theme.of(sheetContext).colorScheme.error,
                  ),
                  title: Text(
                    deleteLabel,
                    style: TextStyle(
                      color: Theme.of(sheetContext).colorScheme.error,
                    ),
                  ),
                  subtitle: const Text('Remove this item from your schedule'),
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    onDelete();
                  },
                ),
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: TextButton(
                    onPressed: () => Navigator.of(sheetContext).pop(),
                    child: const Text('Cancel'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    return OutlinedButton.icon(
      key: const ValueKey('schedule-details-more-actions'),
      onPressed: openActions,
      icon: const Icon(Icons.more_horiz_rounded, size: 20),
      label: const Text(
        'More actions',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      style: OutlinedButton.styleFrom(
        minimumSize: const Size.fromHeight(48),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.label, required this.icon});

  final String label;
  final IconData icon;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.secondaryContainer,
      borderRadius: BorderRadius.circular(20),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16),
          const SizedBox(width: 5),
          Flexible(
            child: Text(label, style: Theme.of(context).textTheme.labelMedium),
          ),
        ],
      ),
    ),
  );
}

class _OvertimeSubmissionDraft {
  const _OvertimeSubmissionDraft({
    required this.minutes,
    required this.actualWorkingTimes,
    required this.flightAssignment,
    required this.supervisorName,
    required this.mealAllowanceReceived,
    required this.doubleDay,
    required this.submissionStatus,
    required this.notes,
  });

  final int minutes;
  final String? actualWorkingTimes;
  final String? flightAssignment;
  final String? supervisorName;
  final bool mealAllowanceReceived;
  final bool doubleDay;
  bool get clear => minutes == 0 && !doubleDay && !mealAllowanceReceived;
  final WorkOvertimeSubmissionStatus submissionStatus;
  final String? notes;
}

class _OvertimeDetailLine extends StatelessWidget {
  const _OvertimeDetailLine({required this.label, required this.value});

  final String label;
  final String? value;

  @override
  Widget build(BuildContext context) {
    final text = value?.trim();
    if (text == null || text.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: Theme.of(context).textTheme.labelMedium),
          const SizedBox(height: 2),
          Text(text, style: Theme.of(context).textTheme.bodyMedium),
        ],
      ),
    );
  }
}

class _OvertimeSummaryRow extends StatelessWidget {
  const _OvertimeSummaryRow({
    required this.label,
    required this.value,
    this.emphasized = false,
  });

  final String label;
  final String value;
  final bool emphasized;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final style = emphasized
        ? textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700)
        : textTheme.bodySmall;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(child: Text(label, style: style)),
          const SizedBox(width: 12),
          Text(
            value,
            textAlign: TextAlign.end,
            style: emphasized
                ? textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700)
                : textTheme.bodyMedium,
          ),
        ],
      ),
    );
  }
}

String _callOutEstimateSource(int extraMinutes) => extraMinutes > 0
    ? 'Estimated from roster and logged extra'
    : 'Estimated from roster';

class _OvertimeHoursDialog extends StatefulWidget {
  const _OvertimeHoursDialog({
    required this.shift,
    required this.dateLabel,
    required this.use24Hour,
    required this.current,
    required this.standardDayMinutes,
    required this.overtimeMultiplier,
    required this.dailyScheduledMinutes,
    required this.otherDailyOvertimeMinutes,
    required this.doubleDayMinutes,
    required this.trackedMinutes,
    required this.fromSavedIntervals,
    required this.pendingHours,
  });

  final ScheduleItem shift;
  final String dateLabel;
  final bool use24Hour;
  final WorkOvertimeAdjustment? current;
  final int? standardDayMinutes;
  final double overtimeMultiplier;
  final int dailyScheduledMinutes;
  final int otherDailyOvertimeMinutes;
  final int doubleDayMinutes;
  final int? trackedMinutes;
  final bool fromSavedIntervals;
  final bool pendingHours;

  @override
  State<_OvertimeHoursDialog> createState() => _OvertimeHoursDialogState();
}

class _OvertimeHoursDialogState extends State<_OvertimeHoursDialog> {
  late final _hoursController = TextEditingController(
    text: widget.current == null || widget.current!.minutes == 0
        ? ''
        : '${widget.current!.minutes ~/ 60}',
  );
  late final _minutesController = TextEditingController(
    text: widget.current == null || widget.current!.minutes == 0
        ? ''
        : '${widget.current!.minutes % 60}',
  );
  late bool _doubleDay = widget.current?.doubleDay ?? false;
  late bool _mealAllowanceReceived =
      widget.current?.mealAllowanceReceived ?? false;
  late final _supervisorController = TextEditingController(
    text: widget.current?.supervisorName ?? widget.shift.supervisorName ?? '',
  );
  String? _error;

  @override
  void dispose() {
    _hoursController.dispose();
    _minutesController.dispose();
    _supervisorController.dispose();
    super.dispose();
  }

  int? get _actualExtraMinutes {
    return parseAdditionalDurationMinutes(
      hoursText: _hoursController.text,
      minutesText: _minutesController.text,
    );
  }

  bool get _emptyDuration => [
      _hoursController.text,
      _minutesController.text,
    ].every((text) => RegExp(r'^0*$').hasMatch(text.trim()));

  void _save() {
    final allowZero =
        _doubleDay ||
        _mealAllowanceReceived ||
        widget.current?.doubleDay == true ||
        widget.current?.mealAllowanceReceived == true;
    final minutes = _emptyDuration && allowZero ? 0 : _actualExtraMinutes;
    if (minutes == null) {
      setState(() => _error = 'Enter a duration from 1 minute to 24 hours.');
      return;
    }
    Navigator.pop(
      context,
      _OvertimeSubmissionDraft(
        minutes: minutes,
        // Keep legacy values on edits without exposing employer-specific
        // fields in the current overtime flow.
        actualWorkingTimes: widget.current?.actualWorkingTimes,
        flightAssignment: widget.current?.flightAssignment,
        supervisorName: _supervisorController.text,
        mealAllowanceReceived: _mealAllowanceReceived,
        doubleDay: _doubleDay,
        submissionStatus:
            widget.current?.submissionStatus ??
            WorkOvertimeSubmissionStatus.draft,
        // Notes remain part of the saved record for backward compatibility,
        // but this quick overtime entry flow no longer asks for one. Keep an
        // existing note intact when the user edits only the worked duration.
        notes: widget.current?.notes,
      ),
    );
  }

  void _clear() => Navigator.pop(
    context,
    const _OvertimeSubmissionDraft(
      minutes: 0,
      actualWorkingTimes: null,
      flightAssignment: null,
      supervisorName: null,
      mealAllowanceReceived: false,
      doubleDay: false,
      submissionStatus: WorkOvertimeSubmissionStatus.draft,
      notes: null,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final mediaQuery = MediaQuery.of(context);
    final isCallOut = widget.shift.workCategory == WorkCategory.callOut;
    final compact = mediaQuery.size.height - mediaQuery.viewInsets.bottom < 400;
    final parsedMinutes = _actualExtraMinutes;
    final scheduledMinutes = widget.dailyScheduledMinutes;
    final invalidDuration = parsedMinutes == null && !_emptyDuration;
    final callOut = isCallOut && !invalidDuration
        ? CallOutHours(
            scheduledMinutes: scheduledMinutes,
            loggedExtraMinutes: parsedMinutes ?? 0,
            actualMinutes: widget.trackedMinutes,
            doubleDay: _doubleDay,
          )
        : null;
    final combinedDailyOvertimeMinutes =
        widget.otherDailyOvertimeMinutes + (parsedMinutes ?? 0);
    final preview = parsedMinutes == null
        ? null
        : WorkHoursSummary.fromMinutes(
            scheduledMinutes: scheduledMinutes,
            overtimeMinutes: combinedDailyOvertimeMinutes,
            standardDayMinutes: widget.standardDayMinutes,
          );

    return AlertDialog(
      scrollable: compact,
      insetPadding: compact
          ? const EdgeInsets.all(8)
          : const EdgeInsets.symmetric(horizontal: 40, vertical: 24),
      title: Text(
        isCallOut
            ? 'Log extra call-out time'
            : ((widget.current?.minutes ?? 0) > 0 ? 'Edit overtime' : 'Log overtime'),
      ),
      content: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 400,
          maxHeight: compact ? double.infinity : mediaQuery.size.height * .58,
        ),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isCallOut
                    ? 'Call-out this extra time is for'
                    : 'Shift this overtime is for',
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 6),
              Card(
                margin: EdgeInsets.zero,
                child: ListTile(
                  dense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                  title: Text(widget.shift.title),
                  subtitle: Text(
                    [
                      if (widget.shift.code?.isNotEmpty == true)
                        widget.shift.code!,
                      widget.dateLabel,
                      for (final interval in widget.shift.intervals)
                        formatInterval(
                          interval,
                          use24Hour: widget.use24Hour,
                          relativeToOccurrence: true,
                        ),
                      '${_hoursText(WorkHoursSummary.sumIntervalMinutes(widget.shift.intervals))} rostered',
                    ].join(' · '),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Extra time worked',
                style: Theme.of(context).textTheme.titleSmall
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 4),
              Text(
                widget.fromSavedIntervals
                    ? 'Saved actual intervals already include the time worked. Logging extra does not extend them.'
                    : widget.trackedMinutes != null
                    ? '${_hoursText(widget.trackedMinutes!)} tracked. Extra time is classified separately and is not added to tracked hours.'
                    : widget.pendingHours
                    ? 'Extra time stays pending until you confirm the work.'
                    : 'For double day, leave extra time blank unless you worked longer.',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 10),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: TextField(
                      controller: _hoursController,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: 'Hours',
                        hintText: '0',
                        errorText: _error,
                      ),
                      onChanged: (_) => setState(() => _error = null),
                      onSubmitted: (_) => _save(),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      controller: _minutesController,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Minutes',
                        hintText: '0–59',
                      ),
                      onChanged: (_) => setState(() => _error = null),
                      onSubmitted: (_) => _save(),
                    ),
                  ),
                ],
              ),
              if (preview == null && callOut == null) ...[
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Theme.of(context)
                        .colorScheme
                        .surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Hours breakdown',
                        style: Theme.of(context).textTheme.titleSmall
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        invalidDuration
                            ? 'Use 0–59 minutes and a total of up to 24 hours.'
                            : 'Enter any extra time that is not already in your tracked work time.',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ] else ...[
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Theme.of(context)
                        .colorScheme
                        .surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Hours breakdown',
                        style: Theme.of(context).textTheme.titleSmall
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 8),
                      _OvertimeSummaryRow(
                        label: isCallOut
                            ? 'Scheduled call-out hours'
                            : 'Daily base for this employer',
                        value: _hoursText(scheduledMinutes),
                      ),
                      _OvertimeSummaryRow(
                        label: isCallOut
                            ? 'Extra time logged'
                            : 'Daily extra including this entry',
                        value: _hoursText(combinedDailyOvertimeMinutes),
                      ),
                      if (callOut != null) ...[
                        if (callOut.doubleDayMinutes > 0)
                          _OvertimeSummaryRow(
                            label: 'Double day at 2\u00d7',
                            value: _hoursText(callOut.doubleDayMinutes),
                          ),
                        const Divider(height: 16),
                        if (widget.trackedMinutes == null && !widget.pendingHours)
                          Text(
                            _callOutEstimateSource(parsedMinutes ?? 0),
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        _OvertimeSummaryRow(
                          label: widget.fromSavedIntervals
                              ? 'Recorded total'
                              : widget.trackedMinutes != null
                              ? 'Tracked total'
                              : widget.pendingHours
                              ? 'Estimated total'
                              : 'Total hours',
                          value: _hoursText(callOut.totalMinutes),
                          emphasized: true,
                        ),
                        if (callOut.doubleDayMinutes > 0 && callOut.atCallOutRate > 0)
                          _OvertimeSummaryRow(
                            label: callOutRateLabel(widget.overtimeMultiplier),
                            value: _hoursText(callOut.atCallOutRate),
                          ),
                        if (callOut.doubleDayMinutes == 0)
                          Text('${callOutRateLabel(widget.overtimeMultiplier)} from the first hour. No top-up applies.'),
                      ] else if (preview != null) ...[
                        _OvertimeSummaryRow(
                          label: 'Daily extra credit preview',
                          value: _hoursText(preview.creditedAdditionalMinutes),
                        ),
                        if (widget.standardDayMinutes != null) ...[
                          Text(
                            'Top-up fills the gap to ${_hoursText(widget.standardDayMinutes!)} at your regular rate.',
                          ),
                          _OvertimeSummaryRow(
                            label: 'Standard-rate top-up',
                            value: _hoursText(preview.standardRateTopUpMinutes),
                          ),
                          _OvertimeSummaryRow(
                            label:
                                '${overtimeRateName(widget.overtimeMultiplier)} overtime',
                            value: _hoursText(preview.premiumEligibleMinutes),
                          ),
                          const Divider(height: 16),
                          _OvertimeSummaryRow(
                            label: 'Total hours credited',
                            value: _hoursText(preview.totalCreditedMinutes),
                            emphasized: true,
                          ),
                        ],
                      ],
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 12),
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                childrenPadding: const EdgeInsets.only(bottom: 8),
                initiallyExpanded: false,
                title: const Text('Optional details'),
                subtitle: const Text(
                  'Double day, meal allowance and supervisor',
                ),
                children: [
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Double day'),
                    subtitle: Text(
                      _doubleDay
                          ? '${_hoursText(widget.doubleDayMinutes)} at 2\u00d7 pay. Extra time stays separate.'
                          : 'Double the rate for this shift only.',
                    ),
                    value: _doubleDay,
                    onChanged: (value) => setState(() {
                      _doubleDay = value ?? false;
                      _error = null;
                    }),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _supervisorController,
                    decoration: const InputDecoration(labelText: 'Supervisor'),
                  ),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Meal allowance received'),
                    value: _mealAllowanceReceived,
                    onChanged: (value) => setState(() {
                      _mealAllowanceReceived = value ?? false;
                      _error = null;
                    }),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        if ((widget.current?.minutes ?? 0) > 0 ||
            widget.current?.doubleDay == true ||
            widget.current?.mealAllowanceReceived == true)
          TextButton(
            onPressed: () async {
              final remove = await showDialog<bool>(
                context: context,
                builder: (dialog) => AlertDialog(
                  title: const Text('Remove saved overtime?'),
                  content: const Text(
                    'This removes the extra time and optional details for this occurrence. The schedule and tracked work stay saved.',
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(dialog, false),
                      child: const Text('Cancel'),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.pop(dialog, true),
                      child: const Text('Remove overtime'),
                    ),
                  ],
                ),
              );
              if (remove == true && mounted) _clear();
            },
            child: const Text('Remove'),
          ),
        FilledButton(onPressed: _save, child: const Text('Save overtime')),
      ],
    );
  }
}

String _hoursText(int minutes) {
  final hours = minutes ~/ 60;
  final remainingMinutes = minutes % 60;
  if (remainingMinutes == 0) return '${hours}h';
  if (hours == 0) return '${remainingMinutes}m';
  return '${hours}h ${remainingMinutes}m';
}
