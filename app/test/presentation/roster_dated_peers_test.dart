import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:drift/native.dart';
import 'package:shift_study/application/dependencies.dart';
import 'package:shift_study/data/preferences_repository.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/data/schedule_repository.dart';
import 'package:shift_study/data/work_code_legend_repository.dart';
import 'package:shift_study/data/work_occurrence_coworker_repository.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/domain/work_code_legend.dart';
import 'package:shift_study/presentation/screens/settings_page.dart';

import 'schedule_import_page_test.dart'
    show
        openMoreItem,
        selectRosterStaffRow,
        showBuildRosterReview,
        excludeAllUnresolvedRosterCells,
        openImportSection;

void main() {
  testWidgets(
    'reimporting printed shifts adds a peer to the same dated staff list once',
    (tester) async {
      final db = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final today = DateTime.now();
      final date = CivilDate.fromDateTime(today);
      const company = 'Synthetic employer';
      const code = 'A1';
      const fileChannel = MethodChannel('app.shiftstudy/import');
      final tokens = [
        for (var i = 0; i < 3; i++)
          {
            'text': date.addDays(i).day.toString(),
            'left': .18 + i * .2,
            'top': .10,
            'right': .22 + i * .2,
            'bottom': .12,
            'page': 0,
          },
        for (final entry in [
          ('Person One', .2),
          ('Synthetic Coworker', .28),
        ]) ...[
          {
            'text': entry.$1,
            'left': .02,
            'right': .14,
            'top': entry.$2,
            'bottom': entry.$2 + .02,
            'page': 0,
            'confidence': .95,
          },
          {
            'text': code,
            'left': .18,
            'right': .22,
            'top': entry.$2,
            'bottom': entry.$2 + .02,
            'page': 0,
          },
        ],
      ];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        fileChannel,
        (_) async => {
          'name': 'synthetic-roster.pdf',
          'text': 'Synthetic roster',
          'tokens': jsonEncode(tokens),
        },
      );
      addTearDown(() => messenger.setMockMethodCallHandler(fileChannel, null));
      await WorkCodeLegendRepository(db).save(
        const WorkCodeLegend(
          id: 'a1',
          code: code,
          employer: company,
          timeWindows: [WorkCodeTimeWindow(startMinute: 360, endMinute: 540)],
        ),
      );
      final repository = ScheduleRepository(db);
      final dated = WorkOccurrenceCoworkerRepository(db);
      final saved = ScheduleItem(
        id: 'roster-ocr-original',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.shift,
        title: 'Saved morning shift',
        startDate: date,
        timeZoneId: 'America/Barbados',
        code: code,
        employerName: company,
        coworkers: const ['Original Peer'],
        intervals: [EventInterval.sameDay(startMinute: 360, endMinute: 540)],
        importProvenance: ScheduleImportProvenance(
          format: 'pdf-ocr',
          uid: 'roster-cell-original',
          sourceName: 'first.pdf',
          sourceText: 'Roster cell A1',
          importedAt: today.toUtc(),
        ),
      );
      await repository.save(saved);
      await dated.restoreLegacyItemCoworkers([saved]);
      expect((await dated.getAll()).single.coworkers, ['Original Peer']);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            scheduleDatabaseProvider.overrideWithValue(db),
            deviceTimeZoneIdProvider.overrideWith(
              (ref) async => 'America/Barbados',
            ),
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
      await tester.drag(find.byType(ListView), const Offset(0, -700));
      await tester.pumpAndSettle();
      final picker = find.byKey(const ValueKey('roster-first-date'));
      await tester.ensureVisible(picker);
      await tester.drag(find.byType(ListView).first, const Offset(0, 120));
      await tester.pumpAndSettle();
      await tester.tap(picker);
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      await selectRosterStaffRow(tester, 'Person One');
      await showBuildRosterReview(tester);
      await openImportSection(tester, 'smart-import-group-issues');
      await excludeAllUnresolvedRosterCells(tester);
      await tester.tap(find.byKey(const ValueKey('smart-import-save-changes')));
      await tester.pumpAndSettle();
      final after = (await repository.getItems()).single;
      expect(after.id, saved.id);
      expect(after.coworkers, ['Original Peer', 'Synthetic Coworker']);
      expect((await dated.getAll()).single.coworkers, after.coworkers);
    },
  );
}
