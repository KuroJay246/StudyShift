import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/application/dependencies.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/presentation/app_theme.dart';
import 'package:shift_study/presentation/widgets/schedule_details_sheet.dart';

const _day = CivilDate(2030, 4, 4);
final _now = DateTime.utc(2030, 4, 4, 11, 30);
final _firstStart = DateTime.utc(2030, 4, 4, 8);

final _shift = ScheduleItem(
  id: 'sample-split-duty',
  kind: ScheduleKind.work,
  workCategory: WorkCategory.shift,
  title: 'Workshop duty',
  startDate: _day,
  timeZoneId: 'UTC',
  intervals: [
    EventInterval.sameDay(startMinute: 8 * 60, endMinute: 10 * 60),
    EventInterval.sameDay(startMinute: 13 * 60, endMinute: 16 * 60),
  ],
);

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  for (final (choice, expectedStart) in [
    ('Worked through', _firstStart),
    ('Start now', _now),
    ('Cancel', null),
  ]) {
    testWidgets('untracked split shift in the gap · $choice', (tester) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      final container = ProviderContainer(
        overrides: [
          scheduleDatabaseProvider.overrideWith((ref) {
            ref.onDispose(database.close);
            return database;
          }),
          deviceTimeZoneIdProvider.overrideWith((ref) async => 'UTC'),
        ],
      );
      addTearDown(container.dispose);
      final roster = container.read(scheduleRepositoryProvider);
      final sessions = container.read(workSessionRepositoryProvider);
      await roster.save(_shift);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: Consumer(
              builder: (context, ref, _) => Scaffold(
                body: TextButton(
                  onPressed: () => showScheduleDetails(
                    context,
                    ref,
                    _shift,
                    occurrenceDate: _day,
                    clock: () => _now,
                  ),
                  child: const Text('Open details'),
                ),
              ),
            ),
          ),
        ),
      );
      await _tap(tester, find.text('Open details'));
      expect(find.text('Between blocks'), findsOneWidget);
      await _tap(tester, find.text('Start shift'));
      final through = find.byKey(const ValueKey('work-through-split'));
      expect(through, findsOneWidget);
      expect(find.text('Start now'), findsOneWidget);
      expect(await sessions.getAll(), isEmpty);
      await _tap(
        tester,
        choice == 'Worked through' ? through : find.text(choice),
      );

      final saved = (await roster.getItems()).single;
      expect(saved.id, _shift.id);
      expect(saved.startDate, _day);
      expect(saved.intervals, _shift.intervals);
      expect(saved.timeZoneId, 'UTC');
      expect(saved.actualIntervals, _shift.actualIntervals);
      expect(saved.isCompleted, isFalse);

      final records = await sessions.getAll();
      if (expectedStart == null) {
        expect(records, isEmpty);
        expect(find.text('Start shift'), findsOneWidget);
        expect(find.text('Between blocks'), findsOneWidget);
        expect(find.text('Pause shift'), findsNothing);
      } else {
        final session = records.single;
        expect(session.scheduleItemId, _shift.id);
        expect(session.occurrenceDate, _day);
        expect(session.isActive, isTrue);
        expect(session.intervals.single.startedAt, expectedStart);
        expect(session.workedDurationAt(_now), _now.difference(expectedStart));
        expect(find.text('Working'), findsWidgets);
        expect(find.text('Pause shift'), findsOneWidget);
        expect(find.text('Between blocks'), findsNothing);
        expect(find.text('Start shift'), findsNothing);
      }
      expect(through, findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}
