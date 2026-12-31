import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/application/dependencies.dart';
import 'package:shift_study/data/preferences_repository.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/presentation/app_theme.dart';
import 'package:shift_study/presentation/screens/schedule_pages.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final inter = FontLoader('Inter')
      ..addFont(rootBundle.load('assets/fonts/Inter.ttf'));
    await inter.load();
  });

  testWidgets('Month announces a single event on its date', (tester) async {
    const date = CivilDate(2030, 4, 10);
    final plan = ScheduleItem(
      id: 'one-plan',
      title: 'Return books',
      kind: ScheduleKind.personal,
      startDate: date,
      timeZoneId: 'UTC',
      intervals: [EventInterval.sameDay(startMinute: 600, endMinute: 630)],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          scheduleItemsProvider.overrideWith((ref) => Stream.value([plan])),
          appPreferencesProvider.overrideWith(
            (ref) async =>
                AppPreferences(scheduleMode: ScheduleMode.workAndSchool),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: WeekPage(focusDate: date, onFocusDateChanged: (_) {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Month'));
    await tester.pumpAndSettle();
    final target = find
        .ancestor(of: find.text('10'), matching: find.byType(InkWell))
        .first;
    expect(
      tester.getSemantics(target).label,
      matches(RegExp(r'^Wednesday, April 10, 2030, 1 event(, Today)?$')),
    );
  });

  testWidgets(
    'Month at 320dp and double text keeps dates readable and tappable',
    (tester) async {
      tester.view.physicalSize = const Size(320, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var focus = CivilDate(2026, 9, 20);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            scheduleItemsProvider.overrideWith((ref) => Stream.value([])),
            appPreferencesProvider.overrideWith(
              (ref) async =>
                  AppPreferences(scheduleMode: ScheduleMode.workAndSchool),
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
              body: StatefulBuilder(
                builder: (context, setState) => WeekPage(
                  focusDate: focus,
                  onFocusDateChanged: (date) => setState(() => focus = date),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Month'));
      await tester.pumpAndSettle();
      final heading = tester.renderObject<RenderParagraph>(
        find.descendant(
          of: find.byKey(const Key('week-range-label')),
          matching: find.byType(RichText),
        ),
      );
      final day = find.text('20');
      final target = find
          .ancestor(of: day, matching: find.byType(InkWell))
          .first;
      expect(tester.takeException(), isNull);
      expect(heading.didExceedMaxLines, isFalse);
      final monthBoxes = heading.getBoxesForSelection(
        const TextSelection(baseOffset: 0, extentOffset: 'September'.length),
      );
      expect(
        monthBoxes.map((box) => box.top).toSet(),
        hasLength(1),
        reason: 'Keep the whole month name on the same line.',
      );
      expect(tester.getSize(target).width, greaterThanOrEqualTo(48));
      expect(tester.getSize(target).height, greaterThanOrEqualTo(48));
      final sunday = RegExp(
        r'^Sunday, September 20, 2026, 0 events(, Today)?$',
      );
      expect(tester.getSemantics(target).label, matches(sunday));
      expect(day.hitTestable(), findsOneWidget);
      final scroll = find.byKey(const Key('month-grid-horizontal'));
      expect(scroll, findsOneWidget);
      expect(find.text('14').hitTestable(), findsNothing);
      await tester.drag(scroll, const Offset(180, 0));
      await tester.pumpAndSettle();
      await tester.tap(find.text('14').hitTestable());
      await tester.pumpAndSettle();
      expect(focus, CivilDate(2026, 9, 14));
      expect(find.text('Monday, September 14, 2026'), findsOneWidget);

      tester.view.physicalSize = const Size(390, 800);
      await tester.pumpAndSettle();
      expect(scroll, findsNothing);
      expect(find.text('14').hitTestable(), findsOneWidget);
      expect(day.hitTestable(), findsOneWidget);
      tester.semantics.tap(find.semantics.byLabel(sunday));
      await tester.pumpAndSettle();
      expect(focus, CivilDate(2026, 9, 20));

      tester.view.physicalSize = const Size(320, 720);
      await tester.pumpAndSettle();
      expect(day.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
