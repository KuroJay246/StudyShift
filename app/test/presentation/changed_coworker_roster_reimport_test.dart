import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/application/dependencies.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/data/schedule_import_history_repository.dart';
import 'package:shift_study/data/schedule_repository.dart';
import 'package:shift_study/data/preferences_repository.dart';
import 'package:shift_study/data/work_occurrence_coworker_repository.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/presentation/screens/settings_page.dart';

void main() {
  const channel = MethodChannel('app.shiftstudy/import');

  testWidgets('newer employee roster changes only its dated coworker link', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    var fileIndex = 0;
    final files = [
      File('test/fixtures/synthetic-coworker-roster-old.csv'),
      File('test/fixtures/synthetic-coworker-roster-new.csv'),
      File('test/fixtures/synthetic-coworker-roster-added.csv'),
      File('test/fixtures/synthetic-coworker-roster-old.csv'),
    ];
    final fileBytes = files.map((file) => file.readAsBytesSync()).toList();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          expect(call.method, 'openImport');
          final index = fileIndex++;
          return {
            'name': files[index].uri.pathSegments.last,
            'bytes': fileBytes[index],
          };
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          scheduleDatabaseProvider.overrideWithValue(database),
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

    Future<void> importRoster() async {
      final item = find.text('Smart Import');
      if (item.evaluate().isEmpty) {
        final section = find.byKey(const ValueKey('more-section-Calendar'));
        await tester.dragUntilVisible(
          section,
          find
              .descendant(
                of: find.byType(SettingsPage).first,
                matching: find.byType(ListView),
              )
              .first,
          const Offset(0, -180),
        );
        if (item.evaluate().isEmpty) {
          await tester.tap(section);
          await tester.pumpAndSettle();
        }
      }
      await tester.ensureVisible(item);
      await tester.tap(item);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Choose a file'));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListView).first, const Offset(0, -700));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Match columns and preview'));
      await tester.tap(find.text('Match columns and preview'));
      await tester.pumpAndSettle();
      final owner = find.byKey(
        const ValueKey('smart-import-employee-Synthetic Owner'),
      );
      await tester.scrollUntilVisible(
        owner,
        120,
        scrollable: find
            .descendant(
              of: find.byKey(const ValueKey('smart-import-employee-list')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      final rect = tester.getRect(owner);
      await tester.tapAt(Offset(rect.center.dx, rect.top + 10));
      await tester.pumpAndSettle();
      final next = find.byKey(const ValueKey('smart-import-continue-employee'));
      await tester.ensureVisible(next);
      ScaffoldMessenger.of(tester.element(next)).removeCurrentSnackBar();
      await tester.pumpAndSettle();
      await tester.tap(next);
      await tester.pumpAndSettle();
      if (fileIndex == 2) {
        expect(
          find.text('1 existing shift with coworker updates'),
          findsOneWidget,
        );
        expect(find.text('Coworker change needs review'), findsOneWidget);
        expect(
          find.text(
            'Select the coworker row below to confirm the replacement, then save. Nothing changes until you do.',
          ),
          findsOneWidget,
        );
        final replacement = find.ancestor(
          of: find.text('Owner A1 shift'),
          matching: find.byType(CheckboxListTile),
        );
        expect(tester.widget<CheckboxListTile>(replacement).value, false);
        expect(find.text('Save changes'), findsNothing);
        await tester.drag(
          find.byKey(const ValueKey('smart-import-list')),
          const Offset(0, -280),
        );
        await tester.pumpAndSettle();
        await tester.tap(replacement);
        await tester.pumpAndSettle();
      } else if (fileIndex >= 3) {
        expect(find.text('Save changes'), findsNothing);
        return;
      }
      await tester.ensureVisible(find.text('Save changes'));
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
    }

    await importRoster();
    final repository = ScheduleRepository(database);
    final first = (await repository.getItems()).single;
    // Diagnostic source identity is asserted so a later parser change cannot
    // silently turn this into an unrelated manual-shift case.
    expect(first.importProvenance?.format, 'Shift & Study CSV v1');
    final links = WorkOccurrenceCoworkerRepository(database);
    expect(first.coworkers, ['Synthetic First']);
    expect(
      (await links.getForOccurrence(first.id, first.startDate))?.coworkers,
      ['Synthetic First'],
    );

    await importRoster();
    final saved = (await repository.getItems()).single;
    expect(fileIndex, 2);
    expect(saved.id, first.id);
    expect(saved.intervals, first.intervals);
    expect(saved.code, 'A1');
    expect(saved.coworkers, ['Synthetic Second']);
    final allLinks = await links.getAll();
    expect(allLinks, hasLength(1));
    expect(allLinks.single.shiftItemId, first.id);
    expect(allLinks.single.occurrenceDate, const CivilDate(2026, 11, 24));
    expect(allLinks.single.rosterCode, 'A1');
    expect(allLinks.single.coworkers, ['Synthetic Second']);
    final history = await ScheduleImportHistoryRepository(database)
        .getEntries();
    expect(history, hasLength(2));
    expect(history.first.acceptedCount, 1);

    // Editing an imported shift can leave its saved dated roster link intact.
    // A later roster must protect names from both records before proposing a
    // replacement, even when the new roster only adds names to that link.
    await repository.save(
      saved.copyWith(coworkers: const ['Synthetic Second', 'Manual Partner']),
    );
    await importRoster();
    expect(fileIndex, 3);
    expect((await repository.getItems()).single.coworkers, const [
      'Synthetic Second',
      'Manual Partner',
    ]);
    expect((await links.getAll()).single.coworkers, ['Synthetic Second']);
    expect(
      await ScheduleImportHistoryRepository(database).getEntries(),
      hasLength(2),
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          scheduleDatabaseProvider.overrideWithValue(database),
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

    // A manually recorded shift can share the roster date, code and time.
    // Its coworker names must not become replaceable roster relationships.
    await repository.delete(saved.id);
    await repository.save(
      ScheduleItem(
        id: 'manual-a1',
        kind: ScheduleKind.work,
        title: 'Manual A1 shift',
        startDate: saved.startDate,
        intervals: saved.intervals,
        timeZoneId: saved.timeZoneId,
        code: saved.code,
        coworkers: const ['Manual Partner'],
        employerName: saved.employerName,
      ),
    );
    await importRoster();
    final manual = (await repository.getItems()).single;
    expect(fileIndex, 4);
    expect(manual.id, 'manual-a1');
    expect(manual.coworkers, const ['Manual Partner']);
    expect(
      await ScheduleImportHistoryRepository(database).getEntries(),
      hasLength(2),
    );
  });
}
