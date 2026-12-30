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
