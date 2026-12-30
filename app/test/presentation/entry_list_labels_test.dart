import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/presentation/app_theme.dart';
import 'package:shift_study/presentation/widgets/schedule_event_tile.dart';

void main() {
  testWidgets(
    'large text keeps deadline status and the full work time visible',
    (tester) async {
      const date = CivilDate(2030, 1, 7);
      final items = [
        for (final kind in [ScheduleKind.deadline, ScheduleKind.work])
          ScheduleItem(
            id: kind.name,
            kind: kind,
            title: kind == ScheduleKind.work ? 'Morning shift' : 'Quiz',
            startDate: date,
            intervals: [
              EventInterval.sameDay(startMinute: 480, endMinute: 780),
            ],
          ),
      ];
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(2)),
              child: SingleChildScrollView(
                child: SizedBox(
                  width: 256,
                  child: Column(
                    children: [
                      for (final item in items)
                        ScheduleEventTile(
                          item: item,
                          dateLabel: 'Monday, January 7, 2030',
                          use24Hour: false,
                          onTap: () {},
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      for (final label in [
        'Not completed',
        'Monday, January 7, 2030 · 8:00 AM – 1:00 PM',
      ]) {
        final paragraph = tester.renderObject<RenderParagraph>(
          find.text(label),
        );
        expect(paragraph.didExceedMaxLines, isFalse, reason: label);
      }
    },
  );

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
