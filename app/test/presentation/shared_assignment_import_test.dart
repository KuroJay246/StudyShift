import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/application/dependencies.dart';
import 'package:shift_study/data/preferences_repository.dart';
import 'package:shift_study/data/roster_grid_import.dart';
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
  test('hybrid PDF exact full-name copies retain distinct coworkers', () {
    const parser = RosterGridImportParser();
    OcrTextToken token(String text, double left, double top, {bool ocr = false}) =>
        OcrTextToken(
          text: text,
          left: left,
          right: left + (text.contains(' ') ? .11 : .035),
          top: top,
          bottom: top + .012,
          source: ocr ? RecognitionSource.fullPageOcr : RecognitionSource.pdfText,
          geometryOrigin: ocr
              ? RecognitionGeometryOrigin.ocrElementBounds
              : RecognitionGeometryOrigin.pdfCharacterBounds,
          confidence: .99,
        );
    final table = parser.detect([
      token('Staff', .01, .09), token('ID', .05, .09), token('Name', .14, .09),
      for (var i = 0; i < 5; i++) token('${i + 1}', .32 + .12 * i, .09),
      for (var j = 0; j < 4; j++) ...[
        token('00${j + 1}-A', .02, .14 + .03 * j),
        token('00${j + 1}-A', .021, .14 + .03 * j, ocr: true),
        token(j == 0 ? 'Sample Owner' : 'Sample Helper', .14, .14 + .03 * j),
        if (j > 0)
          token(j == 3 ? 'Sample Helpar' : 'Sample Helper', .141, .14 + .03 * j, ocr: true),
        for (var i = 0; i < 5; i++) token('T1', .32 + .12 * i, .14 + .03 * j),
      ],
    ]).candidates.single;
    expect(table.rows.map((r) => r.staffId), ['001-A','002-A','003-A','004-A']);
    expect(table.rows.map((r) => r.labelNeedsReview), [false, false, false, true]);
    final links = parser.sharedAssignmentsForCell(
      table,
      selectedRow: 0,
      columnIndex: 0,
      code: 'T1',
      date: const CivilDate(2034, 5, 1),
      employer: 'Workshop',
      zone: 'UTC',
      legends: [
        WorkCodeLegend(
          id: 'dispatch',
          employer: 'Workshop',
          code: 'T1',
          flightIds: const ['Table A'],
          timeWindows: const [WorkCodeTimeWindow(startMinute: 540, endMinute: 720)],
        ),
      ],
    ).links;
    expect(links.map((link) => link.name), ['Sample Helper', 'Sample Helper']);
    expect(links.map((link) => link.workerKey).toSet(), hasLength(2));
  });

  testWidgets('scanned peers need review before linking to selected owner', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    await PreferencesRepository(database).setPlannerPersonalization(
      PlannerPersonalizationPreferences(
        work: WorkProfilePreferences(workplace: 'Workshop'),
      ),
    );
    await WorkCodeLegendRepository(database).save(
      WorkCodeLegend(
        id: 'dispatch',
        employer: 'Workshop',
        code: 'T1',
        timeWindows: const [
          WorkCodeTimeWindow(startMinute: 540, endMinute: 720),
        ],
      ),
    );
    Map<String, Object?> word(String text, double x, double y) => {
      'text': text,
      'left': x,
      'right': x + .03,
      'top': y,
      'bottom': y + .01,
      'page': 0,
      'source': 'fullPageOcr',
      'geometryOrigin': 'ocrElementBounds',
      'confidence': .99,
      'observationId': '$x/$y',
      'recognitionPassId': 'main',
    };
    const files = MethodChannel('app.shiftstudy/import');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      files,
      (call) async => {
        'name': 'synthetic-staff.pdf',
        'text': 'Synthetic roster',
        'tokens': jsonEncode([
          word('Staff', .01, .09),
          word('ID', .05, .09),
          word('Name', .14, .09),
          for (var i = 0; i < 3; i++)
            word('2034-05-${12 + i}', .32 + .21 * i, .09),
          for (var j = 0; j < 3; j++) ...[
            word('00${j + 1}-A', .02, .14 + .02 * j),
            word('Sample', .14, .14 + .02 * j),
            word(['Owner', 'Helper', 'Other'][j], .19, .14 + .02 * j),
            for (var i = 0; i < 3; i++)
              word('T1', .32 + .21 * i, .14 + .02 * j),
          ],
        ]),
      },
    );
    addTearDown(() => messenger.setMockMethodCallHandler(files, null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          scheduleDatabaseProvider.overrideWithValue(database),
          deviceTimeZoneIdProvider.overrideWith((ref) async => 'UTC'),
        ],
        child: const MaterialApp(
          home: SettingsPage(mode: ScheduleMode.workAndSchool),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    await tap(find.text('Choose a file'));
    await tap(find.byKey(const ValueKey('confirm-roster-dates')));
    await tap(find.byKey(const ValueKey('roster-staff-option-0')));
    for (var i = 0; i < 2; i++) {
      await tap(find.byKey(ValueKey('correct-roster-staff-name-$i')));
      await tap(find.byKey(ValueKey('review-id-00${i + 1}-A')));
      await tap(find.text('Confirm employee'));
    }
    expect(find.textContaining('1 unreviewed row'), findsOneWidget);
    await tap(find.byKey(const ValueKey('correct-roster-staff-name-1')));
    await tap(find.byKey(const ValueKey('review-id-002-A')));
    await tap(find.text('Confirm employee'));
    expect(find.text('Name confirmed without a staff ID'), findsOneWidget);
    expect(find.textContaining('1 unreviewed row'), findsOneWidget);
    await showBuildRosterReview(tester);
    await tap(find.byKey(const ValueKey('smart-import-save-changes')));
    final items = await ScheduleRepository(database).getItems();
    expect(items, hasLength(3));
    for (final item in items) {
      expect(item.coworkers, ['Sample Helper']);
    }
  });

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
          expect(find.byKey(const ValueKey('roster-coworker-scope')), findsNothing);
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
        expect(dated!.coworkers, isEmpty);
        expect(shift.coworkers, isEmpty);
        final evidence = dated.associations.single;
        expect(evidence.name, 'Synthetic partner');
        expect(evidence.code, 'T2');
        expect(evidence.shared, ['Bench 3']);
        expect(evidence.multiple, isTrue);
        expect(evidence.role.role, OperationalRole.support);
        expect(evidence.confidence, AssociationConfidence.probable);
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
        // A changed, positively identified service code can be applied
        // through the reviewed import without retaining the old operator.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        csv = csv.replaceFirst(',T2,', ',T4,');
        await reviewFile();
        await tester.ensureVisible(save);
        await tester.tap(save);
        await tester.pumpAndSettle();
        final revised = (await links.getForOccurrence(shift.id, date))!;
        expect(revised.associations.single.code, 'T4');
        expect(revised.coworkers, isEmpty);
        expect((await schedule.getItems()).length, 3);

        expect(await schedule.getItems(), hasLength(3));
      },
    );
  }
}
