import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/application/dependencies.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/domain/roster_association.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/domain/supervisor_profile.dart';
import 'package:shift_study/domain/work_occurrence_coworkers.dart';
import 'package:shift_study/presentation/app_theme.dart';
import 'package:shift_study/presentation/screens/event_editor_page.dart';
import 'package:shift_study/presentation/screens/schedule_search_page.dart';
import 'package:shift_study/presentation/screens/work_code_legend_page.dart';
import 'package:shift_study/presentation/widgets/roster_team.dart';
import 'package:shift_study/presentation/widgets/schedule_details_sheet.dart';

const _date = CivilDate(2031, 5, 14);
const _name = 'Worker A';

ScheduleItem _shift({
  String zone = 'UTC',
  String code = 'D4',
  String employer = 'Example A',
  String id = 'item-a',
  WorkCategory category = WorkCategory.shift,
}) => ScheduleItem(
  id: id,
  kind: ScheduleKind.work,
  workCategory: category,
  title: 'Workshop duty',
  startDate: _date,
  intervals: [EventInterval.sameDay(startMinute: 630, endMinute: 900)],
  employerName: employer,
  timeZoneId: zone,
  code: code,
);

final _early = RosterAssociation(
  workerKey: 'worker-1',
  name: _name,
  code: 'R2',
  definitionId: 'other-a',
  sourceDefinitionId: 'source-a',
  shared: const ['Bay 12'],
  confidence: AssociationConfidence.probable,
  reason: 'Shared bay and overlapping hours',
  intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 690)],
  role: const AssignmentRole(role: OperationalRole.support),
  zone: 'UTC',
  multiple: true,
);

final _late = RosterAssociation(
  workerKey: 'worker-2',
  name: _name,
  code: 'Q7',
  definitionId: 'other-b',
  sourceDefinitionId: 'source-a',
  shared: const ['Bay 12'],
  confidence: AssociationConfidence.confirmed,
  reason: 'Explicit assignment on the same bay',
  intervals: [EventInterval.sameDay(startMinute: 700, endMinute: 990)],
  role: const AssignmentRole(role: OperationalRole.equipment),
  zone: 'UTC',
);

WorkOccurrenceCoworkers _link({
  List<String> more = const [],
  String? originalEmployer,
}) => WorkOccurrenceCoworkers(
  shiftItemId: 'item-a',
  occurrenceDate: _date,
  rosterCode: 'D4',
  employerName: 'Example A',
  originalEmployerName: originalEmployer,
  coworkers: [_name, ...more],
  associations: [_early, _late],
);

Future<void> _open(
  WidgetTester t, {
  bool details = false,
  bool callOut = false,
  bool staleSearch = false,
  List<String> more = const [],
}) async {
  final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
  final container = ProviderContainer(
    overrides: [
      scheduleDatabaseProvider.overrideWith((ref) {
        ref.onDispose(database.close);
        return database;
      }),
      workOccurrenceCoworkersProvider.overrideWith(
        (ref) => Stream.value([
          _link(
            more: more,
            originalEmployer: staleSearch ? 'Former workplace' : null,
          ),
        ]),
      ),
      deviceTimeZoneIdProvider.overrideWith((ref) async => 'UTC'),
      supervisorProfilesProvider.overrideWith(
        (ref) => Stream.value(const [
          SupervisorProfile(id: 'same-name-contact', name: _name),
        ]),
      ),
    ],
  );
  addTearDown(container.dispose);
  final shift = _shift(
    category: callOut ? WorkCategory.callOut : WorkCategory.shift,
  );
  await container
      .read(scheduleRepositoryProvider)
      .save(
        staleSearch
            ? shift.copyWith(coworkers: const [_name, 'Personal contact'])
            : shift,
      );
  await t.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: AppTheme.dark(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(details ? 1.5 : 1)),
          child: child!,
        ),
        home: staleSearch
            ? const ScheduleSearchPage()
            : callOut
            ? EventEditorPage(kind: ScheduleKind.work, existing: shift)
            : details
            ? Consumer(
                builder: (context, ref, _) => Scaffold(
                  body: TextButton(
                    onPressed: () => showScheduleDetails(context, ref, shift),
                    child: const Text('Open'),
                  ),
                ),
              )
            : const WorkCodeLegendPage(),
      ),
    ),
  );
  await t.pumpAndSettle();
}

Future<void> _tap(WidgetTester t, String label) async {
  final target = find.text(label).last;
  await t.ensureVisible(target);
  await t.pumpAndSettle();
  await t.tap(target);
  await t.pumpAndSettle();
}

void _expectTeam({bool dialog = false}) {
  Finder scoped(Finder target) => dialog
      ? find.descendant(of: find.byType(AlertDialog), matching: target)
      : target;
  if (dialog) {
    for (final link in [_early, _late]) {
      expect(scoped(find.text('$_name (${link.code})')), findsOneWidget);
      expect(scoped(find.text(link.description)), findsNothing);
    }
  } else {
    expect(find.text(_name), findsNWidgets(2));
    expect(find.text(_early.description), findsOneWidget);
    expect(find.text(_late.description), findsOneWidget);
  }
  expect(scoped(find.textContaining('9:00')), findsOneWidget);
  expect(scoped(find.textContaining('11:40')), findsOneWidget);
  expect(find.textContaining('worker-1'), findsNothing);
  expect(find.textContaining('source-a'), findsNothing);
  expect(find.text('Assigned supervisor'), findsNothing);
  expect(find.text('Matched supervisor'), findsNothing);
  expect(find.text('Permanent supervisor'), findsNothing);
}

void main() {
  testWidgets(
    'schedule search excludes obsolete roster names but retains direct contacts',
    (t) async {
      await _open(t, staleSearch: true);
      await t.enterText(find.byType(TextField), _name);
      await t.pumpAndSettle();
      expect(find.text('No matching events'), findsOneWidget);
      await t.enterText(find.byType(TextField), 'Personal contact');
      await t.pumpAndSettle();
      expect(find.text('1 event'), findsOneWidget);
    },
  );
  test('association evidence stays on the saved shift, employer, code, date and zone', () {
    for (final shift in [
      _shift(id: 'other'),
      _shift(employer: 'Example B'),
      _shift(code: 'Z8'),
      _shift(zone: 'Europe/Paris'),
    ]) {
      expect(RosterTeam.forShift(shift, _date, _link()).isEmpty, isTrue);
    }
    expect(
      RosterTeam.forShift(_shift(), _date.addDays(1), _link()).isEmpty,
      isTrue,
    );
    final stale = _link(
      originalEmployer: 'Former employer',
      more: const ['Former colleague'],
    );
    expect(
      RosterTeam.forShift(
        _shift(),
        _date,
        stale,
        legacy: stale.coworkers,
      ).isEmpty,
      isTrue,
    );
    final team = RosterTeam.forShift(_shift(), _date, _link());
    expect(team.names, isEmpty);
    expect(team.assignments.length, 2);
    expect(team.summary, '2 roster entries');
  });

  testWidgets(
    'call-out editor keeps assignment evidence read only and separate from saved contacts',
    (t) async {
      await _open(t, callOut: true);
      await t.scrollUntilVisible(
        find.text('Additional details'),
        400,
        scrollable: find.byType(Scrollable).first,
      );
      await _tap(t, 'Additional details');
      await _tap(t, '2 roster entries');
      final team = find.byKey(const ValueKey('call-out-roster-team'));
      expect(
        find.descendant(of: team, matching: find.text(_early.description)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: team, matching: find.text(_late.description)),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: team,
          matching: find.textContaining('Permanent supervisor'),
        ),
        findsNothing,
      );
      expect(
        find.descendant(of: team, matching: find.byType(TextField)),
        findsNothing,
      );
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Directory searches shared assignments and opens matching evidence on Shift Details',
    (t) async {
      await _open(t);
      await _tap(t, 'Coworkers');
      await t.enterText(find.byType(TextField), 'Bay 12');
      await t.pumpAndSettle();
      await _tap(t, '2 roster entries');
      _expectTeam();
      await _tap(t, 'View shift details');
      await _tap(t, '2 in services');
      expect(find.text('Services'), findsOneWidget);
      await _tap(t, OperationalRole.support.label);
      await _tap(t, OperationalRole.equipment.label);
      _expectTeam(dialog: true);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'long roster scrolls to the last name at narrow width and large text',
    (t) async {
      t.view.physicalSize = const Size(320, 740);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await _open(
        t,
        details: true,
        more: List.generate(40, (i) => 'Teammate $i'),
      );
      await _tap(t, 'Open');
      await _tap(t, '40 coworkers · 2 in services');
      final last = find.text('Teammate 39');
      await t.ensureVisible(last);
      await t.pumpAndSettle();
      expect(last.hitTestable(), findsOneWidget);
      await _tap(t, 'Close');
      expect(t.takeException(), isNull);
    },
  );
}
