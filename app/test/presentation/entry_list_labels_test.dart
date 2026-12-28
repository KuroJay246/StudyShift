import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/presentation/app_theme.dart';
import 'package:shift_study/presentation/widgets/schedule_event_tile.dart';

void main() {
  testWidgets('entries show distinct codes and chronological time blocks', (
    tester,
  ) async {
    const date = CivilDate(2026, 12, 23);
    final items = [
      ScheduleItem(
        id: 'class',
        title: 'Lab (cs101)',
        kind: ScheduleKind.classSession,
        code: 'CS101',
        startDate: date,
        intervals: [
          EventInterval.sameDay(startMinute: 780, endMinute: 840),
          EventInterval.sameDay(startMinute: 480, endMinute: 540),
        ],
      ),
      ScheduleItem(
        id: 'exam',
        title: 'CS1010 final',
        kind: ScheduleKind.deadline,
        code: 'CS101',
        startDate: date,
        intervals: [EventInterval.sameDay(startMinute: 780, endMinute: 840)],
      ),
      ScheduleItem(
        id: 'personal',
        title: 'Check-in P1',
        kind: ScheduleKind.personal,
        code: 'P1',
        startDate: date,
        allDay: true,
        intervals: [],
      ),
    ];
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: SizedBox(
              width: 360,
              child: Column(
                children: [
                  for (final item in items)
                    ScheduleEventTile(
                      item: item,
                      use24Hour: true,
                      onTap: () {},
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Course code: CS101'), findsOneWidget);
    expect(find.text('08:00 – 09:00\n13:00 – 14:00'), findsOneWidget);
    expect(find.text('P1'), findsNothing);
    expect(find.text('Personal · all day'), findsOneWidget);
    expect(find.text('Personal'), findsNothing);
    expect(items.first.intervals.first.startMinute, 780);
    expect(tester.takeException(), isNull);
  });
}
