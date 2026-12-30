import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/domain/tracked_roster.dart';
import 'package:shift_study/domain/work_session.dart';
import 'package:shift_study/presentation/widgets/work_timeline.dart';

void main() {
  const date = CivilDate(2033, 4, 8);
  DateTime at(int minute) => DateTime.utc(2033, 4, 8, 22, minute);
  final occurrence = EventOccurrence(
    date: date,
    item: ScheduleItem(
      id: 'night',
      title: 'Workshop',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.shift,
      startDate: date,
      timeZoneId: 'UTC',
      intervals: [
        EventInterval.sameDay(startMinute: 1320, endMinute: 1380),
        const EventInterval(
          startDayOffset: 1,
          endDayOffset: 1,
          startMinute: 60,
          endMinute: 120,
        ),
      ],
    ),
  );

  TrackedRoster track({int? resume, int? finish, int now = 135}) {
    final session = WorkSession(
      id: 'duty',
      scheduleItemId: occurrence.item.id,
      occurrenceDate: date,
      title: occurrence.item.title,
      category: WorkCategory.shift,
      timeZoneId: 'UTC',
      intervals: [
        WorkSessionInterval(
          startedAt: at(0),
          endedAt: at(61),
          endReason: WorkSessionIntervalEndReason.pause,
        ),
        if (resume != null)
          WorkSessionInterval(
            startedAt: at(resume),
            endedAt: finish == null ? null : at(finish),
          ),
      ],
      completedAt: finish == null ? null : at(finish),
    );
    return TrackedRoster.resolve(occurrence, session, at(now))!;
  }

  test('timeline stops work on pause and closes at the saved finish', () {
    final paused = track();
    expect(paused.worked, 61);
    expect(paused.actual.last, (
      start: at(61),
      end: at(135),
      kind: RosterSpanKind.pause,
    ));
    expect(paused.actual.clear, throwsUnsupportedError);
    final closed = track(resume: 180, finish: 244, now: 700);
    expect(closed.live, isFalse);
    expect(closed.asOf, at(244));
    expect(closed.actual.last.end, at(244));
    expect(closed.actual.last.kind, RosterSpanKind.outside);
    expect(closed.inside, 120);
    expect(closed.outside, 5);
    expect(closed.worked, 125);
  });

  testWidgets('tiny outside work, pause and overnight plan have exact labels', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final tracking = track(resume: 111);
    expect(tracking.inside, 60);
    expect(tracking.outside, 25);
    expect(tracking.remaining, 60);
    expect(tracking.actual.last.end, at(135));
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2)),
          child: Scaffold(
            body: ListView(
              padding: const EdgeInsets.all(24),
              children: [
                WorkTimeline(
                  tracking: tracking,
                  date: date,
                  zone: 'UTC',
                  use24Hour: true,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    expect(find.text('Actual · As of 00:15 +1d'), findsOneWidget);
    final start = tester.getRect(find.text('22:00'));
    final end = tester.getRect(find.text('02:00 +1d'));
    expect(start.top, end.top);
    expect(start.right, lessThan(end.left));
    expect(
      find.bySemanticsLabel('Timeline from 22:00 to 02:00 +1d'),
      findsOneWidget,
    );
    final details = find.text('Time intervals');
    await tester.ensureVisible(details);
    await tester.pumpAndSettle();
    await tester.tap(details);
    await tester.pumpAndSettle();
    final legend = find.textContaining('Stripes show work outside the roster.');
    final divider = find.descendant(
      of: find.byType(WorkTimeline),
      matching: find.byType(Divider),
    );
    expect(
      tester.getCenter(divider).dy - tester.getBottomLeft(legend).dy,
      greaterThanOrEqualTo(8),
    );
    for (final label in [
      'Planned · 22:00 – 23:00',
      'Roster gap · 23:00 – 01:00 +1d',
      'Upcoming · 01:00 +1d – 02:00 +1d',
      'Worked outside roster · 23:00 – 23:01',
      'Paused · 23:01 – 23:51',
      'Worked outside roster · 23:51 – 00:15 +1d',
    ]) {
      expect(find.text(label), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
  });
}
