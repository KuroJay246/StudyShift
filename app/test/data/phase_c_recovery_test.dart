import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/data/preferences_repository.dart';
import 'package:shift_study/data/schedule_backup.dart';
import 'package:shift_study/data/schedule_backup_restore_service.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/data/schedule_repository.dart';
import 'package:shift_study/data/work_overtime_repository.dart';
import 'package:shift_study/domain/pay_period.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/domain/work_overtime.dart';

// Snapshot schema definitions in memory only, never user rows or on-disk files.
Future<Map<String, String>> _schema(ScheduleDatabase db) async {
  final rows = await db.customSelect('''
    SELECT name, sql FROM sqlite_master
    WHERE type IN ('table', 'index') AND sql IS NOT NULL
      AND name NOT LIKE 'sqlite_%'
  ''').get();
  return {for (final row in rows) row.read('name'): row.read('sql')};
}

void main() {
  test(
    'encrypted restore preserves zero-extra flags and destination rules',
    () async {
      final source = ScheduleDatabase.forTesting(NativeDatabase.memory());
      final target = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(source.close);
      addTearDown(target.close);

      final baseline = await _schema(source);
      expect(baseline, contains('work_session_schedule_occurrence_uq'));
      expect(baseline['work_overtime_rows'], contains('double_day'));
      expect(
        baseline['work_overtime_rows'],
        contains('meal_allowance_received'),
      );
      expect(await _schema(target), baseline);

      const employer = 'Employer A';
      final oldRules = PreferencesRepository(source);
      await oldRules.setOvertimeThreshold(
        employer,
        480,
        callOutMultiplier: 1.5,
      );
      await oldRules.setWorkPayPeriod(
        const PayPeriod(PayCycle.twiceMonthly).encode(),
      );
      final newRules = PreferencesRepository(target);
      await newRules.setOvertimeThreshold(
        employer,
        420,
        multiplier: 1.75,
        callOutMultiplier: 2,
      );
      await newRules.setWorkPayPeriod(
        const PayPeriod(PayCycle.weekly, CivilDate(2030, 1, 7)).encode(),
      );
      final destinationSettings = await target.getPreferences();

      // Same time and employer must not collapse two independent assignments.
      const day = CivilDate(2030, 1, 8);
      final schedules = ScheduleRepository(source);
      final overtime = WorkOvertimeRepository(source);
      for (final mealOnly in [true, false]) {
        final shift = ScheduleItem(
          id: mealOnly ? 'meal-only' : 'double-only',
          kind: ScheduleKind.work,
          workCategory: mealOnly ? WorkCategory.shift : WorkCategory.callOut,
          title: 'Example shift',
          employerName: employer,
          startDate: day,
          intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 780)],
        );
        await schedules.save(shift);
        await overtime.saveSubmissionForOccurrence(
          shift,
          day,
          minutes: 0,
          mealAllowanceReceived: mealOnly,
          doubleDay: !mealOnly,
          submissionStatus: WorkOvertimeSubmissionStatus.draft,
        );
      }
      final items = await schedules.getItems();
      final adjustments = await overtime.getAll();
      expect(adjustments, hasLength(2));
      for (final entry in adjustments) {
        expect(entry.minutes, 0);
        expect(entry.isCompleted, isFalse);
        expect(entry.mealAllowanceReceived, entry.shiftItemId == 'meal-only');
        expect(entry.doubleDay, entry.shiftItemId == 'double-only');
      }

      const codec = ScheduleBackupCodec();
      const passphrase = 'synthetic-records-only';
      final bytes = await codec.encode(
        items,
        passphrase: passphrase,
        overtimeAdjustments: adjustments,
      );
      final backup = await codec.decode(bytes, passphrase: passphrase);
      expect(backup.preferences, isEmpty);
      const restore = ScheduleBackupRestoreService();
      // Merge into an empty schedule, repeat the merge, then replace in place.
      for (final (replace, added, skipped, removed) in [
        (false, 2, 0, 0),
        (false, 0, 2, 0),
        (true, 2, 0, 2),
      ]) {
        final result = await restore.restore(
          target,
          backup,
          replaceExisting: replace,
        );
        expect(
          (result.inserted, result.skipped, result.removed),
          (added, skipped, removed),
        );
        final restored = await ScheduleRepository(target).getItems();
        expect(restored, hasLength(2));
        for (final original in items) {
          final match = restored.singleWhere((item) => item.id == original.id);
          expect(
            ScheduleBackupCodec.eventContentsMatch(original, match),
            isTrue,
          );
        }
        expect(
          await WorkOvertimeRepository(target).getAll(),
          unorderedEquals(adjustments),
        );
        expect(await target.getPreferences(), destinationSettings);
        expect(
          await target.customSelect('PRAGMA foreign_key_check').get(),
          isEmpty,
        );
        expect(await _schema(target), baseline);
      }
      final preferences = await newRules.load();
      expect(preferences.overtimeThresholdForEmployer(employer), 420);
      expect(preferences.overtimeMultiplierForEmployer(employer), 1.75);
      expect(preferences.callOutMultiplierForEmployer(employer), 2);
      expect(
        PayPeriod.decode(preferences.workPayPeriod).cycle,
        PayCycle.weekly,
      );
    },
  );
}
