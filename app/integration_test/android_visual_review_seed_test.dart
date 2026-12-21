import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shift_study/application/dependencies.dart';
import 'package:shift_study/data/preferences_repository.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/presentation/app.dart';
import 'package:shift_study/presentation/app_theme.dart';
import 'package:shift_study/presentation/screens/schedule_pages.dart';
import 'package:shift_study/presentation/widgets/study_shift_navigation_bar.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'renders the populated Calendar page on the isolated review flavor',
    (tester) async {
      final semanticsHandle = tester.ensureSemantics();
      final container = ProviderContainer();
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: SizedBox.shrink()),
        ),
      );

      final repository = container.read(scheduleRepositoryProvider);
      final database = container.read(scheduleDatabaseProvider);
      final workSessionRows = database.workSessionRows;
      await (database.delete(
        workSessionRows,
      )..where((row) => row.title.equals('QA Review Seed active shift'))).go();
      final oldQaItems = (await repository.getItems()).where(
        (item) => item.id.startsWith('qa-week-'),
      );
      for (final item in oldQaItems) {
        await repository.delete(item.id);
      }
      addTearDown(() async {
        await (database.delete(workSessionRows)
              ..where((row) => row.title.equals('QA Review Seed active shift')))
            .go();
        final savedItems = await repository.getItems();
        for (final item in savedItems.where(
          (item) => item.id.startsWith('qa-week-'),
        )) {
          await repository.delete(item.id);
        }
        await container
            .read(widgetSnapshotPublisherProvider)
            .publish(await repository.getItems(), DateTime.now());
        container.dispose();
      });

      final now = DateTime.now();
      final today = CivilDate.fromDateTime(now);
      final yesterday = today.addDays(-1);
      final tomorrow = today.addDays(1);
      final nowMinute = now.hour * 60 + now.minute;
      final activeShiftStartMinute = (nowMinute - 60).clamp(0, 1438);
      final activeShiftEndTotalMinute = nowMinute + 120;
      final activeShiftEndMinute = activeShiftEndTotalMinute % 1440;
      final activeShiftEndDayOffset = activeShiftEndTotalMinute >= 1440 ? 1 : 0;
      const zone = 'America/Barbados';
      final fixtures = [
        ScheduleItem(
          id: 'qa-week-ramp',
          kind: ScheduleKind.work,
          title: 'QA ramp shift',
          startDate: today,
          timeZoneId: zone,
          intervals: [
            EventInterval.sameDay(startMinute: 9 * 60, endMinute: 17 * 60),
          ],
          code: 'QA1',
        ),
        ScheduleItem(
          id: 'qa-week-active-shift',
          kind: ScheduleKind.work,
          title: 'QA Review Seed active shift',
          workCategory: WorkCategory.shift,
          startDate: today,
          timeZoneId: zone,
          intervals: [
            EventInterval(
              startDayOffset: 0,
              startMinute: activeShiftStartMinute,
              endMinute: activeShiftEndMinute,
              endDayOffset: activeShiftEndDayOffset,
            ),
          ],
          code: 'QAACTIVE',
        ),
        ScheduleItem(
          id: 'qa-week-completed-shift',
          kind: ScheduleKind.work,
          title: 'QA Review Seed completed shift',
          workCategory: WorkCategory.shift,
          startDate: yesterday,
          timeZoneId: zone,
          intervals: [
            EventInterval.sameDay(startMinute: 9 * 60, endMinute: 17 * 60),
          ],
          isCompleted: true,
          code: 'QACOMPLETE',
        ),
        ScheduleItem(
          id: 'qa-week-overnight-shift',
          kind: ScheduleKind.work,
          title: 'QA overnight shift',
          workCategory: WorkCategory.shift,
          startDate: today,
          timeZoneId: zone,
          intervals: [
            EventInterval(
              startDayOffset: 0,
              startMinute: 21 * 60,
              endMinute: 5 * 60,
              endDayOffset: 1,
            ),
          ],
          code: 'QAOVERNIGHT',
        ),
        ScheduleItem(
          id: 'qa-week-overlap',
          kind: ScheduleKind.work,
          title: 'QA overlap shift',
          startDate: today,
          timeZoneId: zone,
          intervals: [
            EventInterval.sameDay(
              startMinute: 10 * 60 + 30,
              endMinute: 14 * 60 + 30,
            ),
          ],
          code: 'QA2',
        ),
        ScheduleItem(
          id: 'qa-week-class',
          kind: ScheduleKind.classSession,
          title: 'QA Aviation Safety',
          startDate: today,
          timeZoneId: zone,
          intervals: [
            EventInterval.sameDay(
              startMinute: 11 * 60 + 30,
              endMinute: 13 * 60,
            ),
          ],
          location: 'QA room',
        ),
        ScheduleItem(
          id: 'qa-week-future-class',
          kind: ScheduleKind.classSession,
          title: 'QA next-day lecture',
          startDate: tomorrow,
          timeZoneId: zone,
          intervals: [
            EventInterval.sameDay(startMinute: 9 * 60, endMinute: 11 * 60),
          ],
          location: 'QA lecture room',
        ),
        ScheduleItem(
          id: 'qa-week-exam',
          kind: ScheduleKind.deadline,
          deadlineType: DeadlineType.examination,
          title: 'QA midterm exam',
          startDate: tomorrow,
          timeZoneId: zone,
          intervals: [
            EventInterval.sameDay(startMinute: 12 * 60, endMinute: 13 * 60),
          ],
        ),
        ScheduleItem(
          id: 'qa-week-existing-shift',
          kind: ScheduleKind.work,
          title: 'QA existing shift',
          startDate: today,
          timeZoneId: zone,
          intervals: [
            EventInterval.sameDay(startMinute: 9 * 60, endMinute: 17 * 60),
          ],
          code: 'QA0',
        ),
        ScheduleItem(
          id: 'qa-week-split-assignment',
          kind: ScheduleKind.work,
          title: 'QA same-day split assignment',
          startDate: tomorrow,
          timeZoneId: zone,
          intervals: [
            EventInterval.sameDay(startMinute: 10 * 60, endMinute: 12 * 60),
            EventInterval.sameDay(startMinute: 13 * 60, endMinute: 15 * 60),
          ],
          code: 'QASPLIT',
          codeMeaning: 'Synthetic same-day split assignment',
        ),
        // Two physical rows on one date deliberately remain ungrouped. The
        // directory must not invent a split-pattern relationship from a
        // matching code and date alone.
        ScheduleItem(
          id: 'qa-week-ambiguous-morning',
          kind: ScheduleKind.work,
          title: 'QA ambiguous morning row',
          startDate: today,
          timeZoneId: zone,
          intervals: [
            EventInterval.sameDay(startMinute: 6 * 60, endMinute: 9 * 60),
          ],
          employerName: 'Synthetic QA employer',
          code: 'QAAMB',
          codeMeaning: 'Synthetic ambiguous assignment',
        ),
        ScheduleItem(
          id: 'qa-week-ambiguous-evening',
          kind: ScheduleKind.work,
          title: 'QA ambiguous evening row',
          startDate: today,
          timeZoneId: zone,
          intervals: [
            EventInterval.sameDay(startMinute: 17 * 60, endMinute: 20 * 60),
          ],
          employerName: 'Synthetic QA employer',
          code: 'QAAMB',
          codeMeaning: 'Synthetic ambiguous assignment',
        ),
        ScheduleItem(
          id: 'qa-week-search-pm',
          kind: ScheduleKind.work,
          workCategory: WorkCategory.shift,
          title: 'QA PM shift',
          startDate: tomorrow,
          timeZoneId: zone,
          intervals: [
            EventInterval.sameDay(startMinute: 13 * 60, endMinute: 21 * 60),
          ],
          employerName: 'Synthetic QA employer',
          code: 'PM',
          codeMeaning: 'Synthetic afternoon shift',
        ),
        ScheduleItem(
          id: 'qa-week-search-pm2',
          kind: ScheduleKind.work,
          workCategory: WorkCategory.shift,
          title: 'QA PM2 shift',
          startDate: tomorrow.addDays(1),
          timeZoneId: zone,
          intervals: [
            EventInterval.sameDay(startMinute: 14 * 60, endMinute: 22 * 60),
          ],
          employerName: 'Synthetic QA employer',
          code: 'PM2',
          codeMeaning: 'Synthetic evening shift',
        ),
        ScheduleItem(
          id: 'qa-week-search-xpm',
          kind: ScheduleKind.work,
          workCategory: WorkCategory.shift,
          title: 'QA XPM shift',
          startDate: tomorrow.addDays(2),
          timeZoneId: zone,
          intervals: [
            EventInterval.sameDay(startMinute: 15 * 60, endMinute: 23 * 60),
          ],
          employerName: 'Synthetic QA employer',
          code: 'XPM',
          codeMeaning: 'Synthetic prefix exclusion shift',
        ),
      ];
      for (final item in fixtures) {
        await repository.save(item);
      }

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.light(),
            home: const ScheduleShell(mode: ScheduleMode.workAndSchool),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(
        find.descendant(
          of: find.byType(StudyShiftNavigationBar),
          matching: find.text('Calendar'),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      expect(
        tester
            .widget<StudyShiftNavigationBar>(
              find.byType(StudyShiftNavigationBar),
            )
            .selectedIndex,
        1,
      );
      expect(find.byTooltip('Previous week'), findsOneWidget);
      // Dense week columns render compact icons for overlapping events, with
      // the complete event title and interval available through semantics.
      expect(
        find.bySemanticsLabel(
          RegExp('Work: ${RegExp.escape('QA ramp shift')}'),
        ),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel(
          RegExp('School: ${RegExp.escape('QA Aviation Safety')}'),
        ),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(Key('week-day-${today.year}-${today.month}-${today.day}')),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      // Calendar now renders colliding occurrences in separate selectable
      // lanes rather than an expandable overlap group. The focused WeekGrid
      // tests verify lane geometry; this device check verifies each occurrence
      // remains present after selecting the day.
      for (final title in [
        'QA ramp shift',
        'QA overlap shift',
        'QA existing shift',
      ]) {
        final event = find.bySemanticsLabel(
          RegExp('Work: ${RegExp.escape(title)}'),
        );
        expect(
          event,
          findsOneWidget,
          reason: 'The selected-day timeline keeps each work occurrence accessible.',
        );
      }

      var screenshotSurfaceReady = false;
      Future<void> checkpoint(String name) async {
        // Keep route-driver output useful when a later checkpoint fails or
        // the emulator stalls; screenshots alone identify only completed steps.
        debugPrint('[QA] checkpoint=$name');
        if (!const bool.fromEnvironment('QA_CAPTURE_SCREEN')) return;
        if (!screenshotSurfaceReady) {
          await binding.convertFlutterSurfaceToImage();
          screenshotSurfaceReady = true;
        }
        await tester.pump(const Duration(milliseconds: 250));
        final screenshot = await binding.takeScreenshot(name);
        expect(screenshot, isNotEmpty, reason: 'Capture $name');
      }

      Future<void> openTab(String label) async {
        debugPrint('[QA] open-tab-begin=$label');
        const destinationOrder = ['Today', 'Calendar', 'Work', 'Study', 'More'];
        final expectedIndex = destinationOrder.indexOf(label);
        expect(expectedIndex, greaterThanOrEqualTo(0), reason: 'Known tab');
        final navigation = find.byType(StudyShiftNavigationBar);
        final visibleTab = find
            .descendant(of: navigation, matching: find.text(label))
            .hitTestable();
        expect(visibleTab, findsOneWidget, reason: '$label tab is visible');
        await tester.tap(visibleTab);
        // Some destination content has a repeating animation, so pumpAndSettle
        // can wait forever even after navigation completed. Observe the
        // authoritative selected destination with bounded frames instead.
        for (var frame = 0; frame < 8; frame++) {
          await tester.pump(const Duration(milliseconds: 100));
          final selectedIndex = tester
              .widget<StudyShiftNavigationBar>(navigation)
              .selectedIndex;
          if (selectedIndex == expectedIndex) {
            debugPrint('[QA] open-tab-selected=$label');
            // The selected index changes before the page transition finishes.
            // Wait for the destination to occupy the capture surface.
            await tester.pump(const Duration(milliseconds: 500));
            return;
          }
        }
        expect(
          tester.widget<StudyShiftNavigationBar>(navigation).selectedIndex,
          expectedIndex,
          reason: '$label should become the selected destination',
        );
      }

      await checkpoint('calendar-selected-day-overlap');

      await openTab('Work');
      expect(
        tester
            .widget<StudyShiftNavigationBar>(
              find.byType(StudyShiftNavigationBar),
            )
            .selectedIndex,
        2,
        reason: 'Work must be the selected page before opening a shift.',
      );
      await checkpoint('work-before-start');
      final activeShift = find.descendant(
        of: find.byType(WorkPage),
        matching: find.text('QA Review Seed active shift'),
      );
      await tester.ensureVisible(activeShift.first);
      expect(
        activeShift.hitTestable(),
        findsOneWidget,
        reason: 'The seeded shift must be visible in the selected Work page.',
      );
      await tester.tap(activeShift.first);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('work-session-start')), findsOneWidget);
      await checkpoint('shift-details-before-start');
      final startAction = find.byKey(const ValueKey('work-session-start'));
      await tester.ensureVisible(startAction);
      await tester.tap(startAction);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('work-session-start')), findsNothing);
      expect(
        find.byKey(const ValueKey('schedule-details-fixed-finish')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('schedule-details-more-actions')),
        findsOneWidget,
      );
      await checkpoint('shift-details-active');
      expect(find.byKey(const ValueKey('work-session-pause')), findsOneWidget);
      expect(find.text('Pause shift').hitTestable(), findsOneWidget);
      final activeSession = await container
          .read(workSessionRepositoryProvider)
          .getForOccurrence('qa-week-active-shift', today);
      expect(activeSession, isNotNull);
      expect(activeSession!.isActive, isTrue);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      // Work's primary list intentionally shows upcoming and active duties;
      // historical completed occurrences are opened from their Calendar day.
      await openTab('Calendar');
      await tester.pump(const Duration(seconds: 1));
      if (now.weekday == DateTime.monday) {
        await tester.tap(find.byTooltip('Previous week'));
        await tester.pumpAndSettle();
      }
      final completedDay = find.byKey(
        Key('week-day-${yesterday.year}-${yesterday.month}-${yesterday.day}'),
      );
      expect(
        completedDay,
        findsOneWidget,
        reason: 'Yesterday must be present in the selected Calendar week.',
      );
      expect(completedDay.hitTestable(), findsOneWidget);
      await tester.tap(completedDay.hitTestable());
      await tester.pumpAndSettle();
      final completedShift = find.text('QA Review Seed completed shift');
      expect(
        completedShift,
        findsWidgets,
        reason:
            'The synthetic completed shift must appear on its Calendar day.',
      );
      final completedShiftEvent = find.byKey(
        ValueKey('week-event-qa-week-completed-shift-$yesterday-540'),
      );
      expect(
        completedShiftEvent,
        findsOneWidget,
        reason:
            'The completed synthetic shift must expose its stable event key.',
      );
      await tester.ensureVisible(completedShiftEvent);
      await tester.tap(completedShiftEvent);
      await tester.pumpAndSettle();
      expect(find.text('Start shift'), findsNothing);
      expect(find.byKey(const ValueKey('work-session-start')), findsNothing);
      await checkpoint('shift-details-completed');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await openTab('Calendar');

      if (const bool.fromEnvironment('QA_CAPTURE_SCREEN')) {
        await checkpoint('calendar-populated-overlap');
        await openTab('Today');
        // Today is time-relative: the 9 AM ramp shift can already be past
        // when this review runs. Capture the populated destination without
        // requiring a particular earlier event to remain in its next-up list.
        await checkpoint('today-populated-overlap');
        await openTab('Work');
        expect(find.text('Work directory'), findsOneWidget);
        await checkpoint('work-populated');

        final directoryEntry = find.text('Work directory');
        await tester.ensureVisible(directoryEntry.first);
        final directoryRow = find.ancestor(
          of: directoryEntry,
          matching: find.byType(ListTile),
        );
        await tester.tap(directoryRow);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.text('Work directory'), findsOneWidget);
        final searchField = find.byKey(const ValueKey('work-code-search'));
        expect(searchField, findsOneWidget);
        Future<void> setCodeQuery(String query) async {
          final field = tester.widget<TextField>(searchField);
          field.controller!.text = query;
          field.onChanged?.call(query);
          await tester.pumpAndSettle();
        }

        await setCodeQuery('PM');
        // Retain the actual runtime state if the count differs from this
        // fixture's expected PM and PM2 codes. An assertion alone cannot
        // distinguish missing data from clipped or delayed list content.
        await checkpoint('work-directory-pm-before-count-check');
        final savedSearchCodes = (await repository.getItems())
            .where((item) => item.id.startsWith('qa-week-search-'))
            .map((item) => '${item.id}:${item.code}')
            .toList(growable: false);
        debugPrint('[QA] persisted-search-fixtures=$savedSearchCodes');
        expect(find.text('2 results'), findsOneWidget);
        // The code can appear in both the compact card heading and its
        // observed-pattern summary; the filter contract is about inclusion.
        expect(find.text('PM'), findsWidgets);
        final resultList = find.byType(ListView).last;
        for (
          var page = 0;
          page < 8 && find.text('PM2').evaluate().isEmpty;
          page++
        ) {
          await tester.drag(resultList, const Offset(0, -400));
          await tester.pump(const Duration(milliseconds: 250));
        }
        expect(find.text('PM2'), findsOneWidget);
        expect(find.text('XPM'), findsNothing);
        await checkpoint('work-directory-search-pm');
        await setCodeQuery('QASPLIT');
        expect(
          find.descendant(
            of: find.byType(Card),
            matching: find.text('QASPLIT'),
          ),
          findsOneWidget,
        );
        expect(find.text('1 observed shift pattern'), findsOneWidget);
        expect(find.textContaining('Split shift'), findsOneWidget);
        await checkpoint('work-directory-split-pattern');
        await setCodeQuery('QAAMB');
        expect(
          find.descendant(of: find.byType(Card), matching: find.text('QAAMB')),
          findsOneWidget,
        );
        expect(
          find.text('Saved time windows — pattern grouping unavailable.'),
          findsOneWidget,
        );
        await checkpoint('work-directory-ambiguous-pattern');

        // The code entry is informational. Open a specific occurrence from
        // Work and confirm the reference row stays read-only; only explicit
        // Edit opens the editor.
        await tester.binding.handlePopRoute();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byType(WorkPage), findsOneWidget);

        await openTab('Study');
        expect(find.textContaining('QA next-day lecture'), findsWidgets);
        await checkpoint('study-classes-populated');
        await tester.ensureVisible(find.text('Exams'));
        await tester.tap(find.text('Exams'));
        await tester.pumpAndSettle();
        expect(find.textContaining('QA midterm exam'), findsWidgets);
        await checkpoint('study-exams-populated');
        await openTab('More');
        expect(find.text('Home-screen widgets'), findsOneWidget);
        await checkpoint('more');
        await tester.tap(find.text('Home-screen widgets'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(
          find.text('No StudyShift widgets are on your Home screen yet.'),
          findsOneWidget,
        );
        await checkpoint('widget-management-empty');
        await tester.binding.handlePopRoute();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('Settings'), findsOneWidget);
        await tester.tap(find.text('Settings'));
        await tester.pumpAndSettle();
        expect(find.text('Appearance'), findsOneWidget);
        await checkpoint('settings');

        // Settings is a pushed page above More, so Back returns to More before
        // the main navigation can switch to Work. Never tap an offstage bar.
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('Settings'), findsOneWidget);
        await openTab('Work');
        expect(find.text('Work directory'), findsOneWidget);
        await checkpoint('work-after-settings');
      }
      semanticsHandle.dispose();
    },
  );
}
