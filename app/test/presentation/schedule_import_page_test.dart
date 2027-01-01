import 'dart:async';
import 'dart:convert';
import 'dart:io' show Directory, File;

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:drift/native.dart';
import 'package:shift_study/application/dependencies.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/data/schedule_repository.dart';
import 'package:shift_study/data/schedule_import_history_repository.dart';
import 'package:shift_study/data/supervisor_repository.dart';
import 'package:shift_study/data/work_code_legend_repository.dart';
import 'package:shift_study/data/work_occurrence_coworker_repository.dart';
import 'package:shift_study/data/csv_schedule_import.dart';
import 'package:shift_study/data/preferences_repository.dart';
import 'package:shift_study/data/work_session_repository.dart';
import 'package:shift_study/data/roster_grid_import.dart';
import 'package:shift_study/data/roster_legend_import.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/domain/planner_personalization.dart';
import 'package:shift_study/domain/supervisor_profile.dart';
import 'package:shift_study/domain/work_code_legend.dart';
import 'package:shift_study/presentation/screens/schedule_import_history_page.dart';
import 'package:shift_study/presentation/screens/schedule_import_page.dart';
import 'package:shift_study/presentation/screens/settings_page.dart';
import 'package:shift_study/platform/local_reminders.dart';

class _ImportReminderService extends LocalReminderService {
  _ImportReminderService({required this.permissionGranted}) : super();

  bool permissionGranted;
  bool failSetup = false;
  Completer<void>? permissionGate;
  int permissionRequests = 0;
  final reconciledItems = <List<ScheduleItem>>[];

  @override
  Future<bool> requestNotificationPermission() async {
    permissionRequests++;
    await permissionGate?.future;
    return permissionGranted;
  }

  @override
  Future<void> reconcile(List<ScheduleItem> items, {DateTime? now}) async {
    if (failSetup) throw StateError('Synthetic reminder setup failure');
    reconciledItems.add(List.unmodifiable(items));
  }
}

Future<void> openMoreItem(
  WidgetTester tester, {
  required String section,
  required String item,
}) async {
  final itemFinder = find.text(item);
  if (itemFinder.evaluate().isEmpty &&
      find.byType(SettingsPage).evaluate().isNotEmpty) {
    final sectionFinder = find.byKey(ValueKey('more-section-$section'));
    await tester.dragUntilVisible(
      sectionFinder,
      find
          .descendant(
            of: find.byType(SettingsPage).first,
            matching: find.byType(ListView),
          )
          .first,
      const Offset(0, -180),
    );
    if (itemFinder.evaluate().isEmpty) {
      await tester.tap(sectionFinder);
      await tester.pumpAndSettle();
    }
  }
  await tester.ensureVisible(itemFinder);
  await tester.tap(itemFinder);
  await tester.pumpAndSettle();
}

class _DelayedScheduleRepository extends ScheduleRepository {
  _DelayedScheduleRepository(super.database);

  final allowRead = Completer<void>();
  int reads = 0;

  @override
  Future<List<ScheduleItem>> getItems() async {
    reads++;
    await allowRead.future;
    return super.getItems();
  }
}

class _DelayedSupervisorRepository extends SupervisorRepository {
  _DelayedSupervisorRepository(
    super.database, {
    required this.onRead,
    required this.allowRead,
  });

  final Completer<void> onRead;
  final Future<void> allowRead;

  @override
  Future<List<SupervisorProfile>> getItems() async {
    if (!onRead.isCompleted) onRead.complete();
    await allowRead;
    return const [];
  }
}

Future<void> selectRosterStaffRow(WidgetTester tester, String name) async {
  if (find.text('Step 2 of 4 · Check document').evaluate().isNotEmpty) {
    final continueButton = find.byKey(const ValueKey('confirm-roster-dates'));
    await tester.ensureVisible(continueButton);
    await tester.tap(continueButton);
    await tester.pumpAndSettle();
  }
  final search = find.byKey(const ValueKey('roster-staff-search'));
  await tester.ensureVisible(search);
  await tester.enterText(search, name);
  await tester.pumpAndSettle();
  final option = find.byWidgetPredicate(
    (widget) =>
        widget is RadioListTile<int> &&
        widget.title is Text &&
        (widget.title! as Text).data == name,
  );
  expect(option, findsOneWidget);
  await tester.tap(option);
  await tester.pumpAndSettle();
}

Future<void> openRosterDateCorrections(WidgetTester tester) async {
  final correctionSection = find.text('Review dates');
  final list = find.byKey(const ValueKey('smart-import-date-list'));
  final scrollable = find
      .descendant(of: list, matching: find.byType(Scrollable))
      .first;
  await tester.scrollUntilVisible(
    correctionSection,
    180,
    scrollable: scrollable,
  );
  await tester.ensureVisible(correctionSection);
  if (find.byKey(const ValueKey('roster-date-column-1')).evaluate().isEmpty) {
    await tester.tap(correctionSection);
    await tester.pumpAndSettle();
  }
}

Future<void> openImportSection(WidgetTester tester, String key) async {
  final section = find.byKey(ValueKey(key));
  final list = find.byKey(const ValueKey('smart-import-list'));
  if (list.evaluate().isNotEmpty) {
    final scrollableFinder = find
        .descendant(of: list, matching: find.byType(Scrollable))
        .first;
    final scrollable = tester.state<ScrollableState>(scrollableFinder);
    // The review group may now be above the currently visible list items.
    if (section.evaluate().isEmpty && scrollable.position.pixels > 0) {
      await jumpToSmartImportListStart(tester);
    }
    for (
      var attempt = 0;
      attempt < 24 && section.evaluate().isEmpty;
      attempt++
    ) {
      final position = scrollable.position;
      if (position.pixels >= position.maxScrollExtent) break;
      position.jumpTo(
        (position.pixels + position.viewportDimension * .75).clamp(
          0.0,
          position.maxScrollExtent,
        ),
      );
      await tester.pumpAndSettle();
    }
    if (section.evaluate().isEmpty) return;
    await ensureImportListVisible(tester, section);
  }
  if (section.evaluate().isEmpty) return;
  final expansionTile = tester.widget<ExpansionTile>(section);
  if (expansionTile.initiallyExpanded) return;
  final sectionTitle = find.descendant(
    of: section,
    matching: find.byWidget(expansionTile.title),
  );
  await ensureImportListVisible(tester, sectionTitle);
  await tester.tap(sectionTitle);
  await tester.pumpAndSettle();
}

Future<void> ensureImportListVisible(WidgetTester tester, Finder target) async {
  final list = find.byKey(const ValueKey('smart-import-list'));
  final scrollable = tester.state<ScrollableState>(
    find.descendant(of: list, matching: find.byType(Scrollable)).first,
  );
  final appBarBottom = find.byType(AppBar).evaluate().isEmpty
      ? tester.getRect(list).top
      : tester.getRect(find.byType(AppBar).first).bottom;
  final saveButton = find.byKey(const ValueKey('smart-import-save-changes'));
  final usableBottom = saveButton.evaluate().isEmpty
      ? tester.getRect(list).bottom
      : tester.getRect(saveButton).top;
  for (var attempt = 0; attempt < 8; attempt++) {
    final targetRect = tester.getRect(target);
    final viewportRect = tester.getRect(list);
    final usableTop = viewportRect.top > appBarBottom
        ? viewportRect.top + 8
        : appBarBottom + 8;
    final visibleBottom = usableBottom < viewportRect.bottom
        ? usableBottom - 8
        : viewportRect.bottom - 8;
    if (targetRect.top >= usableTop && targetRect.bottom <= visibleBottom) {
      return;
    }
    final delta = targetRect.top < usableTop
        ? targetRect.top - usableTop
        : targetRect.bottom - visibleBottom;
    scrollable.position.jumpTo(
      (scrollable.position.pixels + delta).clamp(
        0.0,
        scrollable.position.maxScrollExtent,
      ),
    );
    await tester.pumpAndSettle();
  }
}

Future<void> jumpToSmartImportListStart(WidgetTester tester) async {
  final list = find.byKey(const ValueKey('smart-import-list'));
  final scrollable = find
      .descendant(of: list, matching: find.byType(Scrollable))
      .first;
  tester.state<ScrollableState>(scrollable).position.jumpTo(0);
  await tester.pumpAndSettle();
}

Future<void> jumpToSmartImportDateListStart(WidgetTester tester) async {
  final list = find.byKey(const ValueKey('smart-import-date-list'));
  final scrollable = find
      .descendant(of: list, matching: find.byType(Scrollable))
      .first;
  tester.state<ScrollableState>(scrollable).position.jumpTo(0);
  await tester.pumpAndSettle();
}

Finder importCoworkerDetails() => find.byWidgetPredicate((widget) {
  final key = widget.key;
  return widget is ExpansionTile &&
      key is ValueKey<String> &&
      key.value.startsWith('import-coworkers-');
});

Future<void> showBuildRosterReview(WidgetTester tester) async {
  final continueButton = find.text('Continue');
  await tester.ensureVisible(continueButton);
  await tester.tap(continueButton);
  await tester.pumpAndSettle();
}

Future<void> excludeAllUnresolvedRosterCells(WidgetTester tester) async {
  final hasVisibleReviewControls = List.generate(
    40,
    (index) => find.byKey(ValueKey('exclude-roster-cell-$index')),
  ).any((finder) => finder.evaluate().isNotEmpty);
  if (!hasVisibleReviewControls) {
    await openImportSection(tester, 'smart-import-group-issues');
  }
  for (var index = 0; index < 40; index++) {
    final exclude = find.byKey(ValueKey('exclude-roster-cell-$index'));
    if (exclude.evaluate().isEmpty) continue;
    await ensureImportListVisible(tester, exclude);
    await tester.tap(exclude);
    await tester.pumpAndSettle();
  }
}

void main() {
  const fileChannel = MethodChannel('app.shiftstudy/import');
  const examOcrText = '4/Dec/26 9:00 A.M. BIOL1100 Introductory Biology 2 HRS';
  const source = '''BEGIN:VCALENDAR
VERSION:2.0
PRODID:-//Shift Study Test//EN
BEGIN:VEVENT
DTSTAMP:20261106T120000Z
UID:class@example.test
DTSTART;TZID=America/Barbados:20261110T090000
DTEND;TZID=America/Barbados:20261110T100000
SUMMARY:Chemistry lecture
LOCATION:Science 101
END:VEVENT
END:VCALENDAR''';

  testWidgets('Import history keeps diagnostics behind each summary', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appPreferencesProvider.overrideWith(
            (_) async => const AppPreferences(use24HourTime: true),
          ),
          scheduleImportHistoryProvider.overrideWith(
            (ref) => Stream.value([
              ScheduleImportHistoryEntry(
                id: 1,
                sourceType: ScheduleImportSourceType.csv,
                importedAt: DateTime(2026, 4, 10, 17, 35),
                parserVersion: '3',
                proposedCount: 7,
                acceptedCount: 4,
                rejectedCount: 1,
                skippedCount: 2,
                warningsCount: 3,
              ),
            ]),
          ),
        ],
        child: const MaterialApp(home: ScheduleImportHistoryPage()),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.textContaining('file names, paths and contents'),
      findsOneWidget,
    );
    expect(find.textContaining('4 accepted changes'), findsOneWidget);
    expect(find.textContaining('2026 · 17:35'), findsOneWidget);
    expect(find.text('Parser 3'), findsNothing);
    expect(find.textContaining('7 proposed'), findsNothing);
    await tester.tap(find.text('CSV'));
    await tester.pumpAndSettle();
    expect(find.text('Parser 3'), findsOneWidget);
    expect(
      find.text('7 proposed · 1 rejected · 2 skipped · 3 warnings'),
      findsOneWidget,
    );
  });

  testWidgets('Smart Import previews and saves only reviewed events', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    await PreferencesRepository(database).set24HourTime(true);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(fileChannel, (call) async {
          expect(call.method, 'openImport');
          return {
            'name': 'classes.ics',
            'bytes': Uint8List.fromList(utf8.encode(source)),
          };
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, null);
    });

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
    await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
    expect(find.byTooltip('Import coworkers to saved shifts'), findsNothing);
    expect(find.text('Import coworkers'), findsNothing);
    expect(find.text('Import a roster or timetable'), findsOneWidget);
    expect(
      find.textContaining('Changes apply only after you save.'),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('smart-import-step-node-1')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('smart-import-step-node-2')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('smart-import-step-node-3')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('smart-import-step-node-4')),
      findsOneWidget,
    );
    expect(find.text('Choose a file'), findsOneWidget);
    expect(find.text('Import coworkers'), findsNothing);
    expect(find.text('Read a PDF or schedule image offline'), findsNothing);
    expect(find.text('Read a roster table'), findsNothing);
    expect(find.text('Read an exam timetable'), findsNothing);
    await tester.tap(find.text('Supported formats & help'));
    await tester.pumpAndSettle();
    expect(
      find.text('PDF, images, CSV, Excel (.xlsx), and ICS calendars.'),
      findsOneWidget,
    );
    expect(
      find.textContaining('One roster can include your shifts'),
      findsOneWidget,
    );
    await tester.tap(find.text('Supported formats & help'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose a file'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Add another file'), findsOneWidget);
    expect(find.text('Step 4 of 4 · Review changes'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('smart-import-step-node-4')),
      findsOneWidget,
    );
    expect(find.text('Draft · Not saved'), findsOneWidget);
    expect(find.text('Review before applying changes'), findsOneWidget);
    expect(find.text('Study / calendar items'), findsOneWidget);
    expect(find.text('Save changes'), findsOneWidget);
    await tester.drag(find.byType(ListView), const Offset(0, -800));
    await tester.pumpAndSettle();
    expect(find.text('Chemistry lecture'), findsOneWidget);
    expect(find.textContaining('2026 · 09:00 – 10:00'), findsOneWidget);
    expect(find.textContaining('classes.ics'), findsOneWidget);
    await tester.drag(find.byType(ListView), const Offset(0, -1800));
    await tester.pumpAndSettle();
    expect(
      find.text('Your existing schedule stays unchanged until you save.'),
      findsNothing,
    );
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();

    final items = await ScheduleRepository(database).getItems();
    expect(items, hasLength(1));
    expect(items.single.kind, ScheduleKind.personal);
    expect(items.single.title, 'Chemistry lecture');
    expect(items.single.startDate, CivilDate(2026, 11, 10));
    expect(items.single.intervals.single.startMinute, 9 * 60);
    expect(items.single.location, 'Science 101');
    expect(items.single.importProvenance!.uid, 'class@example.test');
    expect(items.single.importProvenance!.sourceName, 'classes.ics');

    final history = await database
        .customSelect(
          'SELECT source_type, parser_version, proposed_count, accepted_count, '
          'rejected_count, skipped_count, warnings_count '
          'FROM schedule_import_history_rows',
        )
        .getSingle();
    expect(history.read<String>('source_type'), 'ics');
    expect(history.read<String>('parser_version'), '1');
    expect(history.read<int>('proposed_count'), 1);
    expect(history.read<int>('accepted_count'), 1);
    expect(history.read<int>('rejected_count'), 0);
    expect(history.read<int>('skipped_count'), 0);
    expect(history.read<int>('warnings_count'), 0);
  });

  testWidgets(
    'review returns to the staged draft and system back protects it',
    (tester) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            fileChannel,
            (call) async => {
              'name': 'classes.ics',
              'bytes': Uint8List.fromList(utf8.encode(source)),
            },
          );
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(fileChannel, null);
      });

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
      await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
      await tester.tap(find.text('Choose a file'));
      await tester.pumpAndSettle();
      expect(find.text('Review before applying changes'), findsOneWidget);
      expect(await ScheduleRepository(database).getItems(), isEmpty);

      await tester.tap(find.byTooltip('Back to previous step'));
      await tester.pumpAndSettle();
      expect(find.text('Return to review'), findsOneWidget);
      expect(await ScheduleRepository(database).getItems(), isEmpty);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Leave Smart Import?'), findsOneWidget);
      await tester.tap(find.text('Keep reviewing'));
      await tester.pumpAndSettle();
      expect(find.text('Return to review'), findsOneWidget);

      await tester.tap(find.text('Return to review'));
      await tester.pumpAndSettle();
      expect(find.text('Review before applying changes'), findsOneWidget);
      expect(find.text('Chemistry lecture'), findsOneWidget);
      expect(await ScheduleRepository(database).getItems(), isEmpty);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Return to review'), findsOneWidget);
      expect(await ScheduleRepository(database).getItems(), isEmpty);
    },
  );

  testWidgets(
    'same open PDF skips repeat OCR but changed bytes must be checked',
    (tester) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      var revision = 1;
      var scans = 0;
      var releases = 0;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(fileChannel, (call) async {
        if (call.method == 'openImport') {
          // No selectable layer. Supply the visual readings via the test channel.
          return {
            'name': 'synthetic-roster.pdf',
            'bytes': Uint8List.fromList(
              utf8.encode('%PDF-1.4\n% scan $revision'),
            ),
          };
        }
        if (call.method == 'discardSelectedOcr') {
          releases++;
          return null;
        }
        expect(call.method, 'extractSelectedOcr');
        scans++;
        return {
          'name': 'synthetic-roster.pdf',
          'text':
              'Mar 1, 2032 Mar 2, 2032 Mar 3, 2032\nExample Worker X1 X2 X3',
          'tokens': jsonEncode([
            for (final (text, x, y) in [
              ('Mar 1, 2032', .3, .1),
              ('Mar 2, 2032', .5, .1),
              ('Mar 3, 2032', .7, .1),
              ('Example Worker', .01, .2),
              ('X1', .3, .2),
              ('X2', .5, .2),
              ('X3', .7, .2),
            ])
              {
                'text': text,
                'left': x,
                'right': x + .08,
                'top': y,
                'bottom': y + .02,
                'page': 0,
              },
          ]),
        };
      });
      addTearDown(() => messenger.setMockMethodCallHandler(fileChannel, null));
      const draftChannel = MethodChannel('app.shiftstudy/import_draft');
      String? draft;
      messenger.setMockMethodCallHandler(draftChannel, (call) async {
        switch (call.method) {
          case 'load':
            return draft;
          case 'save':
            draft = call.arguments as String;
            return true;
          case 'clear':
            draft = null;
            return true;
        }
        throw MissingPluginException();
      });
      addTearDown(() => messenger.setMockMethodCallHandler(draftChannel, null));
      Future<void> openPage() async {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              scheduleDatabaseProvider.overrideWithValue(database),
              deviceTimeZoneIdProvider.overrideWith((_) async => 'UTC'),
            ],
            child: const MaterialApp(home: ScheduleImportPage()),
          ),
        );
        await tester.pumpAndSettle();
      }

      await openPage();
      Future<void> pick() async {
        await tester.tap(
          find.byKey(const ValueKey('smart-import-choose-file')),
        );
        await tester.pump();
        for (
          var step = 0;
          step < 100 &&
              find.text('Document privacy').evaluate().isEmpty &&
              find.text('Check dates and time zone').evaluate().isEmpty;
          step++
        ) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump(const Duration(milliseconds: 50));
        }
        await tester.pump(const Duration(milliseconds: 400));
      }

      await pick();
      expect(find.text('Document privacy'), findsOneWidget);
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(find.text('Check dates and time zone'), findsOneWidget);
      await tester.tap(find.byTooltip('Back to previous step'));
      await tester.pumpAndSettle();
      await pick();
      expect(
        find.text('Same PDF selected. Continuing the open review.'),
        findsOneWidget,
      );
      expect(scans, 1);
      expect(releases, 1);
      await tester.tap(find.byTooltip('Back to previous step'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 600));
      expect(draft, isNotNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await openPage();
      await tester.tap(find.text('Resume import'));
      await tester.pumpAndSettle();
      await pick();
      expect(find.text('Check dates and time zone'), findsOneWidget);
      expect(scans, 1);
      expect(releases, 2);
      await tester.tap(find.byTooltip('Back to previous step'));
      await tester.pumpAndSettle();
      revision++;
      await pick();
      expect(find.text('Document privacy'), findsOneWidget);
      await tester.tap(find.text('Not now'));
      await tester.pumpAndSettle();
      expect(releases, 3);
      expect(await ScheduleRepository(database).getItems(), isEmpty);
    },
  );

  testWidgets('canceling replacement file selection keeps the staged roster', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    var selectionCount = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(fileChannel, (call) async {
          selectionCount++;
          if (selectionCount > 1) return null;
          return {
            'name': 'synthetic-roster.csv',
            'bytes': Uint8List.fromList(
              utf8.encode(
                'Employee,Nov 23 2026,Nov 24 2026,Nov 25 2026\n'
                'Synthetic Owner,AV,,\n',
              ),
            ),
          };
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, null);
    });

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
    await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
    await tester.tap(find.text('Choose a file'));
    await tester.pumpAndSettle();
    expect(find.text('Step 2 of 4 · Check document'), findsOneWidget);

    await tester.tap(find.byTooltip('Back to previous step'));
    await tester.pumpAndSettle();
    expect(find.text('Continue setup'), findsOneWidget);
    await tester.tap(find.text('Choose a different file'));
    await tester.pumpAndSettle();

    expect(find.text('Continue setup'), findsOneWidget);
    expect(find.text('synthetic-roster.csv'), findsOneWidget);
    expect(find.text('Step 2 of 4 · Check document'), findsNothing);
    expect(await ScheduleRepository(database).getItems(), isEmpty);
  });

  testWidgets('a new roster clears the previous staff-row search', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    const firstCsv =
        'Employee,Nov 23 2026,Nov 24 2026,Nov 25 2026\n'
        'Synthetic old owner,AV,,\n';
    final secondCsv = StringBuffer(
      'Employee,Nov 26 2026,Nov 27 2026,Nov 28 2026\n',
    );
    for (final name in [
      'Amber',
      'Birch',
      'Cedar',
      'Dahlia',
      'Elm',
      'Fern',
      'Gold',
      'Hazel',
    ]) {
      secondCsv.writeln('Synthetic fresh $name,AV,,');
    }
    var selectionCount = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(fileChannel, (call) async {
          expect(call.method, 'openImport');
          selectionCount++;
          final csv = selectionCount == 1 ? firstCsv : secondCsv.toString();
          return {
            'name': 'synthetic-roster-$selectionCount.csv',
            'bytes': Uint8List.fromList(utf8.encode(csv)),
          };
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, null);
    });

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
    await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
    await tester.tap(find.text('Choose a file'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-roster-dates')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('roster-staff-search')),
      'old owner',
    );
    await tester.pumpAndSettle();
    expect(find.text('Synthetic old owner'), findsOneWidget);

    await tester.tap(find.byTooltip('Back to previous step'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Back to previous step'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('smart-import-choose-file')));
    await tester.pumpAndSettle();
    expect(find.text('Step 2 of 4 · Check document'), findsOneWidget);
    expect(find.text('synthetic-roster-2.csv'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('confirm-roster-dates')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('roster-staff-search')), findsOneWidget);
    expect(find.text('No rows match that search.'), findsNothing);
    expect(find.text('Synthetic fresh Amber'), findsOneWidget);
    expect(find.text('Synthetic old owner'), findsNothing);
    expect(selectionCount, 2);
  });

  testWidgets('CSV roster matrix enters review without changing saved shifts', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    const csv =
        'Employee,Nov 23 2026,Nov 24 2026,Nov 25 2026\n'
        'Synthetic owner,AV,,\n'
        'Synthetic coworker,AV,,\n';
    final savedShift = ScheduleItem(
      id: 'synthetic-av-shift',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.shift,
      title: 'Synthetic saved shift',
      startDate: CivilDate(2026, 11, 23),
      timeZoneId: 'America/Barbados',
      code: 'AV',
      employerName: 'Synthetic employer',
      intervals: [EventInterval.sameDay(startMinute: 750, endMinute: 1230)],
    );
    await ScheduleRepository(database).save(savedShift);
    await WorkCodeLegendRepository(database).save(
      const WorkCodeLegend(
        id: 'synthetic-av',
        employer: 'Synthetic employer',
        code: 'AV',
        timeWindows: [WorkCodeTimeWindow(startMinute: 750, endMinute: 1230)],
      ),
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(fileChannel, (call) async {
          expect(call.method, 'openImport');
          return {
            'name': 'synthetic-work-roster.csv',
            'bytes': Uint8List.fromList(utf8.encode(csv)),
          };
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, null);
    });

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
    await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
    await tester.tap(find.text('Choose a file'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();

    expect(find.text('Step 2 of 4 · Check document'), findsOneWidget);
    expect(find.text('Check dates and time zone'), findsOneWidget);
    expect(find.text('Find your row'), findsNothing);
    expect(find.text('Adjust start date'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('roster-time-zone')),
      220,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.byKey(const ValueKey('roster-time-zone')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('confirm-roster-dates')));
    await tester.pumpAndSettle();
    expect(find.text('Step 3 of 4 · Find your row'), findsOneWidget);
    expect(find.text('Choose your name'), findsOneWidget);
    expect(find.text('Search names'), findsOneWidget);
    expect(find.text('Roster row 1'), findsNothing);
    expect(find.text('Continue'), findsOneWidget);
    expect(find.text('How should coworkers be matched?'), findsNothing);
    expect(find.byKey(const ValueKey('roster-coworker-scope')), findsNothing);
    expect(find.byKey(const ValueKey('roster-automatic-matching')), findsOneWidget);
    final beforeReview = await ScheduleRepository(database).getItems();
    expect(beforeReview, hasLength(1));
    expect(beforeReview.single.id, savedShift.id);
    expect(beforeReview.single.coworkers, isEmpty);
  });

  for (final count in [1, 12]) {
    testWidgets('staff search keeps $count unmatched lines available', (
      tester,
    ) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      final notes = List.generate(
        count,
        (i) => 'Synthetic fixture only. Section$i is informational.',
      );
      final csv = [
        'Employee,Jul 7 2031,Jul 8 2031,Jul 9 2031',
        'Example Worker,Q7,Q7,Q7',
        'Exemple Worker,Q7,Q7,Q7',
        for (final note in notes) '$note,,,',
      ].join('\n');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(fileChannel, (call) async {
        expect(call.method, 'openImport');
        return {
          'name': 'example-roster.csv',
          'bytes': Uint8List.fromList(utf8.encode(csv)),
        };
      });
      addTearDown(() => messenger.setMockMethodCallHandler(fileChannel, null));
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            scheduleDatabaseProvider.overrideWithValue(database),
            deviceTimeZoneIdProvider.overrideWith((ref) async => 'UTC'),
          ],
          child: const MaterialApp(home: ScheduleImportPage()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Choose a file'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-roster-dates')));
      await tester.pumpAndSettle();
      final title = find.text('Other text found in the document');
      final search = find.byKey(const ValueKey('roster-staff-search'));
      final next = find.widgetWithText(FilledButton, 'Continue');
      expect(title, findsOneWidget);
      expect(search.hitTestable(), findsOneWidget);
      expect(tester.widget<FilledButton>(next).onPressed, isNull);
      if (count > 1) {
        expect(find.textContaining('$count lines for review'), findsOneWidget);
        expect(find.text(notes.first), findsNothing);
        await tester.tap(title);
        await tester.pumpAndSettle();
        expect(find.text(notes.first), findsOneWidget);
        await tester.tap(title);
        await tester.pumpAndSettle();
        expect(find.text(notes.first), findsNothing);
      } else {
        expect(find.textContaining('1 line for review'), findsOneWidget);
        expect(find.text(notes.first), findsOneWidget);
      }
      expect(tester.widget<FilledButton>(next).onPressed, isNull);
      final worker = find.byKey(const ValueKey('roster-staff-option-0'));
      final other = find.byKey(const ValueKey('roster-staff-option-1'));
      // The source may contain a name on a line without reliable date
      // columns. Finding text must never offer the line as an employee.
      await tester.enterText(search, 'section0');
      await tester.pumpAndSettle();
      expect(find.text('Found in other text'), findsOneWidget);
      expect(
        find.ancestor(
          of: find.text('Found in other text'),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Semantics && widget.properties.liveRegion == true,
          ),
        ),
        findsWidgets,
      );
      expect(find.text(notes.first), findsOneWidget);
      if (count > 1) expect(find.text(notes.last), findsNothing);
      expect(worker, findsNothing);
      expect(other, findsNothing);
      expect(find.text('No rows match that search.'), findsNothing);
      expect(tester.widget<FilledButton>(next).onPressed, isNull);
      await tester.enterText(search, '');
      await tester.pumpAndSettle();
      expect(title, findsOneWidget);
      expect(find.text('Found in other text'), findsNothing);
      await tester.enterText(search, 'Eximple   Worker');
      await tester.pumpAndSettle();
      expect(find.textContaining('Possible matches'), findsOneWidget);
      expect(worker, findsOneWidget);
      expect(other, findsOneWidget);
      expect(tester.widget<FilledButton>(next).onPressed, isNull);
      // Unrelated review lines stay available without burying the matches.
      expect(
        tester.getTopLeft(worker).dy,
        lessThan(tester.getTopLeft(title).dy),
      );
      if (count == 1) {
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = const Size(320, 780);
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await tester.pumpAndSettle();
        final list = find.byKey(const ValueKey('smart-import-staff-list'));
        final scrollable = find
            .descendant(of: list, matching: find.byType(Scrollable))
            .first;
        await tester.scrollUntilVisible(worker, 180, scrollable: scrollable);
        await tester.pumpAndSettle();
        final edit = find.byKey(const ValueKey('correct-roster-staff-name-0'));
        expect(tester.getSize(worker).width, greaterThanOrEqualTo(280));
        expect(
          tester.getTopLeft(edit).dy,
          greaterThanOrEqualTo(tester.getBottomLeft(worker).dy),
        );
        expect(tester.widget<FilledButton>(next).onPressed, isNull);
        final scope = find.byKey(const ValueKey('roster-automatic-matching'));
        await tester.scrollUntilVisible(scope, 180, scrollable: scrollable);
        await tester.pumpAndSettle();
        expect(tester.getSize(scope).height, greaterThan(90));
        expect(tester.takeException(), isNull);
        // The large-text list may have disposed the off-screen search field.
        tester.state<ScrollableState>(scrollable).position.jumpTo(0);
        await tester.pumpAndSettle();
        tester.view.reset();
        tester.platformDispatcher.clearTextScaleFactorTestValue();
        await tester.pumpAndSettle();
        expect(search, findsOneWidget);
      }
      // Word boundaries and a single dropped or repeated glyph are common
      // OCR errors. Suggestions must leave every source row unselected.
      for (final query in [
        'Exmple Worker',
        'Exaample Worker',
        'ExampleWorker',
      ]) {
        await tester.enterText(search, query);
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Possible matches'),
          findsOneWidget,
          reason: query,
        );
        expect(worker, findsOneWidget, reason: query);
        expect(tester.widget<FilledButton>(next).onPressed, isNull);
      }
      await tester.enterText(search, 'Exmple Worrker');
      await tester.pumpAndSettle();
      expect(worker, findsNothing);
      expect(other, findsNothing);
      await tester.enterText(search, 'Eximple Elsewhere');
      await tester.pumpAndSettle();
      expect(worker, findsNothing);
      expect(other, findsNothing);
      await tester.enterText(search, 'Example');
      await tester.pumpAndSettle();
      expect(other, findsNothing);
      await tester.ensureVisible(worker);
      await tester.tap(worker);
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isFalse);
      expect(tester.widget<FilledButton>(next).onPressed, isNotNull);
      await tester.enterText(search, 'Worker Exemple');
      await tester.pumpAndSettle();
      expect(worker, findsNothing);
      expect(other, findsOneWidget);
      expect(tester.widget<FilledButton>(next).onPressed, isNull);
      expect(await ScheduleRepository(database).getItems(), isEmpty);
    });
  }

  testWidgets('roster draft errors remain visible on staff selection', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    const csv =
        'Employee,Nov 25 2026,Nov 26 2026,Nov 27 2026\n'
        'Synthetic Owner,VA,VA,VA\n';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(fileChannel, (call) async {
          expect(call.method, 'openImport');
          return {
            'name': 'synthetic-invalid-zone.csv',
            'bytes': Uint8List.fromList(utf8.encode(csv)),
          };
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, null);
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          scheduleDatabaseProvider.overrideWithValue(database),
          deviceTimeZoneIdProvider.overrideWith((ref) async => 'Invalid/Zone'),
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
    await tester.tap(find.byKey(const ValueKey('confirm-roster-dates')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('roster-staff-option-0')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Continue'));
    await tester.pumpAndSettle();

    expect(
      find.text('Enter a recognized IANA time zone, such as America/Barbados.'),
      findsOneWidget,
    );
    expect(find.text('Choose your name'), findsOneWidget);
    expect(await ScheduleRepository(database).getItems(), isEmpty);
  });

  testWidgets('Review shortcut opens six roster decisions above optional sections', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    const csv =
        'Employee,Dec 1 2026,Dec 2 2026,Dec 3 2026,Dec 4 2026,Dec 5 2026,Dec 6 2026,Dec 7 2026,Dec 8 2026,Dec 9 2026,Dec 10 2026,Dec 11 2026,Dec 12 2026,Dec 13 2026,Dec 14 2026,Dec 15 2026\n'
        'Synthetic Owner,AA,A,AV,DL,BC,BA,OFF,OFF,OFF,OFF,OFF,OFF,OFF,OFF,OFF\n';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(fileChannel, (call) async {
          expect(call.method, 'openImport');
          return {
            'name': 'synthetic-long-review.csv',
            'bytes': Uint8List.fromList(utf8.encode(csv)),
          };
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, null);
    });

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
    await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
    await tester.tap(find.text('Choose a file'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-roster-dates')));
    await tester.pumpAndSettle();
    await selectRosterStaffRow(tester, 'Synthetic Owner');
    await showBuildRosterReview(tester);
    expect(find.textContaining('6 shifts need review'), findsOneWidget);
    expect(find.text('Check shift codes'), findsOneWidget);
    expect(find.text('Nothing is ready to save'), findsNothing);
    expect(find.byKey(const ValueKey('correct-roster-cell-0')), findsNothing);

    await tester.tap(find.text('Review shifts'));
    await tester.pumpAndSettle();
    final issues = find.byKey(const ValueKey('smart-import-group-issues'));
    expect(issues, findsOneWidget);
    expect(
      find.textContaining('Check each code against your roster'),
      findsOneWidget,
    );
    final top = tester.getTopLeft(issues).dy;
    final screenHeight =
        tester.view.physicalSize.height / tester.view.devicePixelRatio;
    expect(top, lessThan(screenHeight));
    expect(
      find.byKey(const ValueKey('correct-roster-cell-0')).hitTestable(),
      findsOneWidget,
    );
    expect(await ScheduleRepository(database).getItems(), isEmpty);

    for (var index = 0; index < 6; index++) {
      final correction = find.byKey(ValueKey('correct-roster-cell-$index'));
      await ensureImportListVisible(tester, correction);
      await tester.tap(correction);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('confirm-roster-cell-correction')),
      );
      await tester.pumpAndSettle();
      for (final label in ['Starts', 'Ends']) {
        await tester.ensureVisible(find.text(label));
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
        await tester.tap(find.text('OK'));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.text('Use in import'));
      await tester.pumpAndSettle();
    }
    await tester.ensureVisible(find.text('Save changes'));
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    final saved = await ScheduleRepository(database).getItems();
    expect(saved, hasLength(15));
    expect(saved.map((item) => item.startDate).toSet(), hasLength(15));
  });

  testWidgets('correction to saved leave needs no times or coworkers', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    await WorkCodeLegendRepository(database).save(
      const WorkCodeLegend(
        id: 'prior-leave',
        code: 'PL',
        assignmentDetails: 'Personal leave',
        effectiveStartDate: CivilDate(2026, 11, 1),
        effectiveEndDate: CivilDate(2026, 11, 15),
      ),
    );
    const csv = '''Employee,Nov 25 2026,Nov 26 2026,Nov 27 2026
Synthetic Owner,PL,PX,OFF
Synthetic Coworker,PL,PL,OFF
''';
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(fileChannel, (call) async => {
      'name': 'synthetic-leave.csv',
      'bytes': Uint8List.fromList(utf8.encode(csv)),
    });
    addTearDown(() => messenger.setMockMethodCallHandler(fileChannel, null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          scheduleDatabaseProvider.overrideWithValue(database),
          deviceTimeZoneIdProvider.overrideWith((ref) async => 'America/Barbados'),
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
    await tester.tap(find.byKey(const ValueKey('confirm-roster-dates')));
    await tester.pumpAndSettle();
    await selectRosterStaffRow(tester, 'Synthetic Owner');
    await showBuildRosterReview(tester);
    await tester.tap(find.text('Review shifts'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('correct-roster-cell-0')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('roster-cell-correction-code')), 'PL');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('confirm-roster-cell-correction')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Shift times for'), findsNothing);
    expect(find.text('Reviewed dates'), findsOneWidget);
    expect(find.text('Items that need attention'), findsNothing);
    final reviewDates = tester
        .widgetList<IconButton>(find.byType(IconButton))
        .map((button) => button.tooltip)
        .whereType<String>()
        .where((label) => label.startsWith('Review or correct '))
        .map((label) => label.split(' · ').last);
    expect(reviewDates, ['Wed, Nov 25', 'Thu, Nov 26', 'Fri, Nov 27']);
    expect(await ScheduleRepository(database).getItems(), isEmpty);
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    final items = await ScheduleRepository(database).getItems();
    expect(items, hasLength(3));
    final leave = items.where((item) => item.code == 'PL');
    expect(leave, hasLength(2));
    for (final item in leave) {
      expect(item.workCategory, WorkCategory.leave);
      expect(item.intervals, isEmpty);
      expect(item.coworkers, isEmpty);
    }
  });

  for (final (supplyTimes, keepCode) in [
    (false, false),
    (true, true),
    (true, false),
  ]) {
    testWidgets(
      'unknown roster codes: ${supplyTimes ? (keepCode ? "correct times" : "shift only") : "exclude"} before confirmed changes save',
      (tester) async {
        final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
        addTearDown(database.close);
        const csv =
            'Employee,Nov 25 2026,Nov 26 2026,Nov 27 2026\n'
            'Synthetic Owner,VA,A1,OFF\n'
            'Synthetic Coworker,,A1,\n';
        await WorkCodeLegendRepository(database).save(
          const WorkCodeLegend(
            id: 'synthetic-va',
            employer: 'Synthetic employer',
            code: 'VA',
            timeWindows: [
              WorkCodeTimeWindow(startMinute: 720, endMinute: 1200),
            ],
          ),
        );
        if (supplyTimes) {
          // An older import could already own the former date/index ID.
          // Correcting this source must not overwrite that other definition.
          await WorkCodeLegendRepository(database).save(
            const WorkCodeLegend(
              id: 'cell-time-0-2026-11-26',
              employer: 'Other employer',
              code: 'OLD',
              effectiveStartDate: CivilDate(2026, 11, 26),
              effectiveEndDate: CivilDate(2026, 11, 26),
              timeWindows: [
                WorkCodeTimeWindow(startMinute: 480, endMinute: 720),
              ],
            ),
          );
        }
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(fileChannel, (call) async {
              expect(call.method, 'openImport');
              return {
                'name': 'synthetic-unknown-code.csv',
                'bytes': Uint8List.fromList(utf8.encode(csv)),
              };
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(fileChannel, null);
        });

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
        await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
        await tester.tap(find.text('Choose a file'));
        await tester.pumpAndSettle();
        expect(find.text('Step 2 of 4 · Check document'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('confirm-roster-dates')));
        await tester.pumpAndSettle();
        await selectRosterStaffRow(tester, 'Synthetic Owner');
        await showBuildRosterReview(tester);
        await tester.tap(find.text('Review shifts'));
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Check each code against your roster'),
          findsOneWidget,
        );
        await openImportSection(tester, 'smart-import-group-issues');
        final correction = find.byKey(const ValueKey('correct-roster-cell-0'));
        await ensureImportListVisible(tester, correction);

        expect(
          find.textContaining('1 shift needs review · 2 new entries ready'),
          findsOneWidget,
        );
        expect(
          find.textContaining('Check each code against your roster'),
          findsOneWidget,
        );
        expect(find.text('Save changes'), findsNothing);
        expect(find.text('Scanned code: A1'), findsOneWidget);
        expect(find.text('Needs your decision'), findsNothing);
        expect(
          find.textContaining('roster date need a decision'),
          findsNothing,
        );
        expect(await ScheduleRepository(database).getItems(), isEmpty);

        await tester.tap(correction);
        await tester.pumpAndSettle();
        expect(
          find.text(
            'Enter the code for this date. Select it under Shift codes to keep it in Work Directory.',
          ),
          findsOneWidget,
        );
        final correctionField = tester.widget<TextFormField>(
          find.byKey(const ValueKey('roster-cell-correction-code')),
        );
        expect(correctionField.initialValue, 'A1');
        expect(
          tester.widget<TextField>(find.descendant(
            of: find.byKey(const ValueKey('roster-cell-correction-code')),
            matching: find.byType(TextField),
          )).autofocus,
          isFalse,
        );
        final input = find.byKey(const ValueKey('roster-cell-correction-code'));
        final submit = find.byKey(
          const ValueKey('confirm-roster-cell-correction'),
        );
        await tester.enterText(input, '   ');
        await tester.pump();
        expect(tester.widget<FilledButton>(submit).onPressed, isNull);
        await tester.enterText(input, 'A1');
        await tester.pump();
        expect(tester.widget<FilledButton>(submit).onPressed, isNotNull);
        if (supplyTimes) {
          await tester.tap(
            find.byKey(const ValueKey('confirm-roster-cell-correction')),
          );
          await tester.pumpAndSettle();
          expect(find.textContaining('Shift times for'), findsOneWidget);
          for (final label in ['Starts', 'Ends']) {
            await tester.ensureVisible(find.text(label));
            await tester.tap(find.text(label));
            await tester.pumpAndSettle();
            await tester.tap(find.text('OK'));
            await tester.pumpAndSettle();
          }
          await tester.tap(find.text('Use in import'));
          await tester.pumpAndSettle();
          expect(find.textContaining('Corrected to A1'), findsOneWidget);
          expect(await ScheduleRepository(database).getItems(), isEmpty);
        } else {
          await tester.tap(find.text('Cancel'));
          await tester.pumpAndSettle();

          await excludeAllUnresolvedRosterCells(tester);
        }
        await jumpToSmartImportListStart(tester);
        expect(
          find.text(
            supplyTimes
                ? '3 new entries ready · 1 code for Work Directory'
                : '2 new entries ready · 1 shift skipped',
          ),
          findsOneWidget,
        );
        if (supplyTimes && !keepCode) {
          await openImportSection(tester, 'smart-import-group-codes');
          final checkbox = find.descendant(
            of: find.byKey(const ValueKey('smart-import-group-codes')),
            matching: find.byType(Checkbox),
          );
          await ensureImportListVisible(tester, checkbox);
          await tester.tap(checkbox);
          await tester.pumpAndSettle();
          expect(find.textContaining('0 of 1 selected'), findsOneWidget);
          await jumpToSmartImportListStart(tester);
          expect(find.text('3 new entries ready'), findsOneWidget);
          expect(find.textContaining('1 code for Work Directory'), findsNothing);
        }
        await tester.ensureVisible(find.text('Save changes'));
        await tester.tap(find.text('Save changes'));
        await tester.pumpAndSettle();

        final saved = await ScheduleRepository(database).getItems();
        expect(saved, hasLength(supplyTimes ? 3 : 2));
        final history = (await ScheduleImportHistoryRepository(database)
                .getEntries())
            .single;
        // Correcting A1 saves a shift and a reusable code. Skipping A1
        // accounts for that cell once, even though no draft row remains.
        expect(history.proposedCount, supplyTimes ? 4 : 3);
        expect(history.acceptedCount, supplyTimes ? (keepCode ? 4 : 3) : 2);
        expect(history.skippedCount, supplyTimes ? 0 : 1);
        expect(history.rejectedCount, supplyTimes && !keepCode ? 1 : 0);
        expect(saved.map((item) => item.code).toSet(), {
          'VA',
          'OFF',
          if (supplyTimes) 'A1',
        });
        expect(
          saved.singleWhere((item) => item.code == 'OFF').workCategory,
          WorkCategory.dayOff,
        );
        if (supplyTimes) {
          final shift = saved.singleWhere((item) => item.code == 'A1');
          expect(shift.startDate, CivilDate(2026, 11, 26));
          expect(shift.intervals.single.startMinute, 360);
          expect(shift.intervals.single.endMinute, 840);
          expect(shift.coworkers, ['Synthetic Coworker']);
          final definitions = await WorkCodeLegendRepository(database)
              .getItems();
          expect(
            definitions
                .singleWhere((entry) => entry.id == 'cell-time-0-2026-11-26')
                .code,
            'OLD',
          );
          expect(definitions.any((entry) => entry.code == 'A1'), keepCode);
        }
      },
    );
  }

  testWidgets(
    'mixed CSV roster and timetable are reviewed together and cancel safely',
    (tester) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      const csv = '''Employee,Nov 23 2026,Nov 24 2026,Nov 25 2026
Synthetic Owner,AA,,

date,title,category,start,end,time_zone,location
2026-11-24,Synthetic class,class,09:00,10:00,America/Barbados,Synthetic campus
''';
      await WorkCodeLegendRepository(database).save(
        const WorkCodeLegend(
          id: 'synthetic-aa',
          employer: 'Synthetic employer',
          code: 'AA',
          assignmentDetails: 'Synthetic ramp shift',
          timeWindows: [WorkCodeTimeWindow(startMinute: 360, endMinute: 720)],
        ),
      );
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, (call) async {
            expect(call.method, 'openImport');
            return {
              'name': 'synthetic-mixed-roster.csv',
              'bytes': Uint8List.fromList(utf8.encode(csv)),
            };
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(fileChannel, null);
      });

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
      await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
      await tester.tap(find.text('Choose a file'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-roster-dates')));
      await tester.pumpAndSettle();
      await selectRosterStaffRow(tester, 'Synthetic Owner');
      await showBuildRosterReview(tester);
      await openImportSection(tester, 'smart-import-group-study-calendar');

      expect(find.text('My schedule'), findsOneWidget);
      expect(find.text('Study / calendar items'), findsOneWidget);
      expect(find.text('Synthetic class'), findsOneWidget);
      expect(await ScheduleRepository(database).getItems(), isEmpty);

      await tester.tap(find.byTooltip('Back to previous step'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Back to previous step'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Back to previous step'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Back to previous step'));
      await tester.pumpAndSettle();
      expect(find.text('Leave Smart Import?'), findsOneWidget);
      await tester.tap(find.text('Discard import'));
      await tester.pumpAndSettle();
      expect(await ScheduleRepository(database).getItems(), isEmpty);
    },
  );

  testWidgets(
    'mixed CSV roster and timetable save both reviewed destinations',
    (tester) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      const csv = '''Employee,Nov 23 2026,Nov 24 2026,Nov 25 2026
Synthetic Owner,AA,,

date,title,category,start,end,time_zone,location
2026-11-24,Synthetic class,class,09:00,10:00,America/Barbados,Synthetic campus
''';
      await WorkCodeLegendRepository(database).save(
        const WorkCodeLegend(
          id: 'synthetic-aa',
          employer: 'Synthetic employer',
          code: 'AA',
          assignmentDetails: 'Synthetic ramp shift',
          timeWindows: [WorkCodeTimeWindow(startMinute: 360, endMinute: 720)],
        ),
      );
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, (call) async {
            expect(call.method, 'openImport');
            return {
              'name': 'synthetic-mixed-roster.csv',
              'bytes': Uint8List.fromList(utf8.encode(csv)),
            };
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(fileChannel, null);
      });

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
      await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
      await tester.tap(find.text('Choose a file'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-roster-dates')));
      await tester.pumpAndSettle();
      await selectRosterStaffRow(tester, 'Synthetic Owner');
      await showBuildRosterReview(tester);
      await openImportSection(tester, 'smart-import-group-study-calendar');
      await excludeAllUnresolvedRosterCells(tester);
      await tester.ensureVisible(find.text('Save changes'));
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();

      final saved = await ScheduleRepository(database).getItems();
      expect(saved, hasLength(2));
      expect(
        saved.where((item) => item.kind == ScheduleKind.work),
        hasLength(1),
      );
      expect(
        saved.where((item) => item.kind == ScheduleKind.classSession),
        hasLength(1),
      );
      expect(saved.map((item) => item.title), contains('Synthetic class'));
      expect(
        saved.map((item) => item.title),
        contains('Synthetic employer AA - Synthetic ramp shift'),
      );
    },
  );

  for (final scenario in [
    ('Mar 14 2032,Mar 15 2032,Mar 16 2032', '02:30', 'spring gap'),
    ('Nov 7 2032,Nov 8 2032,Nov 9 2032', '01:30', 'autumn fold'),
  ]) {
    testWidgets('roster clock change requires review for ${scenario.$3}', (tester) async {
      final db = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(fileChannel, (call) async => {
        'name': 'synthetic-clock.csv',
        'bytes': Uint8List.fromList(utf8.encode([
          'Employee ID,Employee,${scenario.$1}',
          '001-A,Synthetic Owner,AV,AV,X',
          '002-B,Synthetic Peer,X,X,AV',
        ].join('\n'))),
      });
      addTearDown(() => messenger.setMockMethodCallHandler(fileChannel, null));
      await PreferencesRepository(db).setPlannerPersonalization(
        PlannerPersonalizationPreferences(
          work: WorkProfilePreferences(workplace: 'Synthetic clinic'),
        ),
      );
      await WorkCodeLegendRepository(db).save(WorkCodeLegend(
        id: 'test-clock',
        employer: 'Synthetic clinic',
        code: 'AV',
        timeWindows: [
          WorkCodeTimeWindow(startMinute: scenario.$2 == '02:30' ? 150 : 90, endMinute: 480),
        ],
      ));
      await tester.pumpWidget(ProviderScope(
        overrides: [
          scheduleDatabaseProvider.overrideWithValue(db),
          deviceTimeZoneIdProvider.overrideWith((ref) async => 'America/New_York'),
        ],
        child: const MaterialApp(home: SettingsPage(mode: ScheduleMode.workAndSchool)),
      ));
      await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
      await tester.tap(find.text('Choose a file'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-roster-dates')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Staff ID 001-A'));
      await tester.pumpAndSettle();
      await showBuildRosterReview(tester);
      expect(find.textContaining('Clock change'), findsOneWidget);
      expect(find.byKey(const ValueKey('correct-roster-cell-0')), findsOneWidget);
      expect(find.byKey(const ValueKey('correct-roster-cell-1')), findsNothing);
      expect(await ScheduleRepository(db).getItems(), isEmpty);
    });
  }

  testWidgets('leap-day roster persists and rejects a non-leap revision', (
    tester,
  ) async {
    final directory = Directory.systemTemp.createTempSync('studyshift-leap-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final file = File('${directory.path}/roster.sqlite');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var year = 2032;
    messenger.setMockMethodCallHandler(fileChannel, (call) async {
      final csv = [
        'Employee ID,Employee,Feb 28 $year,Feb 29 $year,Mar 1 $year',
        '001-A,Synthetic Owner,X,AV,X',
        '002-B,Synthetic Peer,AV,X,AV',
        'SHIFT LEGEND,,,,',
        'AV,08:00-16:00,Reception,,',
      ].join('\n');
      return {
        'name': 'synthetic-leap.csv',
        'bytes': Uint8List.fromList(utf8.encode(csv)),
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(fileChannel, null));

    Future<void> openRoster(ScheduleDatabase database) async {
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
      await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
      await tester.tap(find.text('Choose a file'));
      await tester.pumpAndSettle();
    }

    final confirm = find.byKey(const ValueKey('confirm-roster-dates'));
    final save = find.byKey(const ValueKey('smart-import-save-changes'));
    late final Map<CivilDate, String> savedIds;
    final first = ScheduleDatabase.forTesting(NativeDatabase(file));
    try {
      await PreferencesRepository(first).setPlannerPersonalization(
        PlannerPersonalizationPreferences(
          work: WorkProfilePreferences(workplace: 'Synthetic clinic'),
        ),
      );
      await openRoster(first);
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Staff ID 001-A'));
      await tester.pumpAndSettle();
      await showBuildRosterReview(tester);
      expect(await ScheduleRepository(first).getItems(), isEmpty);
      await tester.tap(save);
      await tester.pumpAndSettle();
      final items = await ScheduleRepository(first).getItems();
      expect(items, hasLength(3));
      savedIds = {for (final item in items) item.startDate: item.id};
      expect(savedIds.keys, unorderedEquals([
        CivilDate(2032, 2, 28),
        CivilDate(2032, 2, 29),
        CivilDate(2032, 3, 1),
      ]));
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await first.close();
    }

    final reopened = ScheduleDatabase.forTesting(NativeDatabase(file));
    try {
      final repository = ScheduleRepository(reopened);
      final items = await repository.getItems();
      expect(items, hasLength(3));
      expect({for (final item in items) item.startDate: item.id}, savedIds);
      final leap = items.singleWhere((item) => item.code == 'AV');
      expect(leap.startDate, CivilDate(2032, 2, 29));
      expect(leap.intervals.single.startMinute, 480);
      expect(leap.intervals.single.endMinute, 960);
      expect(leap.timeZoneId, 'UTC');

      year = 2033;
      await openRoster(reopened);
      expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
      expect(save, findsNothing);
      final unchanged = await repository.getItems();
      expect(unchanged, hasLength(3));
      expect({for (final item in unchanged) item.startDate: item.id}, savedIds);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await reopened.close();
    }
  });

  Future<void> exerciseRosterRevision(
    WidgetTester tester, {
    required bool dayOff,
    bool blank = false,
    bool recode = false,
    bool linked = false,
  }) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    await PreferencesRepository(database).setPlannerPersonalization(
      PlannerPersonalizationPreferences(
        work: WorkProfilePreferences(workplace: 'Synthetic clinic'),
      ),
    );
    final repository = ScheduleRepository(database);
    var revised = false;
    var tracked = false;
    String? draft;
    if (linked) {
      const storage = MethodChannel('app.shiftstudy/import_draft');
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(storage, (call) async {
        if (call.method == 'load') return draft;
        if (call.method == 'save') draft = call.arguments as String;
        if (call.method == 'clear') draft = null;
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(storage, null));
    }
    final sessions = WorkSessionRepository(database);
    String? savedId;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(fileChannel, (call) async {
      final rows = [
        if (recode && revised)
          linked ? '001-A,Synthetic Owner,BC,X,X,BC' : '001-A,Synthetic Owner,BC,X,X'
        else if (dayOff && revised)
          blank ? '001-A,Synthetic Owner,,X,X' : '001-A,Synthetic Owner,X,X,X'
        else
          '001-A,Synthetic Owner,AV,X,X',
        linked && revised ? '01-A,Synthetic Owner,X,AV,X,X' : '01-A,Synthetic Owner,X,AV,X',
      ];
      final csv = [
        'Employee ID,Employee,May 12 2034,May 13 2034,May 14 2034${linked && revised ? ',May 15 2034' : ''}',
        ...(revised ? rows.reversed : rows),
        'SHIFT LEGEND,,,,',
        if (recode && revised)
          'BC,10:00-18:00,Dispatch,,'
        else
          'AV,${tracked ? "11:00-19:00" : revised ? "10:00-18:00" : "08:00-16:00"},Reception,,',
      ].join('\n');
      return {
        'name': revised ? 'amended.csv' : 'original.csv',
        'bytes': Uint8List.fromList(utf8.encode(csv)),
      };
    });
    addTearDown(() => TestDefaultBinaryMessengerBinding.instance
        .defaultBinaryMessenger.setMockMethodCallHandler(fileChannel, null));
    Future<void> mount() => tester.pumpWidget(ProviderScope(
      overrides: [
        scheduleDatabaseProvider.overrideWithValue(database),
        deviceTimeZoneIdProvider.overrideWith((ref) async => 'America/Barbados'),
      ],
      child: const MaterialApp(home: SettingsPage(mode: ScheduleMode.workAndSchool)),
    ));
    await mount();
    for (final round in [0, 1, 2]) {
      final update = round > 0;
      tracked = !recode && !dayOff && round == 2;
      revised = update;
      await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
      await tester.tap(find.text('Choose a file'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-roster-dates')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('roster-staff-search')), '001-A');
      await tester.pumpAndSettle();
      expect(find.text('Staff ID 001-A'), findsOneWidget);
      expect(find.text('Staff ID 01-A'), findsNothing);
      await tester.tap(find.text('Staff ID 001-A'));
      await tester.pumpAndSettle();
      await showBuildRosterReview(tester);
      if (recode && update) {
        if (round == 2 || linked) {
          expect(find.textContaining('code change to confirm'), findsNothing);
          if (linked) {
            expect(find.textContaining('Review linked work'), findsWidgets);
            final saved = (await repository.getItems()).singleWhere((e) => e.id == savedId);
            expect(saved.code, 'AV');
            expect(saved.coworkers, ['Synthetic peer']);
            final partial = find.byKey(const ValueKey('smart-import-save-confirmed'));
            expect(partial, findsOneWidget);
            await tester.tap(partial);
            await tester.pumpAndSettle();
            await tester.pump(const Duration(seconds: 1));
            expect(await repository.getItems(), hasLength(4));
            expect(draft, isNotNull);
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pumpAndSettle();
            await mount();
            await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
            await tester.tap(find.text('Resume import'));
            await tester.pumpAndSettle();
            expect(find.textContaining('Review linked work'), findsWidgets);
            final skip = find.text('Exclude this change');
            await tester.scrollUntilVisible(skip, 220,
                scrollable: find.descendant(
                  of: find.byKey(const ValueKey('smart-import-list')),
                  matching: find.byType(Scrollable),
                ).first);
            await tester.pumpAndSettle();
            await tester.tap(skip);
            await tester.pumpAndSettle();
            await tester.tap(find.text('Finish review'));
            await tester.pumpAndSettle();
            expect(draft, isNull);
            final finalItems = await repository.getItems();
            expect(finalItems, hasLength(4));
            expect(finalItems.singleWhere((e) => e.id == savedId).coworkers, ['Synthetic peer']);
            break;
          }
          expect(await repository.getItems(), hasLength(3));
          break;
        }
        await tester.tap(find.byKey(const ValueKey('smart-import-save-changes')));
        await tester.pumpAndSettle();
        expect(find.text('Change the planned shift code?'), findsOneWidget);
        await tester.tap(find.text('Back to review'));
        await tester.pumpAndSettle();
        expect((await repository.getItems()).singleWhere((e) => e.id == savedId).code, 'AV');
        await tester.tap(find.byKey(const ValueKey('smart-import-save-changes')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Confirm code change'));
        await tester.pumpAndSettle();
        final items = await repository.getItems();
        expect(items, hasLength(3));
        final changed = items.singleWhere((e) => e.id == savedId);
        expect(changed.code, 'BC');
        expect(changed.codeMeaning, 'Dispatch');
        expect(changed.notes, 'Keep this note');
        expect(changed.intervals.single.startMinute, 600);
        continue;
      }
      if (blank && update) {
        expect(find.text('Review shifts'), findsOneWidget);
        expect(find.textContaining('day off change to confirm'), findsNothing);
        expect((await repository.getItems()).singleWhere((item) => item.id == savedId)
            .intervals.single.startMinute, 480);
        await tester.tap(find.text('Review shifts'));
        await tester.pumpAndSettle();
        final correct = find.byKey(const ValueKey('correct-roster-cell-0'));
        await tester.ensureVisible(correct);
        await tester.pumpAndSettle();
        await tester.tap(correct);
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(const ValueKey('roster-cell-correction-code')), 'X');
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('confirm-roster-cell-correction')));
        await tester.pumpAndSettle();
      }
      if (dayOff && round == 2) {
        expect(find.byKey(const ValueKey('smart-import-save-changes')), findsNothing);
        expect(await repository.getItems(), hasLength(3));
        break;
      }
      if (update && !dayOff) {
        expect(find.textContaining('1 planned time update'), findsWidgets);
      }
      await tester.tap(find.byKey(const ValueKey('smart-import-save-changes')));
      await tester.pumpAndSettle();
      if (dayOff && update) {
        expect(find.text('Replace planned work with a day off?'), findsOneWidget);
        await tester.tap(find.text('Back to review'));
        await tester.pumpAndSettle();
        final afterCancel = await repository.getItems();
        expect(afterCancel, hasLength(3));
        final kept = afterCancel.singleWhere((item) => item.id == savedId);
        expect(kept.code, 'AV');
        expect(kept.intervals.single.startMinute, 480);
        expect(kept.notes, 'Keep this note');
        await tester.tap(find.byKey(const ValueKey('smart-import-save-changes')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Confirm day off'));
        await tester.pumpAndSettle();
        final afterSave = await repository.getItems();
        expect(afterSave, hasLength(3));
        final converted = afterSave.singleWhere((item) => item.id == savedId);
        expect(converted.workCategory, WorkCategory.dayOff);
        expect(converted.startDate, CivilDate(2034, 5, 12));
        expect(converted.intervals, isEmpty);
        expect(converted.notes, 'Keep this note');
        expect(converted.importProvenance!.sourceName, 'amended.csv');
        if (blank) break;
        continue;
      }
      if (tracked) {
        expect(find.text('Change the plan for tracked work?'), findsOneWidget);
        await tester.tap(find.text('Back to review'));
        await tester.pumpAndSettle();
        expect((await repository.getItems()).singleWhere((e) => e.id == savedId)
            .intervals.single.startMinute, 600);
        await tester.tap(find.byKey(const ValueKey('smart-import-save-changes')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Update planned hours'));
        await tester.pumpAndSettle();
      }
      final items = await repository.getItems();
      expect(items, hasLength(3));
      final shift = items.singleWhere((e) => e.code == 'AV');
      expect(shift.startDate, CivilDate(2034, 5, 12));
      savedId ??= shift.id;
      expect(shift.id, savedId);
      expect(shift.intervals.single.startMinute, tracked ? 660 : update ? 600 : 480);
      if (round == 1) {
        await sessions.startScheduled(shift, shift.startDate,
            startedAt: DateTime.utc(2034, 5, 12, 14));
      }
      if (tracked) {
        final session = (await sessions.getAll()).single;
        expect(session.intervals.single.startedAt, DateTime.utc(2034, 5, 12, 14));
        expect(session.isActive, isTrue);
      }
      if (!update) {
        await repository.save(shift.copyWith(notes: 'Keep this note',
            coworkers: linked ? ['Synthetic peer'] : null));
      } else {
        expect(shift.notes, 'Keep this note');
        expect(shift.importProvenance!.sourceName, 'amended.csv');
      }
    }
  }

  testWidgets('renamed revised grid keeps the selected staff ID and saved plan',
      (tester) => exerciseRosterRevision(tester, dayOff: false));

  testWidgets('blank stays unresolved until a day off correction is confirmed',
      (tester) => exerciseRosterRevision(tester, dayOff: true, blank: true));

  testWidgets('explicit day off replaces only the confirmed planned occurrence',
      (tester) => exerciseRosterRevision(tester, dayOff: true));

  testWidgets('changed roster code confirms existing plan and keeps its ID',
      (tester) => exerciseRosterRevision(tester, dayOff: false, recode: true));
  testWidgets('changing codes never transfers previously linked people',
      (tester) => exerciseRosterRevision(tester, dayOff: false, recode: true, linked: true));

  testWidgets('two explicit same-role observations require separate decisions', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    const csv = '''Employee,Nov 23 2026,Nov 24 2026,Nov 25 2026
Synthetic owner,X,X,X
Synthetic coworker,X,X,X
Permanent Supervisors:
Synthetic Permanent Lead
Synthetic Permanent Lead
''';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(fileChannel, (call) async {
          expect(call.method, 'openImport');
          return {
            'name': 'synthetic-mixed-roster.csv',
            'bytes': Uint8List.fromList(utf8.encode(csv)),
          };
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, null);
    });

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
    await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
    await tester.tap(find.text('Choose a file'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    await selectRosterStaffRow(tester, 'Synthetic owner');
    await showBuildRosterReview(tester);
    await openImportSection(tester, 'smart-import-group-supervisors');
    final add = find.text('Add as separate person');
    final skip = find.text('Exclude entry');
    await ensureImportListVisible(tester, add.first);
    expect(add, findsNWidgets(2));
    expect(find.textContaining('2 supervisor entries need review'), findsWidgets);
    expect(await SupervisorRepository(database).getItems(), isEmpty);
    await tester.tap(add.first);
    await tester.pumpAndSettle();
    await ensureImportListVisible(tester, skip.last);
    await tester.tap(skip.last);
    await tester.pumpAndSettle();
    expect(find.textContaining('1 new supervisor selected'), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('smart-import-save-changes')));
    await tester.pumpAndSettle();
    final saved = await SupervisorRepository(database).getItems();
    expect(saved, hasLength(1));
    expect(saved.single.name, 'Synthetic Permanent Lead');
    expect(saved.single.type, SupervisorType.permanent);
  });

  testWidgets('CSV roster matrix also stages labeled supervisor sections', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    const savedPermanent = SupervisorProfile(
      id: 'saved-permanent-lead',
      name: 'Synthetic Permanent Lead',
      type: SupervisorType.permanent,
    );
    const savedActing = SupervisorProfile(
      id: 'saved-acting-lead',
      name: 'Synthetic Acting Lead',
      type: SupervisorType.acting,
    );
    await SupervisorRepository(database).save(savedPermanent);
    await SupervisorRepository(database).save(savedActing);
    const csv = '''Employee,Nov 23 2026,Nov 24 2026,Nov 25 2026
Synthetic owner,AV,,
Synthetic coworker,AV,,
Permanent Supervisors:
Synthetic Permanent Lead
Acting Supervisors:
Synthetic Acting Lead
''';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(fileChannel, (call) async {
          expect(call.method, 'openImport');
          return {
            'name': 'synthetic-mixed-roster.csv',
            'bytes': Uint8List.fromList(utf8.encode(csv)),
          };
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, null);
    });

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
    await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
    await tester.tap(find.text('Choose a file'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    await selectRosterStaffRow(tester, 'Synthetic owner');
    await showBuildRosterReview(tester);
    await openImportSection(tester, 'smart-import-group-supervisors');
    await tester.scrollUntilVisible(
      find.text('Supervisors'),
      220,
      scrollable: find
          .descendant(
            of: find.byKey(const ValueKey('smart-import-list')),
            matching: find.byType(Scrollable),
          )
          .first,
    );

    expect(find.text('Supervisors'), findsOneWidget);
    expect(find.textContaining('2 saved supervisors matched'), findsWidgets);
    expect(await ScheduleRepository(database).getItems(), isEmpty);
    expect((await SupervisorRepository(database).getItems()).toSet(), {
      savedPermanent,
      savedActing,
    });
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'roster review lets the user classify multiple detected names without guessing roles',
    (tester) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      const csv = '''Employee,Nov 23 2026,Nov 24 2026,Nov 25 2026
Synthetic owner,AV,VC,AV
Synthetic Taylor,AV,VC,AV
Synthetic Morgan,VC,AV,VC
SHIFT LEGEND,,,
AV,12:00 PM-8:00 PM,Arrival shift,
VC,6:00 AM-2:00 PM,Departure shift,
Permanent Supervisors:
Synthetic Labeled Lead
Acting Supervisors:
Synthetic Labeled Acting Lead
''';
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, (call) async {
            return {
              'name': 'synthetic-supervisor-selection.csv',
              'bytes': Uint8List.fromList(utf8.encode(csv)),
            };
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(fileChannel, null);
      });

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
      await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
      await tester.tap(find.text('Choose a file'));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      await selectRosterStaffRow(tester, 'Synthetic owner');
      await showBuildRosterReview(tester);
      await openImportSection(tester, 'smart-import-group-supervisors');
      final manualRoleSection = find.byKey(
        const ValueKey('roster-supervisor-role-review'),
      );
      await ensureImportListVisible(tester, manualRoleSection);
      await tester.tap(manualRoleSection);
      await tester.pumpAndSettle();

      final taylor = find.byKey(
        const ValueKey('roster-supervisor-candidate-0-1'),
      );
      final morgan = find.byKey(
        const ValueKey('roster-supervisor-candidate-0-2'),
      );
      expect(taylor, findsOneWidget);
      expect(morgan, findsOneWidget);
      expect(
        tester.widget<CheckboxListTile>(taylor).value,
        isFalse,
        reason:
            'Roster presence alone must not classify a person as a supervisor.',
      );

      await ensureImportListVisible(tester, taylor);
      await tester.tap(taylor);
      await tester.pumpAndSettle();
      await ensureImportListVisible(tester, morgan);
      await tester.tap(morgan);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('roster-supervisor-type-0-1')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('roster-supervisor-type-0-2')),
        findsOneWidget,
      );
      expect(await SupervisorRepository(database).getItems(), isEmpty);

      await excludeAllUnresolvedRosterCells(tester);
      final save = find.byKey(const ValueKey('smart-import-save-changes'));
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(save, findsOneWidget);
      expect(await ScheduleRepository(database).getItems(), isEmpty);
      expect(await SupervisorRepository(database).getItems(), isEmpty);

      final taylorRole = find.byKey(
        const ValueKey('roster-supervisor-type-0-1'),
      );
      if (manualRoleSection.evaluate().isEmpty) {
        await openImportSection(tester, 'smart-import-group-supervisors');
      }
      if (taylorRole.evaluate().isEmpty) {
        await openImportSection(tester, 'roster-supervisor-role-review');
      }
      await ensureImportListVisible(tester, taylorRole);
      await tester.tap(taylorRole);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Permanent supervisor').last);
      await tester.pumpAndSettle();
      final morganRole = find.byKey(
        const ValueKey('roster-supervisor-type-0-2'),
      );
      await ensureImportListVisible(tester, morganRole);
      await tester.tap(morganRole);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Acting supervisor').last);
      await tester.pumpAndSettle();

      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      final supervisors = await SupervisorRepository(database).getItems();
      expect(
        supervisors.map((profile) => (profile.name, profile.type)).toSet(),
        {
          ('Synthetic Taylor', SupervisorType.permanent),
          ('Synthetic Morgan', SupervisorType.acting),
          ('Synthetic Labeled Lead', SupervisorType.permanent),
          ('Synthetic Labeled Acting Lead', SupervisorType.acting),
        },
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'one CSV roster applies shifts, same-code coworkers, code definitions, and supervisor roles together',
    (tester) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      const csv = '''Employee,Nov 23 2026,Nov 24 2026,Nov 25 2026
Synthetic owner,A1,OFF,VC
Synthetic A1 coworker,A1,VC,VC
Synthetic different-code coworker,VC,A1,A1
SHIFT LEGEND,,,
A1,"6:00 AM-9:00 AM / 12:00 PM-4:00 PM",Split shift,B6361
A1,"6:00 AM-9:00 AM / 12:00 PM-4:00 PM",Split shift,C634
VC,12:00 PM-8:00 PM,Arrival and departure,VA650
Permanent Supervisors:
Synthetic Permanent Lead
Acting Supervisors:
Synthetic Acting Lead
''';
      final detectedMatrix = const CsvScheduleImportParser().detectRosterGrid(
        csv,
      );
      expect(detectedMatrix.candidates, hasLength(1));
      final detectedDefinitions = const RosterLegendImportParser()
          .detect(detectedMatrix.sourceTokens)
          .definitions;
      expect(detectedDefinitions.map((definition) => definition.code).toSet(), {
        'A1',
        'VC',
      });
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, (call) async {
            expect(call.method, 'openImport');
            return {
              'name': 'synthetic-complete-roster.csv',
              'bytes': Uint8List.fromList(utf8.encode(csv)),
            };
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(fileChannel, null);
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            scheduleDatabaseProvider.overrideWithValue(database),
            deviceTimeZoneIdProvider.overrideWith(
              (ref) async => 'America/Barbados',
            ),
          ],
          child: MaterialApp(
            darkTheme: ThemeData.dark(),
            home: const SettingsPage(mode: ScheduleMode.workAndSchool),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
      await tester.tap(find.text('Choose a file'));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      await selectRosterStaffRow(tester, 'Synthetic owner');
      await showBuildRosterReview(tester);
      await openImportSection(tester, 'smart-import-group-codes');
      await openImportSection(tester, 'smart-import-group-supervisors');
      await openImportSection(tester, 'smart-import-group-coworkers');

      expect(find.text('Synthetic Permanent Lead'), findsOneWidget);
      expect(find.text('Synthetic Acting Lead'), findsOneWidget);
      expect(find.textContaining('Synthetic A1 coworker'), findsNWidgets(2));
      expect(
        find.textContaining('Synthetic different-code coworker'),
        findsNothing,
      );
      final platform = tester.platformDispatcher;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(platform.clearTextScaleFactorTestValue);
      addTearDown(platform.clearPlatformBrightnessTestValue);
      addTearDown(tester.view.resetDevicePixelRatio);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 740);
      for (final brightness in Brightness.values) {
        platform.platformBrightnessTestValue = brightness;
        platform.textScaleFactorTestValue = 1.75;
        await tester.pumpAndSettle();
        final list = find.byKey(const ValueKey('smart-import-list'));
        final scrollable = find
            .descendant(of: list, matching: find.byType(Scrollable))
            .first;
        tester.state<ScrollableState>(scrollable).position.jumpTo(0);
        await tester.pumpAndSettle();
        for (final name in ['codes', 'supervisors', 'coworkers']) {
          final tile = find.byKey(ValueKey('smart-import-group-$name'));
          await tester.scrollUntilVisible(tile, 300, scrollable: scrollable);
          await tester.pumpAndSettle();
          final card = tester.widget<Card>(
            find.ancestor(of: tile, matching: find.byType(Card)).first,
          );
          expect(card.margin, const EdgeInsets.symmetric(vertical: 6));
          expect(tester.takeException(), isNull);
        }
      }
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      platform.clearTextScaleFactorTestValue();
      platform.clearPlatformBrightnessTestValue();
      await tester.pumpAndSettle();

      expect(await ScheduleRepository(database).getItems(), isEmpty);
      expect(await WorkCodeLegendRepository(database).getItems(), isEmpty);
      expect(await SupervisorRepository(database).getItems(), isEmpty);

      final save = find.byKey(const ValueKey('smart-import-save-changes'));
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();

      final shifts = await ScheduleRepository(database).getItems();
      expect(shifts, hasLength(3));
      final a1 = shifts.singleWhere((item) => item.code == 'A1');
      final vc = shifts.singleWhere((item) => item.code == 'VC');
      expect(a1.title, isNot('A1'));
      expect(a1.intervals, [
        EventInterval.sameDay(startMinute: 360, endMinute: 540),
        EventInterval.sameDay(startMinute: 720, endMinute: 960),
      ]);
      expect(a1.coworkers, ['Synthetic A1 coworker']);
      expect(vc.coworkers, ['Synthetic A1 coworker']);
      for (final shift in [a1, vc]) {
        final dated = await WorkOccurrenceCoworkerRepository(database)
            .getForOccurrence(shift.id, shift.startDate);
        expect(dated?.rosterCode, shift.code);
        expect(dated?.coworkers, ['Synthetic A1 coworker']);
      }

      final definitions = await WorkCodeLegendRepository(database).getItems();
      expect(definitions.map((definition) => definition.code).toSet(), {
        'A1',
        'VC',
      });
      expect(
        definitions
            .singleWhere((definition) => definition.code == 'A1')
            .flightIds,
        containsAll(['B6361', 'C634']),
      );
      final supervisors = await SupervisorRepository(database).getItems();
      expect(
        supervisors.map((profile) => (profile.name, profile.type)).toSet(),
        {
          ('Synthetic Permanent Lead', SupervisorType.permanent),
          ('Synthetic Acting Lead', SupervisorType.acting),
        },
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('later roster imports a saved code omitted from its legend', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    await WorkCodeLegendRepository(database).save(
      const WorkCodeLegend(
        id: 'prior-da',
        code: 'DA',
        timeWindows: [WorkCodeTimeWindow(startMinute: 540, endMinute: 1020)],
        effectiveStartDate: CivilDate(2026, 12, 1),
        effectiveEndDate: CivilDate(2026, 12, 15),
      ),
    );
    const csv = '''Employee,Dec 16 2026,Dec 17 2026,Dec 18 2026
Synthetic owner,DA,OFF,DA
Synthetic coworker,DA,OFF,DA
''';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          fileChannel,
          (call) async => {
            'name': 'synthetic-later-roster.csv',
            'bytes': Uint8List.fromList(utf8.encode(csv)),
          },
        );
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, null),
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
    await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
    await tester.tap(find.text('Choose a file'));
    await tester.pumpAndSettle();
    await selectRosterStaffRow(tester, 'Synthetic owner');
    await showBuildRosterReview(tester);
    final save = find.byKey(const ValueKey('smart-import-save-changes'));
    await ensureImportListVisible(tester, save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    final items = await ScheduleRepository(database).getItems();
    expect(items, hasLength(3));
    final shifts = items.where((item) => item.code == 'DA').toList();
    expect(shifts, hasLength(2));
    expect(
      shifts.every(
        (item) =>
            item.intervals.single ==
            EventInterval.sameDay(startMinute: 540, endMinute: 1020),
      ),
      isTrue,
    );
    final saved = await WorkCodeLegendRepository(database).getItems();
    expect(saved.single.id, 'prior-da');
    expect(tester.takeException(), isNull);
  });

  testWidgets('appends a second roster file to the same reviewed batch', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    const first =
        'date,title,category,start,end,time_zone,employer,code,coworkers,coworker_codes\n'
        '2026-11-24,Synthetic roster A,shift,09:00,17:00,America/Barbados,Synthetic employer,A1,Synthetic Lee,A1';
    const second =
        'date,title,category,start,end,time_zone,employer,code,coworkers,coworker_codes\n'
        '2026-11-25,Synthetic roster B,shift,09:00,17:00,America/Barbados,Synthetic employer,A1,Synthetic Sam,A1';
    var selectedFile = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(fileChannel, (call) async {
          expect(call.method, 'openImport');
          selectedFile++;
          final source = selectedFile == 1 ? first : second;
          return {
            'name': 'synthetic-roster.csv',
            'bytes': Uint8List.fromList(utf8.encode(source)),
          };
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, null);
    });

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
    await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
    await tester.tap(find.text('Choose a file'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.drag(find.byType(ListView), const Offset(0, -800));
    await tester.pumpAndSettle();
    await openImportSection(tester, 'smart-import-group-schedule');
    expect(find.text('Synthetic roster A'), findsWidgets);
    expect(find.text('Add another file'), findsOneWidget);
    final addFile = find.byKey(const ValueKey('smart-import-add-file'));
    await ensureImportListVisible(tester, addFile);
    await tester.tap(addFile);
    await tester.pumpAndSettle();
    await openImportSection(tester, 'smart-import-group-schedule');
    expect(find.text('Synthetic roster A'), findsWidgets);
    expect(find.text('Synthetic roster B'), findsWidgets);
    await tester.drag(find.byType(ListView), const Offset(0, -5000));
    await tester.pumpAndSettle();
    expect(find.textContaining('files are staged together'), findsNothing);
    await tester.ensureVisible(find.text('Save changes'));
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();

    final items = await ScheduleRepository(database).getItems();
    expect(items, hasLength(2));
    expect(items.map((item) => item.startDate.toString()).toSet(), {
      '2026-11-24',
      '2026-11-25',
    });
    expect(items.map((item) => item.coworkers.single).toSet(), {
      'Synthetic Lee',
      'Synthetic Sam',
    });
    expect(items.map((item) => item.importProvenance!.sourceName).toSet(), {
      'synthetic-roster.csv',
      'synthetic-roster (2).csv',
    });
    final history = await ScheduleImportHistoryRepository(database)
        .getEntries();
    expect(history.single.sourceType, ScheduleImportSourceType.batch);
    expect(selectedFile, 2);
  });
  testWidgets(
    'keeps separate effective dates for seasonal codes across roster files',
    (tester) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      const first = '''Employee,Nov 16 2026,Nov 17 2026,Nov 18 2026
Synthetic owner,AL,OFF,AL
Synthetic coworker,AL,AL,AL
SHIFT LEGEND,,,
AL,4:15 AM-7:15 AM / 12:00 PM-4:00 PM,Split shift - winter block''';
      const second = '''Employee,Nov 23 2026,Nov 24 2026,Nov 25 2026
Synthetic owner,AL,OFF,AL
Synthetic coworker,AL,AL,AL
SHIFT LEGEND,,,
AL,6:00 AM-9:00 AM / 1:00 PM-4:00 PM,Split shift - summer block''';
      var selectedFile = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, (call) async {
            expect(call.method, 'openImport');
            final source = selectedFile++ == 0 ? first : second;
            return {
              'name': 'synthetic-seasonal-roster.csv',
              'bytes': Uint8List.fromList(utf8.encode(source)),
            };
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(fileChannel, null);
      });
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
      await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
      await tester.tap(find.text('Choose a file'));
      await tester.pumpAndSettle();
      await selectRosterStaffRow(tester, 'Synthetic owner');
      await showBuildRosterReview(tester);
      await tester.ensureVisible(find.text('Add another file'));
      await tester.tap(find.text('Add another file'));
      await tester.pumpAndSettle();
      await selectRosterStaffRow(tester, 'Synthetic owner');
      await showBuildRosterReview(tester);
      await openImportSection(tester, 'smart-import-group-codes');
      expect(find.textContaining('winter block'), findsOneWidget);
      expect(find.textContaining('summer block'), findsOneWidget);
      expect(
        find.textContaining('Source: synthetic-seasonal-roster.csv'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Source: synthetic-seasonal-roster (2).csv'),
        findsOneWidget,
      );
      final save = find.byKey(const ValueKey('smart-import-save-changes'));
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      final definitions = await WorkCodeLegendRepository(database).getItems();
      expect(definitions, hasLength(2));
      expect(
        definitions
            .map(
              (entry) => (
                entry.effectiveStartDate.toString(),
                entry.effectiveEndDate.toString(),
              ),
            )
            .toSet(),
        {('2026-11-16', '2026-11-18'), ('2026-11-23', '2026-11-25')},
      );
      expect(
        definitions.map((entry) => entry.assignmentDetails).join(' '),
        allOf(contains('winter block'), contains('summer block')),
      );
      expect(await ScheduleRepository(database).getItems(), hasLength(6));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'overlapping roster revisions with changed times require choosing one',
    (tester) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      const firstCsv =
          'date,title,category,start,end,time_zone,employer,code\n'
          '2026-11-24,Synthetic earlier roster,shift,09:00,17:00,America/Barbados,Synthetic Example Employer,A1';
      const revisedCsv =
          'date,title,category,start,end,time_zone,employer,code\n'
          '2026-11-24,Synthetic revised roster,shift,10:00,18:00,America/Barbados,Synthetic Example Employer,A1';
      var fileIndex = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, (call) async {
            expect(call.method, 'openImport');
            final content = fileIndex++ == 0 ? firstCsv : revisedCsv;
            return {
              'name': fileIndex == 1
                  ? 'synthetic-old.csv'
                  : 'synthetic-new.csv',
              'bytes': Uint8List.fromList(utf8.encode(content)),
            };
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(fileChannel, null);
      });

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
      await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
      await tester.tap(find.text('Choose a file'));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListView), const Offset(0, -800));
      await tester.pumpAndSettle();
      expect(find.text('Synthetic earlier roster'), findsOneWidget);
      await tester.ensureVisible(find.text('Add another file'));
      await tester.tap(find.text('Add another file'));
      await tester.pumpAndSettle();

      expect(find.text('Synthetic earlier roster'), findsOneWidget);
      expect(find.text('Synthetic revised roster'), findsOneWidget);
      expect(find.textContaining('none selected'), findsOneWidget);

      await tester.drag(find.byType(ListView), const Offset(0, -500));
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.widgetWithText(CheckboxListTile, 'Synthetic revised roster'),
      );
      await tester.tap(
        find.widgetWithText(CheckboxListTile, 'Synthetic revised roster'),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Save changes'));
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();

      final saved = await ScheduleRepository(database).getItems();
      expect(saved, hasLength(1));
      expect(saved.single.title, 'Synthetic revised roster');
      expect(saved.single.intervals.single.startMinute, 10 * 60);
      expect(fileIndex, 2);
    },
  );

  testWidgets('ICS and CSV files share one reviewed import batch', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    const csv =
        'date,title,category,start,end,time_zone\n'
        '2026-11-11,Synthetic roster shift,shift,09:00,17:00,America/Barbados';
    var selectedFile = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(fileChannel, (call) async {
          expect(call.method, 'openImport');
          selectedFile++;
          return {
            'name': selectedFile == 1 ? 'classes.ics' : 'roster.csv',
            'bytes': Uint8List.fromList(
              utf8.encode(selectedFile == 1 ? source : csv),
            ),
          };
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, null);
    });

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
    await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
    await tester.tap(find.text('Choose a file'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(selectedFile, 1);
    await jumpToSmartImportListStart(tester);
    expect(find.text('1 schedule item ready to review'), findsOneWidget);
    await tester.drag(find.byType(ListView), const Offset(0, -800));
    await tester.pumpAndSettle();
    expect(find.text('Chemistry lecture'), findsOneWidget);

    final addFile = find.byKey(const ValueKey('smart-import-add-file'));
    await ensureImportListVisible(tester, addFile);
    await tester.tap(addFile);
    await tester.pumpAndSettle();
    expect(selectedFile, 2);
    await jumpToSmartImportListStart(tester);
    expect(find.text('2 schedule items ready to review'), findsOneWidget);
    await openImportSection(tester, 'smart-import-group-study-calendar');
    await openImportSection(tester, 'smart-import-group-schedule');
    expect(find.text('Chemistry lecture'), findsOneWidget);
    expect(find.text('Synthetic roster shift'), findsOneWidget);
    final stagedFiles = find.text(
      '2 files are staged for one review and save.',
    );
    await tester.scrollUntilVisible(
      stagedFiles,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(stagedFiles, findsOneWidget);

    await tester.ensureVisible(find.text('Save changes'));
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    final items = await ScheduleRepository(database).getItems();
    expect(items, hasLength(2));
    expect(
      items.map((item) => item.title),
      containsAll(['Chemistry lecture', 'Synthetic roster shift']),
    );
    expect(
      items.map((item) => item.kind),
      containsAll([ScheduleKind.personal, ScheduleKind.work]),
    );
  });

  for (final (category, ambiguous, description) in [
    (
      WorkCategory.shift,
      false,
      'Smart Import routes coworker-only CSV rows to saved shifts without creating events',
    ),
    (
      WorkCategory.shift,
      true,
      'Smart Import leaves employerless coworker CSV across employers untouched',
    ),
    (
      WorkCategory.callOut,
      false,
      'Smart Import links verified coworker CSV to a saved call-out',
    ),
    (
      WorkCategory.callOut,
      true,
      'Smart Import leaves ambiguous call-out coworker CSV untouched',
    ),
  ]) {
    testWidgets(
      description,
      (tester) async {
        final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
        addTearDown(database.close);
        final today = DateTime.now();
        final rosterMonth = today.month.toString().padLeft(2, '0');
        final rosterDay = today.day.toString().padLeft(2, '0');
        final rosterDate = '${today.year}-$rosterMonth-$rosterDay';
        final csv = category == WorkCategory.callOut
            ? 'date,code,employer,coworkers,coworker_codes\n'
                '$rosterDate,A1,Synthetic employer,Synthetic Coworker;Synthetic Bailey;Synthetic Casey,A1;A1;A1'
            : 'date,code,coworkers,coworker_codes\n'
            '$rosterDate,A1,Synthetic Coworker;Synthetic Bailey;Synthetic Casey,A1;A1;A1';
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(fileChannel, (call) async {
              expect(call.method, 'openImport');
              return {
                'name': 'synthetic-coworkers.csv',
                'bytes': Uint8List.fromList(utf8.encode(csv)),
              };
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(fileChannel, null);
        });

        final savedShift = ScheduleItem(
          id: 'synthetic-saved-a1-shift',
          kind: ScheduleKind.work,
          workCategory: category,
          supervisorName: 'Synthetic Supervisor',
          title: 'Owner shift title',
          startDate: CivilDate(today.year, today.month, today.day),
          timeZoneId: 'America/Barbados',
          code: 'A1',
          employerName: 'Synthetic employer',
          intervals: [EventInterval.sameDay(startMinute: 360, endMinute: 540)],
        );
        await ScheduleRepository(database).save(savedShift);
        if (ambiguous) {
          await ScheduleRepository(database).save(
            ScheduleItem(
              id: 'synthetic-second-shift',
              kind: ScheduleKind.work,
              workCategory: WorkCategory.shift,
              title: 'Another shift',
              startDate: savedShift.startDate,
              timeZoneId: savedShift.timeZoneId,
              code: savedShift.code,
              employerName: category == WorkCategory.shift
                  ? 'Other synthetic employer'
                  : savedShift.employerName,
              intervals: [
                EventInterval.sameDay(startMinute: 720, endMinute: 960),
              ],
            ),
          );
        }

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
        await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
        await tester.tap(find.text('Choose a file'));
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pumpAndSettle();

        expect(find.text('Step 4 of 4 · Review changes'), findsOneWidget);
        if (ambiguous) {
          expect(find.text('Save changes'), findsNothing);
          await openImportSection(tester, 'smart-import-group-issues');
          expect(find.textContaining('More than one shift matches A1'), findsOneWidget);
          final saved = await ScheduleRepository(database).getItems();
          expect(saved, hasLength(2));
          expect(saved.every((item) => item.coworkers.isEmpty), isTrue);
          expect(
            await WorkOccurrenceCoworkerRepository(database).getAll(),
            isEmpty,
          );
          return;
        }
        expect(find.text('Employee roster'), findsOneWidget);
        expect(find.text('Coworkers'), findsOneWidget);
        expect(find.text('Coworkers'), findsOneWidget);
        expect(find.text('Review matches before saving'), findsNothing);
        expect(find.textContaining('Found 2 saved sections'), findsNothing);
        await tester.drag(find.byType(ListView), const Offset(0, -1000));
        await tester.pumpAndSettle();
        await tester.drag(find.byType(ListView), const Offset(0, -2000));
        await tester.pumpAndSettle();
        expect(find.text('Review matches before saving'), findsNothing);
        await tester.ensureVisible(find.text('Owner shift title'));
        expect(
          find.text(
            category == WorkCategory.callOut
                ? '3 coworkers in reviewed roster'
                : '3 coworkers to add',
          ),
          findsOneWidget,
        );
        expect(find.text('Synthetic Coworker'), findsNothing);
        await tester.tap(importCoworkerDetails());
        await tester.pumpAndSettle();
        expect(find.text('Synthetic Coworker'), findsOneWidget);
        expect(find.text('Synthetic Bailey'), findsOneWidget);
        expect(find.text('Synthetic Casey'), findsOneWidget);

        await tester.ensureVisible(find.text('Save changes'));
        await tester.tap(find.text('Save changes'));
        await tester.pumpAndSettle();
        final items = await ScheduleRepository(database).getItems();
        expect(items, hasLength(1));
        expect(items.single.id, savedShift.id);
        expect(items.single.workCategory, category);
        expect(items.single.supervisorName, savedShift.supervisorName);
        if (category == WorkCategory.callOut) {
          final dated = await WorkOccurrenceCoworkerRepository(database)
              .getForOccurrence(savedShift.id, savedShift.startDate);
          expect(dated?.coworkers, items.single.coworkers);
        }
        expect(items.single.title, savedShift.title);
        expect(items.single.intervals, savedShift.intervals);
        expect(items.single.coworkers, [
          'Synthetic Coworker',
          'Synthetic Bailey',
          'Synthetic Casey',
        ]);
      },
    );
  }

  testWidgets('coworker-only CSV without individual codes starts unchecked', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final today = DateTime.now();
    final rosterMonth = today.month.toString().padLeft(2, '0');
    final rosterDay = today.day.toString().padLeft(2, '0');
    final rosterDate = '${today.year}-$rosterMonth-$rosterDay';
    final csv = 'date,code,coworkers\n$rosterDate,A1,Synthetic Same-Day Staff';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(fileChannel, (call) async {
          expect(call.method, 'openImport');
          return {
            'name': 'synthetic-unverified-coworkers.csv',
            'bytes': Uint8List.fromList(utf8.encode(csv)),
          };
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, null);
    });

    final savedShift = ScheduleItem(
      id: 'synthetic-saved-a1-unverified-coworkers',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.shift,
      title: 'Synthetic A1 shift',
      startDate: CivilDate(today.year, today.month, today.day),
      timeZoneId: 'America/Barbados',
      code: 'A1',
      employerName: 'Synthetic employer',
      intervals: [EventInterval.sameDay(startMinute: 360, endMinute: 540)],
    );
    await ScheduleRepository(database).save(savedShift);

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
    await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
    await tester.tap(find.text('Choose a file'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();

    await openImportSection(tester, 'smart-import-group-issues');
    await tester.scrollUntilVisible(
      find.textContaining('coworker codes are missing'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.textContaining('coworker codes are missing'), findsOneWidget);
    await openImportSection(tester, 'smart-import-group-coworkers');
    await ensureImportListVisible(tester, find.text(savedShift.title));
    final checkbox = tester.widget<CheckboxListTile>(
      find.widgetWithText(CheckboxListTile, savedShift.title),
    );
    expect(checkbox.value, isFalse);
    expect(
      (await ScheduleRepository(database).getItems()).single.coworkers,
      isEmpty,
    );
  });

  testWidgets(
    'coworker roster applies to every split interval with the same date and code',
    (tester) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      const csv =
          'date,code,coworkers,coworker_codes\n'
          '2026-11-09,AL,Synthetic Coworker,AL';
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, (call) async {
            expect(call.method, 'openImport');
            return {
              'name': 'synthetic-split-coworkers.csv',
              'bytes': Uint8List.fromList(utf8.encode(csv)),
            };
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(fileChannel, null);
      });

      const date = CivilDate(2026, 11, 9);
      final morning = ScheduleItem(
        id: 'synthetic-al-morning',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.shift,
        title: 'Synthetic AL split shift',
        startDate: date,
        timeZoneId: 'America/Barbados',
        code: 'AL',
        employerName: 'Synthetic employer',
        intervals: [EventInterval.sameDay(startMinute: 360, endMinute: 540)],
      );
      final afternoon = ScheduleItem(
        id: 'synthetic-al-afternoon',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.shift,
        title: 'Synthetic AL split shift',
        startDate: date,
        timeZoneId: 'America/Barbados',
        code: 'AL',
        employerName: 'Synthetic employer',
        intervals: [EventInterval.sameDay(startMinute: 780, endMinute: 960)],
      );
      final repository = ScheduleRepository(database);
      await repository.save(morning);
      await repository.save(afternoon);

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
      await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
      await tester.tap(find.text('Choose a file'));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();

      expect(find.text('Coworkers'), findsOneWidget);
      await tester.drag(find.byType(ListView), const Offset(0, -1000));
      await tester.pumpAndSettle();
      for (final item in [morning, afternoon]) {
        expect(
          find.descendant(
            of: find.byKey(ValueKey('import-coworkers-${item.id}')),
            matching: find.text('1 coworker to add'),
          ),
          findsOneWidget,
        );
      }
      await tester.drag(find.byType(ListView), const Offset(0, -5000));
      await tester.pumpAndSettle();
      expect(find.textContaining('Found 2 saved sections'), findsNothing);
      await tester.ensureVisible(find.text('Save changes'));
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();

      final items = await repository.getItems();
      expect(items, hasLength(2));
      expect(items.map((item) => item.id).toSet(), {morning.id, afternoon.id});
      expect(items.map((item) => item.coworkers.single).toSet(), {
        'Synthetic Coworker',
      });
    },
  );

  testWidgets('keeps staged CSV rows while reviewing a roster table', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    const csv =
        'date,title,category,start,end,time_zone,employer,code,coworkers\n'
        '2026-11-24,Synthetic CSV shift,shift,09:00,17:00,America/Barbados,Synthetic employer,A1,Synthetic Lee';
    final dates = [
      for (var offset = 1; offset <= 3; offset++)
        DateTime.now().add(Duration(days: offset)),
    ];
    final columnLefts = [.16, .41, .66];
    final tokens = [
      for (var index = 0; index < dates.length; index++)
        {
          'text':
              '${dates[index].year}-${dates[index].month.toString().padLeft(2, '0')}-${dates[index].day.toString().padLeft(2, '0')}',
          'left': columnLefts[index],
          'top': .10,
          'right': columnLefts[index] + .08,
          'bottom': .12,
          'page': 0,
        },
      {
        'text': 'Synthetic staff row',
        'left': .02,
        'top': .20,
        'right': .12,
        'bottom': .22,
        'page': 0,
        'confidence': .99,
      },
      for (final entry in [('A1', .18), ('A1', .43), ('OFF', .68)])
        {
          'text': entry.$1,
          'left': entry.$2,
          'top': .20,
          'right': entry.$2 + .04,
          'bottom': .22,
          'page': 0,
        },
    ];
    expect(
      const RosterGridImportParser().detect([
        for (final token in tokens)
          OcrTextToken(
            text: token['text']! as String,
            left: token['left']! as double,
            top: token['top']! as double,
            right: token['right']! as double,
            bottom: token['bottom']! as double,
            page: token['page']! as int,
          ),
      ]).candidates,
      isNotEmpty,
    );
    var selectedFile = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(fileChannel, (call) async {
          if (call.method == 'openImport' && selectedFile++ == 0) {
            return {
              'name': 'synthetic-first.csv',
              'bytes': Uint8List.fromList(utf8.encode(csv)),
            };
          }
          expect(call.method, 'openImport');

          return {
            'name': 'synthetic-second.pdf',
            'text': 'Synthetic scanned roster',
            'tokens': jsonEncode(tokens),
          };
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, null);
    });
    await WorkCodeLegendRepository(database).save(
      const WorkCodeLegend(
        id: 'a1',
        code: 'A1',
        timeWindows: [WorkCodeTimeWindow(startMinute: 360, endMinute: 540)],
      ),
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
    await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
    await tester.tap(find.text('Choose a file'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.drag(find.byType(ListView), const Offset(0, -800));
    await tester.pumpAndSettle();
    expect(find.text('Synthetic CSV shift'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Synthetic CSV shift'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await jumpToSmartImportListStart(tester);
    final addFile = find.byKey(const ValueKey('smart-import-add-file'));
    expect(addFile, findsOneWidget);
    await ensureImportListVisible(tester, addFile);
    await tester.tap(addFile);
    await tester.pumpAndSettle();
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('confirm-roster-dates')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-roster-dates')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('roster-staff-search')),
    );
    await tester.pumpAndSettle();
    await selectRosterStaffRow(tester, 'Synthetic staff row');
    await showBuildRosterReview(tester);
    await openImportSection(tester, 'smart-import-group-schedule');
    await tester.scrollUntilVisible(
      find.text('Synthetic CSV shift'),
      240,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Synthetic CSV shift'), findsOneWidget);
    expect(find.textContaining('A1'), findsWidgets);
    expect(find.text('4 items'), findsOneWidget);

    await tester.ensureVisible(find.text('Save changes'));
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    final items = await ScheduleRepository(database).getItems();
    expect(items, hasLength(4));
    expect(items.map((item) => item.importProvenance!.sourceName).toSet(), {
      'synthetic-first.csv',
      'synthetic-second.pdf',
    });
  });

  testWidgets('exam timetable OCR requires review before saving', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final existingShift = ScheduleItem(
      id: 'synthetic-shift-similar-to-exam-ocr',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.shift,
      title: 'Ramp shift with overlapping details',
      startDate: const CivilDate(2026, 12, 4),
      intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 660)],
      timeZoneId: 'America/Barbados',
      code: 'BIOL1100',
    );
    await ScheduleRepository(database).save(existingShift);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(fileChannel, (call) async {
          expect(call.method, 'openImport');
          return {'name': 'synthetic-exams.pdf', 'text': examOcrText};
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, null);
    });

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
    await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
    await tester.tap(find.text('Choose a file'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, -800));
    await tester.pumpAndSettle();

    expect(find.text('Introductory Biology'), findsOneWidget);
    expect(find.textContaining(' · Examination'), findsOneWidget);
    expect(find.text('Course code: BIOL1100'), findsOneWidget);
    final beforeImport = await ScheduleRepository(database).getItems();
    expect(beforeImport, hasLength(1));
    expect(beforeImport.single.id, existingShift.id);
    await tester.ensureVisible(find.text('Save changes'));
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();

    final imported = await ScheduleRepository(database).getItems();
    expect(imported, hasLength(2));
    expect(imported.first.id, existingShift.id);
    expect(imported.last.kind, ScheduleKind.deadline);
    expect(imported.last.deadlineType, DeadlineType.examination);
    expect(imported.last.code, 'BIOL1100');
    expect(imported.last.importProvenance!.sourceName, 'synthetic-exams.pdf');
  });

  testWidgets(
    'named roster with supervisor text does not fall through to generic OCR rows',
    (tester) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      final recognizedText = [
        'Roster period December 2026',
        'Permanent Supervisors',
        'Synthetic Supervisor One',
        'Synthetic Supervisor Two',
        'Employees',
        'Name Shift Code',
        ...List.generate(1005, (index) => 'Unaligned roster text $index'),
      ].join('\n');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, (call) async {
            expect(call.method, 'openImport');
            return {
              'name': 'synthetic-unclear-roster.pdf',
              'text': recognizedText,
            };
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(fileChannel, null);
      });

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
      await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
      await tester.tap(find.text('Choose a file'));
      // A real worker isolate delivers its result outside the fake test clock.
      for (var i = 0; i < 100; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        if (find.text("We couldn't read the roster dates.").evaluate().isNotEmpty) {
          break;
        }
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      }
      await tester.pumpAndSettle();
      await tester.drag(
        find.byKey(const ValueKey('smart-import-list')),
        const Offset(0, -800),
      );
      await tester.pumpAndSettle();

      expect(find.text("We couldn't read the roster dates."), findsOneWidget);
      expect(find.textContaining('line need manual review'), findsNothing);
      expect(find.text('Synthetic Supervisor One'), findsOneWidget);
      final recognizedTextSection = find.byKey(
        const ValueKey('smart-import-recognized-text'),
      );
      expect(recognizedTextSection, findsOneWidget);
      expect(find.text(recognizedText), findsNothing);
      await tester.ensureVisible(recognizedTextSection);
      await tester.tap(find.text('View scanned text'));
      await tester.pumpAndSettle();

      expect(find.text(recognizedText), findsOneWidget);
      expect(await ScheduleRepository(database).getItems(), isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('competing roster codes need a single explicit choice', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final tokens = [
      for (final entry in [
        ('Mar 1, 2032', .25, .1),
        ('Mar 2, 2032', .45, .1),
        ('Mar 3, 2032', .65, .1),
        ('Example Worker', .02, .2),
        ('G5', .25, .2),
        ('C5', .25, .2),
        ('OFF', .45, .2),
        ('OFF', .65, .2),
      ])
        {
          'text': entry.$1,
          'left': entry.$2,
          'top': entry.$3,
          'right': entry.$2 + .08,
          'bottom': entry.$3 + .02,
          'page': 0,
        },
    ];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(fileChannel, (call) async {
      expect(call.method, 'openImport');
      return {
        'name': 'example-roster.pdf',
        'text':
            'Mar 1, 2032 Mar 2, 2032 Mar 3, 2032\nExample Worker G5 C5 OFF OFF',
        'tokens': jsonEncode(tokens),
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(fileChannel, null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          scheduleDatabaseProvider.overrideWithValue(database),
          deviceTimeZoneIdProvider.overrideWith((ref) async => 'UTC'),
        ],
        child: const MaterialApp(home: ScheduleImportPage()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose a file'));
    await tester.pumpAndSettle();
    await selectRosterStaffRow(tester, 'Example Worker');
    await tester.tap(find.byKey(const ValueKey('correct-roster-staff-name-0')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('save-roster-staff-name-correction')),
    );
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isFalse);
    await showBuildRosterReview(tester);
    await openImportSection(tester, 'smart-import-group-issues');
    final check = find.byKey(const ValueKey('correct-roster-cell-0'));
    await ensureImportListVisible(tester, check);
    await tester.tap(check);
    await tester.pumpAndSettle();
    final next = find.byKey(const ValueKey('confirm-roster-cell-correction'));
    final choice = find.byKey(const ValueKey('roster-reading-G5'));
    expect(choice, findsOneWidget);
    expect(tester.widget<FilledButton>(next).onPressed, isNull);
    await tester.tap(choice);
    await tester.pumpAndSettle();
    final field = find.byKey(const ValueKey('roster-cell-correction-code'));
    expect(tester.widget<TextFormField>(field).controller!.text, 'G5');
    expect(tester.widget<FilledButton>(next).onPressed, isNotNull);
    expect(await ScheduleRepository(database).getItems(), isEmpty);
  });

  testWidgets('positioned partial roster OCR enters guided row review', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    await WorkCodeLegendRepository(database).save(
      const WorkCodeLegend(
        id: 'synthetic-manual-a1',
        employer: 'Synthetic employer',
        code: 'A1',
        assignmentDetails: 'Synthetic ramp shift',
        timeWindows: [WorkCodeTimeWindow(startMinute: 480, endMinute: 960)],
      ),
    );
    final tokens = [
      for (final entry in [
        ('November 2026', .18, .04, .32, .06),
        ('Nov 23, 2026', .18, .10, .29, .12),
        ('Nov 24, 2026', .42, .10, .53, .12),
        ('Synthetic Worker', .02, .20, .13, .22),
        ('A1', .20, .20, .23, .22),
        ('OFF', .44, .20, .48, .22),
      ])
        {
          'text': entry.$1,
          'left': entry.$2,
          'top': entry.$3,
          'right': entry.$4,
          'bottom': entry.$5,
          'page': 0,
          if (entry.$1 == 'Synthetic Worker') 'confidence': .42,
        },
    ];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(fileChannel, (call) async {
          if (call.method == 'extractSelectedOcr') {
            throw PlatformException(
              code: 'visual_verification_timeout',
              message: 'Visual verification timed out.',
            );
          }
          expect(call.method, 'openImport');
          return {
            'name': 'november-work-schedule.pdf',
            'text': 'November 2026\nNov 23, 2026 Nov 24, 2026\nSynthetic Worker A1 OFF',
            'tokens': jsonEncode(tokens),
            'requiresOcr': true,
          };
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, null);
    });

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
    await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
    await tester.tap(find.text('Choose a file'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Document privacy'), findsOneWidget);
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('We couldn’t confirm all date headings.'),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('confirm-roster-dates')), findsOneWidget);
    expect(await ScheduleRepository(database).getItems(), isEmpty);

    await tester.tap(find.byKey(const ValueKey('confirm-roster-dates')));
    await tester.pumpAndSettle();
    expect(find.text('Synthetic Worker'), findsOneWidget);
    expect(await ScheduleRepository(database).getItems(), isEmpty);
    await tester.tap(find.byKey(const ValueKey('roster-staff-option-0')));
    await tester.pumpAndSettle();

    final continueButton = find.ancestor(
      of: find.text('Continue'),
      matching: find.byType(FilledButton),
    );
    expect(tester.widget<FilledButton>(continueButton).onPressed, isNull);

    await tester.tap(find.byKey(const ValueKey('correct-roster-staff-name-0')));
    await tester.pumpAndSettle();
    expect(find.text('Correct roster name'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('save-roster-staff-name-correction')),
    );
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(continueButton).onPressed, isNotNull);

    await tester.tap(find.widgetWithText(FilledButton, 'Continue'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Review changes'), findsOneWidget);
    await openImportSection(tester, 'smart-import-group-issues');
    await ensureImportListVisible(
      tester,
      find.textContaining('visual cross-check timed out'),
    );
    expect(find.textContaining('visual cross-check timed out'), findsOneWidget);
    expect(
      find.textContaining('every drafted shift starts unchecked'),
      findsOneWidget,
    );
    expect(find.text('Save changes'), findsNothing);
    expect(await ScheduleRepository(database).getItems(), isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('date-range title endpoints cannot become roster date columns', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final tokens = [
      for (final entry in [
        ('DEPARTMENT', .01, .03, .13, .045),
        ('RAMP', .14, .03, .20, .045),
        ('ROSTER', .21, .03, .28, .045),
        ('DECEMBER', .29, .03, .40, .045),
        ('1ST', .41, .03, .45, .045),
        ('TILL', .46, .03, .51, .045),
        ('15TH', .52, .03, .57, .045),
        ('2026', .58, .03, .64, .045),
        ('Synthetic Worker', .02, .20, .14, .22),
        ('A1', .42, .20, .45, .22),
        ('Another Worker', .02, .28, .14, .30),
        ('OFF', .52, .28, .56, .30),
      ])
        {
          'text': entry.$1,
          'left': entry.$2,
          'top': entry.$3,
          'right': entry.$4,
          'bottom': entry.$5,
          'page': 0,
        },
    ];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(fileChannel, (call) async {
          expect(call.method, 'openImport');
          return {
            'name': 'synthetic-december-1st-till-15th-roster.pdf',
            'text': 'Department Ramp Roster December 1st till 15th 2026\nSynthetic Worker A1',
            'tokens': jsonEncode(tokens),
          };
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, null);
    });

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
    await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
    await tester.tap(find.text('Choose a file'));
    await tester.pumpAndSettle();
    await tester.drag(
      find.byKey(const ValueKey('smart-import-list')),
      const Offset(0, -800),
    );
    await tester.pumpAndSettle();

    expect(find.text("We couldn't read the roster dates."), findsOneWidget);
    expect(find.text('Choose another file'), findsOneWidget);
    expect(find.text('Items that need attention'), findsNothing);
    expect(find.text('Review before applying changes'), findsNothing);
    expect(find.text('Save changes'), findsNothing);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(fileChannel, (call) async => null);
    await tester.tap(find.text('Choose another file'));
    await tester.pumpAndSettle();
    expect(find.text("We couldn't read the roster dates."), findsOneWidget);
    expect(find.textContaining('2 date columns detected'), findsNothing);
    expect(await ScheduleRepository(database).getItems(), isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'employee schedule with a separate supervisor section stays an employee roster',
    (tester) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      final tokens = [
        for (final entry in [
          ('Nov 23, 2026', .18, .08, .26, .10, 0),
          ('Nov 24, 2026', .42, .08, .50, .10, 0),
          ('Nov 25, 2026', .66, .08, .74, .10, 0),
          ('Alex Example', .01, .20, .09, .22, 0),
          ('A1', .20, .20, .24, .22, 0),
          ('PM', .44, .20, .48, .22, 0),
          ('OFF', .68, .20, .72, .22, 0),
          ('Permanent Supervisors', .05, .10, .30, .12, 1),
          ('Jordan Lee', .05, .16, .30, .18, 1),
          ('Acting Supervisors', .05, .25, .30, .27, 1),
          ('Taylor Reed', .05, .31, .30, .33, 1),
        ])
          {
            'text': entry.$1,
            'left': entry.$2,
            'top': entry.$3,
            'right': entry.$4,
            'bottom': entry.$5,
            'page': entry.$6,
            'confidence': .99,
          },
      ];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, (call) async {
            expect(call.method, 'openImport');
            return {
              'name': 'synthetic-employee-roster.pdf',
              'text': '''
November 23-25, 2026
Employee schedule
Alex Example A1 PM OFF
Permanent Supervisors:
Jordan Lee
Acting Supervisors:
Taylor Reed
''',
              'tokens': jsonEncode(tokens),
            };
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(fileChannel, null);
      });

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
      await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
      await tester.tap(find.text('Choose a file'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Step 2 of 4'),
        findsOneWidget,
        reason: tester
            .widgetList<Text>(find.byType(Text))
            .map((widget) => widget.data)
            .join(' | '),
      );
      expect(
        find.textContaining('Employee roster detected'),
        findsOneWidget,
        reason: tester
            .widgetList<Text>(find.byType(Text))
            .map((widget) => widget.data)
            .join(' | '),
      );
      expect(find.textContaining('Supervisor roster detected'), findsNothing);
      final stepTwoContinue = find.widgetWithText(FilledButton, 'Continue');
      if (stepTwoContinue.evaluate().isNotEmpty) {
        await tester.ensureVisible(stepTwoContinue);
        await tester.tap(stepTwoContinue);
        await tester.pumpAndSettle();
        expect(find.text('Alex Example'), findsOneWidget);
        await tester.tap(find.text('Alex Example'));
        await tester.pumpAndSettle();
        final stepThreeContinue = find.widgetWithText(FilledButton, 'Continue');
        await tester.ensureVisible(stepThreeContinue);
        await tester.tap(stepThreeContinue);
        await tester.pumpAndSettle();
        await openImportSection(tester, 'smart-import-group-supervisors');
        await ensureImportListVisible(tester, find.text('Jordan Lee'));
        expect(find.text('Jordan Lee'), findsOneWidget);
        expect(find.text('Taylor Reed'), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    },
  );

  for (final (excludeAfterCorrection, manualCode, conflict) in [
    (false, false, false),
    (false, true, false),
    (true, false, false),
    (true, true, false),
    (false, false, true),
  ]) {
    testWidgets(
      conflict
          ? 'coloured cells with competing codes need a choice before colour confirmation'
          : manualCode && !excludeAfterCorrection
          ? 'confirming a corrected coloured cell saves its new directory code'
          : manualCode
          ? 'excluding a corrected coloured cell drops its temporary code definition'
          : excludeAfterCorrection
          ? 'excluding a corrected coloured cell removes its shift proposal'
          : 'confirming a corrected coloured cell keeps one shift proposal',
      (tester) async {
        final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
        addTearDown(database.close);
        if (!manualCode) {
          await WorkCodeLegendRepository(database).save(
            const WorkCodeLegend(
              id: 'synthetic-colour-a1',
              code: 'A1',
              timeWindows: [
                WorkCodeTimeWindow(startMinute: 540, endMinute: 1020),
              ],
            ),
          );
        }
        final tokens = [
          for (final entry in [
            ('December 2026', .18, .04, .32, .06),
            ('Dec 1, 2026', .18, .10, .29, .12),
            ('Dec 2, 2026', .42, .10, .53, .12),
            ('Synthetic Worker', .02, .20, .13, .22),
            ('A1', .20, .20, .23, .22),
            if (conflict) ('B1', .20, .20, .23, .22),
            ('OFF', .44, .20, .48, .22),
          ])
            {
              'text': entry.$1,
              'left': entry.$2,
              'top': entry.$3,
              'right': entry.$4,
              'bottom': entry.$5,
              'page': 0,
              if (entry.$1 == 'Synthetic Worker') 'confidence': .99,
              if (entry.$1 == 'A1')
                'visualRegions': [
                  {
                    'id': 'unmapped-a1-fill',
                    'page': 0,
                    'left': .19,
                    'top': .195,
                    'right': .24,
                    'bottom': .225,
                    'argb': 0xFF00AA44,
                    'confidence': .98,
                    'source': 'synthetic-rendered-fill',
                  },
                ],
            },
        ];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              fileChannel,
              (call) async => {
                'name': 'synthetic-colour-review.pdf',
                'text': 'December 2026 Dec 1 Dec 2 Synthetic Worker A1 OFF',
                'tokens': jsonEncode(tokens),
              },
            );
        addTearDown(
          () => TestDefaultBinaryMessengerBinding
              .instance
              .defaultBinaryMessenger
              .setMockMethodCallHandler(fileChannel, null),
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
        await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
        await tester.tap(find.text('Choose a file'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('confirm-roster-dates')));
        await tester.pumpAndSettle();
        await selectRosterStaffRow(tester, 'Synthetic Worker');
        await showBuildRosterReview(tester);
        await openImportSection(tester, 'smart-import-group-issues');

        final correction = find.byKey(const ValueKey('correct-roster-cell-0'));
        expect(
          find.byKey(const ValueKey('smart-import-list')),
          findsOneWidget,
          reason: tester
              .widgetList<Text>(find.byType(Text))
              .map((e) => e.data)
              .join(' | '),
        );
        await ensureImportListVisible(tester, correction);
        expect(find.text('Page 1 · Colour detected'), findsOneWidget);
        expect(
          find.bySemanticsLabel('Detected cell colour #00AA44'),
          findsOneWidget,
        );
        if (conflict) {
          expect(
            find.byKey(const ValueKey('confirm-roster-cell-visual-0')),
            findsNothing,
          );
        }
        await tester.tap(correction);
        await tester.pumpAndSettle();
        if (conflict) {
          expect(find.text('Possible readings'), findsOneWidget);
        }
        await tester.enterText(
          find.byKey(const ValueKey('roster-cell-correction-code')),
          'A1',
        );
        await tester.pump();
        await tester.tap(
          find.byKey(const ValueKey('confirm-roster-cell-correction')),
        );
        await tester.pumpAndSettle();
        if (manualCode) {
          expect(find.textContaining('Shift times for'), findsOneWidget);
          await tester.tap(find.widgetWithText(OutlinedButton, 'Starts'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('OK'));
          await tester.pumpAndSettle();
          await tester.tap(find.widgetWithText(OutlinedButton, 'Ends'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('OK'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Use in import'));
          await tester.pumpAndSettle();
        }
        if (excludeAfterCorrection) {
          final exclude = find.byKey(const ValueKey('exclude-roster-cell-0'));
          await ensureImportListVisible(tester, exclude);
          await tester.tap(exclude);
          await tester.pumpAndSettle();
        } else {
          final confirmVisual = find.byKey(
            const ValueKey('confirm-roster-cell-visual-0'),
          );
          await ensureImportListVisible(tester, confirmVisual);
          await tester.tap(confirmVisual);
          await tester.pumpAndSettle();
          final dialog = find.byType(AlertDialog);
          expect(
            find.descendant(
              of: dialog,
              matching: find.text('Page 1 · Colour detected'),
            ),
            findsOneWidget,
          );
          await tester.tap(
            find.byKey(const ValueKey('confirm-roster-cell-visual-meaning')),
          );
          await tester.pumpAndSettle();
        }
        final list = find.byKey(const ValueKey('smart-import-list'));
        tester
            .state<ScrollableState>(
              find
                  .descendant(of: list, matching: find.byType(Scrollable))
                  .first,
            )
            .position
            .jumpTo(0);
        await tester.pumpAndSettle();
        final scheduleGroup = find.byKey(
          const ValueKey('smart-import-group-schedule'),
        );
        expect(scheduleGroup, findsOneWidget);
        expect(
          find.descendant(
            of: scheduleGroup,
            matching: find.text(excludeAfterCorrection ? '1 item' : '2 items'),
          ),
          findsOneWidget,
        );
        final save = find.byKey(const ValueKey('smart-import-save-changes'));
        expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
        await tester.tap(save);
        await tester.pumpAndSettle();
        final imported = await ScheduleRepository(database).getItems();
        expect(
          imported.where((item) => item.code == 'A1'),
          hasLength(excludeAfterCorrection ? 0 : 1),
        );
        if (manualCode) {
          final definitions = (await WorkCodeLegendRepository(
            database,
          ).getItems()).where((item) => item.code == 'A1');
          if (excludeAfterCorrection) {
            expect(definitions, isEmpty);
          } else {
            expect(definitions, hasLength(1));
            expect(definitions.single.timeWindows, hasLength(1));
          }
        }
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'Smart Import requires confirmation when roster date columns are missing',
    (tester) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      await WorkCodeLegendRepository(database).save(
        const WorkCodeLegend(
          id: 'synthetic-partial-a1',
          employer: 'Synthetic employer',
          code: 'A1',
          assignmentDetails: 'Synthetic shift',
          timeWindows: [WorkCodeTimeWindow(startMinute: 480, endMinute: 960)],
        ),
      );
      final tokens = [
        for (final entry in [
          ('December 2026', .18, .04, .32, .06),
          ('Dec 1, 2026', .18, .10, .29, .12),
          ('Dec 15, 2026', .42, .10, .53, .12),
          ('Synthetic Worker', .02, .20, .13, .22),
          ('A1', .20, .20, .23, .22),
          ('OFF', .44, .20, .48, .22),
        ])
          {
            'text': entry.$1,
            'left': entry.$2,
            'top': entry.$3,
            'right': entry.$4,
            'bottom': entry.$5,
            'page': 0,
            if (entry.$1 == 'Synthetic Worker') 'confidence': .99,
          },
      ];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, (call) async {
            expect(call.method, 'openImport');
            return {
              'name': 'synthetic-partial-roster.pdf',
              'text': 'December 2026\nDec 1, 2026 Dec 15, 2026\nSynthetic Worker A1 OFF',
              'tokens': jsonEncode(tokens),
            };
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(fileChannel, null),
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
      await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
      await tester.tap(find.text('Choose a file'));
      await tester.pumpAndSettle();

      final acknowledge = find.byKey(
        const ValueKey('confirm-partial-roster-dates'),
      );
      await tester.scrollUntilVisible(
        acknowledge,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('13 roster dates need review.'), findsOneWidget);
      expect(
        find.text('I’ll correct or exclude them before saving'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Each missing date will need a correction'),
        findsNothing,
      );
      expect(acknowledge, findsOneWidget);
      final dateReviewButton = find.byKey(
        const ValueKey('open-roster-date-review'),
      );
      await jumpToSmartImportDateListStart(tester);
      await tester.scrollUntilVisible(
        dateReviewButton,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(dateReviewButton);
      await tester.pumpAndSettle();
      final missingSecondDate = find.byKey(
        const ValueKey('roster-missing-date-1'),
      );
      await tester.scrollUntilVisible(
        missingSecondDate,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(missingSecondDate, findsOneWidget);
      final continueButton = tester.widget<FilledButton>(
        find.byKey(const ValueKey('confirm-roster-dates')),
      );
      expect(continueButton.onPressed, isNull);
      expect(await ScheduleRepository(database).getItems(), isEmpty);

      await tester.ensureVisible(acknowledge);
      await tester.tap(acknowledge);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('confirm-roster-dates')),
            )
            .onPressed,
        isNotNull,
      );
      expect(await ScheduleRepository(database).getItems(), isEmpty);
      await tester.tap(find.byKey(const ValueKey('confirm-roster-dates')));
      await tester.pumpAndSettle();
      await selectRosterStaffRow(tester, 'Synthetic Worker');
      await showBuildRosterReview(tester);
      expect(find.text('13 roster dates need review.'), findsOneWidget);
      await openImportSection(tester, 'smart-import-group-issues');
      final correctMissingDate = find.byKey(
        const ValueKey('correct-roster-cell-0'),
      );
      await ensureImportListVisible(tester, correctMissingDate);
      await tester.tap(correctMissingDate);
      await tester.pumpAndSettle();
      final correctedCode = find.byKey(
        const ValueKey('roster-cell-correction-code'),
      );
      await tester.enterText(correctedCode, 'A1');
      await tester.pump();
      await tester.tap(
        find.byKey(const ValueKey('confirm-roster-cell-correction')),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Corrected to A1'), findsOneWidget);
      // A different missing date has no saved or detected definition. The
      // times entered here must be retained as a selected definition when the
      // import is explicitly saved, not only used to stage the shift cell.
      final newCodeCell = find.byKey(const ValueKey('correct-roster-cell-1'));
      await ensureImportListVisible(tester, newCodeCell);
      await tester.tap(newCodeCell);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('roster-cell-correction-code')),
        'Z9',
      );
      await tester.pump();
      await tester.tap(
        find.byKey(const ValueKey('confirm-roster-cell-correction')),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Shift times for'), findsOneWidget);
      await tester.tap(find.widgetWithText(OutlinedButton, 'Starts'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(OutlinedButton, 'Ends'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Use in import'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Corrected to Z9'), findsOneWidget);
      await excludeAllUnresolvedRosterCells(tester);
      final save = find.byKey(const ValueKey('smart-import-save-changes'));
      await ensureImportListVisible(tester, save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      final imported = await ScheduleRepository(database).getItems();
      expect(imported, hasLength(4));
      expect(imported.where((item) => item.code == 'A1'), hasLength(2));
      expect(imported.where((item) => item.code == 'Z9'), hasLength(1));
      final savedCodes = await WorkCodeLegendRepository(database).getItems();
      expect(savedCodes.where((legend) => legend.code == 'Z9'), hasLength(1));
      expect(
        imported.singleWhere((item) => item.code == 'OFF').workCategory,
        WorkCategory.dayOff,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Save changes is hidden when every proposed event is unchecked', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(fileChannel, (call) async {
          expect(call.method, 'openImport');
          return {
            'name': 'synthetic-classes.ics',
            'bytes': Uint8List.fromList(utf8.encode(source)),
          };
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, null),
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
    await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
    await tester.tap(find.text('Choose a file'));
    await tester.pumpAndSettle();
    expect(find.text('Save changes'), findsOneWidget);

    final selection = find.byType(CheckboxListTile).first;
    await ensureImportListVisible(tester, selection);
    expect(tester.widget<CheckboxListTile>(selection).value, isTrue);
    await tester.tap(selection);
    await tester.pumpAndSettle();

    expect(find.text('Save changes'), findsNothing);
    await jumpToSmartImportListStart(tester);
    expect(find.text('No changes selected'), findsOneWidget);
    expect(
      find.text('Select the events you want to save below.'),
      findsOneWidget,
    );
    expect(await ScheduleRepository(database).getItems(), isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Smart Import warns when a printed weekday disagrees with its date',
    (tester) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      final tokens = [
        {
          'text': 'November 2026',
          'left': .18,
          'top': .04,
          'right': .32,
          'bottom': .06,
          'page': 0,
        },
        for (final entry in [('Sun 23', .18), ('Tue 24', .40), ('Wed 25', .62)])
          {
            'text': entry.$1,
            'left': entry.$2,
            'top': .10,
            'right': entry.$2 + .09,
            'bottom': .12,
            'page': 0,
          },
        {
          'text': 'Synthetic Staff',
          'left': .02,
          'top': .20,
          'right': .12,
          'bottom': .22,
          'page': 0,
        },
        for (final entry in [('A1', .20), ('OFF', .42), ('VC', .64)])
          {
            'text': entry.$1,
            'left': entry.$2,
            'top': .20,
            'right': entry.$2 + .04,
            'bottom': .22,
            'page': 0,
          },
      ];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, (call) async {
            expect(call.method, 'openImport');
            return {
              'name': 'synthetic-weekday-mismatch.pdf',
              'text': 'Synthetic roster date headers',
              'tokens': jsonEncode(tokens),
            };
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(fileChannel, null);
      });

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
      await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
      await tester.tap(find.text('Choose a file'));
      await tester.pumpAndSettle();

      final weekdayWarning = find.textContaining('Printed weekdays disagree');
      await tester.scrollUntilVisible(
        weekdayWarning,
        180,
        scrollable: find
            .descendant(
              of: find.byKey(const ValueKey('smart-import-date-list')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(weekdayWarning, findsOneWidget);
      expect(find.textContaining('columns 1'), findsOneWidget);
      expect(await ScheduleRepository(database).getItems(), isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('duplicate exact exam OCR matches remain ambiguous', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    for (final suffix in ['one', 'two']) {
      await ScheduleRepository(database).save(
        ScheduleItem(
          id: 'synthetic-existing-exam-$suffix',
          kind: ScheduleKind.deadline,
          deadlineType: DeadlineType.examination,
          title: 'Introductory Biology',
          code: 'BIOL1100',
          startDate: const CivilDate(2026, 12, 4),
          intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 660)],
          timeZoneId: 'America/Barbados',
          importProvenance: ScheduleImportProvenance(
            format: 'exam-timetable-ocr',
            uid: 'synthetic-existing-exam-$suffix',
            sourceName: 'synthetic-previous-exams.pdf',
            sourceText: examOcrText,
            importedAt: DateTime.utc(2026, 11, 20),
          ),
        ),
      );
    }
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(fileChannel, (call) async {
          expect(call.method, 'openImport');
          return {'name': 'synthetic-current-exams.pdf', 'text': examOcrText};
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, null);
    });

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
    await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
    await tester.tap(find.text('Choose a file'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, -800));
    await tester.pumpAndSettle();

    await openImportSection(tester, 'smart-import-group-issues');
    expect(
      find.text('Ambiguous saved matches need a decision.'),
      findsOneWidget,
    );
    final row = tester.widget<CheckboxListTile>(
      find.byType(CheckboxListTile).first,
    );
    expect(row.value, isFalse);
    expect(row.onChanged, isNull);
    await jumpToSmartImportListStart(tester);
    expect(find.text('Nothing is ready to save'), findsOneWidget);
    expect(
      find.textContaining('More than one saved event matches.'),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('smart-import-save-changes')),
      findsNothing,
    );
    expect(await ScheduleRepository(database).getItems(), hasLength(2));
  });

  testWidgets('general OCR does not match a saved shift by roster identity', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final existingShift = ScheduleItem(
      id: 'synthetic-shift-similar-to-general-ocr',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.shift,
      title: 'BIOL1100 Different title',
      startDate: const CivilDate(2026, 12, 4),
      intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 660)],
      timeZoneId: 'America/Barbados',
      code: 'BIOL1100',
    );
    await ScheduleRepository(database).save(existingShift);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(fileChannel, (call) async {
          expect(call.method, 'openImport');

          return {
            'name': 'synthetic-general-ocr.pdf',
            'text': '2026-12-04 09:00 11:00 BIOL1100 Different title',
          };
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, null);
    });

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
    await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
    await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
    await tester.tap(find.text('Choose a file'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, -800));
    await tester.pumpAndSettle();

    expect(find.text('BIOL1100 Different title'), findsOneWidget);
    expect(
      find.textContaining('Already saved with no schedule changes'),
      findsNothing,
    );
    expect(find.text('Save changes'), findsOneWidget);
    expect(await ScheduleRepository(database).getItems(), hasLength(1));
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();

    final imported = await ScheduleRepository(database).getItems();
    expect(imported, hasLength(2));
    expect(imported.first.id, existingShift.id);
    expect(imported.last.kind, ScheduleKind.personal);
    expect(imported.last.title, 'BIOL1100 Different title');
  });

  testWidgets('canceling OCR privacy notice skips extraction after selection', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    var ocrCalls = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(fileChannel, (call) async {
          if (call.method == 'extractSelectedOcr') ocrCalls++;
          if (call.method == 'openImport') {
            return {'name': 'synthetic.pdf', 'requiresOcr': true};
          }
          return null;
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, null);
    });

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
    await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
    await tester.tap(find.text('Choose a file'));
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('Document privacy'), findsOneWidget);
    expect(
      find.textContaining('StudyShift reads this file on device'),
      findsOneWidget,
    );
    expect(
      find.textContaining('Text recognition works offline'),
      findsOneWidget,
    );
    expect(
      find.textContaining('Your document and recognized text are not sent'),
      findsOneWidget,
    );
    expect(find.text('Continue once'), findsNothing);
    await tester.tap(find.text('Not now'));
    await tester.pump(const Duration(milliseconds: 400));

    expect(ocrCalls, 0);
    expect(find.text('Document privacy'), findsNothing);
  });

  testWidgets(
    'yearless grid offers only a checked file date before row selection',
    (tester) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      Map<String, Object> cell(String text, double x, double y) => {
        'text': text,
        'left': x,
        'right': x + .075,
        'top': y,
        'bottom': y + .016,
        'page': 0,
        'confidence': .99,
      };
      final tokens = [
        cell('JUN', .15, .04),
        cell('NAME', .02, .10),
        for (var i = 0; i < 5; i++) ...[
          cell('${i + 2}', .20 + i * .105, .10),
          cell(['Mon', 'Tue', 'Wed', 'Thu', 'Fri'][i], .20 + i * .105, .135),
        ],
        for (var r = 0; r < 3; r++) ...[
          cell(
            ['Worker One', 'Worker Two', 'Worker Three'][r],
            .02,
            .18 + r * .04,
          ),
          for (var i = 0; i < 5; i++)
            cell(i == 1 ? 'OFF' : 'QX', .20 + i * .105, .18 + r * .04),
        ],
      ];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        fileChannel,
        (call) async => {
          'name': 'June 2nd till 6th 2031.pdf',
          'text': 'Workshop Jun',
          'tokens': jsonEncode(tokens),
        },
      );
      addTearDown(() => messenger.setMockMethodCallHandler(fileChannel, null));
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
      await tester.tap(find.text('Choose a file'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Year suggested from the file name'),
        findsOneWidget,
      );
      expect(find.textContaining('2031'), findsWidgets);
      expect(find.textContaining('5/5 dates'), findsOneWidget);
      expect(find.text('Find your row'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('confirm-roster-dates')));
      await tester.pumpAndSettle();
      expect(find.text('Choose your name'), findsOneWidget);
      expect(await ScheduleRepository(database).getItems(), isEmpty);
    },
  );

  testWidgets('full roster dates prefill a guided, editable date step', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final tokens = [
      for (final entry in [
        ('2026-11-30', .16),
        ('2026-12-01', .41),
        ('2026-12-02', .66),
      ])
        {
          'text': entry.$1,
          'left': entry.$2,
          'top': .10,
          'right': entry.$2 + .08,
          'bottom': .12,
          'page': 0,
        },
      {
        'text': 'Person One',
        'left': .02,
        'top': .20,
        'right': .13,
        'bottom': .22,
        'page': 0,
        'confidence': .99,
      },
      for (final entry in [('A1', .18), ('VS', .43), ('OFF', .68)])
        {
          'text': entry.$1,
          'left': entry.$2,
          'top': .20,
          'right': entry.$2 + .04,
          'bottom': .22,
          'page': 0,
        },
    ];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          fileChannel,
          (call) async => {
            'name': 'synthetic-full-date-roster.pdf',
            'text': 'Synthetic roster table',
            'tokens': jsonEncode(tokens),
          },
        );
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, null),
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
    await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
    await tester.tap(find.text('Choose a file'));
    await tester.pumpAndSettle();

    expect(find.text('Step 2 of 4 · Check document'), findsOneWidget);
    expect(find.byKey(const ValueKey('roster-first-date')), findsOneWidget);
    await tester.ensureVisible(
      find.byKey(const ValueKey('open-roster-date-review')),
    );
    await tester.tap(find.byKey(const ValueKey('open-roster-date-review')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('roster-date-coverage')), findsOneWidget);
    expect(find.text('Find your row'), findsNothing);
    expect(await ScheduleRepository(database).getItems(), isEmpty);

    await tester.tap(find.byKey(const ValueKey('confirm-roster-dates')));
    await tester.pumpAndSettle();
    expect(find.text('Step 3 of 4 · Find your row'), findsOneWidget);
    await selectRosterStaffRow(tester, 'Person One');
    expect(
      tester
          .widget<FilledButton>(
            find.ancestor(
              of: find.text('Continue'),
              matching: find.byType(FilledButton),
            ),
          )
          .onPressed,
      isNotNull,
    );

    await tester.tap(find.byTooltip('Back to previous step'));
    await tester.pumpAndSettle();
    await openRosterDateCorrections(tester);
    final secondDate = find.byKey(const ValueKey('roster-date-column-1'));
    await Scrollable.ensureVisible(tester.element(secondDate), alignment: .5);
    await tester.pumpAndSettle();
    await tester.tap(secondDate);
    await tester.pumpAndSettle();
    expect(find.byType(DatePickerDialog), findsOneWidget);
    await tester.tap(find.text('4').last);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Reviewed roster dates must be in increasing order without duplicates.',
      ),
      findsOneWidget,
    );
    expect(await ScheduleRepository(database).getItems(), isEmpty);
  });

  testWidgets('date summary distinguishes detected columns from roster span', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final tokens = [
      for (final entry in [('2026-12-01', .18), ('2026-12-15', .62)])
        {
          'text': entry.$1,
          'left': entry.$2,
          'top': .10,
          'right': entry.$2 + .15,
          'bottom': .12,
          'page': 0,
        },
      {
        'text': 'Synthetic employee',
        'left': .02,
        'top': .22,
        'right': .17,
        'bottom': .24,
        'page': 0,
        'confidence': .99,
      },
      for (final entry in [('A1', .20), ('VC', .64)])
        {
          'text': entry.$1,
          'left': entry.$2,
          'top': .22,
          'right': entry.$2 + .04,
          'bottom': .24,
          'page': 0,
        },
    ];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          fileChannel,
          (call) async => {
            'name': 'synthetic-15-day-roster.pdf',
            'text': 'Synthetic roster table',
            'tokens': jsonEncode(tokens),
          },
        );
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, null),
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
    await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
    await tester.tap(find.text('Choose a file'));
    await tester.pumpAndSettle();

    expect(find.text('Step 2 of 4 · Check document'), findsOneWidget);
    expect(
      find.textContaining('2/15 dates'),
      findsOneWidget,
      reason: 'Two detected headers must not read as only two roster days.',
    );
    expect(
      find.textContaining('Dec 1, 2026 – Dec 15, 2026 · 2/15 dates'),
      findsOneWidget,
      reason: 'The final year must not be repeated in the range label.',
    );
    final stepTwoList = find.byKey(const ValueKey('smart-import-date-list'));
    await tester.drag(stepTwoList, const Offset(0, -350));
    await tester.pumpAndSettle();
    final stepTwoScrollable = find
        .descendant(of: stepTwoList, matching: find.byType(Scrollable))
        .first;
    expect(
      tester.state<ScrollableState>(stepTwoScrollable).position.pixels,
      greaterThan(0),
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey('confirm-partial-roster-dates')),
    );
    await tester.tap(
      find.byKey(const ValueKey('confirm-partial-roster-dates')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    final stepThreeList = find.byKey(const ValueKey('smart-import-staff-list'));
    final stepThreeScrollable = find
        .descendant(of: stepThreeList, matching: find.byType(Scrollable))
        .first;
    expect(
      tester.state<ScrollableState>(stepThreeScrollable).position.pixels,
      0,
      reason: 'A new import step should start at its own top position.',
    );
    await tester.tap(find.text('Synthetic employee'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('Check shift codes'), findsOneWidget);
    expect(find.text('Review shifts'), findsOneWidget);
    expect(find.text('Save changes'), findsNothing);
    expect(
      find.byKey(const ValueKey('smart-import-save-changes')),
      findsNothing,
    );
    expect(await ScheduleRepository(database).getItems(), isEmpty);
  });
  testWidgets('date-column corrections remain available after a bad mapping', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final tokens = [
      for (final entry in [
        ('2026-11-17', .16),
        ('2026-11-18', .41),
        ('2026-11-19', .66),
      ])
        {
          'text': entry.$1,
          'left': entry.$2,
          'top': .10,
          'right': entry.$2 + .08,
          'bottom': .12,
          'page': 0,
        },
      {
        'text': 'Person One',
        'left': .02,
        'top': .20,
        'right': .13,
        'bottom': .22,
        'page': 0,
      },
      for (final entry in [('A1', .18), ('VS', .43), ('OFF', .68)])
        {
          'text': entry.$1,
          'left': entry.$2,
          'top': .20,
          'right': entry.$2 + .04,
          'bottom': .22,
          'page': 0,
        },
    ];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(fileChannel, (call) async {
          expect(call.method, 'openImport');
          return {
            'name': 'synthetic-date-correction-roster.pdf',
            'text': 'Synthetic roster table',
            'tokens': jsonEncode(tokens),
          };
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, null);
    });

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
    await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
    await tester.tap(find.text('Choose a file'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.drag(find.byType(ListView), const Offset(0, -700));
    await tester.pumpAndSettle();

    await openRosterDateCorrections(tester);
    await tester.ensureVisible(
      find.byKey(const ValueKey('roster-date-column-1')),
    );
    await tester.drag(find.byType(ListView).first, const Offset(0, 120));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('roster-date-column-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('17').last);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    expect(
      find.text(
        'Reviewed roster dates must be in increasing order without duplicates.',
      ),
      findsOneWidget,
    );
    await openRosterDateCorrections(tester);
    expect(
      find.byKey(const ValueKey('roster-date-column-1')),
      findsOneWidget,
      reason: 'The invalid date sequence still needs a repair path.',
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey('roster-date-column-1')),
    );
    await tester.drag(find.byType(ListView).first, const Offset(0, 120));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('roster-date-column-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('18').last);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Reviewed roster dates must be in increasing order without duplicates.',
      ),
      findsNothing,
      reason: 'Changing the bad column must recover the date sequence.',
    );
    await tester.drag(find.byType(ListView).first, const Offset(0, 700));
    await tester.pumpAndSettle();
    expect(find.text('Check dates and time zone'), findsOneWidget);
    expect(await ScheduleRepository(database).getItems(), isEmpty);
  });

  testWidgets(
    'roster import previews and saves code definitions in the confirmed zone',
    (tester) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      final tokens = [
        for (final entry in [
          ('2026-11-17', .07),
          ('2026-11-18', .24),
          ('2026-11-19', .41),
        ])
          {
            'text': entry.$1,
            'left': entry.$2,
            'top': .10,
            'right': entry.$2 + .14,
            'bottom': .12,
            'page': 0,
          },
        {
          'text': 'Synthetic employee',
          'left': .01,
          'top': .20,
          'right': .05,
          'bottom': .22,
          'page': 0,
          'confidence': .99,
        },
        for (final entry in [('Q7', .12), ('OFF', .29), ('Q7', .46)])
          {
            'text': entry.$1,
            'left': entry.$2,
            'top': .20,
            'right': entry.$2 + .04,
            'bottom': .22,
            'page': 0,
          },
        {
          'text': 'SHIFT',
          'left': .64,
          'top': .30,
          'right': .68,
          'bottom': .31,
          'page': 0,
        },
        {
          'text': 'LEGEND',
          'left': .685,
          'top': .30,
          'right': .73,
          'bottom': .31,
          'page': 0,
        },
        {
          'text': 'Q7',
          'left': .642,
          'top': .34,
          'right': .662,
          'bottom': .35,
          'page': 0,
        },
        {
          'text': '0630-0930/1200-1600',
          'left': .67,
          'top': .34,
          'right': .78,
          'bottom': .35,
          'page': 0,
        },
        {
          'text': 'ZX1020;YK204;QW3601',
          'left': .80,
          'top': .34,
          'right': .96,
          'bottom': .35,
          'page': 0,
        },
      ];
      final grid = const RosterGridImportParser().detect([
        for (final token in tokens)
          OcrTextToken(
            text: token['text']! as String,
            left: (token['left']! as num).toDouble(),
            top: (token['top']! as num).toDouble(),
            right: (token['right']! as num).toDouble(),
            bottom: (token['bottom']! as num).toDouble(),
            page: token['page']! as int,
          ),
      ]);
      expect(grid.candidates, hasLength(1));
      expect(
        const RosterLegendImportParser().detect([
          for (final token in tokens)
            OcrTextToken(
              text: token['text']! as String,
              left: (token['left']! as num).toDouble(),
              top: (token['top']! as num).toDouble(),
              right: (token['right']! as num).toDouble(),
              bottom: (token['bottom']! as num).toDouble(),
              page: token['page']! as int,
            ),
        ]).definitions,
        hasLength(1),
      );
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, (call) async {
            expect(call.method, 'openImport');
            return {
              'name': 'synthetic-roster-with-legend.pdf',
              'text': 'Synthetic roster table',
              'tokens': jsonEncode(tokens),
            };
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(fileChannel, null);
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            scheduleDatabaseProvider.overrideWithValue(database),
            deviceTimeZoneIdProvider.overrideWith(
              (ref) async => 'America/Halifax',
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
      final rosterZone = find.byKey(const ValueKey('roster-time-zone'));
      await tester.scrollUntilVisible(
        rosterZone,
        220,
        scrollable: find.byType(Scrollable).first,
      );
      expect(rosterZone, findsOneWidget);
      await tester.enterText(rosterZone, 'America/Barbados');
      await tester.tap(find.byKey(const ValueKey('confirm-roster-dates')));
      await tester.pumpAndSettle();
      expect(find.text('Step 3 of 4 · Find your row'), findsOneWidget);
      await tester.tap(find.byTooltip('Back to previous step'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Back to previous step'));
      await tester.pumpAndSettle();
      final chooseFile = find.byKey(const ValueKey('smart-import-choose-file'));
      expect(chooseFile, findsOneWidget);
      await tester.tap(chooseFile);
      await tester.pumpAndSettle();
      final resetRosterZone = find.byKey(const ValueKey('roster-time-zone'));
      await tester.scrollUntilVisible(
        resetRosterZone,
        220,
        scrollable: find.byType(Scrollable).first,
      );
      final resetZoneText = tester.widget<EditableText>(
        find.descendant(
          of: resetRosterZone,
          matching: find.byType(EditableText),
        ),
      );
      expect(resetZoneText.controller.text, 'America/Halifax');
      await tester.enterText(resetRosterZone, 'America/Barbados');
      await tester.tap(find.byKey(const ValueKey('confirm-roster-dates')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const ValueKey('roster-staff-search')),
      );
      expect(find.text('Search names'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('roster-automatic-matching')),
        findsOneWidget,
      );
      await selectRosterStaffRow(tester, 'Synthetic employee');
      await showBuildRosterReview(tester);
      await openImportSection(tester, 'smart-import-group-codes');
      await tester.drag(find.byType(ListView).first, const Offset(0, -500));
      await tester.pumpAndSettle();

      expect(
        find.text('Shift codes'),
        findsOneWidget,
        reason: tester
            .widgetList<Text>(find.byType(Text))
            .map((widget) => widget.data)
            .join(' | '),
      );
      expect(
        find.textContaining('Work references: ZX1020, YK204, QW3601'),
        findsOneWidget,
      );
      expect(find.textContaining('Q7'), findsWidgets);
      expect(find.byTooltip('Review or correct Q7'), findsOneWidget);
      await tester.tap(find.byTooltip('Review or correct Q7'));
      await tester.pumpAndSettle();
      expect(find.text('Review shift code'), findsOneWidget);
      expect(find.text('Use in import'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(await WorkCodeLegendRepository(database).getItems(), isEmpty);
      await tester.ensureVisible(find.byTooltip('Review or correct Q7'));
      await tester.tap(find.byTooltip('Review or correct Q7'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextFormField).at(2),
        'Corrected Q7 duties',
      );
      await tester.tap(find.text('Use in import'));
      await tester.pumpAndSettle();
      expect(await WorkCodeLegendRepository(database).getItems(), isEmpty);
      final applyReviewedChanges = find.byKey(
        const ValueKey('smart-import-save-changes'),
      );
      await tester.ensureVisible(applyReviewedChanges);
      await tester.tap(applyReviewedChanges);
      await tester.pumpAndSettle();

      final savedLegends = await WorkCodeLegendRepository(database).getItems();
      expect(savedLegends, hasLength(1));
      expect(savedLegends.single.code, 'Q7');
      expect(savedLegends.single.assignmentDetails, 'Corrected Q7 duties');
      final saved = await ScheduleRepository(database).getItems();
      expect(saved, hasLength(3));
      expect(saved.where((item) => item.code == 'Q7'), hasLength(2));
      expect(
        saved.firstWhere((item) => item.code == 'Q7').title,
        'Q7 - Corrected duties',
      );
      expect(saved.firstWhere((item) => item.code == 'Q7').intervals, [
        EventInterval.sameDay(startMinute: 390, endMinute: 570),
        EventInterval.sameDay(startMinute: 720, endMinute: 960),
      ]);
      expect(
        saved.firstWhere((item) => item.code == 'Q7').timeZoneId,
        'America/Barbados',
      );
    },
  );

  Future<ScheduleDatabase> reviewQ7Roster(
    WidgetTester tester, {
    required bool conflict,
    bool hybrid = false,
    bool checkPeerFocus = false,
    bool sameTimeDepartments = false,
    String? alternateHours,
    bool savedEvening = false,
    String savedDetails = '',
    bool undated = false,
    bool previousWeek = false,
    bool firstDayOff = false,
    bool includePeer = false,
    String hours = '0630-0930/1200-1600',
  }) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    await PreferencesRepository(database).setPlannerPersonalization(
      PlannerPersonalizationPreferences(
        work: WorkProfilePreferences(workplace: 'Synthetic employer'),
      ),
    );
    final today = DateTime.now();
    final dates = [
      for (var offset = 0; offset < 3; offset++)
        DateTime(today.year, today.month, today.day + offset),
    ];
    String iso(DateTime date) => date.toIso8601String().substring(0, 10);
    final datePositions = [.07, .24, .41];
    final tokens = [
      for (var index = 0; index < dates.length; index++)
        {
          'text': iso(dates[index]),
          'left': datePositions[index],
          'top': .10,
          'right': datePositions[index] + .14,
          'bottom': .12,
          'page': 0,
        },
      {
        'text': 'Synthetic employee',
        'left': .01,
        'top': .20,
        'right': .05,
        'bottom': .22,
        'page': 0,
        'confidence': .99,
      },
      for (final entry in [
        if (conflict || firstDayOff) ('OFF', .12),
        ('OFF', .29),
        ('Q7', .46),
      ])
        {
          'text': entry.$1,
          'left': entry.$2,
          'top': .20,
          'right': entry.$2 + .04,
          'bottom': .22,
          'page': 0,
        },
      if (includePeer)
        for (final entry in [
          ('Synthetic peer', .01),
          ('OFF', .12),
          ('OFF', .29),
          ('Q7', .46),
        ])
          {
            'text': entry.$1,
            'left': entry.$2,
            'top': .24,
            'right': entry.$2 + .04,
            'bottom': .26,
            'page': 0,
            'confidence': .99,
          },
      {
        'text': 'SHIFT',
        'left': .64,
        'top': .30,
        'right': .68,
        'bottom': .31,
        'page': 0,
      },
      {
        'text': 'LEGEND',
        'left': .685,
        'top': .30,
        'right': .73,
        'bottom': .31,
        'page': 0,
      },
      {
        'text': 'Q7',
        'left': .642,
        'top': .34,
        'right': .662,
        'bottom': .35,
        'page': 0,
      },
      {
        'text': sameTimeDepartments ? '0630-0930 病棟' : hours,
        'left': .67,
        'top': .34,
        'right': .78,
        'bottom': .35,
        'page': 0,
      },
      if (conflict)
        for (final entry in [
          ('Q7', .642, .662),
          (alternateHours ?? (sameTimeDepartments ? '0630-0930 外来' : '1700-2100'), .67, .78),
        ])
          {
            'text': entry.$1,
            'left': entry.$2,
            'top': .39,
            'right': entry.$3,
            'bottom': .40,
            'page': 0,
          },
    ];
    final firstDate = CivilDate.fromDateTime(dates.first);
    final lastDate = CivilDate.fromDateTime(dates.last);
    final previous = (conflict && !savedEvening) || previousWeek;
    await WorkCodeLegendRepository(database).save(
      WorkCodeLegend(
        id: 'saved-q7-definition',
        code: 'Q7',
        employer: 'Synthetic employer',
        assignmentDetails: savedDetails,
        timeWindows: [
          if (savedEvening)
            const WorkCodeTimeWindow(startMinute: 1020, endMinute: 1260)
          else
            const WorkCodeTimeWindow(startMinute: 720, endMinute: 960),
        ],
        effectiveStartDate: undated
            ? null
            : previous
            ? firstDate.addDays(-7)
            : firstDate,
        effectiveEndDate: undated
            ? null
            : previous
            ? firstDate.addDays(-1)
            : lastDate,
      ),
    );
    await WorkCodeLegendRepository(database).save(
      WorkCodeLegend(
        id: 'other-employer-q7-definition',
        code: 'Q7',
        employer: 'Different employer',
        assignmentDetails: 'Other employer assignment',
        timeWindows: const [
          WorkCodeTimeWindow(startMinute: 540, endMinute: 1020),
        ],
        effectiveStartDate: firstDate,
        effectiveEndDate: lastDate,
      ),
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(fileChannel, (call) async {
          expect(call.method, 'openImport');
          return {
            'name': 'synthetic-code-conflict.pdf',
            'text': 'Synthetic roster with a shift-code conflict',
            'tokens': jsonEncode(hybrid ? [
              for (final token in tokens)
                {...token, 'source': 'pdfText', 'geometryOrigin': 'pdfCharacterBounds'},
              {
                'text': 'Q8', 'left': .46, 'right': .50,
                'top': .20, 'bottom': .22, 'page': 0,
                'source': 'regionOcr', 'geometryOrigin': 'ocrElementBounds',
              },
              if (includePeer) {
                'text': 'Q9', 'left': .46, 'right': .50,
                'top': .24, 'bottom': .26, 'page': 0,
                'source': 'regionOcr', 'geometryOrigin': 'ocrElementBounds',
              },
            ] : tokens),
          };
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, null);
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          scheduleDatabaseProvider.overrideWithValue(database),
          deviceTimeZoneIdProvider.overrideWith(
            (ref) async => 'America/Halifax',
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
    final rosterZone = find.byKey(const ValueKey('roster-time-zone'));
    await tester.scrollUntilVisible(
      rosterZone,
      220,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(rosterZone, 'America/Barbados');
    await tester.tap(find.byKey(const ValueKey('confirm-roster-dates')));
    await tester.pumpAndSettle();
    await selectRosterStaffRow(tester, 'Synthetic employee');
    if (hybrid && includePeer) {
      final search = find.byKey(const ValueKey('roster-staff-search'));
      if (checkPeerFocus) {
        await tester.showKeyboard(search);
        await tester.pumpAndSettle();
        expect(tester.testTextInput.isVisible, isTrue);
      }
      final peers = find.text('Review PDF coworkers');
      await tester.ensureVisible(peers);
      await tester.tap(peers);
      await tester.pumpAndSettle();
      final peer = find.widgetWithText(CheckboxListTile, 'Synthetic peer');
      expect(tester.widget<CheckboxListTile>(peer).value, isFalse);
      await tester.tap(peer);
      await tester.pumpAndSettle();
      if (checkPeerFocus) {
        expect(find.textContaining('1 selected'), findsOneWidget);
      }
      await tester.tap(find.text('Apply choices'));
      await tester.pumpAndSettle();
      if (checkPeerFocus) {
        expect(tester.testTextInput.isVisible, isFalse);
        expect(tester.widget<TextField>(search).controller!.text, 'Synthetic employee');
      }
    }
    await showBuildRosterReview(tester);
    return database;
  }

  testWidgets('PDF peer review keeps the search and dismisses the keyboard', (tester) async {
    await reviewQ7Roster(
      tester, conflict: false, firstDayOff: true, hybrid: true,
      includePeer: true, checkPeerFocus: true,
    );
  });

  testWidgets('correcting a legend updates the new shift intervals', (
    tester,
  ) async {
    final database = await reviewQ7Roster(
      tester,
      conflict: false,
      firstDayOff: true,
      includePeer: true,
    );
    await openImportSection(tester, 'smart-import-group-codes');
    final edit = find.byTooltip('Review or correct Q7');
    await ensureImportListVisible(tester, edit);
    await tester.tap(edit);
    await tester.pumpAndSettle();
    final remove = find.byTooltip('Remove interval 2');
    await tester.ensureVisible(remove);
    await tester.pumpAndSettle();
    await tester.tap(remove);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use in import'));
    await tester.pumpAndSettle();
    await openImportSection(tester, 'smart-import-group-schedule');
    final recheck = find.text('Review hours and coworkers');
    await ensureImportListVisible(tester, recheck);
    await tester.tap(recheck);
    await tester.pumpAndSettle();
    expect(find.descendant(
      of: find.byType(AlertDialog),
      matching: find.textContaining('Synthetic peer'),
    ), findsOneWidget);
    expect(await ScheduleRepository(database).getItems(), isEmpty);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(recheck, findsOneWidget);
    expect(await ScheduleRepository(database).getItems(), isEmpty);
    await tester.tap(recheck);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm shift'));
    await tester.pumpAndSettle();
    final save = find.byKey(const ValueKey('smart-import-save-changes'));
    await ensureImportListVisible(tester, save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    final items = await ScheduleRepository(database).getItems();
    final shift = items.singleWhere((item) => item.code == 'Q7');
    expect(shift.coworkers, ['Synthetic peer']);
    expect(shift.intervals, hasLength(1));
    expect(shift.intervals.single.startMinute, 390);
    expect(shift.intervals.single.endMinute, 570);
  });

  testWidgets('damaged legend cannot silently save a partial shift', (
    tester,
  ) async {
    final database = await reviewQ7Roster(
      tester,
      conflict: false,
      firstDayOff: true,
      hours: '0800-1200 1300-16O0 Dispatch',
    );
    final warning = find.text('Review Q7 times');
    await ensureImportListVisible(tester, warning);
    await tester.tap(warning);
    await tester.pumpAndSettle();
    expect(find.text('Use in import'), findsOneWidget);
    await tester.tap(find.text('Cancel').last);
    await tester.pumpAndSettle();
    expect(await ScheduleRepository(database).getItems(), isEmpty);
    await openImportSection(tester, 'smart-import-group-codes');
    final code = find.widgetWithText(CheckboxListTile, 'Q7');
    expect(tester.widget<CheckboxListTile>(code).value, isFalse);
    final save = find.byKey(const ValueKey('smart-import-save-changes'));
    await ensureImportListVisible(tester, save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    final items = await ScheduleRepository(database).getItems();
    expect(items.map((item) => item.code), ['OFF', 'OFF']);
    final saved = await WorkCodeLegendRepository(database).getItems();
    final original = saved.singleWhere(
      (item) => item.code == 'Q7' && item.employer == 'Synthetic employer',
    );
    expect(original.id, 'saved-q7-definition');
  });

  Future<void> openQ7Choices(WidgetTester tester) async {
    expect(find.textContaining('1 shift needs review'), findsOneWidget);
    await tester.tap(find.text('Review shifts'));
    await tester.pumpAndSettle();
    expect(find.text('Scanned code: Q7'), findsOneWidget);
    final correction = find.byKey(const ValueKey('correct-roster-cell-0'));
    await ensureImportListVisible(tester, correction);
    await tester.tap(correction);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('roster-cell-correction-code')),
      'Q7',
    );
    await tester.pump();
    await tester.tap(
      find.byKey(const ValueKey('confirm-roster-cell-correction')),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'corrected same-time assignment remains available for this shift',
    (tester) async {
      final database = await reviewQ7Roster(
        tester,
        conflict: true,
        savedEvening: true,
        savedDetails: 'Warehouse',
      );
      final conflict = find.byTooltip('Review conflict for Q7').last;
      await ensureImportListVisible(tester, conflict);
      await tester.tap(conflict);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).at(2), 'Reception');
      await tester.tap(find.text('Use in import'));
      await tester.pumpAndSettle();
      await openQ7Choices(tester);
      final corrected = find.text('Detected in this roster · Q7 · Reception');
      expect(corrected, findsOneWidget);
      expect(find.text('Saved · Q7 · Warehouse'), findsOneWidget);
      await tester.tap(corrected);
      await tester.pumpAndSettle();
      final save = find.byKey(const ValueKey('smart-import-save-changes'));
      await ensureImportListVisible(tester, save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      final shifts = await ScheduleRepository(database).getItems();
      final shift = shifts.singleWhere((item) => item.code == 'Q7');
      expect(shift.codeMeaning, 'Reception');
      expect(shift.intervals.first.startMinute, 1020);
      final legends = await WorkCodeLegendRepository(database).getItems();
      final saved = legends.singleWhere((e) => e.id == 'saved-q7-definition');
      expect(saved.assignmentDetails, 'Warehouse');
    },
  );

  for (final (left, right) in [('TX012', 'TX12'), ('TX-012', 'TX.012')]) {
    testWidgets('same-time competing references $left and $right require review', (
      tester,
    ) async {
      final database = await reviewQ7Roster(
        tester,
        conflict: true,
        hours: '0630-0930 $left Dock',
        alternateHours: '0630-0930 $right Dock',
      );
      expect(find.byTooltip('Review conflict for Q7'), findsNWidgets(2));
      expect(find.textContaining('Different assignments for the same hours'), findsOneWidget);
      await openQ7Choices(tester);
      expect(find.textContaining('Choose an assignment for '), findsOneWidget);
      for (final id in [left, right]) {
        expect(
          find.textContaining('Detected in this roster · Q7 · $id Dock'),
          findsOneWidget,
        );
      }
      expect(await ScheduleRepository(database).getItems(), isEmpty);
    });
  }

  testWidgets(
    'same-time Unicode departments require separate assignment choices',
    (tester) async {
      final database = await reviewQ7Roster(
        tester,
        conflict: true,
        sameTimeDepartments: true,
      );
      for (final department in ['病棟', '外来']) {
        final conflict = find.ancestor(
          of: find.textContaining(RegExp('^[0-9].* · $department' r'$')),
          matching: find.byWidgetPredicate(
            (widget) => switch (widget.key) {
              ValueKey<String>(:final value) =>
                value.startsWith('roster-legend-conflict-'),
              _ => false,
            },
          ),
        );
        expect(
          find.descendant(of: conflict, matching: find.text('Q7')),
          findsOneWidget,
        );
      }
      await openQ7Choices(tester);
      for (final department in ['病棟', '外来']) {
        expect(
          find.text('Detected in this roster · Q7 · $department'),
          findsOneWidget,
        );
      }
      await tester.tap(find.text('Detected in this roster · Q7 · 外来'));
      await tester.pumpAndSettle();
      expect(find.text('Corrected to Q7'), findsOneWidget);
      final save = find.byKey(const ValueKey('smart-import-save-changes'));
      await ensureImportListVisible(tester, save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      final shifts = await ScheduleRepository(database).getItems();
      final shift = shifts.singleWhere((item) => item.code == 'Q7');
      expect(shift.intervals.first.startMinute, 390);
      expect(shift.codeMeaning, '外来');
      final legends = await WorkCodeLegendRepository(database).getItems();
      expect(legends, hasLength(2));
      expect(legends.map((entry) => entry.id), contains('saved-q7-definition'));
    },
  );

  testWidgets(
    'conflicting current legend prevents fallback to older saved code',
    (tester) async {
      final database = await reviewQ7Roster(tester, conflict: true);
      await openQ7Choices(tester);
      final choices = find.descendant(
        of: find.byType(SimpleDialog),
        matching: find.text('Detected in this roster · Q7'),
      );
      expect(find.textContaining('Choose a time for '), findsOneWidget);
      expect(choices, findsNWidgets(2));
      await tester.tap(choices.first);
      await tester.pumpAndSettle();
      expect(find.text('Corrected to Q7'), findsOneWidget);
      expect(find.text('Scanned code: Q7'), findsNothing);
      expect(find.text('Reviewed dates'), findsOneWidget);
      expect(
        find.text('These time choices apply only to the dates shown.'),
        findsOneWidget,
      );
      expect(find.textContaining('Other employer assignment'), findsNothing);
      expect(await ScheduleRepository(database).getItems(), isEmpty);
      expect(await WorkCodeLegendRepository(database).getItems(), hasLength(2));
      final save = find.byKey(const ValueKey('smart-import-save-changes'));
      await ensureImportListVisible(tester, save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      final items = await ScheduleRepository(database).getItems();
      expect(items, hasLength(3));
      final shift = items.singleWhere((item) => item.code == 'Q7');
      expect(shift.intervals.first.startMinute, isIn([390, 1020]));
      final legends = await WorkCodeLegendRepository(database).getItems();
      final current = legends.singleWhere(
        (entry) => entry.employer == 'Synthetic employer',
      );
      // This choice applies only to the occurrence. Neither conflicting
      // definition is safe to promote to a workplace default.
      expect(current.id, 'saved-q7-definition');
      expect(current.timeWindows, const [
        WorkCodeTimeWindow(startMinute: 720, endMinute: 960),
      ]);
      expect(legends, hasLength(2));
    },
  );

  testWidgets(
    'correcting a roster cell does not replace saved assignment details',
    (tester) async {
      final database = await reviewQ7Roster(
        tester,
        conflict: false,
        savedDetails: 'Ward reception',
      );
      await openImportSection(tester, 'smart-import-group-codes');
      final code = find.widgetWithText(CheckboxListTile, 'Q7');
      expect(tester.widget<CheckboxListTile>(code).value, isFalse);
      expect(find.textContaining('Ward reception'), findsOneWidget);
      expect(find.textContaining('clears the saved details'), findsOneWidget);
      expect(find.textContaining('Other employer assignment'), findsNothing);
      await openImportSection(tester, 'smart-import-group-issues');
      final correction = find.byKey(const ValueKey('correct-roster-cell-0'));
      await ensureImportListVisible(tester, correction);
      await tester.tap(correction);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('roster-cell-correction-code')),
        'Q7',
      );
      await tester.pump();
      await tester.tap(
        find.byKey(const ValueKey('confirm-roster-cell-correction')),
      );
      await tester.pumpAndSettle();
      final save = find.byKey(const ValueKey('smart-import-save-changes'));
      await ensureImportListVisible(tester, save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(await ScheduleRepository(database).getItems(), hasLength(3));
      final saved = await WorkCodeLegendRepository(database).getItems();
      expect(
        saved
            .singleWhere((entry) => entry.id == 'saved-q7-definition')
            .assignmentDetails,
        'Ward reception',
      );
    },
  );

  testWidgets(
    'undated saved assignment can be replaced only by choosing the code',
    (tester) async {
      await reviewQ7Roster(
        tester,
        conflict: false,
        savedDetails: 'Ward reception',
        undated: true,
      );
      await openImportSection(tester, 'smart-import-group-codes');
      final code = find.widgetWithText(CheckboxListTile, 'Q7');
      expect(tester.widget<CheckboxListTile>(code).value, isFalse);
      await ensureImportListVisible(tester, code);
      await tester.tap(code);
      await tester.pumpAndSettle();
      expect(tester.widget<CheckboxListTile>(code).value, isTrue);
    },
  );

  testWidgets('conflicting scan offers exact printed split without retyping', (
    tester,
  ) async {
    final database = await reviewQ7Roster(
      tester, conflict: false, firstDayOff: true, hybrid: true, includePeer: true,
    );
    await openImportSection(tester, 'smart-import-group-issues');
    final confirm = find.textContaining('Confirm PDF shift Q7');
    expect(confirm, findsOneWidget);
    await ensureImportListVisible(tester, confirm);
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(confirm, findsNothing);
    expect(await ScheduleRepository(database).getItems(), isEmpty);
    final save = find.byKey(const ValueKey('smart-import-save-changes'));
    await ensureImportListVisible(tester, save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    final saved = (await ScheduleRepository(database).getItems())
        .singleWhere((item) => item.code == 'Q7');
    expect(saved.intervals, hasLength(2));
    expect(saved.coworkers, ['Synthetic peer']);
    expect(saved.intervals.first.startMinute, 390);
    expect(saved.intervals.last.endMinute, 960);
  });

  testWidgets('returning from staff review keeps directory exclusions', (
    tester,
  ) async {
    await reviewQ7Roster(tester, conflict: false);
    const group = 'smart-import-group-codes';
    await openImportSection(tester, group);
    final code = find.widgetWithText(CheckboxListTile, 'Q7');
    expect(tester.widget<CheckboxListTile>(code).value, isTrue);
    await ensureImportListVisible(tester, code);
    await tester.tap(code);
    await tester.pumpAndSettle();
    expect(tester.widget<CheckboxListTile>(code).value, isFalse);
    await tester.tap(find.byTooltip('Back to previous step'));
    await tester.pumpAndSettle();
    await showBuildRosterReview(tester);
    await openImportSection(tester, group);
    expect(tester.widget<CheckboxListTile>(code).value, isFalse);
  });

  for (final append in [false, true]) {
    testWidgets(
      'directory edit after approval ${append ? 'clears stale selection on append' : 'blocks the open roster import'}',
      (tester) async {
        final database = await reviewQ7Roster(
          tester,
          conflict: false,
          firstDayOff: true,
          savedDetails: 'Ward reception',
        );
        await openImportSection(tester, 'smart-import-group-codes');
        final code = find.widgetWithText(CheckboxListTile, 'Q7');
        expect(tester.widget<CheckboxListTile>(code).value, isFalse);
        await ensureImportListVisible(tester, code);
        await tester.tap(code);
        await tester.pumpAndSettle();
        expect(tester.widget<CheckboxListTile>(code).value, isTrue);

        // A second writer changes the approved record while preview stays open.
        final directory = WorkCodeLegendRepository(database);
        final previous = (await directory.getItems()).singleWhere(
          (entry) => entry.id == 'saved-q7-definition',
        );
        await directory.save(
          previous.copyWith(assignmentDetails: 'Lab intake'),
        );
        if (append) {
          const csv = '''Employee,Nov 1 2035,Nov 2 2035,Nov 3 2035
Synthetic owner,SB,OFF,SB
Synthetic coworker,SB,SB,SB
SHIFT LEGEND,,,
SB,10:00 AM-4:00 PM,Workshop''';
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(fileChannel, (call) async {
                expect(call.method, 'openImport');
                return {
                  'name': 'additional.csv',
                  'bytes': Uint8List.fromList(utf8.encode(csv)),
                };
              });
          await jumpToSmartImportListStart(tester);
          await tester.ensureVisible(find.text('Add another file'));
          await tester.tap(find.text('Add another file'));
          await tester.pumpAndSettle();
          await selectRosterStaffRow(tester, 'Synthetic owner');
          await showBuildRosterReview(tester);
          await openImportSection(tester, 'smart-import-group-codes');
          expect(tester.widget<CheckboxListTile>(code).value, isFalse);
          expect(find.textContaining('Lab intake'), findsOneWidget);
          expect(await ScheduleRepository(database).getItems(), isEmpty);
          return;
        }
        final save = find.byKey(const ValueKey('smart-import-save-changes'));
        await ensureImportListVisible(tester, save);
        await tester.tap(save);
        await tester.pumpAndSettle();

        expect(await ScheduleRepository(database).getItems(), isEmpty);
        expect(
          await ScheduleImportHistoryRepository(database).getEntries(),
          isEmpty,
        );
        final current = (await directory.getItems()).singleWhere(
          (entry) => entry.id == previous.id,
        );
        expect(current.assignmentDetails, 'Lab intake');
        expect(
          find.textContaining('Work Directory changed after review'),
          findsOneWidget,
        );
      },
    );
  }

  testWidgets(
    'a later roster period keeps its normal code selection for that employer',
    (tester) async {
      await reviewQ7Roster(
        tester,
        conflict: false,
        savedDetails: 'Ward reception',
        previousWeek: true,
      );
      await openImportSection(tester, 'smart-import-group-codes');
      final code = find.widgetWithText(CheckboxListTile, 'Q7');
      expect(tester.widget<CheckboxListTile>(code).value, isTrue);
      expect(find.textContaining('Ward reception'), findsNothing);
      expect(find.textContaining('Other employer assignment'), findsNothing);
    },
  );

  testWidgets('Smart Import retains the earlier independent code period', (tester) async {
    final database = await reviewQ7Roster(
      tester,
      conflict: false,
      previousWeek: true,
      firstDayOff: true,
      savedDetails: 'Original assignment',
    );
    final save = find.byKey(const ValueKey('smart-import-save-changes'));
    await ensureImportListVisible(tester, save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(save, findsNothing);
    final saved = await WorkCodeLegendRepository(database).getItems();
    final periods = saved.where((item) =>
        item.employer == 'Synthetic employer' && item.code == 'Q7');
    expect(periods, hasLength(2));
    final earlier = periods.singleWhere((item) => item.id == 'saved-q7-definition');
    final later = periods.singleWhere((item) => item.id != earlier.id);
    expect(earlier.assignmentDetails, 'Original assignment');
    expect(earlier.overlapsEffectivePeriod(later), isFalse);
    expect(later.timeWindows.first.startMinute, 390);
    final events = await ScheduleRepository(database).getItems();
    expect(events.where((item) => item.code == 'Q7').single.intervals.first.startMinute, 390);
  });

  testWidgets(
    'new roster definition replaces the saved code for reviewed cells',
    (tester) async {
      final database = await reviewQ7Roster(tester, conflict: false);
      await openImportSection(tester, 'smart-import-group-codes');
      await tester.drag(find.byType(ListView).first, const Offset(0, -500));
      await tester.pumpAndSettle();
      await openImportSection(tester, 'smart-import-group-issues');

      // The first physical cell is unreadable. Once its code is confirmed, the
      // detected definition from this newer roster takes precedence.
      final cellCorrection = find.byKey(
        const ValueKey('correct-roster-cell-0'),
      );
      await ensureImportListVisible(tester, cellCorrection);
      await tester.tap(cellCorrection);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('roster-cell-correction-code')),
        'Q7',
      );
      await tester.pump();
      await tester.tap(
        find.byKey(const ValueKey('confirm-roster-cell-correction')),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Other employer assignment'), findsNothing);
      expect(find.textContaining('Corrected to Q7'), findsOneWidget);
      expect(find.byTooltip('Review conflict for Q7'), findsNothing);

      final saved = await WorkCodeLegendRepository(database).getItems();
      expect(saved, hasLength(2));
      final original = saved.singleWhere(
        (entry) => entry.id == 'saved-q7-definition',
      );
      expect(original.timeWindows, const [
        WorkCodeTimeWindow(startMinute: 720, endMinute: 960),
      ]);
      final unrelated = saved.singleWhere(
        (entry) => entry.id == 'other-employer-q7-definition',
      );
      await WorkCodeLegendRepository(database).save(
        unrelated.copyWith(assignmentDetails: 'Unrelated update'),
      );
      final save = find.byKey(const ValueKey('smart-import-save-changes'));
      await ensureImportListVisible(tester, save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      final imported = await ScheduleRepository(database).getItems();
      expect(imported, hasLength(3));
      expect(imported.where((item) => item.code == 'Q7'), hasLength(2));
      expect(
        imported
            .where((item) => item.code == 'Q7')
            .expand((item) => item.intervals.map((block) => block.startMinute)),
        containsAll([390, 720]),
      );
      final after = await WorkCodeLegendRepository(database).getItems();
      expect(
        after.singleWhere((entry) => entry.id == unrelated.id).assignmentDetails,
        'Unrelated update',
      );
      expect(
        after.where((entry) => entry.employer == 'Synthetic employer'),
        hasLength(1),
      );
      expect(
        after
            .singleWhere((entry) => entry.employer == 'Synthetic employer')
            .timeWindows,
        const [
          WorkCodeTimeWindow(startMinute: 390, endMinute: 570),
          WorkCodeTimeWindow(startMinute: 720, endMinute: 960),
        ],
      );
    },
  );

  testWidgets(
    'roster OCR matches an existing shift despite a title difference',
    (tester) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      final today = DateTime.now();
      final nextDay = DateTime(today.year, today.month, today.day + 1);
      final followingDay = DateTime(today.year, today.month, today.day + 2);
      final tokens = [
        for (final entry in [
          (today.day, .20),
          (nextDay.day, .40),
          (followingDay.day, .60),
        ])
          {
            'text': '${entry.$1}',
            'left': entry.$2 - .02,
            'top': .10,
            'right': entry.$2 + .02,
            'bottom': .12,
            'page': 0,
          },
        {
          'text': 'Person One',
          'left': .02,
          'top': .20,
          'right': .12,
          'bottom': .22,
          'page': 0,
          'confidence': .95,
        },
        {
          'text': 'A1',
          'left': .18,
          'top': .20,
          'right': .22,
          'bottom': .22,
          'page': 0,
        },
        {
          'text': 'Synthetic Coworker',
          'left': .02,
          'top': .28,
          'right': .14,
          'bottom': .30,
          'page': 0,
          'confidence': .95,
        },
        {
          'text': 'A1',
          'left': .18,
          'top': .28,
          'right': .22,
          'bottom': .30,
          'page': 0,
        },
        {
          'text': 'UNMAPPED',
          'left': .38,
          'top': .20,
          'right': .42,
          'bottom': .22,
          'page': 0,
        },
        {
          'text': 'OFF',
          'left': .58,
          'top': .20,
          'right': .62,
          'bottom': .22,
          'page': 0,
        },
      ];
      final detectedTable = const RosterGridImportParser()
          .detect([
            for (final token in tokens)
              OcrTextToken(
                text: token['text']! as String,
                left: token['left']! as double,
                top: token['top']! as double,
                right: token['right']! as double,
                bottom: token['bottom']! as double,
              ),
          ])
          .candidates
          .single;
      expect(
        const RosterGridImportParser().coworkersForCell(
          detectedTable,
          selectedRow: 0,
          columnIndex: 0,
          code: 'A1',
          legends: const [
            WorkCodeLegend(
              id: 'a1',
              code: 'A1',
              employer: 'Synthetic employer',
              startMinute: 360,
              endMinute: 540,
            ),
          ],
        ),
        ['Synthetic Coworker'],
      );
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, (call) async {
            expect(call.method, 'openImport');

            return {
              'name': 'synthetic-roster.pdf',
              'text': 'Synthetic roster table',
              'tokens': jsonEncode(tokens),
            };
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(fileChannel, null);
      });
      await WorkCodeLegendRepository(database).save(
        const WorkCodeLegend(
          id: 'a1',
          code: 'A1',
          employer: 'Synthetic employer',
          startMinute: 360,
          endMinute: 540,
        ),
      );
      final existingShift = ScheduleItem(
        id: 'synthetic-owner-shift-before-roster-import',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.shift,
        title: 'Owner entered ramp duty',
        startDate: () {
          final previousWeek = DateTime(
            today.year,
            today.month,
            today.day,
          ).subtract(const Duration(days: 7));
          return CivilDate(
            previousWeek.year,
            previousWeek.month,
            previousWeek.day,
          );
        }(),
        timeZoneId: 'America/Barbados',
        code: 'A1',
        employerName: 'Synthetic employer',
        intervals: [EventInterval.sameDay(startMinute: 390, endMinute: 570)],
        recurrence: WeeklyRecurrence(
          weekdays: {today.weekday},
          until: CivilDate(today.year, today.month, today.day).addDays(30),
        ),
      );
      await ScheduleRepository(database).save(existingShift);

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
      await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');

      await tester.tap(find.text('Choose a file'));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListView), const Offset(0, -700));
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const ValueKey('roster-first-date')),
      );
      await tester.drag(find.byType(ListView).first, const Offset(0, 120));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('roster-first-date')));
      await tester.pumpAndSettle();
      expect(find.byType(DatePickerDialog), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Choose first date'), findsNothing);
      final dateReview = find.byKey(const ValueKey('open-roster-date-review'));
      await tester.ensureVisible(dateReview);
      await tester.tap(dateReview);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('roster-date-coverage')),
        findsOneWidget,
      );
      expect(
        find.textContaining(
          MaterialLocalizations.of(
            tester.element(find.byKey(const ValueKey('roster-first-date'))),
          ).formatShortDate(today),
        ),
        findsWidgets,
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('confirm-roster-dates')),
      );
      await tester.tap(find.byKey(const ValueKey('confirm-roster-dates')));
      await tester.pumpAndSettle();
      await selectRosterStaffRow(tester, 'Person One');
      await tester.ensureVisible(
        find.byKey(const ValueKey('roster-staff-search')),
      );
      expect(
        find.byKey(const ValueKey('roster-staff-option-0')),
        findsOneWidget,
      );
      final staffRowGroup = tester.widget<RadioGroup<int>>(
        find.byType(RadioGroup<int>),
      );
      expect(staffRowGroup.onChanged, isNotNull);
      expect(find.text('Person One'), findsWidgets);
      final buildAction = tester.widget<FilledButton>(
        find.ancestor(
          of: find.text('Continue'),
          matching: find.byType(FilledButton),
        ),
      );
      expect(buildAction.onPressed, isNotNull);
      await tester.tap(
        find.ancestor(
          of: find.text('Continue'),
          matching: find.byType(FilledButton),
        ),
      );
      await tester.pumpAndSettle();
      await tester.drag(
        find.byKey(const ValueKey('smart-import-list')),
        const Offset(0, 700),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Step 4 of 4 · Review changes'));
      expect(find.text('Employee roster'), findsOneWidget);
      expect(find.text('My schedule'), findsOneWidget);
      await openImportSection(tester, 'smart-import-group-schedule');
      await openImportSection(tester, 'smart-import-group-coworkers');
      expect(find.text('Coworkers'), findsOneWidget);
      await openImportSection(tester, 'smart-import-group-schedule');
      await jumpToSmartImportListStart(tester);
      await tester.scrollUntilVisible(
        find.text('Day off'),
        240,
        scrollable: find
            .descendant(
              of: find.byKey(const ValueKey('smart-import-list')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(find.text('Day off'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('1 coworker in reviewed roster'),
        240,
        scrollable: find
            .descendant(
              of: find.byKey(const ValueKey('smart-import-list')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Shift code: A1'), findsOneWidget);
      expect(find.text('1 coworker in reviewed roster'), findsOneWidget);
      final localizations = MaterialLocalizations.of(
        tester.element(find.text('1 coworker in reviewed roster')),
      );
      final editOccurrence = find.byTooltip(
        'Review or correct ${existingShift.title} · ${localizations.formatMediumDate(today)}',
      );
      expect(editOccurrence, findsOneWidget);
      await tester.ensureVisible(editOccurrence);
      await tester.tap(editOccurrence);
      await tester.pumpAndSettle();
      final dateTile = find.widgetWithText(ListTile, 'Roster date');
      expect(tester.widget<ListTile>(dateTile).onTap, isNull);
      expect(
        find.descendant(
          of: dateTile,
          matching: find.text(localizations.formatFullDate(today)),
        ),
        findsOneWidget,
      );
      await tester.tap(find.widgetWithText(TextButton, 'Cancel').last);
      await tester.pumpAndSettle();
      await tester.ensureVisible(importCoworkerDetails());
      await tester.tap(importCoworkerDetails());
      await tester.pumpAndSettle();
      expect(find.text('Synthetic Coworker'), findsOneWidget);
      await openImportSection(tester, 'smart-import-group-issues');
      expect(find.text('Check shift codes'), findsOneWidget);
      expect(find.textContaining('UNMAPPED'), findsOneWidget);
      final saved = await ScheduleRepository(database).getItems();
      expect(saved, hasLength(1));
      expect(saved.single.id, existingShift.id);
      expect(saved.single.title, 'Owner entered ramp duty');
      await excludeAllUnresolvedRosterCells(tester);

      await tester.tap(find.byKey(const ValueKey('smart-import-save-changes')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.text(
          'Added 1, replaced 0, skipped 1. Updated coworkers for 1 saved shift entry.',
        ),
        findsOneWidget,
      );
      await tester.pumpAndSettle();
      final applied = await ScheduleRepository(database).getItems();
      final retainedShift = applied.singleWhere(
        (item) => item.id == existingShift.id,
      );
      expect(applied, hasLength(2));
      expect(retainedShift.title, existingShift.title);
      expect(retainedShift.intervals, existingShift.intervals);
      expect(retainedShift.coworkers, isEmpty);
      final occurrenceCoworkers =
          await WorkOccurrenceCoworkerRepository(database).getForOccurrence(
            retainedShift.id,
            CivilDate(today.year, today.month, today.day),
          );
      expect(occurrenceCoworkers?.coworkers, ['Synthetic Coworker']);
    },
  );

  testWidgets(
    'roster OCR links same-code coworkers to every saved split-shift block',
    (tester) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      final today = DateTime.now();
      final nextDay = DateTime(today.year, today.month, today.day + 1);
      final followingDay = DateTime(today.year, today.month, today.day + 2);
      final tokens = [
        for (final entry in [
          (today.day, .20),
          (nextDay.day, .40),
          (followingDay.day, .60),
        ])
          {
            'text': '${entry.$1}',
            'left': entry.$2 - .02,
            'top': .10,
            'right': entry.$2 + .02,
            'bottom': .12,
            'page': 0,
          },
        {
          'text': 'Person One',
          'left': .02,
          'top': .20,
          'right': .12,
          'bottom': .22,
          'page': 0,
          'confidence': .95,
        },
        {
          'text': 'A1',
          'left': .18,
          'top': .20,
          'right': .22,
          'bottom': .22,
          'page': 0,
        },
        {
          'text': 'Synthetic Coworker',
          'left': .02,
          'top': .28,
          'right': .14,
          'bottom': .30,
          'page': 0,
          'confidence': .95,
        },
        {
          'text': 'A1',
          'left': .18,
          'top': .28,
          'right': .22,
          'bottom': .30,
          'page': 0,
        },
      ];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, (call) async {
            expect(call.method, 'openImport');
            return {
              'name': 'synthetic-split-roster.pdf',
              'text': 'Synthetic split-shift roster',
              'tokens': jsonEncode(tokens),
            };
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(fileChannel, null);
      });
      await WorkCodeLegendRepository(database).save(
        const WorkCodeLegend(
          id: 'a1-split',
          code: 'A1',
          employer: 'Synthetic employer',
          timeWindows: [
            WorkCodeTimeWindow(startMinute: 360, endMinute: 540),
            WorkCodeTimeWindow(startMinute: 720, endMinute: 960),
          ],
        ),
      );
      final date = CivilDate(today.year, today.month, today.day);
      final morning = ScheduleItem(
        id: 'synthetic-a1-morning',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.shift,
        title: 'Saved A1 morning block',
        startDate: date,
        timeZoneId: 'America/Barbados',
        code: 'A1',
        employerName: 'Synthetic employer',
        intervals: [EventInterval.sameDay(startMinute: 360, endMinute: 540)],
      );
      final afternoon = ScheduleItem(
        id: 'synthetic-a1-afternoon',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.shift,
        title: 'Saved A1 afternoon block',
        startDate: date,
        timeZoneId: 'America/Barbados',
        code: 'A1',
        employerName: 'Synthetic employer',
        intervals: [EventInterval.sameDay(startMinute: 720, endMinute: 960)],
      );
      final repository = ScheduleRepository(database);
      await repository.save(morning);
      await repository.save(afternoon);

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
      await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
      await tester.tap(find.text('Choose a file'));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListView), const Offset(0, -700));
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const ValueKey('roster-first-date')),
      );
      await tester.drag(find.byType(ListView).first, const Offset(0, 120));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('roster-first-date')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const ValueKey('confirm-roster-dates')),
      );
      await tester.tap(find.byKey(const ValueKey('confirm-roster-dates')));
      await tester.pumpAndSettle();
      await selectRosterStaffRow(tester, 'Person One');
      await showBuildRosterReview(tester);
      await openImportSection(tester, 'smart-import-group-coworkers');
      expect(find.text('1 coworker in reviewed roster'), findsNWidgets(2));
      await openImportSection(tester, 'smart-import-group-issues');
      expect(find.text('Check shift codes'), findsWidgets);
      expect(await repository.getItems(), hasLength(2));
      await excludeAllUnresolvedRosterCells(tester);

      await tester.tap(find.byKey(const ValueKey('smart-import-save-changes')));
      await tester.pumpAndSettle();

      final applied = await repository.getItems();
      expect(applied, hasLength(2));
      expect(applied.map((item) => item.id).toSet(), {
        morning.id,
        afternoon.id,
      });
      expect(applied.map((item) => item.title).toSet(), {
        morning.title,
        afternoon.title,
      });
      expect(applied.map((item) => item.coworkers.single).toSet(), {
        'Synthetic Coworker',
      });
    },
  );

  testWidgets('ambiguous roster shift matches stay unselected', (tester) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final today = DateTime.now();
    final nextDay = DateTime(today.year, today.month, today.day + 1);
    final followingDay = DateTime(today.year, today.month, today.day + 2);
    final tokens = [
      for (final entry in [
        (today.day, .20),
        (nextDay.day, .40),
        (followingDay.day, .60),
      ])
        {
          'text': '${entry.$1}',
          'left': entry.$2 - .02,
          'top': .10,
          'right': entry.$2 + .02,
          'bottom': .12,
          'page': 0,
        },
      {
        'text': 'Person One',
        'left': .02,
        'top': .20,
        'right': .12,
        'bottom': .22,
        'page': 0,
        'confidence': .99,
      },
      {
        'text': 'A1',
        'left': .18,
        'top': .20,
        'right': .22,
        'bottom': .22,
        'page': 0,
      },
    ];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(fileChannel, (call) async {
          expect(call.method, 'openImport');

          return {
            'name': 'synthetic-ambiguous-roster.pdf',
            'text': 'Synthetic roster table',
            'tokens': jsonEncode(tokens),
          };
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, null);
    });
    await WorkCodeLegendRepository(database).save(
      const WorkCodeLegend(
        id: 'a1',
        code: 'A1',
        employer: 'Synthetic employer',
        startMinute: 360,
        endMinute: 540,
      ),
    );
    for (final date in [
      CivilDate(today.year, today.month, today.day),
      CivilDate(nextDay.year, nextDay.month, nextDay.day),
      CivilDate(followingDay.year, followingDay.month, followingDay.day),
    ]) {
      for (final suffix in ['one', 'two']) {
        await ScheduleRepository(database).save(
          ScheduleItem(
            id: 'synthetic-duplicate-shift-$date-$suffix',
            kind: ScheduleKind.work,
            workCategory: WorkCategory.shift,
            title: 'Saved shift $suffix',
            startDate: date,
            timeZoneId: 'America/Barbados',
            code: 'A1',
            employerName: 'Synthetic employer',
            intervals: [
              EventInterval.sameDay(startMinute: 360, endMinute: 540),
            ],
          ),
        );
      }
    }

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
    await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');

    await tester.tap(find.text('Choose a file'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, -700));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('roster-first-date')));
    await tester.drag(find.byType(ListView).first, const Offset(0, 120));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('roster-first-date')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('confirm-roster-dates')),
    );
    await tester.tap(find.byKey(const ValueKey('confirm-roster-dates')));
    await tester.pumpAndSettle();
    await selectRosterStaffRow(tester, 'Person One');
    await showBuildRosterReview(tester);
    final scheduleGroup = find.byKey(
      const ValueKey('smart-import-group-schedule'),
    );
    await openImportSection(tester, 'smart-import-group-schedule');
    final row = tester.widget<CheckboxListTile>(
      find
          .descendant(
            of: scheduleGroup,
            matching: find.byType(CheckboxListTile),
          )
          .first,
    );
    expect(row.value, isFalse);
    expect(row.onChanged, isNull);
    row.onChanged?.call(true);
    await tester.pumpAndSettle();
    await openImportSection(tester, 'smart-import-group-issues');
    expect(
      find.text('Ambiguous saved matches need a decision.'),
      findsOneWidget,
    );
    expect(
      find.text('Ambiguous saved matches need a decision.'),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('smart-import-save-changes')),
      findsNothing,
    );
    expect(await ScheduleRepository(database).getItems(), hasLength(6));
  });

  testWidgets('OCR reimport under a new filename is flagged and unchecked', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    var openCount = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(fileChannel, (call) async {
          expect(call.method, 'openImport');
          openCount++;
          return {
            'name': openCount == 1
                ? 'synthetic-exams.pdf'
                : 'renamed-exams.pdf',
            'text': examOcrText,
          };
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, null);
    });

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

    await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
    await tester.tap(find.text('Choose a file'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, -800));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Save changes'));
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();

    await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
    await tester.tap(find.text('Choose a file'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, -800));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('Already saved with no schedule changes'),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('smart-import-save-changes')),
      findsNothing,
    );
    expect(await ScheduleRepository(database).getItems(), hasLength(1));
  });

  testWidgets('OCR reimport matches a previously saved legacy ID', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    await ScheduleRepository(database).save(
      ScheduleItem(
        id: 'legacy-filename-derived-ocr-id',
        kind: ScheduleKind.deadline,
        deadlineType: DeadlineType.examination,
        title: 'Introductory Biology',
        code: 'BIOL1100',
        startDate: const CivilDate(2026, 12, 4),
        intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 660)],
        timeZoneId: 'America/Barbados',
        importProvenance: ScheduleImportProvenance(
          format: 'exam-timetable-ocr',
          uid: 'legacy-line-0-hash',
          sourceName: 'original-exams.pdf',
          sourceText: examOcrText,
          importedAt: DateTime.utc(2026, 11, 8),
        ),
      ),
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(fileChannel, (call) async {
          expect(call.method, 'openImport');
          return {'name': 'renamed-exams.pdf', 'text': examOcrText};
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, null);
    });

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
    await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
    await tester.tap(find.text('Choose a file'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, -800));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('Already saved with no schedule changes'),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('smart-import-save-changes')),
      findsNothing,
    );
    expect(await ScheduleRepository(database).getItems(), hasLength(1));
  });

  testWidgets('reviewing an imported weekly event preserves its recurrence', (
    tester,
  ) async {
    const weekly = '''BEGIN:VCALENDAR
VERSION:2.0
PRODID:-//Shift Study Test//EN
BEGIN:VEVENT
DTSTAMP:20261106T120000Z
UID:weekly-review@example.test
DTSTART;TZID=America/Barbados:20261109T090000
DTEND;TZID=America/Barbados:20261109T100000
RRULE:FREQ=WEEKLY;BYDAY=MO,WE;COUNT=6
EXDATE;TZID=America/Barbados:20261111T090000
SUMMARY:Weekly review class
END:VEVENT
END:VCALENDAR''';
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(fileChannel, (call) async {
          expect(call.method, 'openImport');
          return {
            'name': 'weekly-review.ics',
            'bytes': Uint8List.fromList(utf8.encode(weekly)),
          };
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, null);
    });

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
    await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
    await tester.tap(find.text('Choose a file'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, -800));
    await tester.pumpAndSettle();

    expect(find.textContaining('Repeats weekly on Mon, Wed'), findsOneWidget);
    expect(await ScheduleRepository(database).getItems(), isEmpty);
    await tester.drag(find.byType(ListView), const Offset(0, -500));
    await tester.pumpAndSettle();
    final edit = find.byTooltip(
      RegExp(r'^Review or correct Weekly review class · '),
    );
    await tester.ensureVisible(edit);
    await tester.tap(edit);
    await tester.pumpAndSettle();
    expect(find.textContaining('Repeat pattern'), findsOneWidget);
    await tester.ensureVisible(find.text('Save review'));
    await tester.tap(find.text('Save review'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Save changes'));
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    final saved = (await ScheduleRepository(database).getItems()).single;
    expect(saved.recurrence?.weekdays, {DateTime.monday, DateTime.wednesday});
    expect(saved.recurrence?.until, CivilDate(2026, 11, 25));
    expect(saved.recurrence?.exceptionDates, {CivilDate(2026, 11, 11)});
  });

  testWidgets('CSV import previews and saves only after confirmation', (
    tester,
  ) async {
    const csv = '''date,title,category,start,end,time_zone,location
2026-11-10,Chemistry lecture,class,09:00,10:00,America/Barbados,Science 101
''';
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(fileChannel, (call) async {
          expect(call.method, 'openImport');
          return {
            'name': 'classes.csv',
            'bytes': Uint8List.fromList(utf8.encode(csv)),
          };
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, null);
    });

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
    await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
    await tester.tap(find.text('Choose a file'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, -800));
    await tester.pumpAndSettle();

    expect(find.text('Chemistry lecture'), findsOneWidget);
    expect(find.textContaining('classes.csv'), findsOneWidget);
    expect(await ScheduleRepository(database).getItems(), isEmpty);
    await tester.drag(find.byType(ListView), const Offset(0, -900));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();

    final items = await ScheduleRepository(database).getItems();
    expect(items, hasLength(1));
    expect(items.single.kind, ScheduleKind.classSession);
    expect(items.single.title, 'Chemistry lecture');
    expect(items.single.startDate, CivilDate(2026, 11, 10));
    expect(items.single.intervals.single.startMinute, 9 * 60);
    expect(items.single.location, 'Science 101');
    expect(items.single.importProvenance!.format, 'Shift & Study CSV v1');
    expect(items.single.importProvenance!.sourceName, 'classes.csv');

    await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
    await tester.tap(find.text('Choose a file'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, -900));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Already saved with no schedule changes'),
      findsOneWidget,
    );
    expect(find.textContaining('none selected'), findsOneWidget);
    expect(
      (await ScheduleRepository(database).getItems()).single.title,
      'Chemistry lecture',
    );
  });

  testWidgets(
    'new imported timed shifts get a 30-minute reminder and permission failure does not undo the import',
    (tester) async {
      var csv = '''date,title,category,start,end,time_zone
2026-12-20,Sample imported shift,shift,09:00,17:00,America/Barbados
''';
      final previousPlatform = debugDefaultTargetPlatformOverride;
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = previousPlatform);
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      const draftChannel = MethodChannel('app.shiftstudy/import_draft');
      String? draft;
      final binary = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      binary.setMockMethodCallHandler(draftChannel, (call) async {
        switch (call.method) {
          case 'load':
            return draft;
          case 'save':
            draft = call.arguments as String;
            return true;
          case 'clear':
            draft = null;
            return true;
        }
        throw MissingPluginException();
      });
      addTearDown(() => binary.setMockMethodCallHandler(draftChannel, null));
      final reminders = _ImportReminderService(permissionGranted: false);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, (call) async {
            expect(call.method, 'openImport');
            return {
              'name': 'synthetic-shifts.csv',
              'bytes': Uint8List.fromList(utf8.encode(csv)),
            };
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(fileChannel, null),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            scheduleDatabaseProvider.overrideWithValue(database),
            deviceTimeZoneIdProvider.overrideWith(
              (ref) async => 'America/Barbados',
            ),
            localReminderServiceProvider.overrideWithValue(reminders),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: SettingsPage(mode: ScheduleMode.workAndSchool),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> importAndSave() async {
        await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
        await tester.tap(find.text('Choose a file'));
        await tester.pumpAndSettle();
        final history = find.widgetWithIcon(IconButton, Icons.history_rounded);
        expect(tester.widget<IconButton>(history).onPressed, isNotNull);
        final save = find.byKey(const ValueKey('smart-import-save-changes'));
        await tester.ensureVisible(save);
        await tester.pump(const Duration(milliseconds: 600));
        expect(draft, isNotNull);
        final requests = reminders.permissionRequests;
        final gate = reminders.permissionGate = Completer<void>();
        await tester.tap(save);
        await tester.pump();
        expect(find.text('Saving changes…'), findsOneWidget);
        expect(tester.widget<IconButton>(history).onPressed, isNull);
        for (var i = 0; i < 20 && reminders.permissionRequests == requests; i++) {
          await tester.pump(const Duration(milliseconds: 20));
        }
        expect(reminders.permissionRequests, requests + 1);
        expect(draft, isNull, reason: 'commit must retire draft before permission');
        gate.complete();
        await tester.pumpAndSettle();
        expect(save, findsNothing);
      }

      await importAndSave();
      var saved = await ScheduleRepository(database).getItems();
      expect(saved, hasLength(1));
      expect(saved.single.title, 'Sample imported shift');
      expect(saved.single.reminderMinutesBefore, 30);
      expect(reminders.permissionRequests, 1);
      const counts = 'Added 1, replaced 0, skipped 0.';
      expect(
        find.widgetWithText(
          SnackBar,
          '$counts\nEnable notifications to receive shift reminders.',
        ),
        findsOneWidget,
      );
      final messenger = ScaffoldMessenger.of(
        tester.element(find.byType(SettingsPage)),
      );
      messenger.removeCurrentSnackBar();
      await tester.pumpAndSettle();

      reminders.permissionGranted = true;
      csv = '''date,title,category,start,end,time_zone
2026-12-21,Second imported shift,shift,09:00,17:00,America/Barbados
''';
      await importAndSave();

      saved = await ScheduleRepository(database).getItems();
      expect(saved, hasLength(2));
      expect(
        saved
            .singleWhere((item) => item.title == 'Second imported shift')
            .reminderMinutesBefore,
        30,
      );
      expect(reminders.permissionRequests, 2);
      expect(find.widgetWithText(SnackBar, counts), findsOneWidget);
      messenger.removeCurrentSnackBar();
      await tester.pumpAndSettle();
      expect(
        reminders.reconciledItems.any(
          (items) => items.any(
            (item) =>
                item.title == 'Second imported shift' &&
                item.reminderMinutesBefore == 30,
          ),
        ),
        isTrue,
      );
      // A silent batch must not prompt again or change the previous shifts.
      csv = '''date,title,category,start,end,time_zone
2032-03-02,Quiet shift,shift,09:00,13:00,UTC
2032-03-03,Another quiet shift,shift,09:00,13:00,UTC
''';
      await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
      await tester.tap(find.text('Choose a file'));
      await tester.pumpAndSettle();
      final toggle = find.byKey(const Key('import-shift-reminders'));
      expect(toggle, findsOneWidget);
      await tester.ensureVisible(toggle);
      await tester.pumpAndSettle();
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      final save = find.byKey(const ValueKey('smart-import-save-changes'));
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      final all = await ScheduleRepository(database).getItems();
      expect(all, hasLength(4));
      for (final item in all) {
        expect(
          item.reminderMinutesBefore,
          item.startDate.year == 2032 ? null : 30,
        );
      }
      expect(reminders.permissionRequests, 2);
      messenger.removeCurrentSnackBar();
      await tester.pumpAndSettle();

      // Permission was granted, so a setup error needs different guidance.
      reminders.failSetup = true;
      csv = '''date,title,category,start,end,time_zone
2032-03-04,Fourth batch shift,shift,09:00,13:00,UTC
''';
      await importAndSave();
      expect(await ScheduleRepository(database).getItems(), hasLength(5));
      expect(
        find.widgetWithText(
          SnackBar,
          '$counts\nShift reminders could not be set up.',
        ),
        findsOneWidget,
      );
      debugDefaultTargetPlatformOverride = previousPlatform;
    },
  );

  testWidgets(
    'roster day off with a new source ID is matched to the saved day',
    (tester) async {
      var csv = '''source_id,date,title,category,code,employer,notes
roster-first,2026-11-17,Example Employer - Day off,day_off,X,,New roster
''';
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, (call) async {
            expect(call.method, 'openImport');
            return {
              'name': 'roster.csv',
              'bytes': Uint8List.fromList(utf8.encode(csv)),
            };
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(fileChannel, null);
      });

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

      Future<void> openAndReviewRoster() async {
        await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
        await tester.tap(find.text('Choose a file'));
        await tester.pumpAndSettle();
        await tester.drag(find.byType(ListView), const Offset(0, -800));
        await tester.pumpAndSettle();
      }

      await openAndReviewRoster();
      await tester.ensureVisible(find.text('Save changes'));
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      final original = (await ScheduleRepository(database).getItems()).single;
      expect(original.employerName, isNull);

      csv = '''source_id,date,title,category,code,employer,notes
roster-revised,2026-11-17,Example Employer - Day off,day_off,X,Example Employer,New roster
''';
      await openAndReviewRoster();

      expect(find.textContaining('none selected'), findsOneWidget);
      expect(
        find.textContaining('Changed since saved: employer'),
        findsOneWidget,
      );
      expect(
        (await ScheduleRepository(database).getItems()).single.employerName,
        isNull,
      );

      await tester.tap(find.byType(CheckboxListTile).last);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byType(SwitchListTile));
      await tester.drag(find.byType(ListView), const Offset(0, -350));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(SwitchListTile));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListView), const Offset(0, 1000));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Save changes'));
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Replace matching'));
      await tester.pumpAndSettle();

      final replaced = await ScheduleRepository(database).getItems();
      expect(replaced, hasLength(1));
      expect(replaced.single.id, original.id);
      expect(replaced.single.employerName, 'Example Employer');
    },
  );

  testWidgets('work CSV details can be corrected before they are saved', (
    tester,
  ) async {
    const csv = '''date,title,category,start,end,time_zone,employer,code,reporting_instruction,supervisor_name,supervisor_phone,contact_name,contact_phone
2026-11-10,Sample work shift,shift,21:00,05:00,America/Barbados,Synthetic Employer,S1,Original reporting text,Synthetic supervisor,+1 246 555 0100,Synthetic operations desk,+1 246 555 0101
''';
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    await WorkCodeLegendRepository(database).save(
      const WorkCodeLegend(
        id: 'synthetic-import-legend',
        employer: 'Synthetic Employer',
        code: 'S1',
        meaning: 'Legend-derived synthetic duty',
      ),
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(fileChannel, (call) async {
          expect(call.method, 'openImport');
          return {
            'name': 'sample-work.csv',
            'bytes': Uint8List.fromList(utf8.encode(csv)),
          };
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, null);
    });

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
    await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
    await tester.tap(find.text('Choose a file'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, -800));
    await tester.pumpAndSettle();
    expect(find.text('Sample work shift'), findsOneWidget);
    expect(await ScheduleRepository(database).getItems(), isEmpty);

    await tester.drag(find.byType(ListView), const Offset(0, -900));
    await tester.pumpAndSettle();
    final edit = find.byTooltip(
      RegExp(r'^Review or correct Sample work shift · '),
    );
    await tester.ensureVisible(edit);
    final button = find.ancestor(of: edit, matching: find.byType(IconButton));
    expect(tester.getSize(button).shortestSide, greaterThanOrEqualTo(48));
    expect(find.text('Review or correct'), findsNothing);
    await tester.tap(edit);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('import-event-code')));
    await tester.enterText(
      find.byKey(const ValueKey('import-event-code')),
      'SYNTH-2',
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey('import-code-meaning')),
    );
    expect(
      tester
          .widget<TextFormField>(
            find.byKey(const ValueKey('import-code-meaning')),
          )
          .controller!
          .text,
      'Legend-derived synthetic duty',
    );
    await tester.enterText(
      find.byKey(const ValueKey('import-code-meaning')),
      'Corrected sample meaning',
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey('import-reporting-instruction')),
    );
    await tester.enterText(
      find.byKey(const ValueKey('import-reporting-instruction')),
      'Corrected reporting text',
    );
    for (final (key, value) in [
      ('import-supervisor-name', 'Corrected synthetic supervisor'),
      ('import-supervisor-phone', '+1 246 555 0102'),
      ('import-contact-name', 'Corrected synthetic desk'),
      ('import-contact-phone', '+1 246 555 0103'),
    ]) {
      final field = find.byKey(ValueKey(key));
      await tester.ensureVisible(field);
      await tester.enterText(field, value);
    }
    await tester.ensureVisible(find.text('Save review'));
    await tester.tap(find.text('Save review'));
    await tester.pumpAndSettle();

    await tester.drag(find.byType(ListView), const Offset(0, -700));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();

    final saved = (await ScheduleRepository(database).getItems()).single;
    expect(saved.code, 'SYNTH-2');
    expect(saved.codeMeaning, 'Corrected sample meaning');
    expect(saved.reportingInstruction, 'Corrected reporting text');
    expect(saved.supervisorName, 'Corrected synthetic supervisor');
    expect(saved.supervisorPhone, '+1 246 555 0102');
    expect(saved.contactName, 'Corrected synthetic desk');
    expect(saved.contactPhone, '+1 246 555 0103');
    expect(saved.intervals.single.endDayOffset, 1);
  });

  testWidgets(
    'changed CSV source rows are compared and replace only on confirmation',
    (tester) async {
      const oldCsv = '''source_id,date,title,category,start,end,time_zone
WORK-001,2026-11-10,Sample work shift,shift,09:00,17:00,America/Barbados
''';
      const updatedCsv = '''source_id,date,title,category,start,end,time_zone
WORK-001,2026-11-11,Sample work shift revised,shift,10:00,18:00,America/Barbados
''';
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      final parsedOriginal = (await const CsvScheduleImportParser().parse(
        oldCsv,
        sourceName: 'roster.csv',
      )).proposals.single.item;
      final original = parsedOriginal.copyWith(
        reminderMinutesBefore: 15,
        notes: 'Bring access card',
        contactName: 'Service desk',
        contactPhone: '5550100',
      );
      await ScheduleRepository(database).save(original);

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, (call) async {
            expect(call.method, 'openImport');
            return {
              'name': 'roster.csv',
              'bytes': Uint8List.fromList(utf8.encode(updatedCsv)),
            };
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(fileChannel, null);
      });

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
      await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
      await tester.tap(find.text('Choose a file'));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListView), const Offset(0, -1000));
      await tester.pumpAndSettle();

      expect(find.text('Sample work shift revised'), findsOneWidget);
      expect(
        find.textContaining('Changed since saved: title, date, time'),
        findsOneWidget,
      );
      expect(
        (await ScheduleRepository(database).getItems()).single.title,
        'Sample work shift',
      );

      await tester.tap(find.byType(CheckboxListTile).last);
      await tester.pumpAndSettle();
      expect(find.text('1 matched · keeping saved events'), findsOneWidget);
      await tester.ensureVisible(find.byType(SwitchListTile));
      await tester.pumpAndSettle();
      await tester.tap(
        find.ancestor(
          of: find.text('Replace matching saved events'),
          matching: find.byType(SwitchListTile),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('1 to replace after confirmation'), findsOneWidget);
      await tester.drag(find.byType(ListView), const Offset(0, -700));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      expect(find.text('Replace saved events?'), findsOneWidget);
      expect(
        (await ScheduleRepository(database).getItems()).single.title,
        'Sample work shift',
      );
      await tester.tap(find.text('Replace matching'));
      await tester.pumpAndSettle();

      final replaced = await ScheduleRepository(database).getItems();
      expect(replaced, hasLength(1));
      expect(replaced.single.id, original.id);
      expect(replaced.single.title, 'Sample work shift revised');
      expect(replaced.single.startDate, CivilDate(2026, 11, 11));
      expect(replaced.single.intervals.single.startMinute, 10 * 60);
      expect(replaced.single.reminderMinutesBefore, 15);
      expect(replaced.single.notes, 'Bring access card');
      expect(replaced.single.contactName, 'Service desk');
      expect(replaced.single.contactPhone, '5550100');
    },
  );

  testWidgets('failed replacement keeps completed work and import review', (
    tester,
  ) async {
    const originalCsv = '''source_id,date,title,category,start,end,time_zone
WORK-SAVED,2026-11-10,Saved shift,shift,09:00,17:00,America/Barbados
''';
    const changedCsv = '''source_id,date,title,category,start,end,time_zone
WORK-SAVED,2026-11-10,Changed roster shift,shift,10:00,18:00,America/Barbados
''';
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final saved =
        (await const CsvScheduleImportParser().parse(
          originalCsv,
          sourceName: 'roster.csv',
        )).proposals.single.item.copyWith(
          isCompleted: true,
          actualIntervals: [
            EventInterval.sameDay(startMinute: 9 * 60, endMinute: 17 * 60),
          ],
        );
    await ScheduleRepository(database).save(saved);

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(fileChannel, (call) async {
          expect(call.method, 'openImport');
          return {
            'name': 'roster.csv',
            'bytes': Uint8List.fromList(utf8.encode(changedCsv)),
          };
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, null);
    });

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
    await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
    await tester.tap(find.text('Choose a file'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, -1000));
    await tester.pumpAndSettle();
    expect(find.text('Changed roster shift'), findsOneWidget);
    expect(find.text('No changes selected'), findsOneWidget);
    expect(find.text('No new changes found'), findsNothing);
    await tester.tap(find.byType(CheckboxListTile).last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, -700));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Replace matching'));
    await tester.pumpAndSettle();

    expect(find.textContaining('completed or tracked work'), findsOneWidget);
    expect(find.text('Changed roster shift'), findsOneWidget);
    final after = (await ScheduleRepository(database).getItems()).single;
    expect(after.id, saved.id);
    expect(after.title, 'Saved shift');
    expect(after.isCompleted, isTrue);
    expect(after.actualIntervals, saved.actualIntervals);
  });

  testWidgets('CSV split intervals stay together during review and save', (
    tester,
  ) async {
    const csv = '''source_id,date,title,category,start,end,time_zone
WORK-SPLIT-7,2026-11-10,Sample work shift,shift,09:00,12:00,America/Barbados
WORK-SPLIT-7,2026-11-10,Sample work shift,shift,14:00,18:00,America/Barbados
''';
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(fileChannel, (call) async {
          expect(call.method, 'openImport');
          return {
            'name': 'split-roster.csv',
            'bytes': Uint8List.fromList(utf8.encode(csv)),
          };
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, null);
    });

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
    await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
    await tester.tap(find.text('Choose a file'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, -800));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('9:00 AM – 12:00 PM · 2:00 PM – 6:00 PM'),
      findsOneWidget,
    );
    expect(await ScheduleRepository(database).getItems(), isEmpty);
    await tester.drag(find.byType(ListView), const Offset(0, -700));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();

    final imported = await ScheduleRepository(database).getItems();
    expect(imported, hasLength(1));
    expect(imported.single.intervals, hasLength(2));
    expect(imported.single.intervals[0].startMinute, 9 * 60);
    expect(imported.single.intervals[0].endMinute, 12 * 60);
    expect(imported.single.intervals[1].startMinute, 14 * 60);
    expect(imported.single.intervals[1].endMinute, 18 * 60);
  });

  testWidgets('cancel during saved shift matching keeps the mapped file', (
    tester,
  ) async {
    const csv =
        'date,Duty name,category,start,end,time_zone\n'
        '2030-01-07,Synthetic shift,shift,09:00,17:00,UTC\n';
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final repository = _DelayedScheduleRepository(database);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var pickerCalls = 0;
    messenger.setMockMethodCallHandler(fileChannel, (call) async {
      expect(call.method, 'openImport');
      pickerCalls++;
      return {
        'name': 'synthetic-roster.csv',
        'bytes': Uint8List.fromList(utf8.encode(csv)),
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(fileChannel, null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          scheduleDatabaseProvider.overrideWithValue(database),
          scheduleRepositoryProvider.overrideWithValue(repository),
        ],
        child: const MaterialApp(home: ScheduleImportPage()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose a file'));
    await tester.pumpAndSettle();
    final title = find.byKey(const ValueKey('column-map-title'));
    await tester.ensureVisible(title);
    await tester.tap(title);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Duty name').last);
    await tester.pumpAndSettle();

    final preview = find.byKey(const Key('smart-import-map-columns-continue'));
    await tester.ensureVisible(preview);
    await tester.tap(preview);
    await tester.pump();
    expect(repository.reads, 1);
    final cancel = find.text('Cancel processing');
    await tester.ensureVisible(cancel);
    await tester.tap(cancel);
    await tester.pump();
    expect(
      find.text('Stopping after the current document read.'),
      findsOneWidget,
    );
    repository.allowRead.complete();
    await tester.pumpAndSettle();
    expect(find.text('Review before applying changes'), findsNothing);
    expect(find.text('Match your roster columns'), findsOneWidget);
    expect(await ScheduleRepository(database).getItems(), isEmpty);

    await tester.ensureVisible(preview);
    await tester.pumpAndSettle();
    await tester.tap(preview);
    await tester.pumpAndSettle();
    expect(find.text('Synthetic shift'), findsOneWidget);
    expect(repository.reads, 2);
    expect(pickerCalls, 1);
    expect(await ScheduleRepository(database).getItems(), isEmpty);
  });

  testWidgets('similar long roster headings remain distinct at large text', (
    tester,
  ) async {
    const first = 'Work assignment description original';
    const second = 'Work assignment description revised';
    const csv =
        'date,$first,$second,category,start,end,time_zone\n'
        '2030-01-07,Previous task,Selected task,shift,09:00,17:00,UTC\n';
    final db = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(fileChannel, (call) async {
      expect(call.method, 'openImport');
      return {
        'name': 'roster.csv',
        'bytes': Uint8List.fromList(utf8.encode(csv)),
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(fileChannel, null));
    await tester.binding.setSurfaceSize(const Size(320, 850));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [scheduleDatabaseProvider.overrideWithValue(db)],
        child: const MaterialApp(home: ScheduleImportPage()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose a file'));
    await tester.pumpAndSettle();
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    final title = find.byKey(const ValueKey('column-map-title'));
    await tester.scrollUntilVisible(
      title,
      300,
      scrollable: find
          .descendant(
            of: find.byKey(const ValueKey('smart-import-column-mapping-list')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    await tester.tap(title);
    await tester.pumpAndSettle();
    void checkLabel(Finder label) {
      final paragraph = tester.renderObject<RenderParagraph>(label);
      expect(paragraph.didExceedMaxLines, isFalse);
    }

    checkLabel(find.text(first).last);
    checkLabel(find.text(second).last);
    await tester.tap(find.text(second).last);
    await tester.pumpAndSettle();
    checkLabel(find.descendant(of: title, matching: find.text(second)));
    final preview = find.byKey(const Key('smart-import-map-columns-continue'));
    await tester.ensureVisible(preview);
    await tester.pumpAndSettle();
    await tester.tap(preview);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Selected task'),
      300,
      scrollable: find
          .descendant(
            of: find.byKey(const ValueKey('smart-import-list')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(find.text('Selected task'), findsOneWidget);
    expect(await ScheduleRepository(db).getItems(), isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
    expect(tester.takeException(), isNull);
  });

  testWidgets('alternate roster headings can be mapped before review', (
    tester,
  ) async {
    const csv = '''Work day,Duty name,Duty type,Clock in,Clock out,Zone,Roster,Supervisor,Supervisor phone,Contact,Contact phone
2026-11-18,Synthetic ramp shift,shift,10:00,17:00,America/Barbados,AC,Synthetic supervisor,+12465550100,Synthetic desk,+12465550101
''';
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(fileChannel, (call) async {
          expect(call.method, 'openImport');
          return {
            'name': 'synthetic-roster.csv',
            'bytes': Uint8List.fromList(utf8.encode(csv)),
          };
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, null),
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
    await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
    await tester.tap(find.text('Choose a file'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView).first, const Offset(0, -500));
    await tester.pumpAndSettle();
    expect(find.text('Match your roster columns'), findsOneWidget);
    expect(await ScheduleRepository(database).getItems(), isEmpty);

    Future<void> choose(String field, String header) async {
      await tester.drag(find.byType(ListView).first, const Offset(0, -650));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(ValueKey('column-map-$field')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('column-map-$field')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(header).last);
      await tester.pumpAndSettle();
    }

    await choose('date', 'Work day');
    await choose('title', 'Duty name');
    await choose('category', 'Duty type');
    await tester.ensureVisible(find.text('Optional fields'));
    await tester.tap(find.text('Optional fields'));
    await tester.pumpAndSettle();
    await choose('start', 'Clock in');
    await choose('end', 'Clock out');
    await choose('time_zone', 'Zone');
    await choose('code', 'Roster');
    await choose('supervisor_name', 'Supervisor');
    await choose('supervisor_phone', 'Supervisor phone');
    await choose('contact_name', 'Contact');
    await choose('contact_phone', 'Contact phone');
    final mapContinue = find.byKey(
      const ValueKey('smart-import-map-columns-continue'),
    );
    await tester.drag(
      find.byKey(const ValueKey('smart-import-column-mapping-list')),
      const Offset(0, -500),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(mapContinue);
    await tester.tap(mapContinue);
    await tester.pumpAndSettle();

    expect(find.text('Synthetic ramp shift'), findsOneWidget);
    expect(await ScheduleRepository(database).getItems(), isEmpty);
    await tester.ensureVisible(find.text('Save changes'));
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    final saved = (await ScheduleRepository(database).getItems()).single;
    expect(saved.code, 'AC');
    expect(saved.supervisorName, 'Synthetic supervisor');
    expect(saved.supervisorPhone, '+12465550100');
    expect(saved.contactName, 'Synthetic desk');
    expect(saved.contactPhone, '+12465550101');
    expect(saved.importProvenance!.sourceName, 'synthetic-roster.csv');
  });

  testWidgets('employee roster asks for one staff row before reviewing', (
    tester,
  ) async {
    const csv = '''date,title,category,start,end,time_zone,employee
2026-11-24,Owner shift,shift,09:00,17:00,America/Barbados,Synthetic Owner
2026-11-24,Other staff shift,shift,10:00,18:00,America/Barbados,Synthetic Coworker
2026-11-25,Owner exam,examination,13:00,15:00,America/Barbados,Synthetic Owner
''';
    final parsed = await const CsvScheduleImportParser().parse(
      csv,
      sourceName: 'synthetic-employee-roster.csv',
      selectedEmployeeName: 'Synthetic Owner',
    );
    expect(parsed.proposals.map((proposal) => proposal.item.title), [
      'Owner shift',
      'Owner exam',
    ]);
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(fileChannel, (call) async {
          expect(call.method, 'openImport');
          return {
            'name': 'synthetic-employee-roster.csv',
            'bytes': Uint8List.fromList(utf8.encode(csv)),
          };
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, null),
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
    await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
    await tester.tap(find.text('Choose a file'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView).first, const Offset(0, -700));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Match columns and preview'));
    await tester.tap(find.text('Match columns and preview'));
    await tester.pumpAndSettle();

    expect(find.text('Choose your name'), findsOneWidget);
    expect(
      find.textContaining('Choose the employee whose shifts belong'),
      findsOneWidget,
    );
    expect(await ScheduleRepository(database).getItems(), isEmpty);
    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();
    expect(find.text('Match your roster columns'), findsOneWidget);
    expect(
      tester
          .widget<DropdownButtonFormField<String>>(
            find.byKey(const ValueKey('column-map-date')),
          )
          .initialValue,
      'date',
    );
    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();
    final resumeMapping = find.byKey(
      const ValueKey('smart-import-resume-column-mapping'),
    );
    expect(resumeMapping, findsOneWidget);
    await tester.tap(resumeMapping);
    await tester.pumpAndSettle();
    expect(find.text('synthetic-employee-roster.csv'), findsOneWidget);
    expect(
      tester
          .widget<DropdownButtonFormField<String>>(
            find.byKey(const ValueKey('column-map-date')),
          )
          .initialValue,
      'date',
    );
    final mapContinue = find.byKey(
      const ValueKey('smart-import-map-columns-continue'),
    );
    await tester.drag(
      find.byKey(const ValueKey('smart-import-column-mapping-list')),
      const Offset(0, -500),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(mapContinue);
    await tester.tap(mapContinue);
    await tester.pumpAndSettle();
    expect(find.text('Choose your name'), findsOneWidget);

    final employeeOption = find.byKey(
      const ValueKey('smart-import-employee-Synthetic Owner'),
    );
    await tester.scrollUntilVisible(
      employeeOption,
      120,
      scrollable: find
          .descendant(
            of: find.byKey(const ValueKey('smart-import-employee-list')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.drag(
      find.byKey(const ValueKey('smart-import-employee-list')),
      const Offset(0, -180),
    );
    await tester.pumpAndSettle();
    await tester.tap(employeeOption);
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('smart-import-continue-employee')),
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey('smart-import-continue-employee')),
    );
    await tester.tap(
      find.byKey(const ValueKey('smart-import-continue-employee')),
    );
    await tester.pumpAndSettle();

    await openImportSection(tester, 'smart-import-group-schedule');
    final studyGroup = find.byKey(
      const ValueKey('smart-import-group-study-calendar'),
    );
    await tester.scrollUntilVisible(
      studyGroup,
      220,
      scrollable: find
          .descendant(
            of: find.byKey(const ValueKey('smart-import-list')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await openImportSection(tester, 'smart-import-group-study-calendar');

    expect(
      find.text('Owner shift'),
      findsOneWidget,
      reason: tester
          .widgetList<Text>(find.byType(Text))
          .map((e) => e.data)
          .join(' | '),
    );
    expect(find.text('Owner exam'), findsOneWidget);
    expect(find.text('Other staff shift'), findsNothing);
    expect(await ScheduleRepository(database).getItems(), isEmpty);
    await tester.ensureVisible(find.text('Save changes'));
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    final saved = await ScheduleRepository(database).getItems();
    expect(saved.map((item) => item.title), ['Owner shift', 'Owner exam']);
  });

  testWidgets('roster row name can be corrected before coworker matching', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    const csv = '''Employee,2026-12-01,2026-12-02,2026-12-03
Synthetic Agent,A1,A1,OFF
Synthetik Coworker,A1,A1,A1
''';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(fileChannel, (call) async {
          expect(call.method, 'openImport');
          return {
            'name': 'synthetic-corrected-name-roster.csv',
            'bytes': Uint8List.fromList(utf8.encode(csv)),
          };
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, null),
    );
    await WorkCodeLegendRepository(database).save(
      const WorkCodeLegend(
        id: 'synthetic-a1-correction',
        employer: 'Synthetic employer',
        code: 'A1',
        assignmentDetails: 'Synthetic work shift',
        timeWindows: [WorkCodeTimeWindow(startMinute: 360, endMinute: 540)],
      ),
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
    await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
    await tester.tap(find.text('Choose a file'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    await selectRosterStaffRow(tester, 'Synthetic Agent');
    final staffSearch = find.byKey(const ValueKey('roster-staff-search'));
    await tester.enterText(staffSearch, '');
    await tester.pumpAndSettle();

    final correctName = find.byKey(
      const ValueKey('correct-roster-staff-name-1'),
    );
    expect(correctName, findsOneWidget);
    await tester.ensureVisible(correctName);
    await tester.tap(correctName);
    await tester.pumpAndSettle();
    final nameField = find.byKey(
      const ValueKey('roster-staff-name-correction'),
    );
    expect(nameField, findsOneWidget);
    await tester.enterText(nameField, 'Synthetic Coworker');
    await tester.tap(
      find.byKey(const ValueKey('save-roster-staff-name-correction')),
    );
    await tester.pumpAndSettle();

    expect(find.text('Synthetic Coworker'), findsOneWidget);
    await showBuildRosterReview(tester);
    await openImportSection(tester, 'smart-import-group-schedule');
    expect(find.text('Coworkers: Synthetic Coworker'), findsNWidgets(2));
    expect(find.textContaining('Synthetik Coworker'), findsNothing);
    expect(await ScheduleRepository(database).getItems(), isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('employee picker disambiguates duplicate names by staff ID', (
    tester,
  ) async {
    const csv = '''date,title,category,start,end,time_zone,employee,employee_id
2026-11-24,Selected employee shift,shift,09:00,17:00,America/Barbados,Alex Lee,STAFF-1
2026-11-24,Same-name coworker shift,shift,09:00,17:00,America/Barbados,Alex Lee,STAFF-2
2026-11-25,Selected employee next shift,shift,09:00,17:00,America/Barbados,Alex Lee,STAFF-1
''';
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(fileChannel, (call) async {
          expect(call.method, 'openImport');
          return {
            'name': 'synthetic-duplicate-staff-names.csv',
            'bytes': Uint8List.fromList(utf8.encode(csv)),
          };
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, null),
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
    await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
    await tester.tap(find.text('Choose a file'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView).first, const Offset(0, -700));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Match columns and preview'));
    await tester.tap(find.text('Match columns and preview'));
    await tester.pumpAndSettle();

    expect(find.text('Alex Lee · STAFF-1'), findsOneWidget);
    expect(find.text('Alex Lee · STAFF-2'), findsOneWidget);
    expect(find.text('Source rows 2, 4'), findsOneWidget);
    final employeeOption = find.byKey(
      const ValueKey('smart-import-employee-Alex Lee-STAFF-1'),
    );
    await tester.scrollUntilVisible(
      employeeOption,
      120,
      scrollable: find
          .descendant(
            of: find.byKey(const ValueKey('smart-import-employee-list')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    final search = find.byKey(const ValueKey('smart-import-employee-search'));
    final next = find.byKey(const ValueKey('smart-import-continue-employee'));
    await tester.ensureVisible(search);
    await tester.enterText(search, ' lEe ');
    await tester.pumpAndSettle();
    expect(find.byType(RadioListTile<String>), findsNWidgets(2));
    await tester.enterText(search, 'staff-1');
    await tester.pumpAndSettle();
    expect(find.byType(RadioListTile<String>), findsOneWidget);
    expect(tester.widget<FilledButton>(next).onPressed, isNull);
    await tester.ensureVisible(employeeOption);
    await tester.pumpAndSettle();
    await tester.tap(employeeOption);
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(next).onPressed, isNotNull);
    await tester.enterText(search, 'STAFF-2');
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(next).onPressed, isNull);
    await tester.enterText(search, 'no-match');
    await tester.pumpAndSettle();
    expect(find.textContaining('No match.'), findsOneWidget);
    await tester.tap(find.byTooltip('Clear employee search'));
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(next).onPressed, isNotNull);
    await tester.ensureVisible(
      find.byKey(const ValueKey('smart-import-continue-employee')),
    );
    await tester.tap(
      find.byKey(const ValueKey('smart-import-continue-employee')),
    );
    await tester.pumpAndSettle();

    await openImportSection(tester, 'smart-import-group-schedule');
    expect(find.text('Selected employee shift'), findsOneWidget);
    expect(find.text('Selected employee next shift'), findsOneWidget);
    expect(find.text('Same-name coworker shift'), findsNothing);
  });

  testWidgets('new employee-row shift saves dated coworker history', (
    tester,
  ) async {
    const csv = '''date,title,category,start,end,time_zone,code,employee
2026-11-24,Synthetic owner shift,shift,09:00,17:00,America/Barbados,A1,Synthetic Owner
2026-11-24,Synthetic coworker shift,shift,09:00,17:00,America/Barbados,A1,Synthetic Coworker
2026-11-25,Synthetic other-day shift,shift,09:00,17:00,America/Barbados,A1,Synthetic Other
''';
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          fileChannel,
          (call) async => {
            'name': 'synthetic-employee-row.csv',
            'bytes': Uint8List.fromList(utf8.encode(csv)),
          },
        );
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, null),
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
    await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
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
    final ownerRect = tester.getRect(owner);
    await tester.tapAt(Offset(ownerRect.center.dx, ownerRect.top + 10));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('smart-import-continue-employee')),
    );
    await tester.tap(
      find.byKey(const ValueKey('smart-import-continue-employee')),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Save changes'));
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    final saved = await ScheduleRepository(database).getItems();
    expect(saved, hasLength(1));
    expect(saved.single.coworkers, ['Synthetic Coworker']);
    final linked = await WorkOccurrenceCoworkerRepository(database)
        .getForOccurrence(saved.single.id, saved.single.startDate);
    expect(linked?.coworkers, ['Synthetic Coworker']);

    await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
    await tester.tap(find.text('Choose a file'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView).first, const Offset(0, -700));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Match columns and preview'));
    await tester.tap(find.text('Match columns and preview'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('smart-import-employee-Synthetic Owner')),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('smart-import-continue-employee')),
    );
    ScaffoldMessenger.of(
      tester.element(
        find.byKey(const ValueKey('smart-import-continue-employee')),
      ),
    ).removeCurrentSnackBar();
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('smart-import-continue-employee')),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Step 4 of 4'), findsOneWidget);
    expect(find.textContaining('none selected'), findsOneWidget);
    expect(find.text('No new changes found'), findsOneWidget);
    expect(find.text('Draft · Not saved'), findsNothing);
    expect(find.textContaining('Changed since saved: coworkers'), findsNothing);
    expect((await ScheduleRepository(database).getItems()), hasLength(1));
  });

  testWidgets('employee-row coworkers update the selected saved shift only', (
    tester,
  ) async {
    const csv = '''date,title,category,start,end,time_zone,code,employee
2026-11-24,Imported owner shift,shift,09:00,17:00,America/Barbados,A1,Synthetic Owner
2026-11-24,Coworker same code,shift,09:00,17:00,America/Barbados,A1,Synthetic Coworker
2026-11-24,Staff other code,shift,12:00,20:00,America/Barbados,PM,Synthetic Other Code
2026-11-25,Staff other date,shift,09:00,17:00,America/Barbados,A1,Synthetic Other Date
''';
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final savedShift = ScheduleItem(
      id: 'synthetic-saved-owner-a1',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.shift,
      title: 'Saved owner shift',
      startDate: const CivilDate(2026, 11, 24),
      timeZoneId: 'America/Barbados',
      code: 'A1',
      intervals: [
        EventInterval.sameDay(startMinute: 9 * 60, endMinute: 17 * 60),
      ],
    );
    await ScheduleRepository(database).save(savedShift);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(fileChannel, (call) async {
          expect(call.method, 'openImport');
          return {
            'name': 'synthetic-employee-row-roster.csv',
            'bytes': Uint8List.fromList(utf8.encode(csv)),
          };
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, null),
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
    await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
    await tester.tap(find.text('Choose a file'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView).first, const Offset(0, -700));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Match columns and preview'));
    await tester.tap(find.text('Match columns and preview'));
    await tester.pumpAndSettle();
    final employeeOption = find.byKey(
      const ValueKey('smart-import-employee-Synthetic Owner'),
    );
    await tester.scrollUntilVisible(
      employeeOption,
      120,
      scrollable: find
          .descendant(
            of: find.byKey(const ValueKey('smart-import-employee-list')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await Scrollable.ensureVisible(
      tester.element(employeeOption),
      alignment: 0.5,
    );
    await tester.pumpAndSettle();
    expect(employeeOption.hitTestable(), findsOneWidget);
    await tester.tap(employeeOption);
    await tester.pumpAndSettle();
    final group = find.ancestor(
      of: employeeOption,
      matching: find.byType(RadioGroup<String>),
    );
    expect(
      tester.widget<RadioGroup<String>>(group).groupValue,
      tester.widget<RadioListTile<String>>(employeeOption).value,
    );
    final proceed = find.byKey(const ValueKey('smart-import-continue-employee'));
    expect(tester.widget<FilledButton>(proceed).onPressed, isNotNull);
    await tester.tap(proceed);
    await tester.pumpAndSettle();

    expect(find.text('Step 4 of 4 · Review changes'), findsOneWidget);
    await openImportSection(tester, 'smart-import-group-coworkers');
    expect(find.text('Coworkers'), findsOneWidget);
    expect(find.text('1 coworker in reviewed roster'), findsOneWidget);
    expect(find.text('Saved owner shift'), findsOneWidget);
    expect(find.text('Coworker same code'), findsNothing);
    expect(find.text('Staff other code'), findsNothing);
    expect(find.text('Staff other date'), findsNothing);
    expect(await ScheduleRepository(database).getItems(), hasLength(1));
    await tester.ensureVisible(find.text('Save changes'));
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();

    final saved = await ScheduleRepository(database).getItems();
    expect(saved, hasLength(1));
    expect(saved.single.id, savedShift.id);
    expect(saved.single.title, 'Saved owner shift');
    expect(saved.single.intervals, savedShift.intervals);
    expect(saved.single.coworkers, ['Synthetic Coworker']);
  });

  testWidgets('repeated same-code shifts attach coworkers by exact time', (
    tester,
  ) async {
    const csv = '''date,title,category,start,end,time_zone,code,employee
2026-11-24,Owner morning,shift,06:00,09:00,America/Barbados,A1,Synthetic Owner
2026-11-24,Owner afternoon,shift,12:00,16:00,America/Barbados,A1,Synthetic Owner
2026-11-24,Coworker afternoon,shift,12:00,16:00,America/Barbados,A1,Synthetic Coworker
''';
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final repository = ScheduleRepository(database);
    await repository.save(
      ScheduleItem(
        id: 'synthetic-morning-a1',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.shift,
        title: 'Saved morning',
        startDate: const CivilDate(2026, 11, 24),
        timeZoneId: 'America/Barbados',
        code: 'A1',
        intervals: [EventInterval.sameDay(startMinute: 360, endMinute: 540)],
      ),
    );
    await repository.save(
      ScheduleItem(
        id: 'synthetic-afternoon-a1',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.shift,
        title: 'Saved afternoon',
        startDate: const CivilDate(2026, 11, 24),
        timeZoneId: 'America/Barbados',
        code: 'A1',
        intervals: [EventInterval.sameDay(startMinute: 720, endMinute: 960)],
      ),
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          fileChannel,
          (call) async => {
            'name': 'synthetic-repeated-shifts.csv',
            'bytes': Uint8List.fromList(utf8.encode(csv)),
          },
        );
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, null),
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
    await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
    await tester.tap(find.text('Choose a file'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView).first, const Offset(0, -700));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Match columns and preview'));
    await tester.tap(find.text('Match columns and preview'));
    await tester.pumpAndSettle();
    final employeeOption = find.byKey(
      const ValueKey('smart-import-employee-Synthetic Owner'),
    );
    await tester.scrollUntilVisible(
      employeeOption,
      120,
      scrollable: find
          .descendant(
            of: find.byKey(const ValueKey('smart-import-employee-list')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.tap(employeeOption);
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('smart-import-continue-employee')),
    );
    await tester.tap(
      find.byKey(const ValueKey('smart-import-continue-employee')),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Save changes'));
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();

    final saved = await ScheduleRepository(database).getItems();
    expect(saved, hasLength(2));
    expect(
      saved.singleWhere((item) => item.id == 'synthetic-morning-a1').coworkers,
      isEmpty,
    );
    expect(
      saved
          .singleWhere((item) => item.id == 'synthetic-afternoon-a1')
          .coworkers,
      ['Synthetic Coworker'],
    );
  });

  testWidgets(
    'ambiguous repeated-code coworker time is warned and not linked',
    (tester) async {
      const csv = '''date,title,category,start,end,time_zone,code,employee
2026-11-24,Owner morning,shift,06:00,09:00,America/Barbados,A1,Synthetic Owner
2026-11-24,Owner afternoon,shift,12:00,16:00,America/Barbados,A1,Synthetic Owner
2026-11-24,Coworker unknown time,shift,,,America/Barbados,A1,Synthetic Coworker
''';
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      final repository = ScheduleRepository(database);
      for (final entry in [
        ('synthetic-ambiguous-morning', 'Saved morning', 360, 540),
        ('synthetic-ambiguous-afternoon', 'Saved afternoon', 720, 960),
      ]) {
        await repository.save(
          ScheduleItem(
            id: entry.$1,
            kind: ScheduleKind.work,
            workCategory: WorkCategory.shift,
            title: entry.$2,
            startDate: const CivilDate(2026, 11, 24),
            timeZoneId: 'America/Barbados',
            code: 'A1',
            intervals: [
              EventInterval.sameDay(startMinute: entry.$3, endMinute: entry.$4),
            ],
          ),
        );
      }
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            fileChannel,
            (call) async => {
              'name': 'synthetic-ambiguous-repeated-shifts.csv',
              'bytes': Uint8List.fromList(utf8.encode(csv)),
            },
          );
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(fileChannel, null),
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
      await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
      await tester.tap(find.text('Choose a file'));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListView).first, const Offset(0, -700));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Match columns and preview'));
      await tester.tap(find.text('Match columns and preview'));
      await tester.pumpAndSettle();
      final employeeOption = find.byKey(
        const ValueKey('smart-import-employee-Synthetic Owner'),
      );
      await tester.scrollUntilVisible(
        employeeOption,
        120,
        scrollable: find
            .descendant(
              of: find.byKey(const ValueKey('smart-import-employee-list')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.tap(employeeOption);
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const ValueKey('smart-import-continue-employee')),
      );
      await tester.tap(
        find.byKey(const ValueKey('smart-import-continue-employee')),
      );
      await tester.pumpAndSettle();

      await openImportSection(tester, 'smart-import-group-issues');
      expect(
        find.textContaining('could not be matched to one shift time'),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('smart-import-save-changes')),
        findsNothing,
      );
      final saved = await ScheduleRepository(database).getItems();
      expect(saved, hasLength(2));
      expect(saved.every((item) => item.coworkers.isEmpty), isTrue);
    },
  );

  testWidgets('a roster code is not used as the imported shift title', (
    tester,
  ) async {
    const csv =
        '''date,title,category,start,end,time_zone,employer,code,code_meaning
2026-11-24,AV - Passenger ramp operations,shift,10:00,17:00,America/Barbados,Synthetic Airport,AV,Passenger ramp operations
''';
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(fileChannel, (call) async {
          expect(call.method, 'openImport');
          return {
            'name': 'synthetic-code-title.csv',
            'bytes': Uint8List.fromList(utf8.encode(csv)),
          };
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, null),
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
    await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
    await tester.tap(find.text('Choose a file'));
    await tester.pumpAndSettle();

    await tester.drag(find.byType(ListView).first, const Offset(0, -650));
    await tester.pumpAndSettle();
    expect(
      find.text('Synthetic Airport AV - Passenger ramp operations'),
      findsOneWidget,
    );
    expect(find.text('AV'), findsNothing);
    expect(await ScheduleRepository(database).getItems(), isEmpty);
  });

  testWidgets(
    'Smart Import does not report structure complete before delayed checks finish',
    (tester) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      tester.view.physicalSize = const Size(412, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final timeZone = Completer<String>();
      final supervisorReadStarted = Completer<void>();
      final allowSupervisorRead = Completer<void>();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, (call) async {
            expect(call.method, 'openImport');
            return {
              'name': 'synthetic-supervisor-roster.pdf',
              'text': '''
Permanent supervisors:
Synthetic Permanent Lead
Acting supervisors:
Synthetic Acting Lead
Employee roster
''',
              'tokens': jsonEncode(const <Map<String, Object>>[]),
            };
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(fileChannel, null),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            scheduleDatabaseProvider.overrideWithValue(database),
            deviceTimeZoneIdProvider.overrideWith((ref) => timeZone.future),
            supervisorRepositoryProvider.overrideWithValue(
              _DelayedSupervisorRepository(
                database,
                onRead: supervisorReadStarted,
                allowRead: allowSupervisorRead.future,
              ),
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
      await tester.pump();

      expect(find.text('Identifying tables and columns'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('smart-import-processing-step-3')),
          matching: find.text('Processing'),
        ),
        findsOneWidget,
      );
      expect(find.text('Document structure located'), findsNothing);

      timeZone.complete('America/Barbados');
      await tester.pump();
      await supervisorReadStarted.future;
      await tester.pump();
      expect(find.text('Verifying rows and cells'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('smart-import-processing-step-4')),
          matching: find.text('Processing'),
        ),
        findsOneWidget,
      );
      expect(find.text('Supervisor list checked'), findsNothing);

      allowSupervisorRead.complete();
      await tester.pumpAndSettle();
      expect(find.text('Synthetic Permanent Lead'), findsOneWidget);
    },
  );

  testWidgets(
    'Smart Import previews and saves explicitly grouped supervisors',
    (tester) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      const rosterText = '''
Permanent Supervisors:
Synthetic Permanent Lead
Acting Supervisors:
Synthetic Acting Lead
Employees:
Synthetic Ramp Agent
''';
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, (call) async {
            expect(call.method, 'openImport');
            return {
              'name': 'synthetic-supervisor-roster.pdf',
              'text': rosterText,
              'tokens': jsonEncode(const <Map<String, Object>>[]),
            };
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(fileChannel, null),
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
      await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
      await tester.tap(find.text('Choose a file'));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListView).first, const Offset(0, -800));
      await tester.pumpAndSettle();

      expect(
        find.text('Supervisors'),
        findsOneWidget,
        reason: tester
            .widgetList<Text>(find.byType(Text))
            .map((widget) => widget.data)
            .join(' | '),
      );
      expect(find.text('Synthetic Permanent Lead'), findsOneWidget);
      expect(find.text('Synthetic Acting Lead'), findsOneWidget);
      expect(find.text('Synthetic Ramp Agent'), findsNothing);
      expect(await SupervisorRepository(database).getItems(), isEmpty);

      await tester.ensureVisible(find.text('Save changes'));
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      final profiles = await SupervisorRepository(database).getItems();
      expect(profiles.map((profile) => (profile.name, profile.type)).toList(), [
        ('Synthetic Permanent Lead', SupervisorType.permanent),
        ('Synthetic Acting Lead', SupervisorType.acting),
      ]);
      expect(await ScheduleRepository(database).getItems(), isEmpty);
    },
  );

  testWidgets(
    'unlabelled roster staff need a reviewed role before becoming supervisors',
    (tester) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      const csv =
          'Employee,Nov 23 2026,Nov 24 2026,Nov 25 2026\n'
          'Synthetic Agent,A1,A1,OFF\n'
          'Synthetic Acting Lead,OFF,VA,VA\n';
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, (call) async {
            expect(call.method, 'openImport');
            return {
              'name': 'synthetic-unlabelled-roster.csv',
              'bytes': Uint8List.fromList(utf8.encode(csv)),
            };
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(fileChannel, null),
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
      await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
      await tester.tap(find.text('Choose a file'));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();

      expect(await SupervisorRepository(database).getItems(), isEmpty);
      await selectRosterStaffRow(tester, 'Synthetic Agent');
      await showBuildRosterReview(tester);
      await openImportSection(tester, 'smart-import-group-supervisors');
      final manualRoleReview = find.byKey(
        const ValueKey('roster-supervisor-role-review'),
      );
      await ensureImportListVisible(tester, manualRoleReview);
      await tester.tap(manualRoleReview);
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Select only people you know are supervisors.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('Select only if confirmed'), findsNothing);
      await tester.drag(
        find.byKey(const ValueKey('smart-import-list')),
        const Offset(0, -320),
      );
      await tester.pumpAndSettle();
      final actingCandidate = find.widgetWithText(
        CheckboxListTile,
        'Synthetic Acting Lead',
      );
      expect(
        tester
            .widget<CheckboxListTile>(
              find.widgetWithText(CheckboxListTile, 'Synthetic Agent'),
            )
            .value,
        isFalse,
      );
      await tester.ensureVisible(actingCandidate);
      await tester.tap(actingCandidate);
      await tester.pumpAndSettle();
      final actingCandidateKey =
          tester.widget<CheckboxListTile>(actingCandidate).key!
              as ValueKey<String>;
      final candidateIdentity = actingCandidateKey.value.replaceFirst(
        'roster-supervisor-candidate-',
        '',
      );
      final actingRole = find.byKey(
        ValueKey('roster-supervisor-type-$candidateIdentity'),
      );
      await tester.ensureVisible(actingRole);
      await tester.tap(actingRole);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Acting supervisor').last);
      await tester.pumpAndSettle();
      expect(await SupervisorRepository(database).getItems(), isEmpty);
      await excludeAllUnresolvedRosterCells(tester);

      final save = find.byKey(const ValueKey('smart-import-save-changes'));
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      final profiles = await SupervisorRepository(database).getItems();
      expect(profiles, hasLength(1));
      expect(profiles.single.name, 'Synthetic Acting Lead');
      expect(profiles.single.type, SupervisorType.acting);
      expect(await ScheduleRepository(database).getItems(), isNotEmpty);
    },
  );

  testWidgets(
    'a uniquely saved supervisor is matched by profile id and not offered as new',
    (tester) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      const savedSupervisor = SupervisorProfile(
        id: 'saved-supervisor-alex-lee',
        name: 'Sample Lead \$',
        type: SupervisorType.permanent,
        phone: '+1 555 0100',
      );
      await SupervisorRepository(database).save(savedSupervisor);
      const csv = '''Employee,Nov 23 2026,Nov 24 2026,Nov 25 2026
Synthetic Agent,A1,A1,OFF
Sample Lead !,OFF,VA,VA
''';
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, (call) async {
            return {
              'name': 'synthetic-known-supervisor.csv',
              'bytes': Uint8List.fromList(utf8.encode(csv)),
            };
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(fileChannel, null),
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
      await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
      await tester.tap(find.text('Choose a file'));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      await selectRosterStaffRow(tester, 'Synthetic Agent');
      await showBuildRosterReview(tester);
      await openImportSection(tester, 'smart-import-group-supervisors');
      expect(find.text('1 saved supervisor matched'), findsOneWidget);
      expect(find.textContaining('0 new supervisors selected'), findsNothing);
      final roleReview = find.byKey(
        const ValueKey('roster-supervisor-role-review'),
      );
      await ensureImportListVisible(tester, roleReview);
      await tester.tap(roleReview);
      await tester.pumpAndSettle();
      expect(find.text('1 roster name'), findsOneWidget);
      expect(find.textContaining('already matched to saved'), findsNothing);
      expect(find.textContaining('is matched to this roster'), findsNothing);
      expect(
        find.byKey(const ValueKey('roster-supervisor-candidate-0-1')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('roster-supervisor-candidate-0-2')),
        findsNothing,
      );
      final save = find.byKey(const ValueKey('smart-import-save-changes'));
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();

      final saved = await SupervisorRepository(database).getItems();
      expect(saved, [savedSupervisor]);
    },
  );

  testWidgets(
    'same-name roster rows remain independent supervisor candidates',
    (tester) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      const csv = '''Employee,Nov 23 2026,Nov 24 2026,Nov 25 2026
Synthetic Agent,A1,A1,OFF
Alex Lee,OFF,VA,VA
Alex Lee,VA,OFF,VA
''';
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, (call) async {
            expect(call.method, 'openImport');
            return {
              'name': 'synthetic-duplicate-supervisor-rows.csv',
              'bytes': Uint8List.fromList(utf8.encode(csv)),
            };
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(fileChannel, null),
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
      await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
      await tester.tap(find.text('Choose a file'));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();

      await selectRosterStaffRow(tester, 'Synthetic Agent');
      await showBuildRosterReview(tester);
      await openImportSection(tester, 'smart-import-group-supervisors');
      final roleReview = find.byKey(
        const ValueKey('roster-supervisor-role-review'),
      );
      await ensureImportListVisible(tester, roleReview);
      await tester.tap(roleReview);
      await tester.pumpAndSettle();

      final firstAlex = find.byKey(
        const ValueKey('roster-supervisor-candidate-0-1'),
      );
      final secondAlex = find.byKey(
        const ValueKey('roster-supervisor-candidate-0-2'),
      );
      expect(firstAlex, findsOneWidget);
      expect(secondAlex, findsOneWidget);
      expect(tester.widget<CheckboxListTile>(firstAlex).title, isA<Text>());
      expect(tester.widget<CheckboxListTile>(secondAlex).title, isA<Text>());

      await ensureImportListVisible(tester, firstAlex);
      await tester.pumpAndSettle();
      await tester.tap(firstAlex);
      await tester.pumpAndSettle();
      expect(tester.widget<CheckboxListTile>(firstAlex).value, isTrue);
      expect(tester.widget<CheckboxListTile>(secondAlex).value, isFalse);
      await ensureImportListVisible(tester, secondAlex);
      await tester.pumpAndSettle();
      await tester.tap(secondAlex);
      await tester.pumpAndSettle();
      expect(tester.widget<CheckboxListTile>(firstAlex).value, isTrue);
      expect(tester.widget<CheckboxListTile>(secondAlex).value, isTrue);

      final firstRole = find.byKey(
        const ValueKey('roster-supervisor-type-0-1'),
      );
      final secondRole = find.byKey(
        const ValueKey('roster-supervisor-type-0-2'),
      );
      expect(firstRole, findsOneWidget);
      expect(secondRole, findsOneWidget);
      for (final entry in [
        (firstRole, 'Permanent supervisor'),
        (secondRole, 'Acting supervisor'),
      ]) {
        await ensureImportListVisible(tester, entry.$1);
        await tester.tap(entry.$1);
        await tester.pumpAndSettle();
        await tester.tap(find.text(entry.$2).last);
        await tester.pumpAndSettle();
      }
      expect(
        tester
            .widget<DropdownButtonFormField<SupervisorType>>(firstRole)
            .initialValue,
        SupervisorType.permanent,
      );
      expect(
        tester
            .widget<DropdownButtonFormField<SupervisorType>>(secondRole)
            .initialValue,
        SupervisorType.acting,
      );
      expect(find.textContaining('2 new supervisors selected'), findsWidgets);
      expect(await SupervisorRepository(database).getItems(), isEmpty);
    },
  );

  testWidgets(
    'one saved supervisor cannot absorb two same-name roster rows',
    (tester) async {
      tester.view.physicalSize = const Size(900, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      final supervisors = SupervisorRepository(database);
      const permanent = SupervisorProfile(
        id: 'synthetic-supervisor-0042',
        name: 'Alex Lee',
        type: SupervisorType.permanent,
      );
      await supervisors.save(permanent);
      const csv = '''Employee,Nov 23 2026,Nov 24 2026,Nov 25 2026
Synthetic Agent,X,X,X
Alex Lee,OFF,VA,VA
Alex Lee,VA,OFF,VA
''';
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(fileChannel, (call) async {
        expect(call.method, 'openImport');
        return {
          'name': 'synthetic-two-supervisors.csv',
          'bytes': Uint8List.fromList(utf8.encode(csv)),
        };
      });
      addTearDown(() => messenger.setMockMethodCallHandler(fileChannel, null));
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
      await tester.tap(find.text('Choose a file'));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      await selectRosterStaffRow(tester, 'Synthetic Agent');
      await showBuildRosterReview(tester);
      await openImportSection(tester, 'smart-import-group-supervisors');
      expect(find.textContaining('1 saved supervisor matched'), findsNothing);

      Future<void> tapControl(String key) async {
        final control = find.byKey(ValueKey(key));
        await ensureImportListVisible(tester, control);
        await tester.tap(control);
        await tester.pumpAndSettle();
      }

      await tapControl('roster-supervisor-role-review');
      await tapControl('roster-supervisor-candidate-0-1');
      await tapControl('roster-supervisor-profile-0-1');
      await tester.tap(find.textContaining('0042').last);
      await tester.pumpAndSettle();
      await tapControl('roster-supervisor-candidate-0-2');
      // The only saved identity has already been allocated to the first row.
      await tapControl('roster-supervisor-type-0-2');
      await tester.tap(find.text('Acting supervisor').last);
      await tester.pumpAndSettle();
      expect(await supervisors.getItems(), [permanent]);
      final save = find.byKey(const ValueKey('smart-import-save-changes'));
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      final saved = await supervisors.getItems();
      expect(saved, hasLength(2));
      expect(saved, contains(permanent));
      final added = saved.singleWhere((entry) => entry.id != permanent.id);
      expect(added.name, permanent.name);
      expect(added.type, SupervisorType.acting);
    },
  );

  testWidgets(
    'ambiguous same-name rows can match one saved supervisor by profile id',
    (tester) async {
      tester.view.physicalSize = const Size(900, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      const permanent = SupervisorProfile(
        id: 'saved-supervisor-alex-lee-0011',
        name: 'Alex Lee',
        type: SupervisorType.permanent,
        phone: '+1 555 0101',
      );
      const acting = SupervisorProfile(
        id: 'saved-supervisor-alex-lee-0022',
        name: 'Alex Lee',
        type: SupervisorType.acting,
        phone: '+1 555 0102',
      );
      await SupervisorRepository(database).save(permanent);
      await SupervisorRepository(database).save(acting);
      const csv = '''Employee,Nov 23 2026,Nov 24 2026,Nov 25 2026
Synthetic Agent,A1,A1,OFF
Alex Lee,OFF,VA,VA
''';
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, (call) async {
            return {
              'name': 'synthetic-same-name-supervisor.csv',
              'bytes': Uint8List.fromList(utf8.encode(csv)),
            };
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(fileChannel, null),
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
      await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
      await tester.tap(find.text('Choose a file'));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      await selectRosterStaffRow(tester, 'Synthetic Agent');
      await showBuildRosterReview(tester);
      await openImportSection(tester, 'smart-import-group-supervisors');
      final roleReview = find.byKey(
        const ValueKey('roster-supervisor-role-review'),
      );
      await ensureImportListVisible(tester, roleReview);
      await tester.tap(roleReview);
      await tester.pumpAndSettle();

      final candidate = find.byKey(
        const ValueKey('roster-supervisor-candidate-0-1'),
      );
      expect(candidate, findsOneWidget);
      await tester.scrollUntilVisible(
        candidate,
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(
        find.descendant(of: candidate, matching: find.byType(Checkbox)),
      );
      await tester.pumpAndSettle();
      final profilePicker = find.byKey(
        const ValueKey('roster-supervisor-profile-0-1'),
      );
      await tester.scrollUntilVisible(
        profilePicker,
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(profilePicker);
      await tester.pumpAndSettle();
      await tester.tap(
        find.text('Saved · Acting · ID …0022 · +1 555 0102').last,
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('1 saved supervisor matched'), findsOneWidget);
      expect(find.textContaining('1 new supervisor selected'), findsNothing);

      final save = find.byKey(const ValueKey('smart-import-save-changes'));
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();

      final saved = await SupervisorRepository(database).getItems();
      expect(saved, containsAll([permanent, acting]));
      expect(saved, hasLength(2));
    },
  );

  testWidgets('supervisor search filters names and retains selected roles', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    const csv = '''Employee,Nov 23 2026,Nov 24 2026,Nov 25 2026
Synthetic Agent Alpha,A1,A1,OFF
Synthetic Acting Candidate,OFF,VA,VA
Synthetic Agent Bravo,VA,A1,A1
Synthetic Agent Charlie,A1,VA,A1
Synthetic Agent Delta,VA,A1,VA
Synthetic Agent Echo,A1,VA,VA
Synthetic Agent Foxtrot,VA,VA,A1
Synthetic Agent Golf,A1,A1,VA
''';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(fileChannel, (call) async {
          expect(call.method, 'openImport');
          return {
            'name': 'synthetic-supervisor-search.csv',
            'bytes': Uint8List.fromList(utf8.encode(csv)),
          };
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, null),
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
    await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
    await tester.tap(find.text('Choose a file'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    await selectRosterStaffRow(tester, 'Synthetic Agent Alpha');
    await showBuildRosterReview(tester);
    await openImportSection(tester, 'smart-import-group-supervisors');

    final manualRoleReview = find.byKey(
      const ValueKey('roster-supervisor-role-review'),
    );
    await ensureImportListVisible(tester, manualRoleReview);
    await tester.tap(manualRoleReview);
    await tester.pumpAndSettle();

    final search = find.byKey(const ValueKey('roster-supervisor-search'));
    expect(search, findsOneWidget);
    await ensureImportListVisible(tester, search);
    await tester.enterText(search, 'acting candidate');
    await tester.pumpAndSettle();
    final actingCandidate = find.widgetWithText(
      CheckboxListTile,
      'Synthetic Acting Candidate',
    );
    expect(actingCandidate, findsOneWidget);
    expect(
      find.widgetWithText(CheckboxListTile, 'Synthetic Agent Bravo'),
      findsNothing,
    );

    await ensureImportListVisible(tester, actingCandidate);
    await tester.tap(actingCandidate);
    await tester.pumpAndSettle();
    final actingCandidateKey =
        tester.widget<CheckboxListTile>(actingCandidate).key!
            as ValueKey<String>;
    final candidateIdentity = actingCandidateKey.value.replaceFirst(
      'roster-supervisor-candidate-',
      '',
    );
    final role = find.byKey(
      ValueKey('roster-supervisor-type-$candidateIdentity'),
    );
    await ensureImportListVisible(tester, role);
    await tester.tap(role);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Acting supervisor').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('1 new supervisor selected'), findsWidgets);

    await ensureImportListVisible(tester, search);
    await tester.enterText(search, 'agent');
    await tester.pumpAndSettle();
    expect(actingCandidate, findsNothing);
    await tester.enterText(search, '');
    await tester.pumpAndSettle();
    expect(tester.widget<CheckboxListTile>(actingCandidate).value, isTrue);
    expect(find.text('Acting supervisor'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'CSV roster reimport matches a saved shift by date code and time',
    (tester) async {
      const csv = '''date,title,category,start,end,time_zone,employer,code
2026-11-24,AV roster entry,shift,12:30,20:30,America/Barbados,Example Employer,AV
''';
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      final existing = ScheduleItem(
        id: 'saved-shift-av-2026-11-24',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.shift,
        title: 'Example Employer Ramp shift',
        startDate: const CivilDate(2026, 11, 24),
        intervals: [EventInterval.sameDay(startMinute: 750, endMinute: 1230)],
        timeZoneId: 'America/Barbados',
        employerName: 'Example Employer',
        code: 'AV',
      );
      await ScheduleRepository(database).save(existing);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, (call) async {
            expect(call.method, 'openImport');
            return {
              'name': 'updated-roster.csv',
              'bytes': Uint8List.fromList(utf8.encode(csv)),
            };
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(fileChannel, null);
      });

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
      await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
      await tester.tap(find.text('Choose a file'));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListView), const Offset(0, -800));
      await tester.pumpAndSettle();

      expect(find.textContaining('none selected'), findsOneWidget);
      expect(find.textContaining('Changed since saved: title'), findsOneWidget);
      expect(await ScheduleRepository(database).getItems(), hasLength(1));
    },
  );

  testWidgets('ambiguous CSV shift matches stay unselected', (tester) async {
    const csv = '''date,title,category,start,end,time_zone,employer,code
2026-11-24,AV roster entry,shift,12:30,20:30,America/Barbados,Example Employer,AV
''';
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    for (final id in ['saved-shift-av-a', 'saved-shift-av-b']) {
      await ScheduleRepository(database).save(
        ScheduleItem(
          id: id,
          kind: ScheduleKind.work,
          workCategory: WorkCategory.shift,
          title: 'Example Employer Ramp shift',
          startDate: const CivilDate(2026, 11, 24),
          intervals: [EventInterval.sameDay(startMinute: 750, endMinute: 1230)],
          timeZoneId: 'America/Barbados',
          employerName: 'Example Employer',
          code: 'AV',
        ),
      );
    }
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(fileChannel, (call) async {
          expect(call.method, 'openImport');
          return {
            'name': 'updated-roster.csv',
            'bytes': Uint8List.fromList(utf8.encode(csv)),
          };
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, null);
    });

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
    await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
    await tester.tap(find.text('Choose a file'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, -800));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('Ambiguous match: multiple saved events'),
      findsOneWidget,
    );
    expect(find.textContaining('none selected'), findsOneWidget);
    expect(await ScheduleRepository(database).getItems(), hasLength(2));
  });

  Future<(ScheduleDatabase, Completer<Map<String, Object?>>)> beginPendingOcr(
    WidgetTester tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final ocrStarted = Completer<void>();
    final finishOcr = Completer<Map<String, Object?>>();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(fileChannel, (call) async {
          if (call.method == 'openImport') {
            return {'name': 'synthetic-roster.pdf', 'requiresOcr': true};
          }
          if (call.method == 'discardSelectedOcr') return null;
          expect(call.method, 'extractSelectedOcr');
          if (!ocrStarted.isCompleted) ocrStarted.complete();
          return finishOcr.future;
        });
    addTearDown(() {
      if (!finishOcr.isCompleted) {
        finishOcr.complete({'name': 'synthetic-roster.pdf', 'text': ''});
      }
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fileChannel, null);
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          scheduleDatabaseProvider.overrideWithValue(database),
          deviceTimeZoneIdProvider.overrideWith(
            (ref) async => 'America/Barbados',
          ),
        ],
        child: MaterialApp(
          darkTheme: ThemeData.dark(),
          home: const SettingsPage(mode: ScheduleMode.workAndSchool),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await openMoreItem(tester, section: 'Calendar', item: 'Smart Import');
    await tester.tap(find.text('Choose a file'));
    await tester.pump(const Duration(milliseconds: 300));
    // Waiting for the privacy decision must not inflate document-read time.
    await tester.pump(const Duration(seconds: 10));
    await tester.tap(find.widgetWithText(FilledButton, 'Continue'));
    await tester.pump();
    await ocrStarted.future;
    await tester.pump();

    return (database, finishOcr);
  }

  testWidgets('Android Back cancels OCR and ignores the late result', (
    tester,
  ) async {
    final (database, finishOcr) = await beginPendingOcr(tester);
    expect(find.text('Reading your document'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.text('Stopping…'), findsOneWidget);
    // A second Back while the native read is finishing is idempotent.
    await tester.binding.handlePopRoute();
    finishOcr.complete({'name': 'synthetic-roster.pdf', 'text': 'Roster'});
    await tester.pumpAndSettle();
    expect(find.text('Choose a file'), findsOneWidget);
    expect(find.text('Step 2 of 4 · Check document'), findsNothing);
    expect(await ScheduleRepository(database).getItems(), isEmpty);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Choose a file'), findsNothing);
    expect(find.text('Smart Import'), findsOneWidget);
  });

  testWidgets('document processing shows compact truthful stage progress', (
    tester,
  ) async {
    final (database, finishOcr) = await beginPendingOcr(tester);
    expect(find.text('Reading your document'), findsOneWidget);
    expect(find.text('Reading image regions'), findsOneWidget);
    expect(find.text('Opening file'), findsNothing);
    expect(find.text('Preparing review'), findsNothing);
    expect(find.textContaining('review the results before saving'), findsOneWidget);
    final platform = tester.platformDispatcher;
    addTearDown(platform.clearTextScaleFactorTestValue);
    addTearDown(platform.clearPlatformBrightnessTestValue);
    platform.textScaleFactorTestValue = 1.75;
    platform.platformBrightnessTestValue = Brightness.dark;
    await tester.pump();
    await tester.ensureVisible(find.text('Show steps'));
    await tester.pump();
    await tester.tap(find.text('Show steps'));
    await tester.pump();
    expect(find.text('Opening file'), findsOneWidget);
    expect(find.text('Complete'), findsOneWidget);
    expect(find.text('Not needed'), findsOneWidget);
    expect(
      find.text('Checking scanned regions and page positions'),
      findsNothing,
    );
    expect(find.text('00:00 elapsed'), findsOneWidget);
    expect(find.text('Cancel processing'), findsOneWidget);
    final heading = tester.widget<Text>(
      find.byKey(const ValueKey('smart-import-processing-title')),
    );
    expect(heading.style?.fontSize, lessThanOrEqualTo(20));
    expect(tester.takeException(), isNull);

    expect(
      tester.getTopLeft(find.text('Processing')).dy,
      greaterThan(tester.getTopLeft(find.text('Reading image regions')).dy),
    );
    await tester.ensureVisible(find.text('Hide steps'));
    await tester.pump();
    await tester.tap(find.text('Hide steps'));
    await tester.pump();
    expect(find.text('Reading image regions'), findsOneWidget);
    expect(find.text('Opening file'), findsNothing);
    await tester.ensureVisible(find.text('Cancel processing'));
    await tester.pump();
    await tester.tap(find.text('Cancel processing'));
    await tester.pump();
    expect(
      find.text('Stopping after the current document read.'),
      findsOneWidget,
    );
    finishOcr.complete({'name': 'synthetic-roster.pdf', 'text': 'Roster'});
    await tester.pumpAndSettle();
    expect(find.text('Step 2 of 4 · Check document'), findsNothing);
    expect(await ScheduleRepository(database).getItems(), isEmpty);
  });
}
