import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/application/dependencies.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/data/schedule_repository.dart';
import 'package:shift_study/data/work_session_repository.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/platform/device_time_zone.dart';
import 'package:shift_study/presentation/app_theme.dart';
import 'package:shift_study/presentation/screens/schedule_pages.dart';

class _BarbadosTimeZone implements DeviceTimeZone {
  @override
  Future<String> getLocalIanaId() async => 'America/Barbados';
}

void main() {
  testWidgets(
    'past planned standalone overtime stays pending alongside tracked work',
    (tester) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      final container = ProviderContainer(
        overrides: [
          scheduleDatabaseProvider.overrideWith((ref) {
            ref.onDispose(database.close);
            return database;
          }),
          deviceTimeZoneProvider.overrideWith((ref) => _BarbadosTimeZone()),
        ],
      );
      addTearDown(container.dispose);
      final schedule = ScheduleRepository(database);
      final sessions = WorkSessionRepository(database);
      const yesterday = CivilDate(2026, 12, 4);
      const today = CivilDate(2026, 12, 5);

      ScheduleItem entry(
        String id,
        CivilDate date,
        int start,
        int end, {
        WorkCategory category = WorkCategory.overtime,
        bool completed = false,
      }) => ScheduleItem(
        id: id,
        title: 'Synthetic $id',
        kind: ScheduleKind.work,
        workCategory: category,
        startDate: date,
        timeZoneId: 'America/Barbados',
        intervals: [
          EventInterval.sameDay(startMinute: start * 60, endMinute: end * 60),
        ],
        isCompleted: completed,
      );

      final shift = entry(
        'tracked',
        yesterday,
        8,
        16,
        category: WorkCategory.shift,
      );
      await schedule.save(shift);
      await sessions.startScheduled(
        shift,
        yesterday,
        startedAt: DateTime.utc(2026, 12, 4, 12),
      );
      await sessions.finishScheduledOccurrence(
        shift,
        yesterday,
        finishedAt: DateTime.utc(2026, 12, 4, 18),
      );
      await schedule.save(
        entry('confirmed', yesterday, 16, 17, completed: true),
      );
      await schedule.save(entry('pending', yesterday, 17, 19));
      await schedule.save(entry('upcoming', today, 20, 23));

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(
              body: WorkPage(clock: () => DateTime(2026, 12, 5, 10)),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Hours worked').first);
      await tester.pumpAndSettle();

      Finder rowValue(String label, String value) => find.descendant(
        of: find.byKey(ValueKey('work-summary-row-$label')),
        matching: find.text(value),
      );

      expect(rowValue('Hours worked', '7h'), findsOneWidget);
      expect(rowValue('Extra time counted', '1h'), findsOneWidget);
      expect(rowValue('Unconfirmed extra hours', '2h'), findsOneWidget);
    },
  );
}
