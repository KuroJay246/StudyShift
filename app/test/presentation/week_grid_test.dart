import 'dart:ui' show Tristate;

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/data/preferences_repository.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/presentation/app_theme.dart';
import 'package:shift_study/presentation/schedule_format.dart';
import 'package:shift_study/presentation/widgets/week_grid.dart';
import 'package:shift_study/presentation/widgets/shift_icon.dart';

// Android can enlarge small labels much more than large display type.
class _NonlinearCalendarScale extends TextScaler {
  const _NonlinearCalendarScale();

  @override
  double get textScaleFactor => 2;

  @override
  double scale(double fontSize) =>
      fontSize <= 16 ? fontSize * 2 : fontSize + 16;
}

void main() {
  testWidgets('selected day strip keeps the last date readable at 320dp', (
    tester,
  ) async {
    const start = CivilDate(2031, 1, 20);
    final last = start.addDays(6);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(320, 640),
            textScaler: _NonlinearCalendarScale(),
          ),
          child: Scaffold(
            body: SizedBox(
              width: 320,
              child: WeekGrid(
                weekStart: start,
                focusDate: last,
                occurrences: const [],
                conflictedIds: const {},
                use24Hour: false,
                onFocusDateChanged: (_) {},
                onSelect: (_) {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final sunday = find.byKey(const ValueKey('week-day-2031-1-26'));
    expect(tester.getSize(sunday).width, greaterThanOrEqualTo(48));
    expect(tester.getTopRight(sunday).dx, lessThanOrEqualTo(320.01));
    expect(tester.getTopLeft(sunday).dx, greaterThanOrEqualTo(0));
    await tester.drag(
      find.byKey(const Key('week-day-header-scroll')),
      const Offset(500, 0),
    );
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('week-day-2031-1-20'))).dx,
      closeTo(0, .01),
    );
  });

  testWidgets('week headers expose full dates and the focused day', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();

    const weekStart = CivilDate(2026, 11, 2);
    const focusDate = CivilDate(2026, 11, 4);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: WeekGrid(
            weekStart: weekStart,
            focusDate: focusDate,
            occurrences: const [],
            conflictedIds: const {},
            use24Hour: false,
            onSelect: (_) {},
          ),
        ),
      ),
    );

    final focusedDay = tester.getSemantics(
      find.byKey(const ValueKey('week-day-2026-11-4')),
    );
    expect(focusedDay.label, 'Wednesday, November 4, 2026');
    expect(
      focusedDay.getSemanticsData().flagsCollection.isSelected,
      Tristate.isTrue,
    );
    semantics.dispose();
  });

  testWidgets('selected-day timeline shows all-day work events', (
    tester,
  ) async {
    const day = CivilDate(2026, 11, 24);
    final dayOff = ScheduleItem(
      id: 'qa-week-day-off',
      kind: ScheduleKind.work,
      title: 'QA day off',
      startDate: day,
      intervals: const [],
      timeZoneId: 'America/Barbados',
      workCategory: WorkCategory.dayOff,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: WeekGrid(
            weekStart: const CivilDate(2026, 11, 23),
            focusDate: day,
            occurrences: [EventOccurrence(item: dayOff, date: day)],
            conflictedIds: const {},
            use24Hour: false,
            onSelect: (_) {},
            onFocusDateChanged: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Tuesday, November 24, 2026 · 1 event'), findsOneWidget);
    expect(find.text('All day'), findsOneWidget);
    expect(find.text('QA day off'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('week timeline hour labels include AM and PM', (tester) async {
    const weekStart = CivilDate(2026, 11, 2);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: WeekGrid(
            weekStart: weekStart,
            focusDate: weekStart.addDays(2),
            occurrences: const [],
            conflictedIds: const {},
            use24Hour: false,
            onSelect: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('6 AM').hitTestable(), findsOneWidget);
    expect(find.text('12 PM').hitTestable(), findsOneWidget);
    expect(find.text('06').hitTestable(), findsNothing);
  });

  testWidgets('timeline axis follows system and explicit time preferences', (
    tester,
  ) async {
    const day = CivilDate(2026, 11, 2);
    for (final setting in <(bool?, bool, bool)>[
      (null, true, true),
      (null, false, false),
      (true, false, true),
      (false, true, false),
    ]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: MediaQuery(
            data: MediaQueryData(alwaysUse24HourFormat: setting.$2),
            child: Builder(
              builder: (context) => Scaffold(
                body: WeekGrid(
                  weekStart: day,
                  focusDate: day,
                  occurrences: const [],
                  conflictedIds: const {},
                  use24Hour: preferenceUses24Hour(
                    AppPreferences(use24HourTime: setting.$1),
                    context,
                  ),
                  onSelect: (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(setting.$3 ? '00:00' : '12 AM'), findsOneWidget);
      expect(find.text(setting.$3 ? '12:00' : '12 PM'), findsOneWidget);
      expect(find.text(setting.$3 ? '14:00' : '2 PM'), findsOneWidget);
      expect(find.text(setting.$3 ? '2 PM' : '14:00'), findsNothing);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('week hour labels stay on one line at 130 percent text scale', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const weekStart = CivilDate(2026, 11, 2);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.3)),
          child: Scaffold(
            body: WeekGrid(
              weekStart: weekStart,
              focusDate: weekStart.addDays(2),
              occurrences: const [],
              conflictedIds: const {},
              use24Hour: false,
              onSelect: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('10 AM'), findsOneWidget);
    expect(tester.getSize(find.text('10 AM')).height, lessThan(36));
    expect(tester.takeException(), isNull);
  });

  testWidgets('week day headers do not overflow at 130 percent text scale', (
    tester,
  ) async {
    const weekStart = CivilDate(2026, 11, 9);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.3)),
          child: Scaffold(
            body: WeekGrid(
              weekStart: weekStart,
              focusDate: weekStart.addDays(6),
              occurrences: const [],
              conflictedIds: const {},
              use24Hour: false,
              onSelect: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      tester.getSize(find.byKey(const Key('week-day-header'))).height,
      greaterThanOrEqualTo(83.2),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('week day headers do not overflow at 175 percent text scale', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const weekStart = CivilDate(2026, 11, 9);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.75)),
          child: Scaffold(
            body: WeekGrid(
              weekStart: weekStart,
              focusDate: weekStart.addDays(6),
              occurrences: const [],
              conflictedIds: const {},
              use24Hour: false,
              onSelect: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      tester.getSize(find.byKey(const Key('week-day-header'))).height,
      greaterThanOrEqualTo(126),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('short events expose date and interval to screen readers', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    const day = CivilDate(2026, 11, 4);
    final shortClass = ScheduleItem(
      id: 'qa-short-class',
      kind: ScheduleKind.classSession,
      title: 'QA short class',
      startDate: day,
      intervals: [EventInterval.sameDay(startMinute: 545, endMinute: 560)],
      timeZoneId: 'America/Barbados',
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: WeekGrid(
            weekStart: const CivilDate(2026, 11, 2),
            focusDate: day,
            occurrences: [EventOccurrence(item: shortClass, date: day)],
            conflictedIds: const {},
            use24Hour: false,
            onSelect: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    const expectedLabel =
        'School: QA short class, Wednesday, November 4, 2026, '
        '9:05 AM – 9:20 AM';
    final event = tester.getSemantics(find.bySemanticsLabel(expectedLabel));
    expect(event.label, expectedLabel);
    expect(event.getSemanticsData().flagsCollection.isButton, isTrue);
    expect(find.text('9:05 AM – 9:20 AM'), findsNothing);
    expect(tester.takeException(), isNull);
    semantics.dispose();
  });

  testWidgets('horizontal week scrolling keeps day headers aligned', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const weekStart = CivilDate(2026, 11, 2);
    final sunday = weekStart.addDays(6);
    final sundayClass = ScheduleItem(
      id: 'synthetic-sunday-class',
      kind: ScheduleKind.classSession,
      title: 'QA Sunday class',
      startDate: sunday,
      intervals: [
        EventInterval.sameDay(startMinute: 10 * 60, endMinute: 11 * 60),
      ],
      timeZoneId: 'America/Barbados',
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: WeekGrid(
            weekStart: weekStart,
            focusDate: weekStart,
            occurrences: [EventOccurrence(item: sundayClass, date: sunday)],
            conflictedIds: const {},
            use24Hour: false,
            onSelect: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      tester
          .widget<SingleChildScrollView>(
            find.byKey(const Key('week-grid-horizontal-scroll')),
          )
          .dragStartBehavior,
      DragStartBehavior.down,
    );
    expect(
      tester
          .widget<SingleChildScrollView>(
            find.byKey(const Key('week-day-header-scroll')),
          )
          .dragStartBehavior,
      DragStartBehavior.down,
    );

    expect(find.text('Sun').hitTestable(), findsNothing);
    await tester.dragFrom(const Offset(320, 380), const Offset(-750, 0));
    await tester.pumpAndSettle();

    expect(find.text('Sun').hitTestable(), findsOneWidget);
    expect(find.text('QA Sunday class').hitTestable(), findsOneWidget);
    expect(find.text('8 AM').hitTestable(), findsOneWidget);
    expect(find.text('12 PM').hitTestable(), findsOneWidget);
  });

  testWidgets('initially centers the focused day and its event on a phone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const weekStart = CivilDate(2026, 11, 2);
    final friday = weekStart.addDays(4);
    final fridayShift = ScheduleItem(
      id: 'focused-friday-shift',
      kind: ScheduleKind.work,
      title: 'QA Friday shift',
      startDate: friday,
      intervals: [
        EventInterval.sameDay(startMinute: 9 * 60, endMinute: 11 * 60),
      ],
      timeZoneId: 'America/Barbados',
    );
    final earlierWeekShift = ScheduleItem(
      id: 'earlier-week-shift',
      kind: ScheduleKind.work,
      title: 'QA Monday early shift',
      startDate: weekStart,
      intervals: [
        EventInterval.sameDay(startMinute: 4 * 60, endMinute: 6 * 60),
      ],
      timeZoneId: 'America/Barbados',
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: WeekGrid(
            weekStart: weekStart,
            focusDate: friday,
            occurrences: [
              EventOccurrence(item: earlierWeekShift, date: weekStart),
              EventOccurrence(item: fridayShift, date: friday),
            ],
            conflictedIds: const {},
            use24Hour: false,
            onSelect: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final header = tester.widget<SingleChildScrollView>(
      find.byKey(const Key('week-day-header-scroll')),
    );
    final grid = tester.widget<SingleChildScrollView>(
      find.byKey(const Key('week-grid-horizontal-scroll')),
    );
    expect(header.controller!.position.pixels, greaterThan(0));
    expect(
      header.controller!.position.pixels,
      closeTo(grid.controller!.position.pixels, 0.5),
    );
    expect(find.text('Fri').hitTestable(), findsOneWidget);
    expect(find.text(fridayShift.title).hitTestable(), findsOneWidget);
    expect(find.text('9:00 AM – 11:00 AM').hitTestable(), findsOneWidget);
    expect(
      tester
          .widget<SingleChildScrollView>(
            find.byKey(const Key('week-grid-time-scroll')),
          )
          .controller!
          .position
          .pixels,
      closeTo(8 * 52, 1),
      reason: 'the focused Friday event should set the opening timeline',
    );
    final eventTitle = tester.widget<Text>(find.text(fridayShift.title));
    expect(eventTitle.maxLines, 3);
    expect(eventTitle.softWrap, isTrue);
  });

  testWidgets('long selected-day event title uses the available block space', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const day = CivilDate(2026, 11, 24);
    final shift = ScheduleItem(
      id: 'long-selected-day-shift',
      kind: ScheduleKind.work,
      title: 'Synthetic ramp department shift',
      startDate: day,
      intervals: [
        EventInterval.sameDay(startMinute: 9 * 60, endMinute: 17 * 60),
      ],
      timeZoneId: 'America/Barbados',
    );
    EventOccurrence? selected;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: WeekGrid(
            weekStart: const CivilDate(2026, 11, 23),
            focusDate: day,
            occurrences: [EventOccurrence(item: shift, date: day)],
            conflictedIds: const {},
            use24Hour: false,
            onSelect: (occurrence) => selected = occurrence,
            onFocusDateChanged: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final title = tester.widget<Text>(find.text(shift.title));
    expect(title.maxLines, isNull);
    expect(title.softWrap, isTrue);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text(shift.title));
    expect(selected?.item.id, shift.id);
  });

  testWidgets('lets users scroll to earlier days from a Sunday focus', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const weekStart = CivilDate(2026, 11, 9);
    final thursday = weekStart.addDays(3);
    final sunday = weekStart.addDays(6);
    final earlyShift = ScheduleItem(
      id: 'qa-early-week-shift',
      kind: ScheduleKind.work,
      title: 'QA Thursday 08:30 shift',
      startDate: thursday,
      intervals: [
        EventInterval.sameDay(startMinute: 8 * 60 + 30, endMinute: 16 * 60),
      ],
      timeZoneId: 'America/Barbados',
    );
    final sundayShift = ScheduleItem(
      id: 'qa-sunday-shift',
      kind: ScheduleKind.work,
      title: 'QA Sunday 10:00 shift',
      startDate: sunday,
      intervals: [
        EventInterval.sameDay(startMinute: 10 * 60, endMinute: 17 * 60),
      ],
      timeZoneId: 'America/Barbados',
    );
    EventOccurrence? selected;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: WeekGrid(
            weekStart: weekStart,
            focusDate: sunday,
            occurrences: [
              EventOccurrence(item: earlyShift, date: thursday),
              EventOccurrence(item: sundayShift, date: sunday),
            ],
            conflictedIds: const {},
            use24Hour: false,
            onSelect: (occurrence) => selected = occurrence,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text(sundayShift.title).hitTestable(), findsOneWidget);
    final grid = tester.widget<SingleChildScrollView>(
      find.byKey(const Key('week-grid-horizontal-scroll')),
    );
    grid.controller!.jumpTo(3 * 156);
    await tester.pumpAndSettle();

    final header = tester.widget<SingleChildScrollView>(
      find.byKey(const Key('week-day-header-scroll')),
    );
    expect(
      header.controller!.position.pixels,
      closeTo(grid.controller!.position.pixels, .5),
      reason: 'the weekday header follows the horizontally scrolled grid',
    );

    // The focused Sunday opens the time axis at 9 AM; Thursday starts at
    // 8:30 AM, so scroll the shared time axis slightly earlier to expose its
    // title fully before checking that it can be selected.
    final timeGrid = tester.widget<SingleChildScrollView>(
      find.byKey(const Key('week-grid-time-scroll')),
    );
    timeGrid.controller!.jumpTo(7 * 52);
    await tester.pumpAndSettle();
    expect(find.text(earlyShift.title).hitTestable(), findsOneWidget);
    await tester.tap(find.text(earlyShift.title));
    expect(selected?.item.id, earlyShift.id);
  });
  testWidgets('landscape week keeps a Sunday shift readable and tappable', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(834, 411);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const weekStart = CivilDate(2026, 11, 2);
    final sunday = weekStart.addDays(6);
    final shift = ScheduleItem(
      id: 'landscape-sunday-shift',
      kind: ScheduleKind.work,
      title: 'QALandscape64',
      startDate: sunday,
      intervals: [
        EventInterval.sameDay(startMinute: 9 * 60, endMinute: 17 * 60),
      ],
      timeZoneId: 'America/Barbados',
    );
    var selected = false;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: WeekGrid(
            weekStart: weekStart,
            focusDate: sunday,
            occurrences: [EventOccurrence(item: shift, date: sunday)],
            conflictedIds: const {},
            use24Hour: false,
            onSelect: (_) => selected = true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Sun').hitTestable(), findsOneWidget);
    expect(find.text('9a–5p').hitTestable(), findsOneWidget);
    final title = tester.widget<Text>(
      find.byWidgetPredicate(
        (widget) => widget is Text && widget.data == shift.title,
      ),
    );
    expect(title.maxLines, 3);
    await tester.tap(find.text('9a–5p'));
    expect(selected, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('late focused-day events remain visible without an overscroll', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const weekStart = CivilDate(2026, 11, 2);
    final saturday = weekStart.addDays(5);
    final lateShift = ScheduleItem(
      id: 'late-focused-day-shift',
      kind: ScheduleKind.work,
      title: 'QA late shift',
      startDate: saturday,
      intervals: [
        EventInterval.sameDay(startMinute: 23 * 60, endMinute: 23 * 60 + 45),
      ],
      timeZoneId: 'America/Barbados',
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: WeekGrid(
            weekStart: weekStart,
            focusDate: saturday,
            occurrences: [EventOccurrence(item: lateShift, date: saturday)],
            conflictedIds: const {},
            use24Hour: true,
            onSelect: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final timeGrid = tester.widget<SingleChildScrollView>(
      find.byKey(const Key('week-grid-time-scroll')),
    );
    final position = timeGrid.controller!.position;
    expect(position.pixels, lessThanOrEqualTo(position.maxScrollExtent));
    expect(find.text(lateShift.title).hitTestable(), findsOneWidget);
  });

  testWidgets('shows an overnight continuation before dawn on the next day', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const weekStart = CivilDate(2026, 11, 2);
    final friday = weekStart.addDays(4);
    final saturday = friday.addDays(1);
    final overnightShift = ScheduleItem(
      id: 'overnight-continuation',
      kind: ScheduleKind.work,
      title: 'QA overnight shift',
      startDate: friday,
      intervals: [
        EventInterval.overnight(startMinute: 21 * 60, endMinute: 3 * 60),
      ],
      timeZoneId: 'America/Barbados',
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: WeekGrid(
            weekStart: weekStart,
            focusDate: saturday,
            occurrences: [EventOccurrence(item: overnightShift, date: friday)],
            conflictedIds: const {},
            use24Hour: true,
            onSelect: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('00:00 – 03:00').hitTestable(), findsOneWidget);
    expect(find.text('QA overnight shift').hitTestable(), findsOneWidget);
  });

  testWidgets('year-end overnight halves open the same occurrence', (
    tester,
  ) async {
    const start = CivilDate(2026, 12, 31);
    final occurrence = EventOccurrence(
      date: start,
      item: ScheduleItem(
        id: 'year-end',
        kind: ScheduleKind.work,
        title: 'Year-end duty',
        startDate: start,
        intervals: [
          EventInterval.overnight(startMinute: 21 * 60, endMinute: 3 * 60),
        ],
        timeZoneId: 'America/Barbados',
      ),
    );
    final selections = <EventOccurrence>[];
    for (final day in [start, start.addDays(1)]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: WeekGrid(
              key: ValueKey(day),
              weekStart: const CivilDate(2026, 12, 28),
              focusDate: day,
              occurrences: [occurrence],
              conflictedIds: const {},
              use24Hour: true,
              onFocusDateChanged: (_) {},
              onSelect: selections.add,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final label = day == start ? 'Continues tomorrow' : 'From previous day';
      expect(find.text(label).hitTestable(), findsOneWidget);
      await tester.tap(find.text(label));
      expect(selections.last, same(occurrence));
      expect(tester.takeException(), isNull);
    }
    expect(selections, hasLength(2));
  });

  testWidgets('selected date markers distinguish day off and conflict', (
    tester,
  ) async {
    const date = CivilDate(2028, 2, 29);
    final item = ScheduleItem(
      id: 'off',
      kind: ScheduleKind.work,
      title: 'Day off',
      startDate: date,
      isDayOff: true,
      intervals: const [],
      timeZoneId: 'America/Barbados',
    );
    final theme = AppTheme.light();
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: CalendarDateMarkers(
          events: [EventOccurrence(item: item, date: date)],
          conflict: true,
          onPrimary: true,
        ),
      ),
    );
    for (final icon in [Icons.remove_circle_outline_rounded, Icons.warning_rounded]) {
      expect(tester.widget<Icon>(find.byIcon(icon)).color, theme.colorScheme.onPrimary);
    }
  });

  testWidgets('keeps split-shift intervals as separate timeline blocks', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const day = CivilDate(2026, 11, 24);
    final splitShift = ScheduleItem(
      id: 'synthetic-split-shift',
      kind: ScheduleKind.work,
      title: 'Synthetic split shift',
      startDate: day,
      intervals: [
        EventInterval.sameDay(startMinute: 9 * 60, endMinute: 12 * 60),
        EventInterval.sameDay(startMinute: 15 * 60, endMinute: 18 * 60),
      ],
      timeZoneId: 'America/Barbados',
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: WeekGrid(
            weekStart: const CivilDate(2026, 11, 23),
            focusDate: day,
            occurrences: [EventOccurrence(item: splitShift, date: day)],
            conflictedIds: const {},
            use24Hour: true,
            onSelect: (_) {},
            onFocusDateChanged: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final morningBlock = find.byKey(
      Key('week-event-synthetic-split-shift-$day-540'),
    );
    final afternoonBlock = find.byKey(
      Key('week-event-synthetic-split-shift-$day-900'),
    );
    expect(morningBlock, findsOneWidget);
    expect(afternoonBlock, findsOneWidget);
    expect(
      tester.getTopLeft(afternoonBlock).dy,
      greaterThan(tester.getTopLeft(morningBlock).dy),
    );
    expect(find.text('09:00 – 12:00'), findsOneWidget);
    expect(find.text('15:00 – 18:00'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('overlapping events render in separate selectable lanes', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(700, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final today = CivilDate.fromDateTime(DateTime.now());
    final monday = today.addDays(1 - today.weekday);
    final firstDay = today;
    ScheduleItem event(String id, int start) => ScheduleItem(
      id: id,
      kind: ScheduleKind.work,
      title: id,
      startDate: firstDay,
      intervals: [
        EventInterval.sameDay(startMinute: start, endMinute: start + 120),
      ],
      timeZoneId: 'America/Barbados',
    );
    final first = event('Overlapping shift A', 9 * 60);
    final second = event('Overlapping shift B', 9 * 60 + 30);
    final selected = <String>[];

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: WeekGrid(
            weekStart: monday,
            focusDate: today,
            occurrences: [
              EventOccurrence(item: first, date: firstDay),
              EventOccurrence(item: second, date: firstDay),
            ],
            conflictedIds: const {},
            use24Hour: false,
            onSelect: (occurrence) => selected.add(occurrence.item.id),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final firstLane = find.byKey(
      Key('week-event-${first.id}-$firstDay-${9 * 60}'),
    );
    final secondLane = find.byKey(
      Key('week-event-${second.id}-$firstDay-${9 * 60 + 30}'),
    );
    expect(firstLane, findsOneWidget);
    expect(secondLane, findsOneWidget);
    expect(firstLane.hitTestable(), findsOneWidget);
    expect(secondLane.hitTestable(), findsOneWidget);
    expect(
      tester.getTopLeft(firstLane).dx,
      lessThan(tester.getTopLeft(secondLane).dx),
    );
    await tester.tap(secondLane);
    await tester.pumpAndSettle();
    expect(selected, [second.id]);
    expect(
      tester
          .widget<SingleChildScrollView>(
            find.byKey(const Key('week-grid-time-scroll')),
          )
          .controller!
          .position
          .pixels,
      greaterThan(0),
    );
  });

  testWidgets('narrow conflicted overlap lanes do not overflow', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(393, 873);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final today = CivilDate.fromDateTime(DateTime.now());
    final monday = today.addDays(1 - today.weekday);
    ScheduleItem event(String id) => ScheduleItem(
      id: id,
      kind: ScheduleKind.work,
      title: 'Synthetic overlap $id',
      startDate: today,
      intervals: [
        EventInterval.sameDay(startMinute: 9 * 60, endMinute: 10 * 60 + 30),
      ],
      timeZoneId: 'America/Barbados',
    );
    final events = [
      event('QA lane one'),
      event('QA lane two'),
      event('QA lane three'),
    ];

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.3)),
          child: Scaffold(
            body: WeekGrid(
              weekStart: monday,
              focusDate: today,
              occurrences: [
                for (final item in events)
                  EventOccurrence(item: item, date: today),
              ],
              conflictedIds: {for (final item in events) item.id},
              use24Hour: false,
              onSelect: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final narrowLane = find.byKey(
      Key('week-event-${events.first.id}-$today-${9 * 60}'),
    );
    expect(tester.getSize(narrowLane).width, lessThan(72));
    expect(tester.getSize(narrowLane).height, closeTo(62, 2));
    final narrowIcon = find.descendant(
      of: narrowLane,
      matching: find.byType(ShiftIcon),
    );
    expect(narrowIcon, findsOneWidget);
    expect(
      tester.getTopLeft(narrowIcon).dy,
      lessThan(tester.getTopLeft(narrowLane).dy + 12),
      reason:
          'A long overlap must keep its category icon visible near the '
          'top of the lane while the timeline is scrolled below its start.',
    );
    final conflictBadge = find.descendant(
      of: narrowLane,
      matching: find.byIcon(Icons.warning_amber_rounded),
    );
    expect(conflictBadge, findsOneWidget);
    expect(
      tester.getTopLeft(conflictBadge).dy,
      lessThan(tester.getTopLeft(narrowLane).dy + 12),
    );
    expect(
      find.descendant(of: narrowLane, matching: find.text(events.first.title)),
      findsNothing,
    );
    expect(
      tester.getSemantics(narrowLane).label,
      allOf(contains(events.first.title), contains('schedule conflict')),
    );
    expect(tester.takeException(), isNull);
    for (final item in events) {
      expect(
        find.byKey(Key('week-event-${item.id}-$today-${9 * 60}')),
        findsOneWidget,
      );
    }
  });

  testWidgets('enlarged text compacts short selected-day overlap lanes', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(393, 873);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const day = CivilDate(2026, 12, 15);
    final events = [
      for (var index = 0; index < 4; index++)
        ScheduleItem(
          id: 'qa-large-overlap-$index',
          kind: ScheduleKind.work,
          title: 'Synthetic overlap $index',
          startDate: day,
          intervals: [
            EventInterval.sameDay(startMinute: 9 * 60, endMinute: 10 * 60 + 30),
          ],
          timeZoneId: 'America/Barbados',
        ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.3)),
          child: Scaffold(
            body: WeekGrid(
              weekStart: day.addDays(1 - day.weekday),
              focusDate: day,
              occurrences: [
                for (final item in events)
                  EventOccurrence(item: item, date: day),
              ],
              conflictedIds: {for (final item in events) item.id},
              use24Hour: false,
              onSelect: (_) {},
              onFocusDateChanged: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final lane = find.byKey(
      Key('week-event-${events.first.id}-$day-${9 * 60}'),
    );
    expect(lane, findsOneWidget);
    expect(
      find.descendant(
        of: lane,
        matching: find.byIcon(Icons.warning_amber_rounded),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('chained overlaps stay visible and reuse a released lane', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final today = CivilDate.fromDateTime(DateTime.now());
    final monday = today.addDays(1 - today.weekday);
    ScheduleItem event(String id, int start, int duration) => ScheduleItem(
      id: id,
      kind: ScheduleKind.work,
      title: id,
      startDate: today,
      intervals: [
        EventInterval.sameDay(startMinute: start, endMinute: start + duration),
      ],
      timeZoneId: 'America/Barbados',
    );
    final first = event('QA chained overlap A', 9 * 60, 90);
    final second = event('QA chained overlap B', 9 * 60 + 30, 90);
    final third = event('QA chained overlap C', 10 * 60 + 30, 90);
    final selected = <String>[];

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: WeekGrid(
            weekStart: monday,
            focusDate: today,
            occurrences: [
              EventOccurrence(item: first, date: today),
              EventOccurrence(item: second, date: today),
              EventOccurrence(item: third, date: today),
            ],
            conflictedIds: {first.id, second.id},
            use24Hour: false,
            onSelect: (occurrence) => selected.add(occurrence.item.id),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final firstLane = find.byKey(
      Key('week-event-${first.id}-$today-${9 * 60}'),
    );
    final secondLane = find.byKey(
      Key('week-event-${second.id}-$today-${9 * 60 + 30}'),
    );
    final thirdLane = find.byKey(
      Key('week-event-${third.id}-$today-${10 * 60 + 30}'),
    );
    expect(firstLane, findsOneWidget);
    expect(secondLane, findsOneWidget);
    expect(thirdLane, findsOneWidget);
    expect(find.text('2 overlapping events'), findsNothing);
    expect(
      tester.getTopLeft(firstLane).dx,
      lessThan(tester.getTopLeft(secondLane).dx),
    );
    expect(tester.getTopLeft(firstLane).dx, tester.getTopLeft(thirdLane).dx);
    await tester.tap(firstLane);
    await tester.pumpAndSettle();
    expect(selected, [first.id]);
  });

  testWidgets(
    'nested overlaps keep the longest event visible in its own lane',
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final today = CivilDate.fromDateTime(DateTime.now());
      final monday = today.addDays(1 - today.weekday);
      ScheduleItem event(String id, int start, int end) => ScheduleItem(
        id: id,
        kind: ScheduleKind.work,
        title: id,
        startDate: today,
        intervals: [EventInterval.sameDay(startMinute: start, endMinute: end)],
        timeZoneId: 'America/Barbados',
      );
      final events = [
        event('QA nested long event', 9 * 60, 17 * 60),
        event('QA nested short event', 10 * 60, 12 * 60),
      ];

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: WeekGrid(
              weekStart: monday,
              focusDate: today,
              occurrences: [
                for (final item in events)
                  EventOccurrence(item: item, date: today),
              ],
              conflictedIds: const {},
              use24Hour: false,
              onSelect: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final longest = find.byKey(
        Key('week-event-${events[0].id}-$today-${9 * 60}'),
      );
      final nested = find.byKey(
        Key('week-event-${events[1].id}-$today-${10 * 60}'),
      );
      expect(longest, findsOneWidget);
      expect(nested, findsOneWidget);
      expect(
        tester.getTopLeft(longest).dx,
        lessThan(tester.getTopLeft(nested).dx),
      );
      expect(find.byIcon(Icons.warning_amber_rounded), findsNothing);
    },
  );

  testWidgets('adjacent intervals do not create overlap lanes', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final today = CivilDate.fromDateTime(DateTime.now());
    final monday = today.addDays(1 - today.weekday);
    ScheduleItem event(String id, int start) => ScheduleItem(
      id: id,
      kind: ScheduleKind.work,
      title: id,
      startDate: today,
      intervals: [
        EventInterval.sameDay(startMinute: start, endMinute: start + 60),
      ],
      timeZoneId: 'America/Barbados',
    );
    final first = event('QA adjacent first', 9 * 60);
    final next = event('QA adjacent next', 10 * 60);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: WeekGrid(
            weekStart: monday,
            focusDate: today,
            occurrences: [
              EventOccurrence(item: first, date: today),
              EventOccurrence(item: next, date: today),
            ],
            conflictedIds: const {},
            use24Hour: true,
            onSelect: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final firstBlock = find.byKey(
      Key('week-event-${first.id}-$today-${9 * 60}'),
    );
    final nextBlock = find.byKey(
      Key('week-event-${next.id}-$today-${10 * 60}'),
    );
    expect(firstBlock, findsOneWidget);
    expect(nextBlock, findsOneWidget);
    expect(tester.getTopLeft(firstBlock).dx, tester.getTopLeft(nextBlock).dx);
  });

  testWidgets('short timeline events keep a compact visible label', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(420, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final today = CivilDate.fromDateTime(DateTime.now());
    final monday = today.addDays(1 - today.weekday);
    final item = ScheduleItem(
      id: 'brief-duty',
      kind: ScheduleKind.work,
      title: 'Brief duty',
      startDate: today,
      intervals: [
        EventInterval.sameDay(startMinute: 9 * 60, endMinute: 9 * 60 + 15),
      ],
      timeZoneId: 'America/Barbados',
    );
    final selected = <String>[];

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: WeekGrid(
            weekStart: monday,
            focusDate: today,
            occurrences: [EventOccurrence(item: item, date: today)],
            conflictedIds: const {},
            use24Hour: false,
            onSelect: (occurrence) => selected.add(occurrence.item.id),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final label = find.text('Brief duty');
    expect(label, findsOneWidget);
    expect(label.hitTestable(), findsOneWidget);
    expect(tester.widget<Text>(label).style?.fontSize, 12);
    await tester.tap(label);
    expect(selected, contains(item.id));
  });

  testWidgets('day header opens the full day agenda for dense week cells', (
    tester,
  ) async {
    const weekStart = CivilDate(2026, 11, 2);
    const day = CivilDate(2026, 11, 4);
    final item = ScheduleItem(
      id: 'dense-day-event',
      kind: ScheduleKind.work,
      title: 'QA dense day shift',
      startDate: day,
      intervals: [
        EventInterval.sameDay(startMinute: 9 * 60, endMinute: 17 * 60),
      ],
      timeZoneId: 'America/Barbados',
    );
    final selected = <String>[];

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: WeekGrid(
            weekStart: weekStart,
            focusDate: day,
            occurrences: [EventOccurrence(item: item, date: day)],
            conflictedIds: const {},
            use24Hour: false,
            onSelect: (occurrence) => selected.add(occurrence.item.id),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Wed'));
    await tester.pumpAndSettle();
    expect(find.text('Wednesday, November 4, 2026'), findsOneWidget);
    final agendaEvent = find.text(item.title).last;
    expect(agendaEvent, findsOneWidget);
    await tester.tap(agendaEvent);
    await tester.pumpAndSettle();
    expect(selected, contains(item.id));
  });
}
