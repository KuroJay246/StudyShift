import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shift_study/application/dependencies.dart';
import 'package:shift_study/data/schedule_backup.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/data/schedule_repository.dart';
import 'package:shift_study/data/work_occurrence_coworker_repository.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/presentation/app_theme.dart';
import 'package:shift_study/presentation/screens/backup_restore_page.dart';
import 'package:shift_study/presentation/screens/schedule_import_page.dart';

ScheduleItem _shift(String id, int start, {String employer = 'Synthetic A'}) =>
    ScheduleItem(
      id: id,
      title: 'Synthetic shift $id',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.shift,
      startDate: const CivilDate(2026, 11, 9),
      timeZoneId: 'America/Barbados',
      code: 'A1',
      employerName: employer,
      supervisorName: 'Synthetic Supervisor',
      intervals: [
        EventInterval.sameDay(startMinute: start, endMinute: start + 180),
      ],
      isCompleted: true,
      actualIntervals: [
        EventInterval.sameDay(startMinute: start, endMinute: start + 200),
      ],
    );

// Each mount gets a fresh connection, navigator and provider container.
// Only the synthetic SQLite file survives remounts.
Future<void> _withDatabase(
  WidgetTester tester,
  File file,
  Future<void> Function(ScheduleDatabase db) body,
) async {
  final db = ScheduleDatabase.forTesting(NativeDatabase(file));
  try {
    await body(db);
  } finally {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await db.close();
  }
}

Future<void> _open(
  WidgetTester tester,
  ScheduleDatabase db,
  Widget page,
) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        scheduleDatabaseProvider.overrideWithValue(db),
        deviceTimeZoneIdProvider.overrideWith(
          (ref) async => 'America/Barbados',
        ),
      ],
      child: MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () =>
                  Navigator.of(context)
                      .push(MaterialPageRoute<void>(builder: (_) => page)),
              child: const Text('Open fixture'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open fixture'));
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String text) async {
  final finder = find.text(text);
  if (finder.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      finder,
      180,
      scrollable: find.byType(Scrollable).first,
      maxScrolls: 12,
    );
  }
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _waitFor(WidgetTester tester, Finder finder) async {
  final elapsed = Stopwatch()..start();
  while (finder.evaluate().isEmpty &&
      elapsed.elapsed < const Duration(seconds: 30)) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(finder, findsOneWidget);
  await tester.pumpAndSettle();
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'Android CSV rejects ambiguous employers and reopens a saved split without duplicate links',
    (tester) async {
      final dir = await Directory.systemTemp.createTemp('synthetic-roster-');
      final file = File('${dir.path}/roster.sqlite');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const picker = MethodChannel('app.shiftstudy/import');
      const drafts = MethodChannel('app.shiftstudy/import_draft');
      var csv =
          'date,code,coworkers,coworker_codes\n2026-11-09,A1,Synthetic Lee,A1';
      messenger.setMockMethodCallHandler(picker, (call) async {
        expect(call.method, 'openImport');
        return {
          'name': 'synthetic.csv',
          'bytes': Uint8List.fromList(utf8.encode(csv)),
        };
      });
      messenger.setMockMethodCallHandler(
        drafts,
        (call) async => call.method == 'load' ? null : true,
      );
      addTearDown(() {
        messenger.setMockMethodCallHandler(picker, null);
        messenger.setMockMethodCallHandler(drafts, null);
      });
      final shifts = [
        _shift('morning', 360),
        _shift('afternoon', 780),
        _shift('other', 1020, employer: 'Synthetic B'),
      ];
      Future<void> check(ScheduleDatabase db, {required bool linked}) async {
        final items = await ScheduleRepository(db).getItems();
        expect(items, hasLength(shifts.length));
        for (final original in shifts) {
          final saved = items.singleWhere((item) => item.id == original.id);
          expect(saved.startDate, original.startDate);
          expect(saved.employerName, original.employerName);
          expect(saved.code, original.code);
          expect(saved.supervisorName, original.supervisorName);
          expect(saved.intervals, original.intervals);
          expect(saved.isCompleted, isTrue);
          expect(saved.actualIntervals, original.actualIntervals);
          expect(
            saved.coworkers,
            linked && saved.id != 'other' ? ['Synthetic Lee'] : isEmpty,
          );
        }
        // One-off shifts store these links on the shift itself.
        expect(await WorkOccurrenceCoworkerRepository(db).getAll(), isEmpty);
      }

      Future<void> review(ScheduleDatabase db) async {
        await _open(tester, db, const ScheduleImportPage());
        await _tap(tester, 'Choose a file');
        await _waitFor(tester, find.text('Step 4 of 4 · Review changes'));
      }

      await _withDatabase(tester, file, (db) async {
        for (final shift in shifts) {
          await ScheduleRepository(db).save(shift);
        }
        await review(db);
        expect(find.text('Save changes'), findsNothing);
        final issues = find.byKey(const ValueKey('smart-import-group-issues'));
        await tester.scrollUntilVisible(
          issues,
          180,
          scrollable: find
              .descendant(
                of: find.byKey(const ValueKey('smart-import-list')),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        final tile = tester.widget<ExpansionTile>(issues);
        if (!tile.initiallyExpanded) {
          await tester.tap(find.byWidget(tile.title));
          await tester.pumpAndSettle();
        }
        expect(
          find.textContaining('More than one shift matches A1'),
          findsOneWidget,
        );
        await check(db, linked: false);
      });
      csv = 'date,code,employer,coworkers,coworker_codes\n2026-11-09,A1,Synthetic A,Synthetic Lee,A1';
      await _withDatabase(tester, file, (db) async {
        await review(db);
        await _tap(tester, 'Save changes');
        await _waitFor(tester, find.text('Open fixture'));
        await check(db, linked: true);
      });
      await _withDatabase(tester, file, (db) async {
        await check(db, linked: true);
        await review(db);
        expect(find.text('Save changes'), findsNothing);
        await check(db, linked: true);
      });
    },
  );

  testWidgets(
    'Android encrypted restore interrupted at preview retains local data and retries Merge',
    (tester) async {
      final dir = await Directory.systemTemp.createTemp('synthetic-restore-');
      final file = File('${dir.path}/restore.sqlite');
      final local = _shift('existing', 360);
      final incoming = _shift('incoming', 780);
      const phrase = 'Synthetic only 2026 restore';
      final encrypted = await const ScheduleBackupCodec().encode([
        incoming,
      ], passphrase: phrase);
      const channel = MethodChannel('app.shiftstudy/backup');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'openBackup') return encrypted;
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      Future<void> preview(ScheduleDatabase db) async {
        await _open(tester, db, const BackupRestorePage());
        await _tap(tester, 'Choose backup file');
        await tester.enterText(find.byType(TextFormField).first, phrase);
        // The busy indicator animates until the user chooses a restore mode.
        // Wait for the dialog itself, never for the whole screen to settle.
        await tester.ensureVisible(find.text('Unlock'));
        await tester.pump(const Duration(milliseconds: 400));
        await tester.tap(find.text('Unlock'));
        final deadline = Stopwatch()..start();
        final previewTitle = find.text('Review this backup');
        while (previewTitle.evaluate().isEmpty &&
            deadline.elapsed < const Duration(seconds: 45)) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(previewTitle, findsOneWidget);
        await tester.pump(const Duration(milliseconds: 400));
      }

      await _withDatabase(tester, file, (db) async {
        await ScheduleRepository(db).save(local);
        await preview(db);
        // Tear down the route and connection before any restore choice.
      });
      await _withDatabase(tester, file, (db) async {
        final saved = (await ScheduleRepository(db).getItems()).single;
        expect(saved.id, local.id);
        expect(saved.actualIntervals, local.actualIntervals);
        await preview(db);
        await tester.tap(find.text('Merge schedules'));
        await tester.pumpAndSettle();
      });
      await _withDatabase(tester, file, (db) async {
        final items = await ScheduleRepository(db).getItems();
        expect(items, hasLength(2));
        for (final original in [local, incoming]) {
          final saved = items.singleWhere((item) => item.id == original.id);
          expect(saved.intervals, original.intervals);
          expect(saved.actualIntervals, original.actualIntervals);
          expect(saved.isCompleted, isTrue);
        }
      });
    },
  );
}
