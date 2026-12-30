import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/application/dependencies.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/data/work_code_legend_repository.dart';
import 'package:shift_study/domain/roster_association.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/domain/work_code_legend.dart';
import 'package:shift_study/presentation/app_theme.dart';
import 'package:shift_study/presentation/screens/work_code_legend_page.dart';

const _definition = WorkCodeLegend(
  id: 'example-definition',
  code: 'T3',
  assignmentDetails: 'Workshop support',
  employer: 'Example Workshop',
  startMinute: 540,
  endMinute: 690,
  effectiveStartDate: CivilDate(2033, 6, 1),
  effectiveEndDate: CivilDate(2033, 6, 7),
  flightIds: ['Bench 3'],
);

const _role = AssignmentRole(
  role: OperationalRole.support,
  title: 'Technician',
  reportsTo: 'Shift lead',
  team: 'Repairs',
  referenceType: 'Bench',
  explicitAssignments: true,
);

void main() {
  late ScheduleDatabase db;
  late WorkCodeLegendRepository repository;
  setUp(() {
    db = ScheduleDatabase.forTesting(NativeDatabase.memory());
    repository = WorkCodeLegendRepository(db);
  });
  tearDown(() async => db.close());

  test(
    'legacy reference arrays stay intact until a role is explicitly set',
    () async {
      Future<Object?> payload() async => jsonDecode(
        (await db.select(db.workCodeLegendRows).getSingle()).flightIdsJson,
      );
      await repository.save(_definition);
      expect(await payload(), ['Bench 3']);
      expect((await repository.getItems()).single.assignmentRole, isNull);
      final scoped = _definition.copyWith(assignmentRole: _role);
      await repository.save(scoped);
      final saved = (await repository.getItems()).single;
      expect(saved.assignmentRole, _role);
      expect(saved.flightIds, _definition.flightIds);
      expect(
        saved.copyWith(assignmentDetails: 'New detail').assignmentRole,
        _role,
      );
      await repository.restoreItems([saved], replaceExisting: true);
      expect((await repository.getItems()).single.assignmentRole, _role);
      await expectLater(
        repository.restoreItems([_definition], replaceExisting: false),
        throwsFormatException,
      );
      expect((await repository.getItems()).single.assignmentRole, _role);
      await repository.save(saved.copyWith(clearAssignmentRole: true));
      expect(await payload(), ['Bench 3']);
    },
  );

  test(
    'an explicit assignment needs a named employer, dates and reference',
    () async {
      final scoped = _definition.copyWith(assignmentRole: _role);
      for (final invalid in [
        scoped.copyWith(employer: ' '),
        scoped.copyWith(clearEffectivePeriod: true),
        scoped.copyWith(flightIds: const [' ']),
      ]) {
        await expectLater(repository.save(invalid), throwsFormatException);
      }
      expect(await repository.getItems(), isEmpty);
    },
  );

  Future<void> press(WidgetTester t, Finder target) async {
    await t.ensureVisible(target);
    await t.pumpAndSettle();
    await t.tap(target);
    await t.pumpAndSettle();
  }

  Future<void> open(WidgetTester t, WorkCodeLegend initial) async {
    await t.pumpWidget(
      ProviderScope(
        overrides: [scheduleDatabaseProvider.overrideWithValue(db)],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showDialog<WorkCodeLegend>(
                  context: context,
                  builder: (_) => WorkCodeLegendEditorDialog(current: initial),
                ),
                child: const Text('Edit definition'),
              ),
            ),
          ),
        ),
      ),
    );
    await press(t, find.text('Edit definition'));
  }

  testWidgets(
    'directory shows dated roles and distinguishes typical references',
    (t) async {
      await repository.save(_definition.copyWith(assignmentRole: _role));
      await repository.save(
        const WorkCodeLegend(
          id: 'example-other-definition',
          code: 'T3',
          employer: 'Example Studio',
          assignmentDetails: 'Setup',
          startMinute: 540,
          endMinute: 690,
          flightIds: ['Station 7'],
          assignmentRole: AssignmentRole(role: OperationalRole.equipment),
        ),
      );
      await t.pumpWidget(
        ProviderScope(
          overrides: [scheduleDatabaseProvider.overrideWithValue(db)],
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: const WorkCodeLegendPage(),
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.enterText(
        find.byKey(const ValueKey('work-code-search')),
        'technician',
      );
      await t.pumpAndSettle();
      expect(find.text('T3'), findsNothing);
      await press(t, find.byKey(const ValueKey('work-code-search-scope')));
      await t.tap(find.text('Details').last);
      await t.pumpAndSettle();
      expect(find.text('T3'), findsOneWidget);
      await press(t, find.text('T3'));
      expect(
        find.text('Shared support · Technician · Repairs'),
        findsOneWidget,
      );
      expect(find.text('Reports to Shift lead'), findsOneWidget);
      expect(find.text('Equipment operator'), findsOneWidget);
      expect(find.text('Typical references'), findsOneWidget);
      expect(find.text('Assigned references · Bench'), findsOneWidget);
      final loc = MaterialLocalizations.of(t.element(find.byType(BottomSheet)));
      final first = loc.formatCompactDate(DateTime(2033, 6, 1));
      final last = loc.formatCompactDate(DateTime(2033, 6, 7));
      expect(find.text('$first – $last'), findsOneWidget);
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'the code editor saves a user-selected job, reporting line and shared function',
    (t) async {
      await open(t, _definition);
      expect(find.text('Reports to (role)'), findsNothing);
      await press(t, find.text('Role and assignments'));
      await press(t, find.byType(DropdownButtonFormField<OperationalRole>));
      await press(t, find.text(OperationalRole.support.label).last);
      for (final field in {
        'Job title': _role.title,
        'Reports to (role)': _role.reportsTo,
        'Team or shared function': _role.team,
        'Reference type': _role.referenceType,
      }.entries) {
        final target = find.widgetWithText(TextFormField, field.key);
        await t.ensureVisible(target);
        await t.enterText(target, field.value);
        await t.pumpAndSettle();
      }
      expect(
        t.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
        isFalse,
      );
      await press(t, find.text('Confirm assigned references'));
      await press(t, find.text('Save shift code'));
      final saved = (await repository.getItems()).single;
      expect(saved.assignmentRole, _role);
      expect(saved.effectiveStartDate, _definition.effectiveStartDate);
      expect(saved.effectiveEndDate, _definition.effectiveEndDate);
      expect(saved.timeWindows, _definition.timeWindows);
    },
  );

  testWidgets(
    'editing a reference never silently confirms the new assignment',
    (t) async {
      final scoped = _definition.copyWith(assignmentRole: _role);
      await repository.save(scoped);
      await open(t, scoped);
      final references = find.widgetWithText(
        TextFormField,
        'References (optional)',
      );
      await t.ensureVisible(references);
      await t.enterText(references, 'Bench 8');
      await t.pumpAndSettle();
      await press(t, find.text('Role and assignments'));
      expect(
        t.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
        isFalse,
      );
      await press(t, find.text('Cancel'));
      final saved = (await repository.getItems()).single;
      expect(saved.assignmentRole, _role);
      expect(saved.flightIds, _definition.flightIds);
    },
  );
}
