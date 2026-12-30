import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/data/schedule_repository.dart';
import 'package:shift_study/data/work_overtime_repository.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/domain/work_overtime.dart';

void main() {
  late ScheduleDatabase database;
  late ScheduleRepository scheduleRepository;
  late WorkOvertimeRepository overtimeRepository;

  setUp(() {
    database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    scheduleRepository = ScheduleRepository(database);
    overtimeRepository = WorkOvertimeRepository(database);
  });

  tearDown(() async => database.close());

  test('Double day replaces manual placeholder hours only on explicit edit', () async {
    const date = CivilDate(2026, 12, 26);
    final shift = ScheduleItem(
      id: 'synthetic-holiday',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.callOut,
      title: 'Synthetic call-out',
      startDate: date,
      intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 780)],
    );
    await scheduleRepository.save(shift);
    Future<WorkOvertimeAdjustment?> read() =>
        overtimeRepository.getForOccurrence(shift.id, date);
    await overtimeRepository.saveSubmissionForOccurrence(
      shift, date, minutes: 240, mealAllowanceReceived: true,
      submissionStatus: WorkOvertimeSubmissionStatus.draft,
    );
    await overtimeRepository.completeOccurrence(shift, date);
    final previous = (await read())!;
    expect(previous.doubleDay, isFalse);
    expect(previous.minutes, 240);
    await overtimeRepository.saveSubmissionForOccurrence(
      shift, date, minutes: 0, doubleDay: true,
      submissionStatus: previous.submissionStatus,
    );
    final edited = (await read())!;
    expect(edited.completedAt, previous.completedAt);
    expect(edited.isCompleted, isTrue);
    expect(edited.minutes, 0);
    expect(edited.mealAllowanceReceived, isTrue);
    expect(edited.doubleDay, isTrue);
    await overtimeRepository.undoOccurrenceCompletion(shift, date);
    final undone = (await read())!;
    expect(undone.isCompleted, isFalse);
    expect(undone.doubleDay, isTrue);
    expect(undone.mealAllowanceReceived, isTrue);
    await overtimeRepository.completeOccurrence(shift, date, overtimeMinutes: 35);
    final completed = (await read())!;
    expect(completed.minutes, 35);
    expect(completed.doubleDay, isTrue);
    expect(completed.mealAllowanceReceived, isTrue);
  });

  test(
    'call-out extra time survives completion and backup restoration',
    () async {
      final callOut = ScheduleItem(
        id: 'synthetic-call-out-extra',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.callOut,
        title: 'Synthetic call-out',
        startDate: CivilDate(2026, 12, 15),
        intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 780)],
      );
      await scheduleRepository.save(callOut);
      await overtimeRepository.saveSubmissionForOccurrence(
        callOut,
        callOut.startDate,
        minutes: 60,
        submissionStatus: WorkOvertimeSubmissionStatus.draft,
      );
      await overtimeRepository.completeOccurrence(callOut, callOut.startDate);
      final saved = await overtimeRepository.getForOccurrence(
        callOut.id,
        callOut.startDate,
      );
      expect(saved?.minutes, 60);
      expect(saved?.isCompleted, isTrue);
      await overtimeRepository.restoreItems([saved!], replaceExisting: true);
      expect(
        (await overtimeRepository.getForOccurrence(
          callOut.id,
          callOut.startDate,
        ))?.minutes,
        60,
      );
    },
  );

  test('stores one overtime total for a specific shift occurrence', () async {
    final shift = ScheduleItem(
      id: 'shift-overtime-test',
      kind: ScheduleKind.work,
      title: 'Synthetic shift',
      startDate: CivilDate(2026, 11, 22),
      intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 900)],
      recurrence: WeeklyRecurrence(
        weekdays: {DateTime.sunday},
        until: CivilDate(2026, 12, 6),
      ),
    );
    await scheduleRepository.save(shift);

    await overtimeRepository.setForOccurrence(
      shift,
      CivilDate(2026, 11, 29),
      90,
    );

    expect(
      await overtimeRepository.getForOccurrence(
        shift.id,
        CivilDate(2026, 11, 29),
      ),
      WorkOvertimeAdjustment(
        shiftItemId: shift.id,
        occurrenceDate: CivilDate(2026, 11, 29),
        minutes: 90,
      ),
    );
    expect(
      await overtimeRepository.getForOccurrence(
        shift.id,
        CivilDate(2026, 12, 6),
      ),
      isNull,
    );
  });

  test(
    'saves overtime submission details on the same shift occurrence',
    () async {
      final shift = ScheduleItem(
        id: 'shift-overtime-submission-test',
        kind: ScheduleKind.work,
        title: 'Synthetic shift',
        startDate: CivilDate(2026, 11, 25),
        intervals: [EventInterval.sameDay(startMinute: 720, endMinute: 1200)],
      );
      await scheduleRepository.save(shift);

      await overtimeRepository.saveSubmissionForOccurrence(
        shift,
        shift.startDate,
        minutes: 80,
        actualWorkingTimes: '12:00–20:20',
        flightAssignment: 'Synthetic airline · AB123',
        supervisorName: 'Synthetic supervisor',
        submissionStatus: WorkOvertimeSubmissionStatus.submitted,
        notes: 'Synthetic note',
      );
      await overtimeRepository.saveSubmissionForOccurrence(
        shift,
        shift.startDate,
        minutes: 100,
        actualWorkingTimes: '12:00–21:00',
        flightAssignment: 'Synthetic airline · AB123',
        supervisorName: 'Synthetic supervisor',
        submissionStatus: WorkOvertimeSubmissionStatus.submitted,
        notes: 'Corrected synthetic note',
      );

      expect(
        await overtimeRepository.getForOccurrence(shift.id, shift.startDate),
        WorkOvertimeAdjustment(
          shiftItemId: shift.id,
          occurrenceDate: shift.startDate,
          minutes: 100,
          actualWorkingTimes: '12:00–21:00',
          flightAssignment: 'Synthetic airline · AB123',
          supervisorName: 'Synthetic supervisor',
          submissionStatus: WorkOvertimeSubmissionStatus.submitted,
          notes: 'Corrected synthetic note',
        ),
      );
      expect(await overtimeRepository.getAll(), hasLength(1));
      expect(await scheduleRepository.getItems(), hasLength(1));
    },
  );

  test('completes only the selected recurring shift occurrence', () async {
    final shift = ScheduleItem(
      id: 'shift-overtime-occurrence-completion-test',
      kind: ScheduleKind.work,
      title: 'Synthetic recurring shift',
      startDate: CivilDate(2026, 11, 22),
      intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 900)],
      recurrence: WeeklyRecurrence(
        weekdays: {DateTime.sunday},
        until: CivilDate(2026, 12, 6),
      ),
    );
    await scheduleRepository.save(shift);

    await overtimeRepository.completeOccurrence(
      shift,
      CivilDate(2026, 11, 29),
      overtimeMinutes: 0,
    );

    final savedSeries = (await scheduleRepository.getItems()).single;
    expect(savedSeries.isCompleted, isFalse);
    final completedOccurrence = await overtimeRepository.getForOccurrence(
      shift.id,
      CivilDate(2026, 11, 29),
    );
    expect(completedOccurrence?.minutes, 0);
    expect(completedOccurrence?.isCompleted, isTrue);
    expect(completedOccurrence?.completedAt, isNotNull);
    expect(completedOccurrence?.completedAt?.isUtc, isTrue);
    expect(
      await overtimeRepository.getForOccurrence(
        shift.id,
        CivilDate(2026, 12, 6),
      ),
      isNull,
    );
  });

  test(
    'finishing a shift twice preserves its original completion time',
    () async {
      final shift = ScheduleItem(
        id: 'shift-completion-timestamp-test',
        kind: ScheduleKind.work,
        title: 'Synthetic shift',
        startDate: CivilDate(2026, 11, 25),
        intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 1020)],
      );
      await scheduleRepository.save(shift);

      await overtimeRepository.completeOccurrence(shift, shift.startDate);
      final originalTime = (await overtimeRepository.getForOccurrence(
        shift.id,
        shift.startDate,
      ))!.completedAt;
      await Future<void>.delayed(const Duration(milliseconds: 5));
      await overtimeRepository.completeOccurrence(shift, shift.startDate);

      expect(
        (await overtimeRepository.getForOccurrence(
          shift.id,
          shift.startDate,
        ))!.completedAt,
        originalTime,
      );
    },
  );

  test(
    'corrects a completed shift finish timestamp without losing overtime',
    () async {
      final shift = ScheduleItem(
        id: 'shift-completion-correction-test',
        kind: ScheduleKind.work,
        title: 'Synthetic shift',
        startDate: CivilDate(2026, 11, 25),
        intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 1020)],
      );
      await scheduleRepository.save(shift);
      await overtimeRepository.completeOccurrence(
        shift,
        shift.startDate,
        overtimeMinutes: 45,
      );
      final correctedAt = DateTime.utc(2026, 11, 25, 21, 15);

      await overtimeRepository.correctCompletionTime(
        shift,
        shift.startDate,
        correctedAt,
      );

      final saved = await overtimeRepository.getForOccurrence(
        shift.id,
        shift.startDate,
      );
      expect(saved?.completedAt, correctedAt);
      expect(saved?.minutes, 45);
      expect(saved?.isCompleted, isTrue);

      final corrections = await overtimeRepository
          .getFinishTimeCorrectionsForOccurrence(shift.id, shift.startDate);
      expect(corrections, hasLength(1));
      expect(corrections.single.previousCompletedAt, isNot(correctedAt));
      expect(corrections.single.correctedCompletedAt, correctedAt);
      expect(corrections.single.correctedAt.isUtc, isTrue);

      await overtimeRepository.correctCompletionTime(
        shift,
        shift.startDate,
        correctedAt,
      );
      expect(
        await overtimeRepository.getFinishTimeCorrectionsForOccurrence(
          shift.id,
          shift.startDate,
        ),
        hasLength(1),
      );
    },
  );

  test(
    'call-out completion timestamp can be corrected without overtime',
    () async {
      final callOut = ScheduleItem(
        id: 'synthetic-call-out-finish-correction',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.callOut,
        title: 'Synthetic call-out',
        startDate: CivilDate(2026, 11, 25),
        intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 1020)],
      );
      await scheduleRepository.save(callOut);

      await overtimeRepository.completeOccurrence(callOut, callOut.startDate);
      final initial = await overtimeRepository.getForOccurrence(
        callOut.id,
        callOut.startDate,
      );
      expect(initial?.isCompleted, isTrue);
      expect(initial?.minutes, 0);
      expect(initial?.completedAt, isNotNull);

      final correctedAt = DateTime.utc(2026, 11, 25, 21, 15);
      await overtimeRepository.correctCompletionTime(
        callOut,
        callOut.startDate,
        correctedAt,
      );

      final corrected = await overtimeRepository.getForOccurrence(
        callOut.id,
        callOut.startDate,
      );
      expect(corrected?.completedAt, correctedAt);
      expect(corrected?.minutes, 0);
      expect(corrected?.isCompleted, isTrue);
      expect(
        await overtimeRepository.getFinishTimeCorrectionsForOccurrence(
          callOut.id,
          callOut.startDate,
        ),
        hasLength(1),
      );
      final corrections = await overtimeRepository
          .getFinishTimeCorrectionsForOccurrence(callOut.id, callOut.startDate);
      await overtimeRepository.replaceFinishTimeCorrections(corrections);
      expect(
        await overtimeRepository.getFinishTimeCorrectionsForOccurrence(
          callOut.id,
          callOut.startDate,
        ),
        corrections,
      );
    },
  );

  test(
    'untracked marker corrections respect the roster zone and stale edits',
    () async {
      const date = CivilDate(2034, 2, 3);
      final shift = ScheduleItem(
        id: 'review-marker',
        kind: ScheduleKind.work,
        title: 'Workshop',
        startDate: date,
        timeZoneId: 'America/New_York',
        intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 720)],
      );
      await scheduleRepository.save(shift);
      final original = DateTime.utc(2034, 2, 3, 17);
      final early = DateTime.utc(2034, 2, 3, 13, 59);
      await database.transaction(
        () => overtimeRepository.completeOccurrenceInTransaction(
          shift,
          date,
          overtimeMinutes: 35,
          completedAt: original,
        ),
      );
      await expectLater(
        overtimeRepository.correctCompletionTime(shift, date, early),
        throwsFormatException,
      );
      expect(await overtimeRepository.getFinishTimeCorrections(), isEmpty);
      final revised = DateTime.utc(2034, 2, 3, 17, 10);
      await overtimeRepository.correctCompletionTime(
        shift,
        date,
        revised,
        expectedCompletedAt: original,
      );
      await expectLater(
        overtimeRepository.correctCompletionTime(
          shift,
          date,
          original,
          expectedCompletedAt: original,
        ),
        throwsFormatException,
      );
      final saved = await overtimeRepository.getForOccurrence(shift.id, date);
      expect(saved?.minutes, 35);
      expect(saved?.completedAt, revised);
      final audit = await overtimeRepository.getFinishTimeCorrections();
      expect(audit.single.previousCompletedAt, original);
      expect(audit.single.correctedCompletedAt, revised);
    },
  );

  test('cannot correct a finish timestamp before shift completion', () async {
    final shift = ScheduleItem(
      id: 'shift-uncompleted-correction-test',
      kind: ScheduleKind.work,
      title: 'Synthetic shift',
      startDate: CivilDate(2026, 11, 25),
      intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 1020)],
    );
    await scheduleRepository.save(shift);

    await expectLater(
      overtimeRepository.correctCompletionTime(
        shift,
        shift.startDate,
        DateTime.utc(2026, 11, 25, 16),
      ),
      throwsFormatException,
    );
    expect(
      await overtimeRepository.getForOccurrence(shift.id, shift.startDate),
      isNull,
    );
  });

  test(
    'clearing overtime on a completed occurrence keeps its completion',
    () async {
      final shift = ScheduleItem(
        id: 'shift-overtime-clear-completion-test',
        kind: ScheduleKind.work,
        title: 'Synthetic recurring shift',
        startDate: CivilDate(2026, 11, 22),
        intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 900)],
        recurrence: WeeklyRecurrence(
          weekdays: {DateTime.sunday},
          until: CivilDate(2026, 12, 6),
        ),
      );
      await scheduleRepository.save(shift);
      await overtimeRepository.completeOccurrence(
        shift,
        CivilDate(2026, 11, 29),
        overtimeMinutes: 90,
      );

      await overtimeRepository.clearForOccurrence(
        shift.id,
        CivilDate(2026, 11, 29),
      );

      final record = await overtimeRepository.getForOccurrence(
        shift.id,
        CivilDate(2026, 11, 29),
      );
      expect(record?.minutes, 0);
      expect(record?.isCompleted, isTrue);
    },
  );

  test(
    'rejects dates that are not occurrences of the selected shift',
    () async {
      final shift = ScheduleItem(
        id: 'shift-overtime-date-test',
        kind: ScheduleKind.work,
        title: 'Synthetic shift',
        startDate: CivilDate(2026, 11, 22),
        intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 900)],
      );
      await scheduleRepository.save(shift);

      await expectLater(
        overtimeRepository.setForOccurrence(shift, CivilDate(2026, 11, 23), 60),
        throwsA(isA<FormatException>()),
      );
    },
  );

  test('deleting a shift cascades its overtime record', () async {
    final shift = ScheduleItem(
      id: 'shift-overtime-cascade-test',
      kind: ScheduleKind.work,
      title: 'Synthetic shift',
      startDate: CivilDate(2026, 11, 22),
      intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 900)],
    );
    await scheduleRepository.save(shift);
    await overtimeRepository.setForOccurrence(shift, shift.startDate, 60);

    await scheduleRepository.delete(shift.id);

    expect(await overtimeRepository.getAll(), isEmpty);
  });

  test(
    'restore merges without overwriting and replace installs the backup',
    () async {
      final shift = ScheduleItem(
        id: 'shift-overtime-restore-test',
        kind: ScheduleKind.work,
        title: 'Synthetic shift',
        startDate: CivilDate(2026, 11, 22),
        intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 900)],
      );
      await scheduleRepository.save(shift);
      final backupEntry = WorkOvertimeAdjustment(
        shiftItemId: shift.id,
        occurrenceDate: shift.startDate,
        minutes: 90,
      );
      await overtimeRepository.setForOccurrence(shift, shift.startDate, 30);

      await overtimeRepository.restoreItems([
        backupEntry,
      ], replaceExisting: false);
      expect((await overtimeRepository.getAll()).single.minutes, 30);

      await overtimeRepository.restoreItems([
        backupEntry,
      ], replaceExisting: true);
      expect((await overtimeRepository.getAll()).single.minutes, 90);
    },
  );
}
