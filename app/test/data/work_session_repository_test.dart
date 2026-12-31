import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/data/schedule_repository.dart';
import 'package:shift_study/data/work_overtime_repository.dart';
import 'package:shift_study/data/work_session_repository.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/domain/work_session.dart';
import 'package:shift_study/domain/work_session_projection.dart';

void main() {
  group('scheduled work start safeguards', () {
    const date = CivilDate(2032, 5, 3);
    DateTime at(int hour) => DateTime.utc(2032, 5, 3, hour);
    late ScheduleDatabase db;
    late ScheduleRepository schedule;
    late WorkSessionRepository sessions;
    ScheduleItem split({WorkCategory kind = WorkCategory.shift}) =>
        ScheduleItem(
          id: 'synthetic-split',
          title: 'Example split shift',
          kind: ScheduleKind.work,
          workCategory: kind,
          startDate: date,
          employerName: '  ',
          supervisorName: '',
          code: ' ',
          timeZoneId: 'UTC',
          intervals: [
            EventInterval.sameDay(startMinute: 420, endMinute: 600),
            EventInterval.sameDay(startMinute: 780, endMinute: 960),
          ],
        );
    setUp(() {
      db = ScheduleDatabase.forTesting(NativeDatabase.memory());
      schedule = ScheduleRepository(db);
      sessions = WorkSessionRepository(db);
    });
    tearDown(() => db.close());
    Future<WorkSession> continuous(ScheduleItem item) =>
        sessions.startScheduled(
          item,
          date,
          startedAt: at(7),
          continuousThrough: at(14),
        );

    test(
      'factory reset clears linked and standalone tracking only on commit',
      () async {
        final shift = split();
        await schedule.save(shift);
        final separate = await sessions.startUnscheduled(
          title: 'Earlier work',
          category: WorkCategory.shift,
          occurrenceDate: date,
          startedAt: at(6),
        );
        await sessions.finish(separate.id, finishedAt: at(7));
        final linked = await sessions.startScheduled(
          shift,
          date,
          startedAt: at(7),
        );
        final before = await sessions.getAll();
        expect(before, hasLength(2));
        await db.customStatement('''
        CREATE TEMP TRIGGER block_reset BEFORE DELETE ON schedule_rows
        BEGIN SELECT RAISE(ABORT, 'synthetic reset interruption'); END
      ''');
        await expectLater(
          db.resetLocalData(),
          throwsA(
            predicate(
              (e) => e.toString().contains('synthetic reset interruption'),
            ),
          ),
        );
        expect(await sessions.getAll(), unorderedEquals(before));
        expect(await sessions.getById(linked.id), linked);
        expect((await schedule.getItems()).single.id, shift.id);

        await db.customStatement('DROP TRIGGER block_reset');
        await db.resetLocalData();
        expect(await schedule.getItems(), isEmpty);
        expect(await sessions.getAll(), isEmpty);
      },
    );

    for (final kind in [WorkCategory.shift, WorkCategory.callOut]) {
      test(
        'blank optional fields on ${kind.name} remain on the roster only',
        () async {
          final item = split(kind: kind);
          await schedule.save(item);
          final started = await sessions.startScheduled(
            item,
            date,
            startedAt: at(7),
          );
          expect([
            started.employerName,
            started.code,
            started.supervisorName,
          ], everyElement(isNull));
          expect(started.timeZoneId, 'UTC');
          expect(await sessions.getById(started.id), started);
          final saved = (await schedule.getItems()).single;
          expect(saved.employerName, item.employerName);
          expect(saved.code, item.code);
          expect(saved.supervisorName, item.supervisorName);
        },
      );
    }

    test('continuous work includes the gap only on explicit start and preserves the split', () async {
      final item = split();
      await schedule.save(item);
      final earlier = await sessions.startUnscheduled(
        title: 'Earlier work',
        category: WorkCategory.shift,
        occurrenceDate: date,
        startedAt: at(6),
      );
      await sessions.finish(earlier.id, finishedAt: at(7));
      final result = await continuous(item);
      expect(result.workedDurationAt(at(14)), const Duration(hours: 7));
      expect(result.intervals, hasLength(1));
      expect((await schedule.getItems()).single.intervals, item.intervals);
      await expectLater(continuous(item), throwsFormatException);
      expect(await sessions.getForOccurrence(item.id, date), result);
    });

    test('a delay past the last split continues to the real finish', () async {
      final item = split();
      await schedule.save(item);
      final session = await continuous(item);
      final delayed = at(16).add(const Duration(minutes: 37));
      final running = await sessions.getById(session.id);
      expect(running!.isActive, isTrue);
      expect(running.workedDurationAt(delayed).inMinutes, 577);
      final done = await sessions.finishScheduledOccurrence(
        item,
        date,
        finishedAt: delayed,
      );
      expect(done.workedDurationAt(at(18)).inMinutes, 577);
      expect(done.completedAt, delayed);
      expect(done.intervals, hasLength(1));
      expect((await schedule.getItems()).single.intervals, item.intervals);
      expect(
        WorkOccurrenceHoursProjection.actualMinutesForOccurrence(
          item: item,
          occurrenceDate: date,
          sessions: [done],
          now: at(18),
        ),
        577,
      );
    });

    for (final paused in [true, false]) {
      test(
        'rejects overlapping ${paused ? "paused" : "completed"} work inside the gap',
        () async {
          final item = split();
          await schedule.save(item);
          final other = await sessions.startUnscheduled(
            title: 'Other work',
            category: WorkCategory.callOut,
            occurrenceDate: date,
            startedAt: at(11),
          );
          final prior = paused
              ? await sessions.pause(other.id, pausedAt: at(12))
              : await sessions.finish(other.id, finishedAt: at(12));
          await expectLater(continuous(item), throwsFormatException);
          expect(await sessions.getAll(), [prior]);
        },
      );
    }

    test('rejects stale, completed or removed occurrences without writing a session', () async {
      final item = split();
      await schedule.save(item.copyWith(title: 'Changed while open'));
      await expectLater(continuous(item), throwsFormatException);
      final completed = item.copyWith(isCompleted: true);
      await schedule.save(completed);
      await expectLater(continuous(completed), throwsFormatException);
      await schedule.delete(item.id);
      await expectLater(continuous(item), throwsFormatException);
      expect(await sessions.getAll(), isEmpty);
    });

    test(
      'per-date completion on a recurring split prevents continuous start',
      () async {
        final item = ScheduleItem(
          id: 'weekly',
          title: 'Weekly split',
          kind: ScheduleKind.work,
          startDate: date,
          timeZoneId: 'UTC',
          intervals: split().intervals,
          recurrence: WeeklyRecurrence(weekdays: {date.weekday}, until: null),
        );
        await schedule.save(item);
        await WorkOvertimeRepository(db).completeOccurrence(item, date);
        expect((await schedule.getItems()).single.isCompleted, isFalse);
        await expectLater(continuous(item), throwsFormatException);
        expect(await sessions.getAll(), isEmpty);
      },
    );

    test(
      'requires the first rostered start and a valid UTC instant in the shift',
      () async {
        final item = split();
        await schedule.save(item);
        for (final (start, through) in [
          (at(6), at(14)),
          (at(13), at(14)),
          (at(7), at(7)),
          (at(7), at(17)),
          (at(7), at(14).toLocal()),
        ]) {
          await expectLater(
            sessions.startScheduled(
              item,
              date,
              startedAt: start,
              continuousThrough: through,
            ),
            throwsFormatException,
          );
        }
        expect(await sessions.getAll(), isEmpty);
      },
    );
  });

  test(
    'undo start preserves roster and overtime and rejects stale sessions',
    () async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      final schedule = ScheduleRepository(database);
      final sessions = WorkSessionRepository(database);
      final overtime = WorkOvertimeRepository(database);
      const date = CivilDate(2026, 12, 15);
      final shift = ScheduleItem(
        id: 'undo-start-shift',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.shift,
        title: 'Synthetic call-out',
        startDate: date,
        intervals: [EventInterval.sameDay(startMinute: 840, endMinute: 1080)],
      );
      await schedule.save(shift);
      await overtime.setForOccurrence(shift, date, 30);
      final originalOvertime = await overtime.getForOccurrence(shift.id, date);
      final start = DateTime.utc(2026, 12, 15, 11);
      final first = await sessions.startScheduled(
        shift,
        date,
        startedAt: start,
      );
      await expectLater(
        sessions.undoScheduledStart(shift, date, expectedSessionId: 'stale'),
        throwsFormatException,
      );
      expect(await sessions.getById(first.id), first);
      await sessions.undoScheduledStart(
        shift,
        date,
        expectedSessionId: first.id,
      );
      expect(await sessions.getForOccurrence(shift.id, date), isNull);
      expect((await schedule.getItems()).single.intervals, shift.intervals);
      expect(await overtime.getForOccurrence(shift.id, date), originalOvertime);
      final second = await sessions.startScheduled(
        shift,
        date,
        startedAt: start,
      );
      await expectLater(
        sessions.undoScheduledStart(shift, date, expectedSessionId: first.id),
        throwsFormatException,
      );
      expect(await sessions.getById(second.id), second);
      await sessions.pause(
        second.id,
        pausedAt: start.add(const Duration(minutes: 1)),
      );
      await expectLater(
        sessions.undoScheduledStart(shift, date, expectedSessionId: second.id),
        throwsFormatException,
      );
      final resumed = await sessions.resume(
        second.id,
        resumedAt: start.add(const Duration(minutes: 2)),
      );
      // A confirmation opened before pause/resume still has the same ID.
      // Reject it after reopening the session, even if the UI is stale.
      final reopened = WorkSessionRepository(database);
      expect(resumed.canUndoScheduledStart, isFalse);
      await expectLater(
        reopened.undoScheduledStart(shift, date, expectedSessionId: second.id),
        throwsFormatException,
      );
      expect(await reopened.getById(second.id), resumed);
      expect(await overtime.getForOccurrence(shift.id, date), originalOvertime);
      await sessions.finishScheduledOccurrence(
        shift,
        date,
        finishedAt: start.add(const Duration(hours: 2)),
      );
      final completed = await sessions.getById(second.id);
      expect(
        completed!.workedDurationAt(start.add(const Duration(hours: 2))),
        const Duration(minutes: 119),
      );
      final completion = await overtime.getForOccurrence(shift.id, date);
      await expectLater(
        sessions.undoScheduledStart(shift, date, expectedSessionId: second.id),
        throwsFormatException,
      );
      expect(await sessions.getById(second.id), completed);
      expect(await overtime.getForOccurrence(shift.id, date), completion);
    },
  );

  test(
    'active early-started shift survives database restart and late finish',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'shift-study-active-session-',
      );
      addTearDown(() async {
        if (await directory.exists()) await directory.delete(recursive: true);
      });
      final file = File(
        '${directory.path}${Platform.pathSeparator}schedule.sqlite',
      );
      const date = CivilDate(2026, 12, 12);
      final shift = ScheduleItem(
        id: 'synthetic-active-restart-shift',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.shift,
        title: 'Synthetic restart shift',
        startDate: date,
        timeZoneId: 'America/Barbados',
        intervals: [EventInterval.sameDay(startMinute: 480, endMinute: 960)],
      );
      final scheduledStart = DateTime.utc(2026, 12, 12, 11, 30);
      final actualFinish = DateTime.utc(2026, 12, 12, 22, 30);
      final firstDatabase = ScheduleDatabase.forTesting(NativeDatabase(file));
      try {
        final schedule = ScheduleRepository(firstDatabase);
        final overtime = WorkOvertimeRepository(firstDatabase);
        await schedule.save(shift);
        await overtime.setForOccurrence(shift, date, 3 * 60);
        final started = await WorkSessionRepository(firstDatabase)
            .startScheduled(shift, date, startedAt: scheduledStart);
        expect(started.isActive, isTrue);
      } finally {
        await firstDatabase.close();
      }

      final reopenedDatabase = ScheduleDatabase.forTesting(
        NativeDatabase(file),
      );
      try {
        final schedule = ScheduleRepository(reopenedDatabase);
        final sessions = WorkSessionRepository(reopenedDatabase);
        final overtime = WorkOvertimeRepository(reopenedDatabase);
        final active = await sessions.getForOccurrence(shift.id, date);
        expect(active?.isActive, isTrue);
        expect(active?.startedAt, scheduledStart);

        final repeatedStart = await sessions.startScheduled(
          shift,
          date,
          startedAt: scheduledStart.add(const Duration(minutes: 5)),
        );
        expect(repeatedStart.id, active?.id);
        expect(repeatedStart.startedAt, scheduledStart);
        expect(await sessions.getAll(), hasLength(1));

        final completed = await sessions.finishScheduledOccurrence(
          shift,
          date,
          finishedAt: actualFinish,
        );
        final persistedShift = (await schedule.getItems()).single;
        final persistedOvertime = await overtime.getForOccurrence(
          shift.id,
          date,
        );
        expect(completed.isCompleted, isTrue);
        expect(
          completed.workedDurationAt(actualFinish),
          const Duration(hours: 11),
        );
        expect(persistedShift.intervals, shift.intervals);
        expect(persistedOvertime?.minutes, 3 * 60);
        expect(persistedOvertime?.isCompleted, isTrue);
        expect(await sessions.getAll(), hasLength(1));
        final projection = WorkOccurrenceHoursProjection.calculate(
          item: persistedShift,
          occurrenceDate: date,
          sessions: [completed],
          scheduledMinutes: 8 * 60,
          explicitOvertimeMinutes: persistedOvertime!.minutes,
          now: actualFinish,
          standardDayMinutes: 8 * 60,
        );
        expect(projection.actualMinutes, 11 * 60);
        expect(
          projection.overtimeSummary.totalMinutes,
          11 * 60,
          reason: 'Actual evidence and the separately logged overtime must not be added together.',
        );
      } finally {
        await reopenedDatabase.close();
      }
    },
  );

  test(
    'early finish records actual time separately from roster and overtime',
    () async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      final schedule = ScheduleRepository(database);
      final sessions = WorkSessionRepository(database);
      final overtime = WorkOvertimeRepository(database);
      const date = CivilDate(2026, 12, 12);
      final shift = ScheduleItem(
        id: 'synthetic-early-finish-shift',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.shift,
        title: 'Synthetic scheduled shift',
        startDate: date,
        intervals: [EventInterval.sameDay(startMinute: 480, endMinute: 960)],
      );
      await schedule.save(shift);
      await overtime.setForOccurrence(shift, date, 45);

      final startedAt = DateTime.utc(2026, 12, 12, 9);
      final finishedAt = DateTime.utc(2026, 12, 12, 15, 15);
      final started = await sessions.startScheduled(
        shift,
        date,
        startedAt: startedAt,
      );
      final completed = await sessions.finishScheduledOccurrence(
        shift,
        date,
        finishedAt: finishedAt,
      );

      final savedShift = (await schedule.getItems()).single;
      final savedOvertime = await overtime.getForOccurrence(shift.id, date);
      final projection = WorkOccurrenceHoursProjection.calculate(
        item: savedShift,
        occurrenceDate: date,
        sessions: [completed],
        scheduledMinutes: 8 * 60,
        explicitOvertimeMinutes: savedOvertime!.minutes,
        now: finishedAt,
      );

      expect(completed.id, started.id);
      expect(
        completed.workedDurationAt(finishedAt),
        const Duration(hours: 6, minutes: 15),
      );
      expect(savedShift.intervals, shift.intervals);
      expect(savedOvertime.minutes, 45);
      expect(savedOvertime.isCompleted, isTrue);
      expect(projection.scheduledMinutes, 8 * 60);
      expect(projection.actualMinutes, 6 * 60 + 15);
      expect(projection.explicitOvertimeMinutes, 45);
      expect(projection.overtimeSummary.overtimeMinutes, 45);
      expect(projection.overtimeSummary.totalMinutes, 8 * 60 + 45);
    },
  );

  test('repeating scheduled finish preserves actual time and does not double overtime', () async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final schedule = ScheduleRepository(database);
    final sessions = WorkSessionRepository(database);
    final overtime = WorkOvertimeRepository(database);
    const date = CivilDate(2026, 12, 12);
    final shift = ScheduleItem(
      id: 'synthetic-repeat-finish-shift',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.shift,
      title: 'Synthetic repeat finish',
      startDate: date,
      intervals: [EventInterval.sameDay(startMinute: 480, endMinute: 960)],
    );
    await schedule.save(shift);
    await overtime.setForOccurrence(shift, date, 45);

    final startedAt = DateTime.utc(2026, 12, 12, 7, 30);
    final originalFinish = DateTime.utc(2026, 12, 12, 17, 30);
    final repeatedFinish = DateTime.utc(2026, 12, 12, 20);
    final started = await sessions.startScheduled(
      shift,
      date,
      startedAt: startedAt,
    );
    final firstCompletion = await sessions.finishScheduledOccurrence(
      shift,
      date,
      finishedAt: originalFinish,
    );
    final overtimeAfterFirstFinish = await overtime.getForOccurrence(
      shift.id,
      date,
    );

    final repeatedCompletion = await sessions.finishScheduledOccurrence(
      shift,
      date,
      finishedAt: repeatedFinish,
    );
    final persistedSession = await sessions.getForOccurrence(shift.id, date);
    final persistedShift = (await schedule.getItems()).single;
    final persistedOvertime = await overtime.getForOccurrence(shift.id, date);
    final projection = WorkOccurrenceHoursProjection.calculate(
      item: persistedShift,
      occurrenceDate: date,
      sessions: [repeatedCompletion],
      scheduledMinutes: 8 * 60,
      explicitOvertimeMinutes: persistedOvertime!.minutes,
      now: repeatedFinish,
    );

    expect(firstCompletion.id, started.id);
    expect(repeatedCompletion, firstCompletion);
    expect(persistedSession, firstCompletion);
    expect(persistedSession!.completedAt, originalFinish);
    expect(persistedSession.intervals.single.startedAt, startedAt);
    expect(persistedSession.intervals.single.endedAt, originalFinish);
    expect(persistedShift.intervals, shift.intervals);
    expect(persistedOvertime.minutes, 45);
    expect(persistedOvertime.isCompleted, isTrue);
    expect(
      persistedOvertime.completedAt,
      overtimeAfterFirstFinish!.completedAt,
    );
    expect(projection.actualMinutes, 10 * 60);
    expect(projection.explicitOvertimeMinutes, 45);
    expect(projection.overtimeSummary.totalMinutes, 8 * 60 + 45);
  });

  test('correcting an overstated finish shortens actual work without changing roster or logged overtime', () async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final schedule = ScheduleRepository(database);
    final sessions = WorkSessionRepository(database);
    final overtime = WorkOvertimeRepository(database);
    const date = CivilDate(2026, 12, 12);
    final shift = ScheduleItem(
      id: 'synthetic-earlier-finish-shift',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.shift,
      title: 'Synthetic corrected shift',
      startDate: date,
      intervals: [EventInterval.sameDay(startMinute: 480, endMinute: 960)],
    );
    await schedule.save(shift);
    await overtime.setForOccurrence(shift, date, 60);
    final started = await sessions.startScheduled(
      shift,
      date,
      startedAt: DateTime.utc(2026, 12, 12, 9),
    );
    await sessions.finishScheduledOccurrence(
      shift,
      date,
      finishedAt: DateTime.utc(2026, 12, 12, 20),
    );

    final correctedFinish = DateTime.utc(2026, 12, 12, 17);
    await sessions.correctScheduledFinish(
      shift,
      date,
      correctedFinish: correctedFinish,
    );
    final corrected = (await sessions.getById(started.id))!;
    final savedOvertime = (await overtime.getForOccurrence(shift.id, date))!;
    final savedShift = (await schedule.getItems()).single;
    final projection = WorkOccurrenceHoursProjection.calculate(
      item: savedShift,
      occurrenceDate: date,
      sessions: [corrected],
      scheduledMinutes: 8 * 60,
      explicitOvertimeMinutes: savedOvertime.minutes,
      now: correctedFinish,
    );

    expect(corrected.completedAt, correctedFinish);
    expect(corrected.intervals.single.endedAt, correctedFinish);
    expect(projection.actualMinutes, 8 * 60);
    expect(savedShift.intervals, shift.intervals);
    expect(savedOvertime.minutes, 60);
    expect(savedOvertime.completedAt, correctedFinish);
    expect(projection.explicitOvertimeMinutes, 60);
    expect(projection.overtimeSummary.totalMinutes, 9 * 60);
  });

  test(
    'unscheduled day-off call-out stays a separate ordinary work entry',
    () async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      final schedule = ScheduleRepository(database);
      final sessions = WorkSessionRepository(database);
      const date = CivilDate(2026, 12, 12);
      final dayOff = ScheduleItem(
        id: 'synthetic-callout-day-off',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.dayOff,
        title: 'Day off',
        startDate: date,
        intervals: const [],
      );
      await schedule.save(dayOff);

      final callOut = await sessions.startUnscheduled(
        title: 'Synthetic extra shift',
        category: WorkCategory.callOut,
        startedAt: DateTime.utc(2026, 12, 12, 14),
        occurrenceDate: date,
        employerName: 'Synthetic employer',
      );

      expect(callOut.scheduleItemId, isNull);
      expect(callOut.category, WorkCategory.callOut);
      expect(callOut.isActive, isTrue);
      final savedSchedule = await schedule.getItems();
      expect(savedSchedule, hasLength(1));
      expect(savedSchedule.single.id, dayOff.id);
      expect(savedSchedule.single.workCategory, WorkCategory.dayOff);
      final savedSessions = await sessions.getAll();
      expect(savedSessions, hasLength(1));
      expect(savedSessions.single.id, callOut.id);
      expect(savedSessions.single.category, WorkCategory.callOut);
    },
  );

  test(
    'starting a scheduled shift is idempotent and keeps roster times',
    () async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      final schedule = ScheduleRepository(database);
      final sessions = WorkSessionRepository(database);
      const date = CivilDate(2026, 12, 12);
      final shift = ScheduleItem(
        id: 'synthetic-session-shift',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.shift,
        title: 'Synthetic early shift',
        startDate: date,
        timeZoneId: 'America/Barbados',
        intervals: [EventInterval.sameDay(startMinute: 480, endMinute: 960)],
        employerName: 'Synthetic employer',
        code: 'PM',
        supervisorName: 'Synthetic supervisor',
        coworkers: const ['Synthetic coworker'],
      );
      await schedule.save(shift);

      final start = DateTime.utc(2026, 12, 12, 11, 30);
      final first = await sessions.startScheduled(
        shift,
        date,
        startedAt: start,
      );
      final repeated = await sessions.startScheduled(
        shift,
        date,
        startedAt: start.add(const Duration(minutes: 2)),
      );

      expect(first.id, repeated.id);
      expect(first.startedAt, start);
      expect(first.scheduleItemId, shift.id);
      expect(first.supervisorName, 'Synthetic supervisor');
      expect(first.coworkers, ['Synthetic coworker']);
      expect((await schedule.getItems()).single.intervals, shift.intervals);
      expect(await sessions.getAll(), [first]);
    },
  );

  test(
    'split actual work survives database restart while paused and finish correction',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'shift-study-paused-session-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final file = File(
        '${directory.path}${Platform.pathSeparator}schedule.sqlite',
      );
      final database = ScheduleDatabase.forTesting(NativeDatabase(file));
      final schedule = ScheduleRepository(database);
      final sessions = WorkSessionRepository(database);
      const date = CivilDate(2026, 12, 12);
      final shift = ScheduleItem(
        id: 'synthetic-session-split',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.shift,
        title: 'Synthetic split shift',
        startDate: date,
        intervals: [
          EventInterval.sameDay(startMinute: 480, endMinute: 720),
          EventInterval.sameDay(startMinute: 840, endMinute: 1020),
        ],
      );
      late final WorkSession started;
      final start = DateTime.utc(2026, 12, 12, 11, 0);
      final pause = DateTime.utc(2026, 12, 12, 15, 0);
      final resume = DateTime.utc(2026, 12, 12, 16, 0);
      final finish = DateTime.utc(2026, 12, 12, 22, 0);
      try {
        await schedule.save(shift);
        started = await sessions.startScheduled(shift, date, startedAt: start);
        await sessions.pause(started.id, pausedAt: pause);
      } finally {
        await database.close();
      }

      final reopened = ScheduleDatabase.forTesting(NativeDatabase(file));
      addTearDown(reopened.close);
      final afterRestart = WorkSessionRepository(reopened);
      final pausedSession = await afterRestart.getById(started.id);
      expect(pausedSession?.isPaused, isTrue);
      expect(pausedSession?.workedDurationAt(resume), const Duration(hours: 4));
      expect((await afterRestart.getAll()).single.id, started.id);
      final resumed = await afterRestart.resume(started.id, resumedAt: resume);
      final completed = await afterRestart.finishScheduledOccurrence(
        shift,
        date,
        finishedAt: finish,
      );
      expect(completed.isCompleted, isTrue);
      expect(completed.intervals, hasLength(2));
      expect(completed.workedDurationAt(finish), const Duration(hours: 10));
      expect(completed.intervals.first.startedAt, start);
      expect(completed.intervals.first.endedAt, pause);
      expect(completed.intervals.last.startedAt, resume);
      expect(completed.intervals.last.endedAt, finish);

      await afterRestart.correctScheduledFinish(
        shift,
        date,
        correctedFinish: finish.add(const Duration(minutes: 30)),
      );
      expect(await afterRestart.getById(resumed.id), isNotNull);
      expect(
        (await afterRestart.getById(resumed.id))?.completedAt,
        finish.add(const Duration(minutes: 30)),
      );
      expect(
        (await ScheduleRepository(reopened).getItems()).single.intervals,
        shift.intervals,
        reason: 'Correcting actual time must not rewrite the roster.',
      );
    },
  );

  test(
    'unscheduled call-out is stored without fabricating a roster item',
    () async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      final sessions = WorkSessionRepository(database);
      final startedAt = DateTime.utc(2026, 12, 12, 14, 15);
      final session = await sessions.startUnscheduled(
        title: 'Synthetic extra cover',
        category: WorkCategory.callOut,
        startedAt: startedAt,
        occurrenceDate: const CivilDate(2026, 12, 12),
        employerName: 'Synthetic employer',
        code: 'PM',
        timeZoneId: 'America/Barbados',
        supervisorName: 'Synthetic supervisor',
        coworkers: const ['Synthetic coworker', ' synthetic COWORKER '],
      );

      expect(session.scheduleItemId, isNull);
      expect(session.category, WorkCategory.callOut);
      expect(session.coworkers, ['Synthetic coworker']);
      expect((await sessions.getAll()).single, session);
      final completed = await sessions.finish(
        session.id,
        finishedAt: startedAt.add(const Duration(hours: 4)),
      );
      expect(completed.workedDurationAt(startedAt), const Duration(hours: 4));
      expect(completed.isCompleted, isTrue);
    },
  );

  test(
    'starting a second active session is rejected across work types',
    () async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      final schedule = ScheduleRepository(database);
      final sessions = WorkSessionRepository(database);
      const date = CivilDate(2026, 12, 12);
      final shift = ScheduleItem(
        id: 'synthetic-second-active-shift',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.shift,
        title: 'Synthetic roster shift',
        startDate: date,
        intervals: [EventInterval.sameDay(startMinute: 480, endMinute: 960)],
      );
      await schedule.save(shift);
      await sessions.startUnscheduled(
        title: 'Synthetic call-out',
        category: WorkCategory.callOut,
        startedAt: DateTime.utc(2026, 12, 12, 9),
        occurrenceDate: date,
      );

      await expectLater(
        sessions.startScheduled(
          shift,
          date,
          startedAt: DateTime.utc(2026, 12, 12, 10),
        ),
        throwsFormatException,
      );
      expect(
        (await sessions.getAll()).where((session) => session.isActive),
        hasLength(1),
      );
    },
  );

  test(
    'correcting a completed start keeps its finish and worked duration',
    () async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      final sessions = WorkSessionRepository(database);
      const date = CivilDate(2026, 12, 12);
      final session = await sessions.startUnscheduled(
        title: 'Synthetic corrected cover',
        category: WorkCategory.shift,
        startedAt: DateTime.utc(2026, 12, 12, 8),
        occurrenceDate: date,
      );
      await sessions.finish(
        session.id,
        finishedAt: DateTime.utc(2026, 12, 12, 16),
      );

      final corrected = await sessions.correctStart(
        session.id,
        correctedStart: DateTime.utc(2026, 12, 12, 7, 30),
      );

      expect(corrected.isCompleted, isTrue);
      expect(
        corrected.intervals.single.endedAt,
        DateTime.utc(2026, 12, 12, 16),
      );
      expect(
        corrected.workedDurationAt(corrected.completedAt!),
        const Duration(hours: 8, minutes: 30),
      );
      expect(
        (await sessions.getById(session.id))?.intervals.single.endedAt,
        DateTime.utc(2026, 12, 12, 16),
      );
    },
  );

  test(
    'correcting a paused finish does not count the pause gap as work',
    () async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      final sessions = WorkSessionRepository(database);
      final start = DateTime.utc(2026, 12, 12, 8);
      final pause = DateTime.utc(2026, 12, 12, 10);
      final completedAt = DateTime.utc(2026, 12, 12, 12);
      final session = await sessions.startUnscheduled(
        title: 'Synthetic split cover',
        category: WorkCategory.shift,
        startedAt: start,
        occurrenceDate: const CivilDate(2026, 12, 12),
      );
      await sessions.pause(session.id, pausedAt: pause);
      await sessions.finish(session.id, finishedAt: completedAt);
      final corrected = await sessions.correctFinish(
        session.id,
        correctedFinish: DateTime.utc(2026, 12, 12, 13),
      );

      expect(corrected.completedAt, DateTime.utc(2026, 12, 12, 13));
      expect(corrected.intervals.single.endedAt, pause);
      expect(
        corrected.workedDurationAt(corrected.completedAt!),
        const Duration(hours: 2),
      );
    },
  );

  test('pause and completion at the same instant never extend worked time', () async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final schedule = ScheduleRepository(database);
    final sessions = WorkSessionRepository(database);
    const date = CivilDate(2026, 12, 12);
    final shift = ScheduleItem(
      id: 'synthetic-equal-pause-finish',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.shift,
      title: 'Synthetic paused shift',
      startDate: date,
      intervals: [EventInterval.sameDay(startMinute: 480, endMinute: 960)],
    );
    await schedule.save(shift);
    final session = await sessions.startScheduled(
      shift,
      date,
      startedAt: DateTime.utc(2026, 12, 12, 8),
    );
    final pause = DateTime.utc(2026, 12, 12, 10);
    await sessions.pause(session.id, pausedAt: pause);
    await sessions.finishScheduledOccurrence(shift, date, finishedAt: pause);

    final reopenedRepository = WorkSessionRepository(database);
    final saved = (await reopenedRepository.getById(session.id))!;
    expect(saved.intervals.single.endReason, WorkSessionIntervalEndReason.pause);
    await reopenedRepository.correctScheduledFinish(
      shift,
      date,
      correctedFinish: DateTime.utc(2026, 12, 12, 11),
    );
    final corrected = (await reopenedRepository.getById(session.id))!;
    expect(corrected.completedAt, DateTime.utc(2026, 12, 12, 11));
    expect(corrected.intervals.single.endedAt, pause);
    expect(corrected.workedDurationAt(corrected.completedAt!),
        const Duration(hours: 2));
    expect((await schedule.getItems()).single.intervals, shift.intervals);
  });

  test('legacy equal-time completion keeps ambiguous worked interval intact', () async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final sessions = WorkSessionRepository(database);
    const date = CivilDate(2026, 12, 12);
    final session = WorkSession(
      id: 'synthetic-legacy-equal-end',
      occurrenceDate: date,
      title: 'Legacy synthetic work',
      category: WorkCategory.shift,
      intervals: [WorkSessionInterval(
        startedAt: DateTime.utc(2026, 12, 12, 8),
        endedAt: DateTime.utc(2026, 12, 12, 10),
      )],
      completedAt: DateTime.utc(2026, 12, 12, 10),
    );
    await sessions.restoreItems([session], replaceExisting: false);
    final corrected = await sessions.correctFinish(
      session.id,
      correctedFinish: DateTime.utc(2026, 12, 12, 11),
    );
    expect(corrected.intervals.single.endReason, isNull);
    expect(corrected.intervals.single.endedAt, DateTime.utc(2026, 12, 12, 10));
    expect(corrected.workedDurationAt(corrected.completedAt!),
        const Duration(hours: 2));
    await expectLater(
      sessions.correctFinish(
        session.id,
        correctedFinish: DateTime.utc(2026, 12, 12, 9),
      ),
      throwsFormatException,
    );
  });

  test('non-final interval cannot claim to end a completed session', () {
    expect(
      () => WorkSession(
        id: 'synthetic-impossible-finish-interval',
        occurrenceDate: const CivilDate(2026, 12, 12),
        title: 'Synthetic split work',
        category: WorkCategory.shift,
        intervals: [
          WorkSessionInterval(
            startedAt: DateTime.utc(2026, 12, 12, 8),
            endedAt: DateTime.utc(2026, 12, 12, 10),
            endReason: WorkSessionIntervalEndReason.finish,
          ),
          WorkSessionInterval(
            startedAt: DateTime.utc(2026, 12, 12, 11),
            endedAt: DateTime.utc(2026, 12, 12, 13),
            endReason: WorkSessionIntervalEndReason.finish,
          ),
        ],
        completedAt: DateTime.utc(2026, 12, 12, 13),
      ),
      throwsArgumentError,
    );
  });

  test(
    'resuming a second paused session cannot create overlapping activity',
    () async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      final sessions = WorkSessionRepository(database);
      const date = CivilDate(2026, 12, 12);
      final firstStart = DateTime.utc(2026, 12, 12, 8);
      final secondStart = DateTime.utc(2026, 12, 12, 11);
      final first = await sessions.startUnscheduled(
        title: 'Synthetic paused shift',
        category: WorkCategory.shift,
        startedAt: firstStart,
        occurrenceDate: date,
      );
      await sessions.pause(
        first.id,
        pausedAt: firstStart.add(const Duration(hours: 1)),
      );
      final second = await sessions.startUnscheduled(
        title: 'Synthetic paused call-out',
        category: WorkCategory.callOut,
        startedAt: secondStart,
        occurrenceDate: date,
      );
      await sessions.pause(
        second.id,
        pausedAt: secondStart.add(const Duration(hours: 1)),
      );

      await sessions.resume(
        first.id,
        resumedAt: DateTime.utc(2026, 12, 12, 12),
      );
      await expectLater(
        sessions.resume(second.id, resumedAt: DateTime.utc(2026, 12, 12, 13)),
        throwsFormatException,
      );
      expect((await sessions.getById(second.id))?.isPaused, isTrue);
    },
  );

  test(
    'scheduled completion rolls back its session if schedule save fails',
    () async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      final schedule = ScheduleRepository(database);
      final sessions = WorkSessionRepository(database);
      const date = CivilDate(2026, 12, 12);
      final validShift = ScheduleItem(
        id: 'synthetic-atomic-finish-shift',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.shift,
        title: 'Synthetic atomic finish',
        startDate: date,
        intervals: [EventInterval.sameDay(startMinute: 480, endMinute: 960)],
      );
      await schedule.save(validShift);
      final session = await sessions.startScheduled(
        validShift,
        date,
        startedAt: DateTime.utc(2026, 12, 12, 8),
      );
      final invalidWrite = validShift.copyWith(
        departmentName: List.filled(513, 'x').join(),
      );

      await expectLater(
        sessions.finishScheduledOccurrence(
          invalidWrite,
          date,
          finishedAt: DateTime.utc(2026, 12, 12, 16),
        ),
        throwsFormatException,
      );

      expect((await sessions.getById(session.id))?.isActive, isTrue);
      expect(
        await WorkOvertimeRepository(database)
            .getForOccurrence(validShift.id, date),
        isNull,
      );
      expect((await schedule.getItems()).single.isCompleted, isFalse);
    },
  );

  test('merge restore rejects a second active work session', () async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final sessions = WorkSessionRepository(database);
    final active = await sessions.startUnscheduled(
      title: 'Synthetic local active shift',
      category: WorkCategory.shift,
      startedAt: DateTime.utc(2026, 12, 12, 8),
      occurrenceDate: const CivilDate(2026, 12, 12),
    );
    final conflicting = WorkSession(
      id: 'synthetic-backup-active-session',
      occurrenceDate: const CivilDate(2026, 12, 12),
      title: 'Synthetic backup active shift',
      category: WorkCategory.callOut,
      intervals: [
        WorkSessionInterval(startedAt: DateTime.utc(2026, 12, 12, 9)),
      ],
    );

    await expectLater(
      sessions.restoreItems([conflicting], replaceExisting: false),
      throwsFormatException,
    );
    expect(await sessions.getAll(), [active]);
  });

  test('work session rejects invalid chronology and cannot finish twice differently', () async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final sessions = WorkSessionRepository(database);
    final startedAt = DateTime.utc(2026, 12, 12, 14);
    final session = await sessions.startUnscheduled(
      title: 'Synthetic session',
      category: WorkCategory.shift,
      startedAt: startedAt,
      occurrenceDate: const CivilDate(2026, 12, 12),
    );

    await expectLater(
      sessions.finish(
        session.id,
        finishedAt: startedAt.subtract(const Duration(minutes: 1)),
      ),
      throwsFormatException,
    );
    final finish = startedAt.add(const Duration(hours: 2));
    await sessions.finish(session.id, finishedAt: finish);
    final duplicate = await sessions.finish(
      session.id,
      finishedAt: finish.add(const Duration(hours: 3)),
    );
    expect(duplicate.completedAt, finish);
  });

  test('finishing a tracked call-out keeps its logged extra time', () async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    const date = CivilDate(2026, 12, 15);
    final callOut = ScheduleItem(
      id: 'tracked-call-out-extra',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.callOut,
      title: 'Synthetic coverage',
      startDate: date,
      intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 780)],
    );
    await ScheduleRepository(database).save(callOut);
    final overtime = WorkOvertimeRepository(database);
    await overtime.setForOccurrence(callOut, date, 60);
    final sessions = WorkSessionRepository(database);
    await sessions.startScheduled(
      callOut,
      date,
      startedAt: DateTime.utc(2026, 12, 15, 9),
    );
    await sessions.finishScheduledOccurrence(
      callOut,
      date,
      finishedAt: DateTime.utc(2026, 12, 15, 14),
    );
    final saved = await overtime.getForOccurrence(callOut.id, date);
    expect(saved?.minutes, 60);
    expect(saved?.isCompleted, isTrue);
  });
}
