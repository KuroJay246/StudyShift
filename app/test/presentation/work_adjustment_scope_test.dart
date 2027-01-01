import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/application/dependencies.dart';
import 'package:shift_study/data/preferences_repository.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/data/schedule_repository.dart';
import 'package:shift_study/data/work_overtime_repository.dart';
import 'package:shift_study/data/work_session_repository.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/domain/work_overtime.dart';
import 'package:shift_study/presentation/app_theme.dart';
import 'package:shift_study/presentation/screens/schedule_pages.dart';

void main() {
  const day = CivilDate(2026, 11, 23);
  ScheduleItem shift(
    String id,
    int hour, {
    int hours = 2,
    bool callOut = false,
    String employer = 'Employer A',
  }) => ScheduleItem(
    id: id,
    title: 'Synthetic $id',
    kind: ScheduleKind.work,
    workCategory: callOut ? WorkCategory.callOut : WorkCategory.shift,
    startDate: day,
    employerName: employer,
    timeZoneId: 'America/Barbados',
    intervals: [
      EventInterval.sameDay(
        startMinute: hour * 60,
        endMinute: (hour + hours) * 60,
      ),
    ],
  );

  Future<void> openOvertime(WidgetTester tester, ScheduleDatabase db) async {
    final container = ProviderContainer(
      overrides: [scheduleDatabaseProvider.overrideWith((ref) => db)],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: WorkPage(clock: () => DateTime.utc(2026, 11, 24, 12)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Overtime'));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'Overtime finds meal and double flags without counting extra hours or ordinary completions',
    (tester) async {
      final db = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final overtime = WorkOvertimeRepository(db);
      for (final item in [
        shift('meal', 8),
        shift('double', 11, callOut: true),
        shift('ordinary', 14),
      ]) {
        await ScheduleRepository(db).save(item);
        await overtime.completeOccurrence(item, day);
        if (item.id != 'ordinary') {
          await overtime.saveSubmissionForOccurrence(
            item,
            day,
            minutes: 0,
            mealAllowanceReceived: item.id == 'meal',
            doubleDay: item.id == 'double',
            submissionStatus: WorkOvertimeSubmissionStatus.draft,
          );
        }
      }
      await openOvertime(tester, db);
      expect(find.text('6h'), findsOneWidget);
      expect(find.text('Synthetic meal'), findsOneWidget);
      expect(find.textContaining('Meal allowance received'), findsOneWidget);
      expect(find.text('Synthetic double'), findsOneWidget);
      expect(find.textContaining('Double day'), findsOneWidget);
      // Completion without a timer is a roster estimate, never tracked work.
      expect(find.textContaining('Estimated: 2h'), findsOneWidget);
      expect(find.textContaining('Tracked: 2h'), findsNothing);
      expect(find.textContaining('Worked: 2h'), findsNothing);
      expect(
        find.textContaining('Double day: 2h × 2 = 4h at regular pay'),
        findsOneWidget,
      );
      expect(find.text('Synthetic ordinary'), findsNothing);
      expect(find.textContaining('Extra recorded:'), findsNothing);
      await tester.ensureVisible(find.text('Synthetic meal'));
      await tester.tap(find.text('Synthetic meal'));
      await tester.pumpAndSettle();
      final details = find.byKey(const ValueKey('overtime-details'));
      expect(
        find.descendant(
          of: details,
          matching: find.text('Meal allowance received'),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'daily credit uses tracked time for the other block and keeps roster time separate',
    (tester) async {
      final db = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      await PreferencesRepository(db).setOvertimeThreshold('Employer A', 480);
      final logged = shift('logged', 8, hours: 4);
      final other = shift('other', 13, hours: 4);
      await ScheduleRepository(db).save(logged);
      await ScheduleRepository(db).save(other);
      await WorkOvertimeRepository(db)
          .completeOccurrence(logged, day, overtimeMinutes: 60);
      final sessions = WorkSessionRepository(db);
      await sessions.startScheduled(
        other,
        day,
        startedAt: DateTime.utc(2026, 11, 23, 17),
      );
      await sessions.finishScheduledOccurrence(
        other,
        day,
        finishedAt: DateTime.utc(2026, 11, 23, 20),
      );
      await openOvertime(tester, db);
      expect(find.textContaining('Rostered: 8h'), findsOneWidget);
      expect(find.textContaining('Time tracked: 3h'), findsOneWidget);
      expect(find.textContaining('Standard-rate top-up: 1h'), findsNWidgets(2));
      expect(find.textContaining('Time-and-a-half: 0h'), findsOneWidget);
    },
  );

  testWidgets(
    'daily preview explains pending hours excluded from period credit',
    (tester) async {
      final db = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      await PreferencesRepository(db).setOvertimeThreshold('Employer A', 480);
      final logged = shift('logged', 8, hours: 4);
      for (final item in [
        logged,
        shift('pending', 13, hours: 4),
        shift('other', 18, employer: 'Employer B'),
      ]) {
        await ScheduleRepository(db).save(item);
      }
      await WorkOvertimeRepository(db)
          .completeOccurrence(logged, day, overtimeMinutes: 60);
      await openOvertime(tester, db);
      expect(find.textContaining('Standard-rate top-up: 1h'), findsOneWidget);
      expect(
        find.textContaining('Daily preview includes 4h awaiting confirmation'),
        findsOneWidget,
      );
      expect(find.textContaining('Time-and-a-half: 1h'), findsOneWidget);
      await tester.ensureVisible(find.text('Synthetic logged'));
      await tester.tap(find.text('Synthetic logged'));
      await tester.pumpAndSettle();
      final link = find.byKey(const ValueKey('open-work-hours'));
      await tester.ensureVisible(link);
      await tester.pumpAndSettle();
      await tester.tap(link);
      await tester.pumpAndSettle();
      expect(find.text('Work hours'), findsOneWidget);
      final notice = find.textContaining(
        'Daily preview includes 4h awaiting confirmation',
      );
      await tester.scrollUntilVisible(
        notice,
        200,
        maxScrolls: 10,
        scrollable: find.byType(Scrollable).first,
      );
      expect(notice, findsOneWidget);
      expect(find.text('Time-and-a-half hours'), findsOneWidget);
    },
  );
}
