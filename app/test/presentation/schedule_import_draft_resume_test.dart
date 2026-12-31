import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/application/dependencies.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/data/schedule_import_history_repository.dart';
import 'package:shift_study/data/schedule_repository.dart';
import 'package:shift_study/data/work_code_legend_repository.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/domain/work_code_legend.dart';
import 'package:shift_study/presentation/screens/schedule_import_page.dart';

const _ics = '''BEGIN:VCALENDAR
VERSION:2.0
PRODID:-//StudyShift//Synthetic test//EN
BEGIN:VEVENT
DTSTAMP:20261130T120000Z
UID:synthetic-chemistry-lecture
DTSTART;TZID=America/Barbados:20261201T090000
DTEND;TZID=America/Barbados:20261201T100000
SUMMARY:Chemistry lecture
END:VEVENT
END:VCALENDAR''';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const fileChannel = MethodChannel('app.shiftstudy/import');
  const draftChannel = MethodChannel('app.shiftstudy/import_draft');
  var failClear = false;
  final platformDraft = <String?>[null];
  final selectedFile = <String, Object?>{};

  setUp(() {
    failClear = false;
    platformDraft[0] = null;
    selectedFile
      ..clear()
      ..addAll({
        'name': 'synthetic-classes.ics',
        'bytes': Uint8List.fromList(utf8.encode(_ics)),
        'sourceUri': null,
      });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      ..setMockMethodCallHandler(fileChannel, (call) async {
        if (call.method == 'openImport') {
          return Map<String, Object?>.from(selectedFile);
        }
        if (call.method == 'readDraftSource') {
          return {'name': selectedFile['name'], 'bytes': selectedFile['bytes']};
        }
        return null;
      })
      ..setMockMethodCallHandler(draftChannel, (call) async {
        switch (call.method) {
          case 'load':
            return platformDraft[0];
          case 'save':
            platformDraft[0] = call.arguments as String;
            return true;
          case 'clear':
            if (failClear) return false;
            platformDraft[0] = null;
            return true;
          default:
            throw MissingPluginException();
        }
      });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      ..setMockMethodCallHandler(fileChannel, null)
      ..setMockMethodCallHandler(draftChannel, null);
  });

  Widget draftApp(ScheduleDatabase database) => ProviderScope(
      overrides: [
        scheduleDatabaseProvider.overrideWithValue(database),
        deviceTimeZoneIdProvider.overrideWith(
          (ref) async => 'America/Barbados',
        ),
      ],
      child: const MaterialApp(home: ScheduleImportPage()),
    );

  testWidgets('committed import cannot reopen after interrupted draft cleanup', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final repository = ScheduleRepository(database);
    await tester.pumpWidget(draftApp(database));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose a file'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 600));
    final checkpoint = platformDraft.single;
    expect(checkpoint, isNotNull);
    final save = find.byKey(const ValueKey('smart-import-save-changes'));
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    final before = (await repository.getItems()).single;
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();

    // Simulate process loss after the SQLite commit but before platform clear.
    platformDraft[0] = checkpoint;
    await tester.pumpWidget(draftApp(database));
    await tester.pumpAndSettle();
    expect(find.text('Resume Smart Import?'), findsNothing);
    expect(find.textContaining('already saved'), findsOneWidget);
    expect(platformDraft.single, isNull);
    expect((await repository.getItems()).single.id, before.id);
    expect(await database.select(database.scheduleImportHistoryRows).get(), hasLength(1));
  });

  testWidgets('unreadable CSV explains recovery without writing a draft', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    selectedFile
      ..['name'] = 'sample.csv'
      ..['bytes'] = Uint8List.fromList([255, 243, 13, 10])
      ..['sourceUri'] = 'content://example.test/document/50';

    await tester.pumpWidget(draftApp(database));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose a file'));
    await tester.pumpAndSettle();
    expect(find.textContaining('CSV UTF-8'), findsOneWidget);
    expect(find.textContaining('Invalid UTF-8 byte'), findsNothing);
    expect(find.text('Choose a file'), findsOneWidget);
    expect(platformDraft.single, isNull);
    expect(await ScheduleRepository(database).getItems(), isEmpty);
  });

  testWidgets('a quiet import stays quiet after resuming a draft', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    selectedFile
      ..clear()
      ..addAll({
        'name': 'demo.csv',
        'bytes': Uint8List.fromList(
          utf8.encode(
            'date,title,category,start,end,time_zone\n'
            '2032-03-02,Quiet shift,shift,09:00,13:00,UTC\n',
          ),
        ),
        'sourceUri': null,
      });
    final toggle = find.byKey(const Key('import-shift-reminders'));
    await tester.pumpWidget(draftApp(database));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose a file'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(toggle);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.pumpWidget(draftApp(database));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Resume import'));
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
    expect(await ScheduleRepository(database).getItems(), isEmpty);
  });

  testWidgets('system Back keeps a staged review available to resume', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);

    await tester.pumpWidget(draftApp(database));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose a file'));
    await tester.pumpAndSettle();
    expect(find.text('Chemistry lecture'), findsOneWidget);
    expect(find.byKey(const Key('import-shift-reminders')), findsNothing);
    await tester.pump(const Duration(milliseconds: 600));

    expect(platformDraft[0], isNotNull);
    expect(await ScheduleRepository(database).getItems(), isEmpty);
    final saved = jsonDecode(platformDraft[0]!) as Map<String, Object?>;
    expect(saved['version'], 1);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.pumpWidget(draftApp(database));
    await tester.pumpAndSettle();
    expect(find.text('Resume Smart Import?'), findsOneWidget);
    final beforeBack = platformDraft[0];
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(platformDraft[0], beforeBack);
    expect(find.text('Resume Smart Import?'), findsOneWidget);
    await tester.tap(find.text('Resume import'));
    await tester.pumpAndSettle();

    expect(find.text('Chemistry lecture'), findsOneWidget);
    expect(find.text('Review before applying changes'), findsOneWidget);
    expect(await ScheduleRepository(database).getItems(), isEmpty);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.pumpWidget(draftApp(database));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discard draft'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 600));
    expect(platformDraft[0], isNull);
    expect(find.text('Choose a file'), findsOneWidget);
    expect(await ScheduleRepository(database).getItems(), isEmpty);
  });

  void stagePartialBatch() {
    final proposals = [
      {
        'id': 'partial',
        'code': 'T8',
        'employer': 'Example',
        'assignmentDetails': '1300-16O0 Dispatch',
        'windows': [
          {'start': 480, 'end': 720, 'endDayOffset': 0},
        ],
      },
    ];
    platformDraft[0] = jsonEncode({
      'version': 1,
      'state': {
        'step': 'review',
        'sourceName': 'second.pdf',
        'sourceType': 'batch',
        'rosterLegendProposalsBySource': {'first.pdf': proposals},
        'rosterLegendConflictsBySource': {},
        'rosterLegendConflictPeersBySource': {},
        'rosterDateOverrides': {},
        'manualSupervisorProfileChoices': {},
        'rosterLegendProposals': proposals,
        'rows': [
          for (final file in ['first.pdf', 'second.pdf'])
            {
              'sourceName': file,
              'included': true,
              'proposal': {
                'item': {
                  'id': 'row-$file',
                  'kind': 'work',
                  'title': 'Shift from $file',
                  'code': 'T8',
                  'employerName': 'Example',
                  'startDate': '2034-03-01',
                  'intervals': [
                    {'startMinute': 480, 'endMinute': 720},
                  ],
                },
              },
            },
        ],
      },
    });
  }

  testWidgets('editing an earlier file leaves later and custom titles alone', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    stagePartialBatch();
    await tester.pumpWidget(draftApp(database));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Resume import'));
    await tester.pumpAndSettle();
    final edit = find.byTooltip('Review or correct T8');
    await tester.scrollUntilVisible(
      edit,
      220,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(edit);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use in import'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 600));
    final state = jsonDecode(platformDraft[0]!)['state'];
    expect(
      [for (final row in state['rows']) row['proposal']['item']['title']],
      ['Shift from first.pdf', 'Shift from second.pdf'],
    );
    expect(await ScheduleRepository(database).getItems(), isEmpty);
  });

  testWidgets('earlier parser draft needs renewed review and keeps provenance', (tester) async {
    final db = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    await tester.pumpWidget(draftApp(db));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose a file'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    final envelope = jsonDecode(platformDraft.single!) as Map;
    final state = envelope['state'] as Map;
    state['parserVersion'] = '0';
    platformDraft[0] = jsonEncode(envelope);
    await tester.pumpWidget(draftApp(db));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Resume import'));
    await tester.pumpAndSettle();
    final save = find.byKey(const ValueKey('smart-import-save-changes'));
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.text('Review earlier import'), findsOneWidget);
    await tester.tap(find.text('Back to review'));
    await tester.pumpAndSettle();
    expect(await ScheduleRepository(db).getItems(), isEmpty);
    await tester.pump(const Duration(milliseconds: 600));
    expect(jsonDecode(platformDraft.single!)['state']['parserVersion'], '0');
    await tester.tap(save);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use reviewed entries'));
    await tester.pumpAndSettle();
    expect((await ScheduleRepository(db).getItems()).single.title, 'Chemistry lecture');
    expect((await db.select(db.scheduleImportHistoryRows).get()).single.parserVersion, '0');
  });

  testWidgets('same filename append preserves a directory-only review', (tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1100));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final db = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    stagePartialBatch();
    final envelope = jsonDecode(platformDraft.single!) as Map;
    final state = envelope['state'] as Map;
    state['rosterLegendProposals'][0]['assignmentDetails'] = 'Dispatch';
    state['rosterLegendConflictsBySource'] = {};
    state['rosterLegendConflictPeersBySource'] = {};
    state['rosterDateOverrides'] = {};
    state['manualSupervisorProfileChoices'] = {};
    state['rows'] = [];
    state['sourceName'] = 'work.csv';
    state['rosterLegendProposalsBySource'] = {'work.csv': state['rosterLegendProposals']};
    state['selectedRosterLegendIds'] = ['partial'];
    platformDraft[0] = jsonEncode(envelope);
    selectedFile
      ..['name'] = 'work.csv'
      ..['bytes'] = Uint8List.fromList(utf8.encode(
        'date,title,category,start,end,time_zone\n'
        '2034-03-06,Delivery,shift,09:00,13:00,UTC\n',
      ));
    await tester.pumpWidget(draftApp(db));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Resume import'));
    await tester.pumpAndSettle();
    final add = find.byKey(const ValueKey('smart-import-add-file'));
    expect(find.text('Add another file'), findsOneWidget);
    await tester.ensureVisible(add);
    await tester.pumpAndSettle();
    await tester.tap(add);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 600));
    final after = jsonDecode(platformDraft.single!)['state'] as Map;
    expect(after['sourceName'], 'work (2).csv');
    expect(after['rosterLegendProposalsBySource'], contains('work.csv'));
    expect(after['selectedRosterLegendIds'], contains('partial'));
    final sources = after['documents'] as Map;
    expect(sources['work (2).csv']['name'], 'work.csv');
    expect(sources['work (2).csv']['type'], 'csv');
    expect(sources['work (2).csv']['digest'], matches(RegExp(r'^[a-f0-9]{64}$')));
    expect(sources['work (2).csv']['parserVersion'], '1');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.pumpWidget(draftApp(db));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Resume import'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 600));
    final resumed = jsonDecode(platformDraft.single!)['state'];
    expect(resumed['documents'], sources);
    expect(after['rows'], hasLength(1));
    expect(await ScheduleRepository(db).getItems(), isEmpty);
  });

  testWidgets('legacy partial shift needs review only for its source', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    stagePartialBatch();
    final first = find.widgetWithText(CheckboxListTile, 'Shift from first.pdf');
    final other = find.widgetWithText(CheckboxListTile, 'Shift from second.pdf');
    Future<void> resume() async {
      await tester.pumpWidget(draftApp(database));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Resume import'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        first,
        220,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
    }

    await resume();
    expect(tester.widget<CheckboxListTile>(first).value, isFalse);
    expect(tester.widget<CheckboxListTile>(other).value, isTrue);
    expect(find.textContaining('Check T8 times'), findsOneWidget);
    await tester.ensureVisible(first);
    await tester.pumpAndSettle();
    await tester.tap(first);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await resume();
    expect(tester.widget<CheckboxListTile>(first).value, isTrue);
    expect(await ScheduleRepository(database).getItems(), isEmpty);
  });

  for (final change in ['details', 'hours', 'removed', 'unrelated']) {
    testWidgets('resumed code replacement rechecks directory change: $change', (
      tester,
    ) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      final directory = WorkCodeLegendRepository(database);
      final original = WorkCodeLegend(
        id: 'local',
        code: 'D4',
        employer: 'Synthetic clinic',
        assignmentDetails: change == 'hours'
            ? 'Outpatient desk'
            : 'Ward reception',
        timeWindows: const [
          WorkCodeTimeWindow(startMinute: 480, endMinute: 960),
        ],
      );
      await directory.save(original);
      final proposals = [
        for (final code in ['D4', 'D5'])
          {
            'id': 'proposal-$code',
            'code': code,
            'employer': 'Synthetic clinic',
            'assignmentDetails': 'Outpatient desk',
            'effectiveStart': '2034-03-01',
            'effectiveEnd': '2034-03-05',
            'windows': [
              {'start': 480, 'end': 960, 'endDayOffset': 0},
            ],
          },
      ];
      platformDraft[0] = jsonEncode({
        'version': 1,
        'state': {
          'step': 'review',
          'sourceName': 'staff.pdf',
          'sourceType': 'pdfOcr',
          'rosterLegendProposalsBySource': {'staff.pdf': proposals},
          'rosterLegendConflictsBySource': {},
          'rosterLegendConflictPeersBySource': {},
          'rosterDateOverrides': {},
          'manualSupervisorProfileChoices': {},
          'rosterLegendProposals': proposals,
          'selectedRosterLegendIds': ['proposal-D4', 'proposal-D5'],
        },
      });
      final code = find.widgetWithText(CheckboxListTile, 'D4');
      Future<void> resume({required bool selected}) async {
        await tester.pumpWidget(draftApp(database));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Resume import'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(code);
        await tester.pumpAndSettle();
        expect(tester.widget<CheckboxListTile>(code).value, selected);
        expect(
          tester
              .widget<CheckboxListTile>(
                find.widgetWithText(CheckboxListTile, 'D5'),
              )
              .value,
          isTrue,
        );
      }

      Future<void> pause() async {
        await tester.pump(const Duration(milliseconds: 600));
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      }

      // Older drafts cannot prove the displayed meaning was approved.
      await resume(selected: false);
      await tester.tap(code);
      await tester.pumpAndSettle();
      await pause();
      await resume(selected: true);
      await pause();
      switch (change) {
        case 'details':
          await directory.save(
            original.copyWith(assignmentDetails: 'Lab intake'),
          );
        case 'hours':
          await directory.save(
            original.copyWith(
              assignmentDetails: 'Outpatient desk',
              timeWindows: const [
                WorkCodeTimeWindow(startMinute: 540, endMinute: 960),
              ],
            ),
          );
        case 'removed':
          await directory.delete(original.id);
        case 'unrelated':
          await directory.save(
            const WorkCodeLegend(
              id: 'other',
              code: 'D4',
              employer: 'Other workplace',
              assignmentDetails: 'Unrelated',
            ),
          );
      }
      await resume(selected: change == 'unrelated');
      if (change == 'hours') {
        expect(find.textContaining('Saved hours'), findsOneWidget);
      }
      if (change == 'details') {
        expect(find.textContaining('Lab intake'), findsOneWidget);
        expect(
          (await directory.getItems()).single.assignmentDetails,
          'Lab intake',
        );
      }
    });
  }

  testWidgets(
    'a draft that cannot be decoded stays saved until explicit discard',
    (tester) async {
      platformDraft[0] = jsonEncode({
        'version': 1,
        'state': {'step': 'review'},
      });
      final originalDraft = platformDraft[0];
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            scheduleDatabaseProvider.overrideWithValue(database),
            deviceTimeZoneIdProvider.overrideWith(
              (ref) async => 'America/Barbados',
            ),
          ],
          child: const MaterialApp(home: ScheduleImportPage()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Resume import'));
      await tester.pumpAndSettle();

      expect(platformDraft[0], originalDraft);
      expect(
        find.textContaining('saved import could not be opened'),
        findsOneWidget,
      );
      expect(find.text('Discard saved draft'), findsOneWidget);
      expect(await ScheduleRepository(database).getItems(), isEmpty);

      await tester.tap(find.byKey(const ValueKey('smart-import-choose-file')));
      await tester.pumpAndSettle();
      expect(find.text('Start a new import?'), findsOneWidget);
      expect(platformDraft[0], originalDraft);
      await tester.tap(find.text('Keep saved draft'));
      await tester.pumpAndSettle();
      expect(platformDraft[0], originalDraft);

      await tester.tap(find.text('Discard saved draft'));
      await tester.pumpAndSettle();
      expect(platformDraft[0], isNull);
    },
  );

  testWidgets('a malformed draft requires deliberate discard before reuse', (
    tester,
  ) async {
    platformDraft[0] = '{broken';
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          scheduleDatabaseProvider.overrideWithValue(database),
          deviceTimeZoneIdProvider.overrideWith(
            (ref) async => 'America/Barbados',
          ),
        ],
        child: const MaterialApp(home: ScheduleImportPage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(platformDraft[0], '{broken');
    expect(find.text('Discard saved draft'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('smart-import-choose-file')));
    await tester.pumpAndSettle();
    expect(find.text('Start a new import?'), findsOneWidget);
    expect(platformDraft[0], '{broken');

    await tester.tap(find.text('Discard and continue'));
    await tester.pumpAndSettle();
    expect(platformDraft[0], isNull);
  });

  testWidgets('restores roster table and date review without source bytes', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    selectedFile
      ..clear()
      ..addAll({
        'name': 'synthetic-roster.csv',
        'bytes': Uint8List.fromList(
          utf8.encode(
            'Employee,Nov 23 2026,Nov 24 2026,Nov 25 2026\n'
            'Synthetic Owner,AV,,\n',
          ),
        ),
      });

    Widget app() => ProviderScope(
      overrides: [
        scheduleDatabaseProvider.overrideWithValue(database),
        deviceTimeZoneIdProvider.overrideWith(
          (ref) async => 'America/Barbados',
        ),
      ],
      child: const MaterialApp(home: ScheduleImportPage()),
    );

    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose a file'));
    await tester.pumpAndSettle();
    expect(find.text('Step 2 of 4 · Check document'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 600));
    expect(platformDraft[0], isNotNull);
    final savedState =
        (jsonDecode(platformDraft[0]!) as Map<String, Object?>)['state']
            as Map<String, Object?>;
    expect(savedState['step'], 'confirmDates');

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Resume import'));
    await tester.pumpAndSettle();

    expect(find.text('Step 2 of 4 · Check document'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('roster-date-coverage-summary')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('open-roster-date-review')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('roster-date-coverage')), findsOneWidget);
    expect(await ScheduleRepository(database).getItems(), isEmpty);
    final stored = jsonDecode(platformDraft[0]!) as Map<String, Object?>;
    final state = stored['state'] as Map<String, Object?>;
    expect(state.containsKey('recognizedText'), isTrue);
    expect(state.containsKey('pendingTableBytes'), isFalse);
  });

  testWidgets(
    'coloured roster drafts retain page-specific review and legend evidence',
    (tester) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      final tokens = [
        for (final page in [0, 1])
          for (final entry in [
            ('December 2031', .18, .04, .32, .06),
            ('Dec ${1 + 3 * page}, 2031', .18, .10, .29, .12),
            ('Dec ${2 + 3 * page}, 2031', .42, .10, .53, .12),
            ('Dec ${3 + 3 * page}, 2031', .66, .10, .77, .12),
            (
              page == 0 ? 'Synthetic Alpha' : 'Synthetic Beta',
              .02,
              .20,
              .13,
              .22,
            ),
            ('A1', .20, .20, .23, .22),
            ('B2', .44, .20, .48, .22),
            ('OFF', .68, .20, .72, .22),
            if (page == 1) ('COLOR KEY', .05, .45, .20, .48),
            if (page == 1)
              ('Black = contract break (no schedule item)', .10, .50, .70, .54),
          ])
            {
              'text': entry.$1,
              'left': entry.$2,
              'top': entry.$3,
              'right': entry.$4,
              'bottom': entry.$5,
              'page': page,
              'confidence': .99,
              if (entry.$1 == 'A1')
                'visualRegions': [
                  {
                    'id': 'fill-$page',
                    'page': page,
                    'left': .19,
                    'top': .195,
                    'right': .27,
                    'bottom': .225,
                    'argb': page == 0 ? 0xFF00AA44 : 0xFF000000,
                    'confidence': .98,
                    'source': 'synthetic-fill',
                  },
                  if (page == 1)
                    {
                      'id': 'legend-swatch',
                      'page': page,
                      'left': .05,
                      'top': .50,
                      'right': .09,
                      'bottom': .54,
                      'argb': 0xFF000000,
                      'confidence': .99,
                      'source': 'synthetic-fill',
                    },
                ],
            },
      ];
      selectedFile
        ..clear()
        ..addAll({
          'name': 'synthetic-colour-pages.pdf',
          'text': 'Synthetic roster table',
          'tokens': jsonEncode(tokens),
        });
      await tester.pumpWidget(draftApp(database));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Choose a file'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 600));

      Map<String, dynamic> readDraft() => jsonDecode(platformDraft.single!);
      Map<String, dynamic> cell(
        Map<String, dynamic> draft,
        int page,
        int column,
      ) {
        final tables = draft['state']['rosterDetection']['candidates'] as List;
        final table = tables.singleWhere((entry) => entry['page'] == page);
        return table['rows'].first['cells'][column] as Map<String, dynamic>;
      }

      Future<void> resume() async {
        await tester.pumpWidget(draftApp(database));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Resume import'));
        await tester.pumpAndSettle();
        await tester.pump(const Duration(milliseconds: 600));
      }

      final before = readDraft();
      expect(cell(before, 0, 0)['requiresVisualReview'], isTrue);
      expect(
        cell(before, 1, 0)['visualMeaning'],
        'contract break (no schedule item)',
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await resume();
      for (final page in [0, 1]) {
        final restored = cell(readDraft(), page, 0);
        expect(restored['visualFills'], cell(before, page, 0)['visualFills']);
        expect(restored['visualFills'].single['id'], 'fill-$page');
        expect(restored['requiresVisualReview'], page == 0);
        expect(
          restored['visualMeaning'],
          cell(before, page, 0)['visualMeaning'],
        );
      }

      // Pre-fix drafts retained token regions but omitted the cell mapping.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      final older = readDraft();
      for (final page in [0, 1]) {
        cell(older, page, 0)
          ..remove('visualFills')
          ..remove('requiresVisualReview')
          ..remove('visualMeaning');
      }
      platformDraft[0] = jsonEncode(older);
      await resume();
      for (final page in [0, 1]) {
        expect(cell(readDraft(), page, 0)['requiresVisualReview'], isTrue);
        expect(cell(readDraft(), page, 0)['visualMeaning'], isNull);
        expect(cell(readDraft(), page, 1)['requiresVisualReview'], isNot(true));
      }
      expect(await ScheduleRepository(database).getItems(), isEmpty);
    },
  );

  testWidgets('scanned staff ID requires explicit review and survives resume', (tester) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    Map<String, Object?> word(String text, double x, double y, {bool region = false}) => {
      'text': text, 'left': x, 'right': x + .03, 'top': y, 'bottom': y + .01,
      'page': 0, 'source': region ? 'regionOcr' : 'fullPageOcr',
      'geometryOrigin': 'ocrElementBounds', 'confidence': .99,
      'observationId': '$region/$x/$y', 'recognitionPassId': '$region',
    };
    selectedFile
      ..clear()
      ..addAll({
        'name': 'synthetic-staff.pdf',
        'text': 'Synthetic roster',
        'tokens': jsonEncode([
          word('Staff', .01, .09), word('ID', .05, .09), word('Name', .14, .09),
          for (var i = 0; i < 3; i++) word('2034-05-${12+i}', .32 + .21*i, .09),
          for (var j = 0; j < 3; j++) ...[
            word('00${j+1}-A', .02, .14 + .02*j),
            if (j == 0) word('O01-A', .021, .14, region: true),
            if (j == 1) word('O01-A', .021, .16, region: true),
            if (j == 0) word('OO1-A', .022, .14, region: true),
            if (j == 2) word('42', .059, .18),
            word('Taylor', .14, .14 + .02*j),
            word('Sample', .19, .14 + .02*j),
            for (var i = 0; i < 3; i++) word('R$i', .32 + .21*i, .14 + .02*j),
          ],
        ]),
      });
    Future<void> mount() async {
      await tester.pumpWidget(ProviderScope(
        overrides: [
          scheduleDatabaseProvider.overrideWithValue(database),
          deviceTimeZoneIdProvider.overrideWith((ref) async => 'UTC'),
        ],
        child: const MaterialApp(home: ScheduleImportPage()),
      ));
      await tester.pumpAndSettle();
    }
    await mount();
    await tester.tap(find.text('Choose a file'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-roster-dates')));
    await tester.pumpAndSettle();
    expect(find.textContaining('001-A'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('roster-staff-search')), '003-A');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('correct-roster-staff-name-2')));
    await tester.pumpAndSettle();
    final fragment = find.byKey(const ValueKey('review-id-003-A'));
    expect(tester.widget<ChoiceChip>(fragment).onSelected, isNull);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('roster-staff-search')), 'OO1-A');
    await tester.pumpAndSettle();
    expect(find.text('Taylor Sample'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('roster-staff-option-0')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('correct-roster-staff-name-0')));
    await tester.pumpAndSettle();
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(320, 780);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final choice = find.byKey(const ValueKey('review-id-001-A'));
    expect(tester.widget<ChoiceChip>(choice).selected, isFalse);
    final duplicate = find.byKey(const ValueKey('review-id-O01-A'));
    expect(tester.widget<ChoiceChip>(duplicate).onSelected, isNull);
    await tester.ensureVisible(choice);
    await tester.pumpAndSettle();
    await tester.tap(choice);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('save-roster-staff-name-correction')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    tester.platformDispatcher.clearTextScaleFactorTestValue();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('Staff ID 001-A'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Continue')).onPressed, isNotNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await mount();
    await tester.tap(find.text('Resume import'));
    await tester.pumpAndSettle();
    expect(find.text('Staff ID 001-A'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    final draft = jsonDecode(platformDraft.single!);
    final row = draft['state']['rosterDetection']['candidates'][0]['rows'][0];
    expect(row['staffId'], '001-A');
    row['nameObservations'][0]['text'] = 'Revised';
    platformDraft[0] = jsonEncode(draft);
    await mount();
    await tester.tap(find.text('Resume import'));
    await tester.pumpAndSettle();
    expect(find.text('Staff ID 001-A'), findsNothing);
    expect(find.textContaining('Staff ID needs review'), findsWidgets);
    expect(await ScheduleRepository(database).getItems(), isEmpty);
  });

  testWidgets(
    'retains recognition evidence and alternatives when roster draft resumes',
    (tester) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      final tokens = [
        for (final entry in [
          ('2026-12-01', .16),
          ('2026-12-02', .41),
          ('2026-12-03', .66),
        ])
          {
            'text': entry.$1,
            'left': entry.$2,
            'top': .10,
            'right': entry.$2 + .08,
            'bottom': .12,
            'page': 0,
            'source': 'pdfText',
            'observationId': 'pdf/0/${entry.$1}',
            'recognitionPassId': 'pdfium-text',
            'geometryOrigin': 'pdfCharacterBounds',
            'confidence': null,
          },
        {
          'text': 'Synthetic Worker',
          'left': .02,
          'top': .20,
          'right': .13,
          'bottom': .22,
          'page': 0,
          'source': 'pdfText',
          'observationId': 'pdf/0/staff-name',
          'recognitionPassId': 'pdfium-text',
          'geometryOrigin': 'pdfCharacterBounds',
          'confidence': null,
        },
        {
          'text': 'Synthetik Worker',
          'left': .021,
          'top': .20,
          'right': .129,
          'bottom': .22,
          'page': 0,
          'source': 'pdfText',
          'observationId': 'pdf/0/staff-name-alt',
          'recognitionPassId': 'pdfium-text',
          'geometryOrigin': 'pdfCharacterBounds',
          'confidence': null,
        },
        for (final entry in [('A1', 'pdfText'), ('AI', 'fullPageOcr')])
          {
            'text': entry.$1,
            'left': .18,
            'top': .20,
            'right': .23,
            'bottom': .22,
            'page': 0,
            'source': entry.$2,
            'observationId': '${entry.$2}/0/shift-code',
            'recognitionPassId': entry.$2,
            'geometryOrigin': entry.$2 == 'pdfText'
                ? 'pdfCharacterBounds'
                : 'ocrElementBounds',
            'confidence': entry.$2 == 'fullPageOcr' ? .74 : null,
          },
        for (final entry in [('VS', .43), ('OFF', .68)])
          {
            'text': entry.$1,
            'left': entry.$2,
            'top': .20,
            'right': entry.$2 + .04,
            'bottom': .22,
            'page': 0,
            'source': 'fullPageOcr',
            'observationId': 'ocr/0/${entry.$1}',
            'recognitionPassId': 'mlkit-page-0',
            'geometryOrigin': 'ocrElementBounds',
            'confidence': .91,
          },
      ];
      selectedFile
        ..clear()
        ..addAll({
          'name': 'synthetic-roster.pdf',
          'text': 'Synthetic roster table',
          'tokens': jsonEncode(tokens),
        });

      Widget app() => ProviderScope(
        overrides: [
          scheduleDatabaseProvider.overrideWithValue(database),
          deviceTimeZoneIdProvider.overrideWith(
            (ref) async => 'America/Barbados',
          ),
        ],
        child: const MaterialApp(home: ScheduleImportPage()),
      );

      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Choose a file'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 600));

      Map<String, Object?> savedState() =>
          (jsonDecode(platformDraft[0]!) as Map<String, Object?>)['state']
              as Map<String, Object?>;
      Map<String, Object?> firstCell(Map<String, Object?> state) {
        final detection = state['rosterDetection'] as Map<String, Object?>;
        final candidates = detection['candidates'] as List<Object?>;
        final candidate = candidates.single as Map<String, Object?>;
        final rows = candidate['rows'] as List<Object?>;
        final row = rows.single as Map<String, Object?>;
        final cells = row['cells'] as List<Object?>;
        return cells.first as Map<String, Object?>;
      }

      Map<String, Object?> firstColumn(Map<String, Object?> state) {
        final detection = state['rosterDetection'] as Map<String, Object?>;
        final candidates = detection['candidates'] as List<Object?>;
        final candidate = candidates.single as Map<String, Object?>;
        final columns = candidate['columns'] as List<Object?>;
        return columns.first as Map<String, Object?>;
      }

      expect(platformDraft[0], isNotNull);
      final beforeResume = firstCell(savedState());
      final beforeResumeColumn = firstColumn(savedState());
      expect(beforeResumeColumn['observations'], isNotEmpty);
      expect(
        ((beforeResumeColumn['observations'] as List).first
            as Map)['observationId'],
        'pdf/0/2026-12-01',
      );
      expect(beforeResume['alternatives'], isNotEmpty);
      final observations = beforeResume['observations'] as List<Object?>;
      expect(observations, hasLength(2));
      expect(
        observations.map((value) => (value as Map)['observationId']),
        containsAll(['pdfText/0/shift-code', 'fullPageOcr/0/shift-code']),
      );
      expect(
        observations.map((value) => (value as Map)['geometryOrigin']),
        containsAll(['pdfCharacterBounds', 'ocrElementBounds']),
      );
      expect(
        observations.map((value) => (value as Map)['confidence']),
        containsAll([null, .74]),
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Resume import'));
      await tester.pumpAndSettle();

      final afterResume = firstCell(savedState());
      final afterResumeColumn = firstColumn(savedState());
      expect(
        afterResumeColumn['observations'],
        beforeResumeColumn['observations'],
      );
      expect(afterResume['observations'], observations);
      expect(afterResume['alternatives'], beforeResume['alternatives']);
      expect(afterResume['confirmedReading'], isNull);
      expect(await ScheduleRepository(database).getItems(), isEmpty);

      final beforeResumeDetection =
          savedState()['rosterDetection'] as Map<String, Object?>;
      final beforeResumeCandidate =
          (beforeResumeDetection['candidates'] as List).single
              as Map<String, Object?>;
      final beforeResumeRow =
          (beforeResumeCandidate['rows'] as List).single
              as Map<String, Object?>;
      expect(beforeResumeRow['rowId'], isNotEmpty);
      expect(beforeResumeRow['nameConflicts'], hasLength(1));
      final originalNameObservations =
          beforeResumeRow['nameObservations'] as List<Object?>;
      expect(originalNameObservations, hasLength(2));
      final originalRowId = beforeResumeRow['rowId'];

      await tester.tap(find.byKey(const ValueKey('confirm-roster-dates')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('roster-staff-option-0')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('correct-roster-staff-name-0')),
      );
      await tester.pumpAndSettle();
      final nameField = find.byKey(
        const ValueKey('roster-staff-name-correction'),
      );
      final detectedAlternative = find.byKey(
        const ValueKey('roster-name-alternative-1'),
      );
      expect(detectedAlternative, findsOneWidget);
      await tester.tap(detectedAlternative);
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextFormField>(nameField).controller!.text,
        'Synthetik Worker',
      );
      await tester.enterText(nameField, 'Synthetic Worker');
      await tester.tap(
        find.byKey(const ValueKey('save-roster-staff-name-correction')),
      );
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 600));

      Map<String, Object?> correctedDraftRow() {
        final detection =
            savedState()['rosterDetection'] as Map<String, Object?>;
        final candidate =
            (detection['candidates'] as List).single as Map<String, Object?>;
        return (candidate['rows'] as List).single as Map<String, Object?>;
      }

      final correctedBeforeResume = correctedDraftRow();
      expect(correctedBeforeResume['rowId'], originalRowId);
      expect(correctedBeforeResume['label'], 'Synthetic Worker');
      final originalDetectedLabel = correctedBeforeResume['detectedLabel'];
      expect(correctedBeforeResume['confirmedName'], 'Synthetic Worker');
      expect(
        correctedBeforeResume['confirmedNameEvidenceRevision'],
        correctedBeforeResume['nameEvidenceRevision'],
      );
      expect(correctedBeforeResume['nameConflicts'], hasLength(1));
      expect(
        correctedBeforeResume['nameObservations'],
        originalNameObservations,
      );
      expect(await ScheduleRepository(database).getItems(), isEmpty);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Resume import'));
      await tester.pumpAndSettle();

      final correctedAfterResume = correctedDraftRow();
      expect(correctedAfterResume['rowId'], originalRowId);
      expect(correctedAfterResume['label'], 'Synthetic Worker');
      expect(correctedAfterResume['confirmedName'], 'Synthetic Worker');
      expect(correctedAfterResume['nameConflicts'], hasLength(1));
      expect(
        correctedAfterResume['nameObservations'],
        originalNameObservations,
      );
      expect(await ScheduleRepository(database).getItems(), isEmpty);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();

      final changedEvidenceDraft =
          jsonDecode(platformDraft[0]!) as Map<String, Object?>;
      final changedState =
          changedEvidenceDraft['state'] as Map<String, Object?>;
      final changedDetection =
          changedState['rosterDetection'] as Map<String, Object?>;
      final changedCandidates = changedDetection['candidates'] as List;
      final changedCandidate = changedCandidates.single as Map<String, Object?>;
      final changedRows = changedCandidate['rows'] as List;
      final changedRow = changedRows.single as Map<String, Object?>;
      final changedObservations = changedRow['nameObservations'] as List;
      final changedFirstObservation =
          changedObservations.first as Map<String, Object?>;
      changedFirstObservation['text'] = 'Synthetic Worker Revised';
      platformDraft[0] = jsonEncode(changedEvidenceDraft);

      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Resume import'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 600));

      final invalidated = correctedDraftRow();
      expect(invalidated['label'], originalDetectedLabel);
      expect(invalidated['confirmedName'], isNull);
      expect(invalidated['labelNeedsReview'], isTrue);
      expect(invalidated['rowId'], originalRowId);
      expect(invalidated['nameConflicts'], isEmpty);
      expect(invalidated['nameObservations'], hasLength(2));
      expect(await ScheduleRepository(database).getItems(), isEmpty);
    },
  );

  testWidgets('legacy supervisor draft does not choose the first namesake', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 1800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    selectedFile
      ..clear()
      ..addAll({
        'name': 'synthetic-shared-names.csv',
        'bytes': Uint8List.fromList(
          utf8.encode(
            'Employee,Nov 23 2026,Nov 24 2026,Nov 25 2026\n'
            'Synthetic Owner,OFF,OFF,OFF\n'
            'Example Lead,A1,A1,OFF\n'
            'Example Lead,OFF,A1,A1\n'
            'Unique Lead,B1,B1,OFF\n',
          ),
        ),
      });
    await tester.pumpWidget(draftApp(database));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose a file'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-roster-dates')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Synthetic Owner'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue').last);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();

    final draft = jsonDecode(platformDraft.single!) as Map<String, dynamic>;
    const names = ['Example Lead', 'Unique Lead'];
    final state = draft['state'] as Map<String, dynamic>;
    state
      ..remove('manualSupervisorCandidateProfiles')
      ..remove('selectedManualSupervisorCandidateKeys')
      ..['manualSupervisorProfiles'] = [
        for (final name in names)
          {
            'name': name,
            'id': 'local-$name',
            'type': 'acting',
            'notes': 'Synthetic role',
            'phone': '',
          },
      ]
      ..['selectedManualSupervisorNames'] = names;
    platformDraft[0] = jsonEncode(draft);
    await tester.pumpWidget(draftApp(database));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Resume import'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 600));
    final restored = jsonDecode(platformDraft.single!)['state'];
    expect(restored['selectedManualSupervisorCandidateKeys'], ['0-3']);
    expect(restored['manualSupervisorCandidateProfiles'], hasLength(1));
    final profile = restored['manualSupervisorCandidateProfiles'][0]['profile'];
    expect(profile['name'], 'Unique Lead');
    expect(profile['type'], 'acting');
    expect(
      restored['unassignedSupervisorProfiles'].single,
      state['manualSupervisorProfiles'].first,
    );
    expect(restored['notices'].toString(), contains('same name'));

    Future<void> tapKey(String key) async {
      final target = find.byKey(ValueKey(key));
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tapKey('roster-supervisor-role-review');
    await tapKey('roster-supervisor-candidate-0-2');
    await tapKey('roster-supervisor-profile-0-2');
    await tester.tap(find.textContaining('Earlier draft').last);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 600));
    final revised = jsonDecode(platformDraft.single!)['state'];
    final assigned = (revised['manualSupervisorCandidateProfiles'] as List)
        .singleWhere((row) => row['candidateKey'] == '0-2');
    expect(assigned['profile'], state['manualSupervisorProfiles'].first);
    expect(revised['selectedManualSupervisorCandidateKeys'], isNot(contains('0-1')));
    // A different person now occupies one previously reviewed row.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    final changed = jsonDecode(platformDraft.single!);
    final reassigned = changed['state']['rosterDetection']['candidates'][0]['rows'][2];
    reassigned['label'] = reassigned['detectedLabel'] = 'Replacement Worker';
    platformDraft[0] = jsonEncode(changed);
    await tester.pumpWidget(draftApp(database));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Resume import'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 600));
    final checked = jsonDecode(platformDraft.single!)['state'];
    expect(checked['selectedManualSupervisorCandidateKeys'], ['0-3']);
    expect(checked['manualSupervisorCandidateProfiles'], hasLength(1));
    expect(checked['unassignedSupervisorProfiles'], contains(
      isA<Map>().having((p) => p['name'], 'name', 'Example Lead'),
    ));
    expect(await ScheduleRepository(database).getItems(), isEmpty);
  });

  testWidgets('restores the staff search text with the filtered row list', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    selectedFile
      ..clear()
      ..addAll({
        'name': 'synthetic-roster.csv',
        'bytes': Uint8List.fromList(
          utf8.encode(
            'Employee,Nov 23 2026,Nov 24 2026,Nov 25 2026\n'
            'Synthetic Owner,AV,AV,AV\n',
          ),
        ),
      });

    Widget app() => ProviderScope(
      overrides: [
        scheduleDatabaseProvider.overrideWithValue(database),
        deviceTimeZoneIdProvider.overrideWith(
          (ref) async => 'America/Barbados',
        ),
      ],
      child: const MaterialApp(home: ScheduleImportPage()),
    );

    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose a file'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-roster-dates')));
    await tester.pumpAndSettle();
    final search = find.byKey(const ValueKey('roster-staff-search'));
    await tester.ensureVisible(search);
    await tester.enterText(search, 'Synthetic Owner');
    await tester.pumpAndSettle();
    // Focusing the search field may scroll the progress label above the
    // viewport, so assert the stage-specific controls instead.
    expect(search, findsOneWidget);
    final ownerOption = find.byWidgetPredicate(
      (widget) =>
          widget is RadioListTile<int> &&
          widget.title is Text &&
          (widget.title! as Text).data == 'Synthetic Owner',
    );
    expect(ownerOption, findsOneWidget);
    await tester.pump(const Duration(milliseconds: 600));
    expect(platformDraft[0], isNotNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Resume import'));
    await tester.pumpAndSettle();

    expect(find.text('Step 3 of 4 · Find your row'), findsOneWidget);
    final restoredSearch = find.byKey(const ValueKey('roster-staff-search'));
    final editable = tester.widget<EditableText>(
      find.descendant(of: restoredSearch, matching: find.byType(EditableText)),
    );
    expect(editable.controller.text, 'Synthetic Owner');
    expect(ownerOption, findsOneWidget);
    expect(find.text('No rows match that search.'), findsNothing);
  });

  Future<Widget Function()> stagePartialReview(
    WidgetTester tester,
    ScheduleDatabase database,
  ) async {
    selectedFile
      ..clear()
      ..addAll({
        'name': 'synthetic-unknown-roster.csv',
        'bytes': Uint8List.fromList(
          utf8.encode(
            'Employee,Nov 23 2026,Nov 24 2026,Nov 25 2026\n'
            'Synthetic Owner,X,QZ,QZ\n',
          ),
        ),
      });

    Widget app() => ProviderScope(
      overrides: [
        scheduleDatabaseProvider.overrideWithValue(database),
        deviceTimeZoneIdProvider.overrideWith(
          (ref) async => 'America/Barbados',
        ),
      ],
      child: const MaterialApp(home: ScheduleImportPage()),
    );

    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose a file'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-roster-dates')));
    await tester.pumpAndSettle();
    final employee = find.byWidgetPredicate(
      (widget) =>
          widget is RadioListTile<int> &&
          widget.title is Text &&
          (widget.title! as Text).data == 'Synthetic Owner',
    );
    await tester.tap(employee);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue').last);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('Step 4 of 4 · Review changes'), findsOneWidget);
    expect(platformDraft[0], isNotNull);
    return app;
  }

  testWidgets(
    'skipping an unconfirmed correction drops its matched proposal only',
    (tester) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      final directory = WorkCodeLegendRepository(database);
      const original = WorkCodeLegend(
        id: 'local',
        code: 'D4',
        employer: 'Synthetic clinic',
        assignmentDetails: 'Ward reception',
        timeWindows: [
          WorkCodeTimeWindow(startMinute: 480, endMinute: 960),
        ],
      );
      await directory.save(original);
      final repository = ScheduleRepository(database);
      await repository.save(ScheduleItem(
        id: 'saved-work',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.shift,
        title: 'Synthetic shift',
        startDate: CivilDate(2026, 11, 24),
        timeZoneId: 'America/Barbados',
        code: 'D4',
        employerName: original.employer,
        intervals: [EventInterval.sameDay(startMinute: 480, endMinute: 960)],
      ));
      final app = await stagePartialReview(tester, database);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      final draft = jsonDecode(platformDraft.single!);
      draft['state']['unresolvedRosterCells'][0]['visualReviewRequired'] = true;
      platformDraft[0] = jsonEncode(draft);
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Resume import'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Review shifts'));
      await tester.pumpAndSettle();
      final correction = find.byKey(const ValueKey('correct-roster-cell-0'));
      await tester.ensureVisible(correction);
      await tester.pumpAndSettle();
      await tester.tap(correction);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('roster-cell-correction-code')),
        'D4',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('confirm-roster-cell-correction')));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 600));
      List rows() => jsonDecode(platformDraft.single!)['state']['rows'] as List;
      expect(rows(), hasLength(2));
      expect(rows().last['existing'], isNotNull);
      final skip = find.byKey(const ValueKey('exclude-roster-cell-0'));
      await tester.ensureVisible(skip);
      await tester.pumpAndSettle();
      await tester.tap(skip);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 600));
      expect(rows(), hasLength(1));
      expect(rows().single['existing'], isNull);
      expect((await repository.getItems()).single.id, 'saved-work');
    },
  );

  testWidgets(
    'corrected cell rejects a directory change before partial save',
    (tester) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      final directory = WorkCodeLegendRepository(database);
      const original = WorkCodeLegend(
        id: 'local',
        code: 'D4',
        employer: 'Synthetic clinic',
        assignmentDetails: 'Ward reception',
        timeWindows: [
          WorkCodeTimeWindow(startMinute: 480, endMinute: 960),
        ],
      );
      await directory.save(original);
      await stagePartialReview(tester, database);
      await tester.tap(find.text('Review shifts'));
      await tester.pumpAndSettle();
      final correction = find.byKey(const ValueKey('correct-roster-cell-0'));
      await tester.ensureVisible(correction);
      await tester.pumpAndSettle();
      await tester.tap(correction);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('roster-cell-correction-code')),
        'D4',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('confirm-roster-cell-correction')));
      await tester.pumpAndSettle();
      await directory.save(
        original.copyWith(
          timeWindows: const [
            WorkCodeTimeWindow(startMinute: 600, endMinute: 1080),
          ],
        ),
      );
      await tester.tap(find.byKey(const ValueKey('smart-import-save-confirmed')));
      await tester.pumpAndSettle();
      expect(await ScheduleRepository(database).getItems(), isEmpty);
      expect(platformDraft.single, isNotNull);
      expect(find.textContaining('Work Directory changed after review'), findsOneWidget);
    },
  );

  testWidgets('last skipped cells finish a partial review without another commit',
      (tester) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    await stagePartialReview(tester, database);
    final repository = ScheduleRepository(database);
    await tester.tap(find.byKey(const ValueKey('smart-import-save-confirmed')));
    await tester.pumpAndSettle();
    final saved = (await repository.getItems()).single;
    await tester.tap(find.text('Review shifts'));
    await tester.pumpAndSettle();
    for (final index in [0, 1]) {
      final skip = find.byKey(ValueKey('exclude-roster-cell-$index'));
      await tester.ensureVisible(skip);
      await tester.pumpAndSettle();
      await tester.tap(skip);
      await tester.pumpAndSettle();
    }
    await tester.pump(const Duration(milliseconds: 600));
    expect(platformDraft.single, isNotNull);
    final finish = find.text('Finish review');
    expect(finish, findsOneWidget);
    failClear = true;
    await tester.tap(finish);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    expect(platformDraft.single, isNotNull);
    expect(find.textContaining('Could not close this review'), findsOneWidget);
    failClear = false;
    await tester.tap(finish);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 600));
    expect(platformDraft.single, isNull);
    expect((await repository.getItems()).single.id, saved.id);
    final history = await ScheduleImportHistoryRepository(database).getEntries();
    expect(history.single.acceptedCount, 1);
  });

  testWidgets(
    'partial save retains unresolved evidence across interrupted cleanup',
    (tester) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      final app = await stagePartialReview(tester, database);
      final stored = jsonDecode(platformDraft[0]!) as Map<String, Object?>;
      final state = stored['state'] as Map<String, Object?>;

      expect(state['rows'], hasLength(1), reason: state['unresolvedRosterCells'].toString());
      final save = find.byKey(const ValueKey('smart-import-save-confirmed'));
      expect(save, findsOneWidget);
      final add = find.byKey(const ValueKey('smart-import-add-file'));
      await tester.scrollUntilVisible(add, 250,
          scrollable: find.descendant(
            of: find.byKey(const ValueKey('smart-import-list')),
            matching: find.byType(Scrollable),
          ).first);
      expect(tester.widget<OutlinedButton>(add).onPressed, isNull);
      var storageFull = true;
      final writes = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(draftChannel, (call) async {
        if (call.method == 'load') return platformDraft.single;
        if (call.method == 'save') {
          if (storageFull) return false;
          writes.add(call.arguments as String);
          platformDraft[0] = writes.last;
          return true;
        }
        if (call.method == 'clear') platformDraft[0] = null;
        return true;
      });
      await tester.tap(save);
      await tester.pumpAndSettle();
      final repository = ScheduleRepository(database);
      expect(await repository.getItems(), isEmpty);
      storageFull = false;
      await tester.tap(save);
      await tester.pumpAndSettle();
      final before = (await repository.getItems()).single;
      expect(find.textContaining('shifts need review'), findsOneWidget);
      expect(save, findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      // Restore the checkpoint written immediately before SQLite committed.
      platformDraft[0] = writes.firstWhere((v) => v.contains('partialCommit'));
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Resume import'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
      final remaining = jsonDecode(platformDraft.single!)['state'] as Map;
      expect(remaining['rows'], isEmpty);
      expect(remaining['draftId'], isNot(state['draftId']));
      expect(remaining['unresolvedRosterCells'], state['unresolvedRosterCells']);
      expect((await repository.getItems()).single.id, before.id);
      await tester.scrollUntilVisible(add, 250,
          scrollable: find.descendant(
            of: find.byKey(const ValueKey('smart-import-list')),
            matching: find.byType(Scrollable),
          ).first);
      expect(tester.widget<OutlinedButton>(add).onPressed, isNull);
      await tester.tap(find.text('Review shifts'));
      await tester.pumpAndSettle();
      for (final i in [0, 1]) {
        final correction = find.byKey(const ValueKey('correct-roster-cell-0'));
        await tester.ensureVisible(correction);
        await tester.pumpAndSettle();
        await tester.tap(correction);
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(const ValueKey('roster-cell-correction-code')), 'OFF');
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('confirm-roster-cell-correction')));
        await tester.pumpAndSettle();
        await tester.tap(i == 0 ? save : find.text('Save changes'));
        await tester.pumpAndSettle();
        final items = await repository.getItems();
        expect(items.map((item) => item.id).toSet(), hasLength(i + 2));
        expect(items.any((item) => item.id == before.id), isTrue);
      }
      expect(platformDraft.single, isNull);
    },
  );

  testWidgets(
    'resumes a review draft containing only unresolved roster cells',
    (tester) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      selectedFile
        ..clear()
        ..addAll({
          'name': 'synthetic-unknown-roster.csv',
          'bytes': Uint8List.fromList(
            utf8.encode(
              'Employee,Nov 23 2026,Nov 24 2026,Nov 25 2026\n'
              'Synthetic Owner,UNMAPPED,UNMAPPED,UNMAPPED\n',
            ),
          ),
        });

      Widget app() => ProviderScope(
        overrides: [
          scheduleDatabaseProvider.overrideWithValue(database),
          deviceTimeZoneIdProvider.overrideWith(
            (ref) async => 'America/Barbados',
          ),
        ],
        child: const MaterialApp(home: ScheduleImportPage()),
      );

      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Choose a file'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-roster-dates')));
      await tester.pumpAndSettle();
      final employee = find.byWidgetPredicate(
        (widget) =>
            widget is RadioListTile<int> &&
            widget.title is Text &&
            (widget.title! as Text).data == 'Synthetic Owner',
      );
      await tester.tap(employee);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue').last);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text('Step 4 of 4 · Review changes'), findsOneWidget);
      expect(platformDraft[0], isNotNull);
      final stored = jsonDecode(platformDraft[0]!) as Map<String, Object?>;
      final state = stored['state'] as Map<String, Object?>;
      expect(state['rows'], isEmpty);
      expect(state['unresolvedRosterCells'], isNotEmpty);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Resume import'));
      await tester.pumpAndSettle();

      expect(find.text('Step 4 of 4 · Review changes'), findsOneWidget);
      expect(find.textContaining('shifts need review'), findsOneWidget);
      expect(await ScheduleRepository(database).getItems(), isEmpty);
    },
  );

  Future<void> resumeBatchMapping(
    WidgetTester tester, {
    required bool sameName,
  }) async {
    if (sameName) {
      selectedFile
        ..['name'] = 'second.csv'
        ..['sourceUri'] = 'content://example.test/document/51'
        ..['bytes'] = Uint8List.fromList(
          utf8.encode(
            'date,title,category,start,end,time_zone\n'
            '2030-01-06,Chemistry lecture,shift,09:00,13:00,UTC\n',
          ),
        );
    }
    await tester.binding.setSurfaceSize(const Size(800, 1100));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    await tester.pumpWidget(draftApp(database));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose a file'));
    await tester.pumpAndSettle();
    expect(find.text('Chemistry lecture'), findsOneWidget);
    selectedFile
      ..['name'] = 'second.csv'
      ..['sourceUri'] = 'content://example.test/document/52'
      ..['bytes'] = Uint8List.fromList(
        utf8.encode(
          'date,Duty name,category,start,end,time_zone\n'
          '2030-01-07,Synthetic shift,shift,09:00,17:00,UTC\n',
        ),
      );
    final add = find.text('Add another file');
    await tester.ensureVisible(add);
    await tester.tap(add);
    await tester.pumpAndSettle();
    final title = find.byKey(const ValueKey('column-map-title'));
    await tester.ensureVisible(title);
    await tester.tap(title);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Duty name').last);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 600));
    if (sameName) {
      final state = jsonDecode(platformDraft.single!)['state'] as Map;
      expect(state['pendingTableName'], 'second (2).csv');
      expect(state['pendingTableOriginalName'], 'second.csv');
      expect(state['pendingTableSourceUri'], 'content://example.test/document/52');
    }
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();

    await tester.pumpWidget(draftApp(database));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Resume import'));
    await tester.pumpAndSettle();
    final preview = find.byKey(const Key('smart-import-map-columns-continue'));
    await tester.ensureVisible(preview);
    await tester.tap(preview);
    await tester.pumpAndSettle();
    expect(find.text('Synthetic shift'), findsOneWidget);
    expect(find.text('Chemistry lecture'), findsOneWidget);
    expect(await ScheduleRepository(database).getItems(), isEmpty);
  }

  testWidgets('resumed column mapping keeps earlier batch rows', (tester) async {
    await resumeBatchMapping(tester, sameName: false);
  });

  testWidgets('resumed column mapping uses the original name for a batch alias', (
    tester,
  ) async {
    await resumeBatchMapping(tester, sameName: true);
  });

  Future<void> openStaffSheet(WidgetTester tester, ScheduleDatabase db) async {
    await tester.binding.setSurfaceSize(const Size(800, 1100));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    selectedFile
      ..['name'] = 'staff.csv'
      ..['sourceUri'] = 'content://example.test/document/53'
      ..['bytes'] = Uint8List.fromList(
        utf8.encode(
          'date,title,category,start,end,time_zone,employee,employee_id\n'
          '2030-01-07,First,shift,09:00,17:00,UTC,Test Person,T1\n'
          '2030-01-07,Second,shift,09:00,17:00,UTC,Test Person,T2\n',
        ),
      );
    await tester.pumpWidget(draftApp(db));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose a file'));
    await tester.pumpAndSettle();
    expect(find.text('Match your roster columns'), findsOneWidget);
  }

  Future<void> reopenStaffSheet(WidgetTester tester, ScheduleDatabase db) async {
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.pumpWidget(draftApp(db));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Resume import'));
    await tester.pumpAndSettle();
  }

  testWidgets('resumed staff sheet retains the selected ID', (tester) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    await openStaffSheet(tester, database);
    await tester.tap(find.text('Match columns and preview'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Test Person · T2'));
    await tester.pumpAndSettle();
    await reopenStaffSheet(tester, database);
    expect(find.text('Test Person · T2'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('smart-import-continue-employee')));
    await tester.pumpAndSettle();
    expect(find.text('Second'), findsOneWidget);
    expect(find.text('First'), findsNothing);
    expect(await ScheduleRepository(database).getItems(), isEmpty);
  });

  testWidgets('resumed staff sheet keeps its digest after a file mismatch', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    await openStaffSheet(tester, database);
    final original = selectedFile['bytes'];
    selectedFile['bytes'] = Uint8List.fromList(utf8.encode('changed'));
    await reopenStaffSheet(tester, database);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    final draft = jsonDecode(platformDraft.single!) as Map<String, dynamic>;
    expect(draft['state']['tableSourceDigest'], isNotNull);
    final action = find.byKey(const Key('smart-import-map-columns-continue'));
    expect(tester.widget<FilledButton>(action).onPressed, isNull);
    expect(find.textContaining('original file is unavailable'), findsOneWidget);

    selectedFile['bytes'] = original;
    await reopenStaffSheet(tester, database);
    expect(tester.widget<FilledButton>(action).onPressed, isNotNull);
    await tester.tap(action);
    await tester.pumpAndSettle();
    expect(find.text('Test Person · T2'), findsOneWidget);
    expect(await ScheduleRepository(database).getItems(), isEmpty);
  });

  testWidgets('saves spreadsheet column mapping as a resumable local draft', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    selectedFile
      ..clear()
      ..addAll({
        'name': 'synthetic-shifts.csv',
        'bytes': Uint8List.fromList(
          utf8.encode(
            'Day,Shift,Type,Person\n'
            '2026-12-01,AV,work,Synthetic Owner\n',
          ),
        ),
        'sourceUri': 'content://example.test/document/42',
      });

    Widget app() => ProviderScope(
      overrides: [
        scheduleDatabaseProvider.overrideWithValue(database),
        deviceTimeZoneIdProvider.overrideWith(
          (ref) async => 'America/Barbados',
        ),
      ],
      child: const MaterialApp(home: ScheduleImportPage()),
    );

    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose a file'));
    await tester.pumpAndSettle();
    expect(find.text('Match your roster columns'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 600));

    expect(platformDraft[0], isNotNull);
    final saved = jsonDecode(platformDraft[0]!) as Map<String, Object?>;
    final state = saved['state'] as Map<String, Object?>;
    expect(state['step'], 'mapColumns');
    expect(
      state['pendingTableSourceUri'],
      'content://example.test/document/42',
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Resume import'));
    await tester.pumpAndSettle();

    expect(find.text('Match your roster columns'), findsOneWidget);
    expect(find.text('synthetic-shifts.csv'), findsOneWidget);
    expect(
      find.textContaining('Spreadsheet matching can’t be resumed'),
      findsNothing,
    );
    final mapping = find.byKey(
      const ValueKey('smart-import-column-mapping-list'),
    );
    final notice = find.textContaining('Keep the original file in place');
    await tester.scrollUntilVisible(
      notice,
      250,
      scrollable: find.descendant(
        of: mapping,
        matching: find.byType(Scrollable),
      ).first,
    );
    expect(notice, findsOneWidget);
    expect(await ScheduleRepository(database).getItems(), isEmpty);
  });

  testWidgets('discarding an old draft does not block the next checkpoint', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);

    Widget app() => ProviderScope(
      overrides: [
        scheduleDatabaseProvider.overrideWithValue(database),
        deviceTimeZoneIdProvider.overrideWith(
          (ref) async => 'America/Barbados',
        ),
      ],
      child: const MaterialApp(home: ScheduleImportPage()),
    );

    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose a file'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 600));
    expect(platformDraft[0], isNotNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    selectedFile
      ..clear()
      ..addAll({
        'name': 'synthetic-biology.ics',
        'bytes': Uint8List.fromList(
          utf8.encode(
            _ics
                .replaceAll('synthetic-chemistry-lecture', 'synthetic-biology')
                .replaceAll('Chemistry lecture', 'Biology lecture'),
          ),
        ),
        'sourceUri': null,
      });

    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    expect(find.text('Resume Smart Import?'), findsOneWidget);
    await tester.tap(find.text('Discard draft'));
    await tester.pumpAndSettle();
    expect(platformDraft[0], isNull);

    await tester.tap(find.text('Choose a file'));
    await tester.pumpAndSettle();
    expect(find.text('Biology lecture'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 600));

    expect(platformDraft[0], isNotNull);
    final saved = jsonDecode(platformDraft[0]!) as Map<String, Object?>;
    final state = saved['state'] as Map<String, Object?>;
    expect(state['sourceName'], 'synthetic-biology.ics');
    expect(await ScheduleRepository(database).getItems(), isEmpty);
  });

  testWidgets('leave prompt recognizes URI-backed spreadsheet recovery', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    selectedFile
      ..clear()
      ..addAll({
        'name': 'synthetic-shifts.csv',
        'bytes': Uint8List.fromList(
          utf8.encode(
            'Day,Shift,Type,Person\n'
            '2026-12-01,AV,work,Synthetic Owner\n',
          ),
        ),
        'sourceUri': 'content://example.test/document/43',
      });

    Widget app() => ProviderScope(
      overrides: [
        scheduleDatabaseProvider.overrideWithValue(database),
        deviceTimeZoneIdProvider.overrideWith(
          (ref) async => 'America/Barbados',
        ),
      ],
      child: const MaterialApp(home: ScheduleImportPage()),
    );

    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose a file'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 600));
    expect(platformDraft[0], isNotNull);

    await tester.tap(find.byTooltip('Back to previous step'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Back to previous step'));
    await tester.pumpAndSettle();

    expect(find.text('Leave Smart Import?'), findsOneWidget);
    expect(
      find.textContaining('saved privately on this device'),
      findsOneWidget,
    );
    expect(
      find.textContaining('choose the file again to continue'),
      findsNothing,
    );
  });
}
