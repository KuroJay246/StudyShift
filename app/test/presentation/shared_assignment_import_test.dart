import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/application/dependencies.dart';
import 'package:shift_study/data/preferences_repository.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/data/schedule_repository.dart';
import 'package:shift_study/data/work_code_legend_repository.dart';
import 'package:shift_study/data/work_occurrence_coworker_repository.dart';
import 'package:shift_study/domain/planner_personalization.dart';
import 'package:shift_study/domain/roster_association.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/domain/work_code_legend.dart';
import 'package:shift_study/presentation/screens/settings_page.dart';

import 'schedule_import_page_test.dart'
    show openMoreItem, selectRosterStaffRow, showBuildRosterReview;

void main() {
  for (final identified in [false, true]) {
    testWidgets(
      'Smart Import links a different code sharing an assignment but not a coincident shift (IDs $identified)',
      (tester) async {
        const employer = 'Example Workshop';
        const date = CivilDate(2028, 11, 23);
        var csv = !identified
            ? '''Employee,Nov 23 2028,Nov 24 2028,Nov 25 2028
Synthetic owner,T1,OFF,OFF
Synthetic partner,T2,OFF,OFF
Synthetic unrelated,T3,OFF,OFF
'''
            : '''Staff ID,Name,Nov 23 2028,Nov 24 2028,Nov 25 2028
001,Synthetic owner,T1,OFF,OFF
002,Synthetic partner,T2,OFF,OFF
003,Synthetic unrelated,T3,OFF,OFF
''';
        final db = ScheduleDatabase.forTesting(NativeDatabase.memory());
        addTearDown(db.close);
        final schedule = ScheduleRepository(db);
        final links = WorkOccurrenceCoworkerRepository(db);
        await PreferencesRepository(db).setPlannerPersonalization(
          PlannerPersonalizationPreferences(
            work: WorkProfilePreferences(workplace: employer),
          ),
        );
        for (final (code, role, references) in [
          ('T1', OperationalRole.crew, ['Bench 3']),
          ('T2', OperationalRole.support, ['Bench 3', 'Bench 5']),
          ('T3', OperationalRole.crew, ['Bench 7']),
          ('T4', OperationalRole.support, ['Bench 3', 'Bench 5']),
        ]) {
          await WorkCodeLegendRepository(db).save(
            WorkCodeLegend(
              id: 'definition-$code',
              employer: employer,
              code: code,
              timeWindows: const [
                WorkCodeTimeWindow(startMinute: 540, endMinute: 720),
              ],
              effectiveStartDate: date,
              effectiveEndDate: date.addDays(2),
              flightIds: references,
              assignmentRole: AssignmentRole(
                role: role,
                referenceType: 'Work area',
                explicitAssignments: true,
              ),
            ),
          );
        }
        const files = MethodChannel('app.shiftstudy/import');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(files, (call) async {
          expect(call.method, 'openImport');
          return {'name': 'synthetic-workshop.csv', 'bytes': utf8.encode(csv)};
        });
        addTearDown(() => messenger.setMockMethodCallHandler(files, null));
        Future<void> reviewFile() async {
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                scheduleDatabaseProvider.overrideWithValue(db),
                deviceTimeZoneIdProvider.overrideWith((ref) async => 'UTC'),
              ],
              child: const MaterialApp(
                home: SettingsPage(mode: ScheduleMode.workAndSchool),
              ),
            ),
          );
          await tester.pumpAndSettle();
          await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
          await tester.tap(find.text('Choose a file'));
          await tester.pump(const Duration(milliseconds: 500));
          await tester.pumpAndSettle();
          await selectRosterStaffRow(tester, 'Synthetic owner');
          final scope = find.byKey(const ValueKey('roster-coworker-scope'));
          await tester.ensureVisible(scope);
          await tester.tap(scope);
          await tester.pumpAndSettle();
          await tester.tap(find.text('Shared assignments').last);
          await tester.pumpAndSettle();
          await showBuildRosterReview(tester);
        }

        await reviewFile();
        expect(await schedule.getItems(), isEmpty);
        expect(await links.getAll(), isEmpty);
        final save = find.byKey(const ValueKey('smart-import-save-changes'));
        await tester.ensureVisible(save);
        await tester.tap(save);
        await tester.pumpAndSettle();

        final items = await schedule.getItems();
        expect(
          items.where((item) => item.workCategory == WorkCategory.dayOff),
          hasLength(2),
        );
        final shift = items.where((item) => !item.hasNoTime).single;
        expect(shift.code, 'T1');
        expect(shift.startDate, date);
        expect(shift.timeZoneId, 'UTC');
        final dated = await links.getForOccurrence(shift.id, date);
        expect(dated!.coworkers, ['Synthetic partner']);
        final evidence = dated.associations.single;
        expect(evidence.name, 'Synthetic partner');
        expect(evidence.code, 'T2');
        expect(evidence.shared, ['Bench 3']);
        expect(evidence.multiple, isTrue);
        expect(evidence.role.role, OperationalRole.support);
        expect(evidence.confidence, AssociationConfidence.confirmed);
        expect(evidence.sourceDefinitionId, 'definition-T1');
        expect(evidence.definitionId, 'definition-T2');

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await reviewFile();
        expect(find.textContaining('Assignment changed.'), findsNothing);
        expect(
          (await links.getForOccurrence(shift.id, date))!.associations.single,
          evidence,
        );

        if (identified) {
          // A recognized, unrelated replacement is positive evidence that
          // the peer assignment changed, even when no current links remain.
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
          csv = csv.replaceFirst(',T2,', ',T3,');
          await reviewFile();
          expect(find.textContaining('Assignment changed.'), findsOneWidget);
          expect(
            (await links.getForOccurrence(shift.id, date))!.associations.single,
            evidence,
          );
          csv = csv.replaceFirst(',T3,', ',T2,');

          // The same identified peer has a different assignment key.
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
          csv = csv.replaceFirst(',T2,', ',T4,');
          await reviewFile();
          expect(find.textContaining('Assignment changed.'), findsOneWidget);
          csv = csv.replaceFirst(',T4,', ',T2,');
        }
        // A revised role must not silently inherit the prior confirmation.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await WorkCodeLegendRepository(db).save(
          WorkCodeLegend(
            id: 'definition-T2',
            employer: employer,
            code: 'T2',
            timeWindows: const [
              WorkCodeTimeWindow(startMinute: 540, endMinute: 720),
            ],
            effectiveStartDate: date,
            effectiveEndDate: date.addDays(2),
            flightIds: const ['Bench 3', 'Bench 5'],
            assignmentRole: const AssignmentRole(
              role: OperationalRole.crew,
              referenceType: 'Work area',
              explicitAssignments: true,
            ),
          ),
        );
        await reviewFile();
        expect(find.textContaining('Assignment changed.'), findsOneWidget);
        expect(
          (await links.getForOccurrence(shift.id, date))!.associations.single,
          evidence,
        );
        expect(await schedule.getItems(), hasLength(3));
      },
    );
  }
}
