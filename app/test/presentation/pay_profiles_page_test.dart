import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/application/dependencies.dart';
import 'package:shift_study/application/hour_facts.dart';
import 'package:shift_study/data/pay_profile_repository.dart';
import 'package:shift_study/data/preferences_repository.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/data/schedule_repository.dart';
import 'package:shift_study/data/work_overtime_repository.dart';
import 'package:shift_study/data/work_session_repository.dart';
import 'package:shift_study/domain/hour_evidence.dart';
import 'package:shift_study/domain/pay_profile.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/presentation/app_theme.dart';
import 'package:shift_study/presentation/screens/pay_profiles_page.dart';
import 'package:shift_study/presentation/screens/work_hours_page.dart';
import 'package:shift_study/presentation/widgets/schedule_details_sheet.dart';

const _day = CivilDate(2035, 4, 3);
DateTime _clock() => DateTime.utc(2035, 4, 3, 17);

final _draft = PayProfile(
  id: 'example-job',
  revision: 1,
  state: ProfileState.draft,
  employer: 'Workshop A',
  contract: 'Example contract',
  currency: 'XAA',
  zone: 'UTC',
  effective: _day,
  createdAt: _clock(),
  hourly: '13.347',
  thresholdScope: ThresholdScope.disabled,
  creditScope: CreditScope.exact,
  evidence: const {
    PayRule.hourly: RuleConfidence.reported,
    PayRule.threshold: RuleConfidence.confirmed,
    PayRule.breaks: RuleConfidence.reported,
    PayRule.rounding: RuleConfidence.confirmed,
  },
);

Future<void> _press(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  late ScheduleDatabase db;
  late PayProfileRepository profiles;
  late ProviderContainer container;
  setUp(() async {
    db = ScheduleDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [scheduleDatabaseProvider.overrideWithValue(db)],
    );
    profiles = PayProfileRepository(db, clock: _clock);
    await profiles.save(_draft);
  });
  tearDown(() async {
    container.dispose();
    await db.close();
  });

  Future<void> open(WidgetTester tester, Widget page) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(theme: AppTheme.dark(), home: page),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'activation preserves the draft and cancelling archive keeps its active revision',
    (tester) async {
      await open(
        tester,
        PayProfilesPage(clock: _clock, employers: [_draft.employer]),
      );
      expect(find.textContaining(_draft.contract), findsWidgets);
      await _press(tester, find.text('Activate'));
      expect((await profiles.profiles()).single.state, ProfileState.draft);
      await _press(tester, find.text('Confirm activation'));
      expect(find.textContaining('Active · Revision 2'), findsOneWidget);
      final history = await profiles.profiles();
      expect(history.map((p) => (p.revision, p.state)), [
        (1, ProfileState.draft),
        (2, ProfileState.active),
      ]);
      expect(history.first.toJson(), _draft.toJson());
      await _press(tester, find.text('Archive'));
      await _press(tester, find.text('Cancel'));
      expect(find.text('Archive'), findsOneWidget);
      expect(
        (await profiles.profiles()).map((p) => p.toJson()),
        history.map((p) => p.toJson()),
      );
      expect(await profiles.assignments(), isEmpty);
    },
  );

  testWidgets(
    'worked split gap agrees across detail, hours and Work after opt-in',
    (tester) async {
      final draft = PayProfile.fromJson({
        ..._draft.toJson(),
        'thresholdScope': ThresholdScope.assignment.name,
        'thresholdMinutes': 480,
        'creditScope': CreditScope.combined.name,
        'remainderMinutes': 21,
        'overtime': '1.5',
        'id': 'split-job',
      });
      await profiles.save(draft);
      final active = draft.transition(ProfileState.active, _clock());
      await profiles.save(active);
      final shift = ScheduleItem(
        id: 'two-blocks',
        title: 'Example split',
        startDate: _day,
        kind: ScheduleKind.work,
        workCategory: WorkCategory.shift,
        employerName: draft.employer,
        timeZoneId: draft.zone,
        intervals: [
          EventInterval.sameDay(startMinute: 480, endMinute: 660),
          EventInterval.sameDay(startMinute: 810, endMinute: 990),
        ],
      );
      await ScheduleRepository(db).save(shift);
      final work = WorkSessionRepository(db);
      final start = DateTime.utc(2035, 4, 3, 8);
      var minute = 304;
      DateTime live() => start.add(Duration(minutes: minute));
      await work.startScheduled(shift, _day, startedAt: start);
      await profiles.assign(
        PayAssignment(
          link: occurrenceLink(shift.id, _day),
          date: _day,
          employer: draft.employer,
          profileId: draft.id,
          profileRevision: active.revision,
          revision: 1,
          kind: AssignmentKind.ordinary,
          breakKind: BreakKind.net,
          trackOutside: true,
        ),
      );
      await open(
        tester,
        Scaffold(
          body: Consumer(
            builder: (context, ref, _) => TextButton(
              onPressed: () =>
                  showScheduleDetails(context, ref, shift, clock: live),
              child: const Text('Open detail'),
            ),
          ),
        ),
      );
      await _press(tester, find.text('Open detail'));
      final hours = find.byKey(const ValueKey('open-work-hours'));
      await tester.scrollUntilVisible(
        hours,
        180,
        scrollable: find.byType(Scrollable).first,
      );
      expect(
        find.textContaining('2h 4m worked outside roster'),
        findsOneWidget,
      );
      expect(find.textContaining('5h payable base'), findsOneWidget);
      expect(find.text('3h left on roster'), findsOneWidget);
      minute = 504;
      container.invalidate(workMinuteClock);
      await tester.pumpAndSettle();
      expect(find.text('6m left on roster'), findsOneWidget);
      expect(find.text('100%+'), findsNothing);
      expect(
        find.textContaining('2h 30m worked outside roster'),
        findsOneWidget,
      );
      expect(find.text('8h 24m worked · 6h rostered'), findsOneWidget);
      minute = 304;
      container.invalidate(workMinuteClock);
      await tester.pumpAndSettle();
      await _press(tester, hours);
      expect(find.text('5h 4m'), findsOneWidget);
      expect(find.text('2h 4m'), findsOneWidget);
      expect(find.text('Live estimate'), findsOneWidget);
      expect(find.text('5h'), findsWidgets);
      expect(find.textContaining('21 min or more'), findsOneWidget);
      final end = start.add(const Duration(minutes: 510));
      await work.finishScheduledOccurrence(shift, _day, finishedAt: end);
      await tester.pumpAndSettle();
      expect(find.text('8h 30m'), findsOneWidget);
      expect(find.text('9h'), findsOneWidget);
      expect(find.text('1h'), findsWidgets);
      expect(find.text('Live estimate'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await open(
        tester,
        Scaffold(
          body: ListView(
            children: [
              TrackedPeriodHours(start: _day, end: _day, clock: () => end),
            ],
          ),
        ),
      );
      expect(find.textContaining('9h payable base'), findsOneWidget);
      expect((await work.getAll()).single.workedDurationAt(end).inMinutes, 510);
      // Finish creates a completion marker even when no extra was logged.
      final marker = (await WorkOvertimeRepository(db).getAll()).single;
      expect(marker.isCompleted, isTrue);
      expect(marker.completedAt, end);
      expect(marker.minutes, 0);
    },
  );

  testWidgets(
    'a local estimate is only linked after preview and save, leaving tracked work intact',
    (tester) async {
      final active = _draft.transition(ProfileState.active, _clock());
      await profiles.save(active);
      final shift = ScheduleItem(
        id: 'example-shift',
        title: 'Workshop shift',
        startDate: _day,
        kind: ScheduleKind.work,
        workCategory: WorkCategory.shift,
        employerName: _draft.employer,
        timeZoneId: _draft.zone,
        intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 720)],
      );
      final schedule = ScheduleRepository(db);
      final work = WorkSessionRepository(db);
      await schedule.save(shift);
      await work.startScheduled(
        shift,
        _day,
        startedAt: DateTime.utc(2035, 4, 3, 9),
      );
      await work.finishScheduledOccurrence(
        shift,
        _day,
        finishedAt: DateTime.utc(2035, 4, 3, 12),
      );
      Future<List<HourFact>> facts() async => buildHourFacts(
        items: await schedule.getItems(),
        sessions: await work.getAll(),
        adjustments: await WorkOvertimeRepository(db).getAll(),
        preferences: const AppPreferences(),
        start: _day,
        end: _day,
        now: _clock(),
      );
      final before = await facts();
      expect(
        before.single.values[(HourCategory.regular, HourUnit.worked)],
        180,
      );
      await open(
        tester,
        Scaffold(
          body: ListView(
            children: [PayEstimatePanel(facts: before, visible: before)],
          ),
        ),
      );
      await _press(tester, find.text('Pay estimate'));
      await _press(tester, find.text('Set up estimate'));
      await _press(
        tester,
        find.byType(DropdownButtonFormField<AssignmentKind>),
      );
      await _press(tester, find.text(AssignmentKind.ordinary.label).last);
      await _press(tester, find.byType(DropdownButtonFormField<BreakKind>));
      await _press(tester, find.text(BreakKind.net.label).last);
      await tester.scrollUntilVisible(
        find.text('Preview estimate'),
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await _press(tester, find.text('Preview estimate'));
      expect(find.text('Estimate · XAA 40.04'), findsOneWidget);
      expect(await profiles.assignments(), isEmpty);
      await _press(tester, find.text('Save estimate'));
      final assignment = (await profiles.assignments()).single;
      expect(assignment.link, before.single.link);
      expect(assignment.profileId, active.id);
      expect(assignment.profileRevision, active.revision);
      expect(assignment.kind, AssignmentKind.ordinary);
      expect(assignment.breakKind, BreakKind.net);
      final after = await facts();
      expect(after.single.fingerprint, before.single.fingerprint);
      expect(after.single.values, before.single.values);
    },
  );
}
