import 'package:flutter/material.dart';
import 'package:shift_study/presentation/app_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/domain/roster_association.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/domain/work_occurrence_coworkers.dart';
import 'package:shift_study/presentation/widgets/roster_team.dart';

RosterAssociation _row(
  String id,
  String code, {
  String service = '',
  CrewDecision decision = CrewDecision.unreviewed,
}) => RosterAssociation(
  workerKey: id,
  name: 'Person $id',
  code: code,
  definitionId: 'definition-$code',
  sourceDefinitionId: 'source',
  shared: const ['Room 12'],
  confidence: AssociationConfidence.probable,
  reason: 'One room in common',
  intervals: [EventInterval.sameDay(startMinute: 600, endMinute: 900)],
  role: AssignmentRole(
    role: service.isEmpty ? OperationalRole.crew : OperationalRole.support,
    team: service,
  ),
  zone: 'UTC',
  decision: decision,
);

RosterGroups _group(List<RosterAssociation> rows) {
  const date = CivilDate(2032, 3, 9);
  final item = ScheduleItem(
    id: 's',
    kind: ScheduleKind.work,
    workCategory: WorkCategory.shift,
    title: 'Morning event',
    startDate: date,
    intervals: [EventInterval.sameDay(startMinute: 600, endMinute: 900)],
    employerName: 'Example',
    timeZoneId: 'UTC',
    code: 'P',
  );
  return RosterGroups(
    RosterTeam.forShift(
      item,
      date,
      WorkOccurrenceCoworkers(
        shiftItemId: item.id,
        occurrenceDate: date,
        rosterCode: 'P',
        employerName: item.employerName,
        coworkers: rows.map((r) => r.name).toSet(),
        associations: rows,
      ),
    ),
    'P',
  );
}

void main() {
  test('crew total counts one identity once and excludes services', () {
    final group = _group([
      _row('A', 'P'),
      _row('A', 'P2', decision: CrewDecision.workedTogether),
      _row('B', 'Y', decision: CrewDecision.workedTogether),
      _row('C', 'Z'),
      _row('D', 'P', decision: CrewDecision.separateCrew),
      _row('E', 'T1', service: 'Transport'),
      _row(
        'F',
        'T2',
        service: 'Transport',
        decision: CrewDecision.workedTogether,
      ),
    ]);
    expect(group.crew.keys, ['A', 'B']);
    expect(group.crew['A']!.map((a) => a.code), ['P', 'P2']);
    expect(group.possible.keys, ['C']);
    expect(group.separate.keys, ['D']);
    expect(group.services['Transport']!.keys, ['E', 'F']);
    expect(
      group.summary,
      '2 coworkers · 1 possible · 2 in services · 1 separate',
    );
  });

  testWidgets('crew and service details adapt without repeated labels', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final width in [320, 360, 412, 600, 800]) {
      for (final scale in [1.0, 1.5, 2.0]) {
        tester.view.physicalSize = Size(
          width.toDouble(),
          width >= 600 ? 360 : 800,
        );
        await tester.pumpWidget(
          MaterialApp(
            key: UniqueKey(),
            theme: AppTheme.light(),
            darkTheme: AppTheme.dark(),
            themeMode: scale == 1
                ? ThemeMode.dark
                : scale == 1.5
                ? ThemeMode.light
                : ThemeMode.system,
            home: Builder(
              builder: (context) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(scale)),
                child: RosterTeamDialog(
                  groups: _group([
                    _row('Alex', 'P'),
                    _row('Zoë 長い名前 International Operations', 'P'),
                    _row('Lee', 'T1', service: 'Transport'),
                    _row('Kai', 'T2', service: 'Transport'),
                  ]),
                  shiftLabel: 'Tuesday · P · 10:00–15:00',
                  use24Hour: true,
                  onCrewDecision: (_, _) async {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('One room in common'), findsNothing);
        expect(find.text('Why this match?'), findsNothing);
        expect(
          tester.takeException(),
          isNull,
          reason: '$width dp, scale $scale',
        );
        await tester.ensureVisible(find.text('Transport'));
        await tester.pumpAndSettle();
        await tester.tap(find.byType(ExpansionTile).last);
        await tester.pumpAndSettle();
        expect(find.text('Person Lee (T1)'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    }
  });

  testWidgets('service choices are explicit, per operator and retryable', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final first = _row('E', 'T1', service: 'Transport');
    final other = _row('F', 'T2', service: 'Transport');
    final actions = <(RosterAssociation, CrewDecision)>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Material(
          child: Builder(
            builder: (context) => TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (context) => MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(textScaler: TextScaler.linear(2)),
                  child: RosterTeamDialog(
                    groups: _group([first, other]),
                    shiftLabel: 'Tuesday · P · 10:00–15:00',
                    use24Hour: true,
                    onCrewDecision: (person, decision) async {
                      actions.add((person, decision));
                      if (actions.length == 1) throw StateError('Test failure');
                    },
                  ),
                ),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    Future<void> tap(Finder target) async {
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tap(find.text('Open'));
    expect(find.text('Person E (T1) / Person F (T2)'), findsOneWidget);
    await tap(find.text('Transport'));
    expect(actions, isEmpty);
    expect(find.text('Person E (T1) / Person F (T2)'), findsNothing);
    expect(find.text('Person E (T1)'), findsOneWidget);
    expect(find.textContaining('One room in common'), findsNothing);
    expect(find.text('Why this match?'), findsNothing);
    await tap(find.text('Worked together').last);
    expect(actions.single, (other, CrewDecision.workedTogether));
    expect(find.textContaining('Could not save'), findsOneWidget);
    await tap(find.text('Separate crew').first);
    expect(actions.last, (first, CrewDecision.separateCrew));
    expect(find.byType(RosterTeamDialog), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
