import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/application/dependencies.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/data/schedule_repository.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/presentation/app_theme.dart';
import 'package:shift_study/presentation/screens/schedule_pages.dart';

void main() {
  for (final personal in [false, true]) {
    final kind = personal ? ScheduleKind.personal : ScheduleKind.classSession;
    testWidgets('compact history for ${kind.name} retains details and location', (
      tester,
    ) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      final date = CivilDate.fromDateTime(DateTime.now()).addDays(-2);
      await ScheduleRepository(database).save(
        ScheduleItem(
          id: 'history-test',
          title: 'Practice (LAB)',
          kind: kind,
          code: personal ? null : 'LAB',
          location: 'Room Two',
          startDate: date,
          timeZoneId: 'America/Barbados',
          intervals: [EventInterval.sameDay(startMinute: 600, endMinute: 690)],
        ),
      );
      final container = ProviderContainer(
        overrides: [
          scheduleDatabaseProvider.overrideWith((ref) {
            ref.onDispose(database.close);
            return database;
          }),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(body: personal ? const PlansPage() : const StudyPage()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final entry = find.text('Practice (LAB)');
      await tester.ensureVisible(entry);
      await tester.pumpAndSettle();
      expect(find.text(personal ? 'Past events' : 'Past classes'), findsOneWidget);
      expect(find.text('Room Two'), findsOneWidget);
      expect(find.text('Course code: LAB'), findsNothing);
      expect(find.textContaining('Older entries remain'), findsNothing);
      await tester.tap(entry);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('schedule-details-overview')), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(entry, findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
