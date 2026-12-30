import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/application/dependencies.dart';
import 'package:shift_study/data/preferences_repository.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/domain/schedule_engine.dart';
import 'package:shift_study/presentation/app_theme.dart';
import 'package:shift_study/presentation/screens/schedule_pages.dart';
import 'package:shift_study/presentation/widgets/calendar_conflict_summary.dart';

void main() {
  const engine = ScheduleEngine();
  const date = CivilDate(2027, 3, 8);
  EventInterval slot(int start, int end) =>
      EventInterval.sameDay(startMinute: start, endMinute: end);
  ScheduleItem item(
    String id,
    ScheduleKind kind,
    List<EventInterval> intervals, {
    CivilDate day = date,
    String? zone = 'UTC',
    DeadlineType? type,
  }) => ScheduleItem(
    id: id,
    kind: kind,
    title: id,
    startDate: day,
    timeZoneId: zone,
    deadlineType: type,
    intervals: intervals,
  );

  final shift = item('Shift', ScheduleKind.work, [
    slot(480, 600),
    slot(720, 840),
  ]);
  final lecture = item('Class', ScheduleKind.classSession, [slot(555, 765)]);
  List<ScheduleConflict> conflicts(List<ScheduleItem> items) =>
      engine.conflicts(engine.expand(items, date, date));

  test('split clash sums only intersections and keeps one occurrence pair', () {
    final pair = conflicts([shift, lecture]).single;
    expect(pair.overlapDuration, const Duration(minutes: 90));
    final adjacent = item('Plan', ScheduleKind.personal, [slot(600, 720)]);
    final due = item(
      'Due',
      ScheduleKind.deadline,
      [],
      type: DeadlineType.assignment,
    );
    expect(conflicts([shift, adjacent, due]), isEmpty);
    final exam = item('Exam', ScheduleKind.deadline, [slot(585, 615)]);
    expect(
      conflicts([shift, exam]).single.overlapDuration,
      const Duration(minutes: 15),
    );
    final uncertain = item('Plan', ScheduleKind.personal, [
      slot(580, 620),
    ], zone: null);
    expect(
      conflicts([
        item('Shift', ScheduleKind.work, shift.intervals, zone: null),
        uncertain,
      ]).single.overlapDuration,
      isNull,
    );
  });

  test(
    'month excludes adjacent grid dates and retains overnight identities',
    () {
      const earlier = CivilDate(2027, 2, 28);
      const later = CivilDate(2027, 3, 1);
      final night = item('Night', ScheduleKind.work, [
        EventInterval(
          startDayOffset: 0,
          startMinute: 1380,
          endDayOffset: 1,
          endMinute: 50,
        ),
      ], day: earlier);
      final call = item('Call', ScheduleKind.personal, [
        slot(20, 60),
      ], day: later);
      final prior = item('Plan', ScheduleKind.personal, [
        slot(1400, 1420),
      ], day: earlier);
      final all = engine.conflicts(
        engine.expand([night, prior, call], earlier, later),
      );
      expect(all, hasLength(2));
      final march = monthConflictSummary(all, later).single;
      expect(march.overlapDuration, const Duration(minutes: 30));
      expect(march.first.date, earlier);
      expect(march.second.date, later);
    },
  );

  testWidgets('Calendar opens either original occurrence from the overlap', (
    tester,
  ) async {
    final pairs = conflicts([shift, lecture]);
    final opened = <EventOccurrence>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: CalendarConflictButton(conflicts: pairs, onSelect: opened.add),
        ),
      ),
    );
    for (final target in [pairs.single.first, pairs.single.second]) {
      await tester.tap(find.byTooltip('1 schedule conflict'));
      await tester.pumpAndSettle();
      expect(find.textContaining('1h 30m overlap'), findsOneWidget);
      await tester.tap(find.text('Open ${target.item.title}'));
      await tester.pumpAndSettle();
      expect(opened.last, same(target));
    }
    expect(opened, hasLength(2));
  });

  testWidgets('Week and Month keep conflicts reachable at 320dp and 2x', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          scheduleItemsProvider.overrideWith(
            (ref) => Stream.value([shift, lecture]),
          ),
          appPreferencesProvider.overrideWith(
            (ref) async => const AppPreferences(),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: Scaffold(
            body: WeekPage(focusDate: date, onFocusDateChanged: (_) {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final button = find.byTooltip('1 schedule conflict');
    expect(button.hitTestable(), findsOneWidget);
    await tester.tap(find.text('Month'));
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.textContaining('1h 30m overlap'), findsOneWidget);
    await tester.ensureVisible(find.text('Open Class'));
    expect(find.text('Open Class').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
