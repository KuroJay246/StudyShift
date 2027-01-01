import 'package:shift_study/domain/roster_association.dart';
import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/application/dependencies.dart';
import 'package:shift_study/data/preferences_repository.dart';
import 'package:shift_study/data/roster_review_snapshot.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/data/schedule_repository.dart';
import 'package:shift_study/data/work_code_legend_repository.dart';
import 'package:shift_study/data/work_occurrence_coworker_repository.dart';
import 'package:shift_study/domain/planner_personalization.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/presentation/screens/settings_page.dart';

import 'schedule_import_page_test.dart'
    show openMoreItem, selectRosterStaffRow, showBuildRosterReview;

void main() {
  testWidgets('unscoped imported day off uses the sole workplace without rewriting history', (tester) async {
    final db = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    await PreferencesRepository(db).setPlannerPersonalization(
      PlannerPersonalizationPreferences(
        work: WorkProfilePreferences(workplace: 'Example Workshop'),
      ),
    );
    const files = MethodChannel('app.shiftstudy/import');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final tokens = _rosterTokens();
    messenger.setMockMethodCallHandler(files, (call) async => {
      'name': 'weekly.pdf',
      'text': 'Synthetic workshop roster',
      'tokens': tokens,
    });
    addTearDown(() => messenger.setMockMethodCallHandler(files, null));

    final repo = ScheduleRepository(db);
    final legacy = ScheduleItem(
      id: 'roster-ocr-previous',
      kind: ScheduleKind.work,
      title: 'Day off',
      code: 'OFF',
      startDate: const CivilDate(2032, 11, 11),
      intervals: const [],
      workCategory: WorkCategory.dayOff,
      importProvenance: ScheduleImportProvenance(
        format: 'pdf-ocr', uid: 'roster-cell-previous',
        sourceName: 'weekly.pdf', sourceText: 'Roster cell OFF',
        importedAt: DateTime.utc(2032, 11),
      ),
    );
    await repo.save(legacy);
    final before = encodeReviewedItem((await repo.getItems()).single);
    await _review(tester, db);
    final save = find.byKey(const ValueKey('smart-import-save-changes'));
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    final saved = await repo.getItems();
    expect(saved, hasLength(3));
    expect(encodeReviewedItem(saved.singleWhere((i) => i.id == legacy.id)), before);
  });

  testWidgets('same PDF filename and grid can cover a different week', (tester) async {
    final db = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    await PreferencesRepository(db).setPlannerPersonalization(
      PlannerPersonalizationPreferences(
        work: WorkProfilePreferences(workplace: 'Example Workshop'),
      ),
    );
    const files = MethodChannel('app.shiftstudy/import');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var tokens = _rosterTokens();
    messenger.setMockMethodCallHandler(files, (call) async => {
      'name': 'weekly.pdf',
      'text': 'Synthetic workshop roster',
      'tokens': tokens,
    });
    addTearDown(() => messenger.setMockMethodCallHandler(files, null));

    Future<void> saveWeek() async {
      await _review(tester, db);
      final save = find.byKey(const ValueKey('smart-import-save-changes'));
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    }

    await saveWeek();
    final original = await _snapshot(db);
    // A changed OCR spelling at the same source position must not add
    // another coworker under the already reviewed worker identity.
    final originalTokens = tokens;
    tokens = tokens.replaceAll('Synthetic partner', 'Synthetic parlner');
    await _review(tester, db);
    expect(find.text('No new changes found'), findsNothing);
    expect(find.textContaining('Review linked work or uncertain matches'), findsOneWidget);
    expect(await _snapshot(db), original);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    tokens = originalTokens;
    tokens = tokens
        .replaceAll('2032-11-10', '2032-11-17')
        .replaceAll('2032-11-11', '2032-11-18')
        .replaceAll('2032-11-12', '2032-11-19')
        .replaceAll('Synthetic partner', 'Another partner');
    await saveWeek();
    final items = await ScheduleRepository(db).getItems();
    expect(items, hasLength(6));
    expect(items.map((item) => item.id).toSet(), hasLength(6));
    expect(items.where((item) => item.hasNoTime), hasLength(4));
    expect({
      for (final item in items.where((item) => item.startDate.day < 17))
        item.id: encodeReviewedItem(item),
    }, original['schedule']);
    for (final item in items.where((item) => !item.hasNoTime)) {
      final occurrence = await WorkOccurrenceCoworkerRepository(db)
          .getForOccurrence(item.id, item.startDate);
      expect(occurrence!.coworkers, isEmpty);
      expect(occurrence.associations.map((link) => link.name), [
        item.startDate.day == 10 ? 'Synthetic partner' : 'Another partner',
      ]);
    }
  });

  testWidgets(
    'PDF roster keeps split shift, definitions and links on reopen and renamed reimport',
    (tester) async {
      final directory = Directory.systemTemp.createTempSync(
        'synthetic-roster-',
      );
      addTearDown(() => directory.deleteSync(recursive: true));
      final file = File('${directory.path}/roster.sqlite');
      const files = MethodChannel('app.shiftstudy/import');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var name = 'synthetic-roster.pdf';
      final tokens = _rosterTokens();
      messenger.setMockMethodCallHandler(files, (call) async {
        expect(call.method, 'openImport');
        return {
          'name': name,
          'text': 'Synthetic workshop roster',
          'tokens': tokens,
        };
      });
      addTearDown(() => messenger.setMockMethodCallHandler(files, null));

      final first = ScheduleDatabase.forTesting(NativeDatabase(file));
      late Map<String, Object?> saved;
      try {
        await PreferencesRepository(first).setPlannerPersonalization(
          PlannerPersonalizationPreferences(
            work: WorkProfilePreferences(workplace: 'Example Workshop'),
          ),
        );
        await _review(tester, first);
        final save = find.byKey(const ValueKey('smart-import-save-changes'));
        await tester.ensureVisible(save);
        await tester.tap(save);
        await tester.pumpAndSettle();
        saved = await _snapshot(first);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await first.close();
      }
      final reopened = ScheduleDatabase.forTesting(NativeDatabase(file));
      try {
        expect(await _snapshot(reopened), saved);
        name = 'renamed-roster.pdf';
        await _review(tester, reopened);
        expect(find.text('No new changes found'), findsOneWidget);
        final addFile = find.byKey(const ValueKey('smart-import-add-file'));
        final notice = find.byKey(const ValueKey('smart-import-empty-review'));
        expect(
          tester.getTopLeft(notice).dy - tester.getBottomLeft(addFile).dy,
          greaterThanOrEqualTo(12),
        );
        expect(await _snapshot(reopened), saved);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await reopened.close();
      }
    },
  );
}

Future<void> _review(WidgetTester tester, ScheduleDatabase db) async {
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
  await tester.pumpAndSettle();
  final zone = find.byKey(const ValueKey('roster-time-zone'));
  await tester.scrollUntilVisible(
    zone,
    220,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.enterText(zone, 'UTC');
  await tester.tap(find.byKey(const ValueKey('confirm-roster-dates')));
  await tester.pumpAndSettle();
  await selectRosterStaffRow(tester, 'Synthetic owner');
  expect(find.byKey(const ValueKey('roster-coworker-scope')), findsNothing);
  await tester.pumpAndSettle();
  await showBuildRosterReview(tester);
}

Future<Map<String, Object?>> _snapshot(ScheduleDatabase db) async {
  const date = CivilDate(2032, 11, 10);
  final items = await ScheduleRepository(db).getItems();
  expect(items, hasLength(3));
  final shift = items.where((item) => !item.hasNoTime).single;
  expect(shift.code, 'Q7');
  expect(shift.startDate, date);
  expect(shift.intervals, hasLength(2));
  final definitions = await WorkCodeLegendRepository(db).getItems();
  expect(definitions.map((item) => item.code), unorderedEquals(['Q7', 'Q8']));
  for (final definition in definitions) {
    expect(definition.employer, 'Example Workshop');
    expect(definition.flightIds, ['BX321']);
  }
  final links = WorkOccurrenceCoworkerRepository(db);
  final dated = await links.getForOccurrence(shift.id, date);
  expect(dated!.coworkers, isEmpty);
  expect(dated.associations.single.confidence, AssociationConfidence.probable);
  expect(dated.associations.single.shared, ['BX321']);
  return {
    'schedule': {for (final item in items) item.id: encodeReviewedItem(item)},
    'directory': {
      for (final item in definitions) item.id: encodeReviewedLegend(item),
    },
    'links': dated.associations,
  };
}

// Synthetic output at the PDF picker boundary. No native OCR or device files.
String _rosterTokens() {
  Map<String, Object> token(
    String text,
    double left,
    double right,
    double top,
  ) => {
    'text': text,
    'left': left,
    'right': right,
    'top': top,
    'bottom': top + .01,
    'page': 0,
    'confidence': .99,
  };
  return jsonEncode([
    for (final (day, x) in [(10, .07), (11, .24), (12, .41)])
      token('2032-11-$day', x, x + .14, .1),
    for (final (person, code, y) in [
      ('Synthetic owner', 'Q7', .20),
      ('Synthetic partner', 'Q8', .24),
    ]) ...[
      token(person, .01, .05, y),
      token(code, .12, .16, y),
      token('OFF', .29, .33, y),
      token('OFF', .46, .50, y),
    ],
    token('SHIFT', .64, .68, .30),
    token('LEGEND', .685, .73, .30),
    for (final (code, times, y) in [
      ('Q7', '0800-1100/1300-1600', .34),
      ('Q8', '0830-1100', .39),
    ]) ...[
      token(code, .642, .662, y),
      token(times, .67, .78, y),
      token('Workshop BX321', .79, .94, y),
    ],
  ]);
}
