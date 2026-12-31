import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/application/dependencies.dart';
import 'package:shift_study/data/preferences_repository.dart';
import 'package:shift_study/data/schedule_backup.dart';
import 'package:shift_study/data/schedule_backup_metadata_repository.dart';
import 'package:shift_study/data/schedule_import_history_repository.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/domain/academic_term.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/domain/work_overtime.dart';
import 'package:shift_study/domain/work_code_legend.dart';
import 'package:shift_study/domain/work_occurrence_coworkers.dart';
import 'package:shift_study/domain/work_directory_preferences.dart';
import 'package:shift_study/domain/planner_personalization.dart';
import 'package:shift_study/domain/supervisor_profile.dart';
import 'package:shift_study/presentation/app_theme.dart';
import 'package:shift_study/presentation/screens/backup_restore_page.dart';
import 'package:shift_study/presentation/screens/settings_page.dart';
import 'package:shift_study/platform/local_reminders.dart';

void main() {
  const channel = MethodChannel('app.shiftstudy/backup');
  const resetChannel = MethodChannel('app.shiftstudy/app_state_reset');

  testWidgets(
    'rapid backup confirmation taps cannot dismiss the page underneath',
    (tester) async {
      final db = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [scheduleDatabaseProvider.overrideWithValue(db)],
          child: MaterialApp(
            home: const Scaffold(body: Text('Data settings')),
            initialRoute: '/backup',
            routes: {'/backup': (_) => const BackupRestorePage()},
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Create backup'));
      await tester.pumpAndSettle();
      final cancel = tester
          .widget<TextButton>(find.widgetWithText(TextButton, 'Cancel'))
          .onPressed!;
      cancel();
      cancel();
      await tester.pumpAndSettle();
      expect(find.byType(BackupRestorePage), findsOneWidget);
      expect(find.byType(TextFormField), findsNothing);
    },
  );

  testWidgets('rapid backup picker taps open once and a cancel permits retry', (
    tester,
  ) async {
    final db = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final pending = Completer<Uint8List?>();
    var opens = 0;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'openBackup') return null;
      opens++;
      return pending.future;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [scheduleDatabaseProvider.overrideWithValue(db)],
        child: const MaterialApp(home: BackupRestorePage()),
      ),
    );
    await tester.pumpAndSettle();
    final choose = find.text('Choose backup file');
    await tester.ensureVisible(choose);
    await tester.pumpAndSettle();
    await tester.tap(choose);
    await tester.tap(choose);
    await tester.pump();
    expect(opens, 1);
    pending.complete(null);
    await tester.pumpAndSettle();
    await tester.tap(choose);
    await tester.pumpAndSettle();
    expect(opens, 2);
    expect(find.byType(TextFormField), findsNothing);
  });

  testWidgets('late restore file cannot prompt after leaving backup', (
    tester,
  ) async {
    final db = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final pending = Completer<Uint8List?>();
    var opens = 0;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'openBackup') return null;
      opens++;
      return pending.future;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [scheduleDatabaseProvider.overrideWithValue(db)],
        child: MaterialApp(
          home: const Scaffold(body: Text('Data settings')),
          initialRoute: '/backup',
          routes: {'/backup': (_) => const BackupRestorePage()},
        ),
      ),
    );
    await tester.pumpAndSettle();
    final choose = find.text('Choose backup file');
    await tester.ensureVisible(choose);
    await tester.pumpAndSettle();
    await tester.tap(choose);
    await tester.pump();
    expect(opens, 1);
    // Android returns the file while the backup page animates off screen.
    await tester.binding.handlePopRoute();
    pending.complete(Uint8List.fromList([1, 2, 3]));
    await tester.pumpAndSettle();
    expect(find.text('Data settings'), findsOneWidget);
    expect(find.text('Unlock'), findsNothing);
    expect(find.byType(BackupRestorePage), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('missing employers can be filled without restoring a schedule', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final db = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [scheduleDatabaseProvider.overrideWithValue(db)],
    );
    addTearDown(db.close);
    addTearDown(container.dispose);
    const secret = 'synthetic-preview-only';
    final encoded = (await tester.runAsync(
      () => _syntheticLinkedBackup(secret, extraMinutes: 0, completed: true),
    ))!;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async => encoded);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final schedule = container.read(scheduleRepositoryProvider);
    final prior = ScheduleItem(
      id: 'synthetic-restored-shift',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.shift,
      title: 'Synthetic restored shift',
      startDate: CivilDate(2026, 12, 3),
      intervals: [EventInterval.sameDay(startMinute: 600, endMinute: 1080)],
      code: 'SYN',
    );
    await schedule.save(prior);
    await container
        .read(workOvertimeRepositoryProvider)
        .completeOccurrence(prior, prior.startDate, overtimeMinutes: 0);
    final contacts = container.read(workOccurrenceCoworkerRepositoryProvider);
    await contacts.restoreItems([
      WorkOccurrenceCoworkers(
        shiftItemId: prior.id,
        occurrenceDate: prior.startDate,
        rosterCode: 'SYN',
        coworkers: ['Synthetic restored coworker'],
      ),
    ], replaceExisting: false);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const BackupRestorePage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Choose backup file'));
    await tester.tap(find.text('Choose backup file'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, secret);
    await tester.tap(find.text('Unlock'));
    await _pumpUntilFound(tester, find.text('Review this backup'));
    final action = find.text('Review missing employers');
    expect(action, findsOneWidget);
    await tester.ensureVisible(action);
    await tester.tap(action);
    await _pumpUntilFound(tester, find.text('Link employer'));
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.textContaining('Synthetic employer'), findsWidgets);
    expect((await schedule.getItems()).single.employerName, isNull);
    await tester.tap(find.text('Link employer'));
    await tester.pumpAndSettle();
    expect(
      (await schedule.getItems()).single.employerName,
      'Synthetic employer',
    );
    expect((await contacts.getAll()).single.employerName, 'Synthetic employer');
    expect(
      (await container.read(workOvertimeRepositoryProvider).getAll())
          .single
          .isCompleted,
      isTrue,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('data and storage entry opens backup and restore', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const SettingsPage(mode: ScheduleMode.workAndSchool),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Data & storage'), findsOneWidget);
    await tester.ensureVisible(find.text('Data & storage'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Data & storage'));
    await tester.pumpAndSettle();
    expect(find.text('Back up or restore your schedule.'), findsOneWidget);
    expect(
      find.text(
        'Includes schedules, tracked shift times, training, overtime, hour records and revisions, roster codes, and course terms. App settings are not included.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('Android opens a save screen'), findsNothing);
    expect(
      find.text(
        'Restore schedules and their linked details. Your fresh app settings stay as you chose them.',
      ),
      findsOneWidget,
    );
    expect(find.text('Restore a backup'), findsOneWidget);
    expect(find.text('Restore a schedule'), findsNothing);
    expect(find.text('Create backup'), findsOneWidget);
    expect(find.text('Choose backup file'), findsOneWidget);
  });

  testWidgets('backup passphrase dialog fits above an open keyboard', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const BackupRestorePage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Create backup'));
    await tester.tap(find.text('Create backup'));
    await tester.pumpAndSettle();
    tester.view.viewInsets = const FakeViewPadding(bottom: 280);
    addTearDown(() => tester.view.viewInsets = const FakeViewPadding());
    await tester.pumpAndSettle();

    expect(find.text('Protect your backup'), findsOneWidget);
    expect(find.text('Create encrypted file'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'successful backup save avoids platform-specific location instructions',
    (tester) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      final container = ProviderContainer(
        overrides: [
          scheduleDatabaseProvider.overrideWith((ref) {
            ref.onDispose(database.close);
            return database;
          }),
        ],
      );
      addTearDown(container.dispose);
      await database
          .into(database.workCodeLegendRows)
          .insert(
            WorkCodeLegendRowsCompanion.insert(
              id: 'synthetic-legacy-window-backup',
              employer: 'Synthetic Employer',
              code: 'A1',
              meaning: 'Synthetic assignment',
              startMinute: const Value(420),
              endMinute: const Value(780),
              timeWindowsJson: const Value('{damaged-json'),
            ),
          );
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
      var saveRequested = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            expect(call.method, 'saveBackup');
            final arguments = call.arguments as Map<Object?, Object?>;
            expect(arguments['fileName'], endsWith('.ssbackup'));
            expect(arguments['bytes'], isA<Uint8List>());
            expect((arguments['bytes'] as Uint8List), isNotEmpty);
            saveRequested = true;
            return true;
          });

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.light(),
            home: const BackupRestorePage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Create backup'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Create backup'));
      await tester.pumpAndSettle();
      final passphrase = find.byType(TextFormField).first;
      final confirmation = find.byType(TextFormField).last;
      await tester.enterText(passphrase, 'A strong synthetic passphrase');
      await tester.enterText(confirmation, 'A strong synthetic passphrase');
      await tester.tap(find.text('Create encrypted file'));
      await tester.pumpAndSettle();

      expect(saveRequested, isTrue);
      final metadata = await ScheduleBackupMetadataRepository(database).load();
      expect(metadata.lastSuccessAt, isNotNull);
      expect(
        find.textContaining('Last successful backup save:'),
        findsOneWidget,
      );
      expect(
        find.text(
          'Encrypted backup saved. Keep the passphrase safe; it cannot be recovered.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('Downloads'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'backup resume does not consume the picker result while save is pending',
    (tester) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      final container = ProviderContainer(
        overrides: [
          scheduleDatabaseProvider.overrideWith((ref) {
            ref.onDispose(database.close);
            return database;
          }),
        ],
      );
      addTearDown(container.dispose);

      var saveRequested = false;
      var outcomeAvailable = false;
      var consumedOutcomes = 0;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'consumeBackupSaveOutcome':
            consumedOutcomes++;
            if (!outcomeAvailable) return null;
            outcomeAvailable = false;
            return 'saved';
          case 'saveBackup':
            saveRequested = true;
            outcomeAvailable = true;
            for (final state in [
              AppLifecycleState.inactive,
              AppLifecycleState.hidden,
              AppLifecycleState.paused,
              AppLifecycleState.hidden,
              AppLifecycleState.inactive,
              AppLifecycleState.resumed,
            ]) {
              tester.binding.handleAppLifecycleStateChanged(state);
            }
            return true;
          default:
            return null;
        }
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.light(),
            home: const BackupRestorePage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Create backup'));
      await tester.tap(find.text('Create backup'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextFormField).first,
        'A strong synthetic passphrase',
      );
      await tester.enterText(
        find.byType(TextFormField).last,
        'A strong synthetic passphrase',
      );
      await tester.tap(find.text('Create encrypted file'));
      await tester.pumpAndSettle();

      expect(saveRequested, isTrue);
      expect(
        consumedOutcomes,
        2,
        reason:
            'the init recovery and active save each consume one result; resume must not race the active save',
      );
      expect(
        (await ScheduleBackupMetadataRepository(database).load())
            .lastSuccessAt,
        isNotNull,
      );
      expect(find.text('Backup save cancelled.'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('recovered backup failure keeps the last successful save visible', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final history = ScheduleBackupMetadataRepository(database);
    final savedAt = DateTime.utc(2026, 12, 1, 12);
    await history.recordSuccess(savedAt);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'consumeBackupSaveOutcome');
      return 'failed';
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [scheduleDatabaseProvider.overrideWithValue(database)],
        child: const MaterialApp(home: BackupRestorePage()),
      ),
    );
    await tester.pumpAndSettle();

    final metadata = await history.load();
    expect(metadata.lastSuccessAt, savedAt);
    expect(metadata.lastFailureAt, isNotNull);
    expect(find.textContaining('Last successful backup save:'), findsOneWidget);
    expect(find.textContaining('None yet'), findsNothing);
    expect(find.textContaining('Last failed backup attempt:'), findsOneWidget);
  });

  testWidgets('corrupt saved code data explains that no backup was created', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
      ],
    );
    addTearDown(container.dispose);
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );
    var saveRequested = false;
    var recoveryAttempted = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'consumeBackupSaveOutcome') {
            // A previous picker result becomes readable only after page load.
            if (recoveryAttempted) return 'saved';
            recoveryAttempted = true;
            throw PlatformException(code: 'recovery_unavailable');
          }
          if (call.method == 'saveBackup') saveRequested = true;
          return true;
        });
    await database
        .into(database.workCodeLegendRows)
        .insert(
          const WorkCodeLegendRowsCompanion(
            id: Value('synthetic-corrupt-code'),
            employer: Value(''),
            code: Value('SYN'),
            meaning: Value('Synthetic code'),
            timeWindowsJson: Value('{invalid'),
          ),
        );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const BackupRestorePage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Create backup'));
    await tester.tap(find.text('Create backup'));
    await tester.pumpAndSettle();
    final passphrase = find.byType(TextFormField).first;
    final confirmation = find.byType(TextFormField).last;
    await tester.enterText(passphrase, 'A strong synthetic passphrase');
    await tester.enterText(confirmation, 'A strong synthetic passphrase');
    await tester.tap(find.text('Create encrypted file'));
    await tester.pumpAndSettle();

    expect(recoveryAttempted, isTrue);
    expect(saveRequested, isFalse);
    final history = await ScheduleBackupMetadataRepository(database).load();
    expect(history.lastSuccessAt, isNull);
    expect(history.lastFailureAt, isNotNull);
    expect(find.textContaining('Encrypted backup saved'), findsNothing);
    expect(find.textContaining('No backup file was created'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('invalid backup never changes saved events', (tester) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
      ],
    );
    addTearDown(container.dispose);
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );
    await container
        .read(scheduleRepositoryProvider)
        .save(
          ScheduleItem(
            id: 'synthetic-protected-record',
            kind: ScheduleKind.personal,
            title: 'Keep this local event',
            startDate: CivilDate(2026, 11, 6),
            intervals: [
              EventInterval.sameDay(startMinute: 600, endMinute: 660),
            ],
          ),
        );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          expect(call.method, 'openBackup');
          return Uint8List.fromList([
            0x7b,
            0x6e,
            0x6f,
            0x74,
            0x2d,
            0x6a,
            0x73,
            0x6f,
            0x6e,
          ]);
        });

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const BackupRestorePage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final chooseFile = find.text('Choose backup file');
    await tester.ensureVisible(chooseFile);
    await tester.pumpAndSettle();
    await tester.tap(chooseFile);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextFormField).first,
      'synthetic-passphrase',
    );
    await tester.tap(find.text('Unlock'));
    await tester.pumpAndSettle();

    expect(find.text('Backup file is not valid.'), findsOneWidget);
    final saved = await container.read(scheduleRepositoryProvider).getItems();
    expect(saved.map((item) => item.title), ['Keep this local event']);
  });

  testWidgets(
    'encrypted populated backup previews and restores linked schedule records',
    (tester) async {
      tester.view.physicalSize = const Size(360, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      final container = ProviderContainer(
        overrides: [
          scheduleDatabaseProvider.overrideWith((ref) {
            ref.onDispose(database.close);
            return database;
          }),
        ],
      );
      addTearDown(container.dispose);
      final passphrase = 'synthetic-populated-backup-passphrase';
      final backupBytes = await tester.runAsync(
        () => _syntheticLinkedBackup(passphrase),
      );
      expect(backupBytes, isNotNull);
      final encryptedBackup = backupBytes!;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'openBackup');
        return encryptedBackup;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      await container
          .read(scheduleRepositoryProvider)
          .save(
            ScheduleItem(
              id: 'synthetic-fresh-event',
              kind: ScheduleKind.personal,
              title: 'Fresh setup event',
              startDate: CivilDate(2026, 12, 2),
              intervals: const [],
              allDay: true,
            ),
          );
      await container
          .read(preferencesRepositoryProvider)
          .setTheme(ThemePreference.light);
      const previousNotice = {'synthetic-fresh-event'};
      container.read(shiftRefreshNoticeProvider.notifier).show(previousNotice);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.light(),
            home: const BackupRestorePage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Choose backup file'));
      await tester.tap(find.text('Choose backup file'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).first, passphrase);
      await tester.tap(find.text('Unlock'));
      await _pumpUntilFound(tester, find.text('Review this backup'));

      expect(find.text('Review this backup'), findsOneWidget);
      expect(
        find.textContaining(
          '2 events · 1 academic term · 1 roster code · 1 supervisor · 1 overtime entry · 0 finish-time corrections · 1 shift coworker list · 0 tracked shift times.',
        ),
        findsOneWidget,
      );
      expect(
        find.textContaining('Nothing changes until you choose.'),
        findsOneWidget,
      );
      tester.view.physicalSize = const Size(320, 640);
      await tester.pumpAndSettle();
      final reminder = find.textContaining(
        'Check your pay period and overtime rules before comparing totals.',
      );
      expect(reminder, findsOneWidget);
      await tester.ensureVisible(reminder);
      await tester.pumpAndSettle();
      expect(reminder.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('Merge schedules'));
      await tester.pumpAndSettle();

      final restoredItems = await container
          .read(scheduleRepositoryProvider)
          .getItems();
      expect(restoredItems.map((item) => item.id).toSet(), {
        'synthetic-fresh-event',
        'synthetic-restored-shift',
        'synthetic-restored-class',
      });
      expect(
        restoredItems
            .singleWhere((item) => item.id == 'synthetic-restored-class')
            .academicTermId,
        'synthetic-restored-term',
      );
      expect(
        (await container.read(academicTermRepositoryProvider).getItems())
            .single
            .name,
        'Synthetic restored term',
      );
      expect(
        (await container.read(workCodeLegendRepositoryProvider).getItems())
            .single
            .code,
        'SYN',
      );
      expect(
        (await container.read(supervisorRepositoryProvider).getItems())
            .single
            .name,
        'Synthetic restored supervisor',
      );
      expect(
        (await container.read(workOvertimeRepositoryProvider).getAll())
            .single
            .shiftItemId,
        'synthetic-restored-shift',
      );
      expect(
        (await container
                .read(workOccurrenceCoworkerRepositoryProvider)
                .getAll())
            .single
            .coworkers,
        ['Synthetic restored coworker'],
      );
      expect(await database.getPreferences(), {'theme': 'light'});
      expect(container.read(shiftRefreshNoticeProvider), previousNotice);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'wrong passphrase and cancelling backup preview leave saved data unchanged',
    (tester) async {
      tester.view.physicalSize = const Size(360, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      final container = ProviderContainer(
        overrides: [
          scheduleDatabaseProvider.overrideWith((ref) {
            ref.onDispose(database.close);
            return database;
          }),
        ],
      );
      addTearDown(container.dispose);
      const previousNotice = {'synthetic-restored-shift'};
      container.read(shiftRefreshNoticeProvider.notifier).show(previousNotice);
      final passphrase = 'synthetic-populated-backup-passphrase';
      final backupBytes = await tester.runAsync(
        () => _syntheticLinkedBackup(passphrase, extraMinutes: 0),
      );
      expect(backupBytes, isNotNull);
      final encryptedBackup = backupBytes!;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'openBackup');
        return encryptedBackup;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await container
          .read(scheduleRepositoryProvider)
          .save(
            ScheduleItem(
              id: 'synthetic-protected-event',
              kind: ScheduleKind.personal,
              title: 'Keep this local event',
              startDate: CivilDate(2026, 12, 1),
              intervals: const [],
              allDay: true,
            ),
          );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.light(),
            home: const BackupRestorePage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Choose backup file'));
      await tester.tap(find.text('Choose backup file'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextFormField).first,
        'synthetic-wrong-passphrase',
      );
      await tester.tap(find.text('Unlock'));
      await _pumpUntilFound(
        tester,
        find.text(
          'This backup could not be unlocked. Check the passphrase and file.',
        ),
      );
      expect(
        find.text(
          'This backup could not be unlocked. Check the passphrase and file.',
        ),
        findsOneWidget,
      );
      expect(find.text('Review this backup'), findsNothing);
      expect(
        (await container.read(scheduleRepositoryProvider).getItems()).map(
          (item) => item.title,
        ),
        ['Keep this local event'],
      );

      await tester.ensureVisible(find.text('Choose backup file'));
      await tester.tap(find.text('Choose backup file'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).first, passphrase);
      await tester.tap(find.text('Unlock'));
      await _pumpUntilFound(tester, find.text('Review this backup'));
      expect(find.text('Review this backup'), findsOneWidget);
      expect(find.textContaining('0 overtime entries'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(find.text('Review this backup'), findsNothing);
      expect(
        (await container.read(scheduleRepositoryProvider).getItems()).map(
          (item) => item.title,
        ),
        ['Keep this local event'],
      );
      expect(
        await container.read(academicTermRepositoryProvider).getItems(),
        isEmpty,
      );
      expect(
        await container.read(workCodeLegendRepositoryProvider).getItems(),
        isEmpty,
      );
      expect(
        await container.read(supervisorRepositoryProvider).getItems(),
        isEmpty,
      );
      expect(
        await container.read(workOvertimeRepositoryProvider).getAll(),
        isEmpty,
      );
      expect(
        await container.read(workOccurrenceCoworkerRepositoryProvider).getAll(),
        isEmpty,
      );
      expect(tester.takeException(), isNull);
      expect(container.read(shiftRefreshNoticeProvider), previousNotice);

      // Replacing the schedule may reuse an ID from a previous repair.
      await tester.ensureVisible(find.text('Choose backup file'));
      await tester.tap(find.text('Choose backup file'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).first, passphrase);
      await tester.tap(find.text('Unlock'));
      await _pumpUntilFound(tester, find.text('Review this backup'));
      await tester.tap(find.text('Replace schedule'));
      await tester.pumpAndSettle();
      final restored = await container
          .read(scheduleRepositoryProvider)
          .getItems();
      expect(
        restored.map((item) => item.id),
        contains('synthetic-restored-shift'),
      );
      expect(container.read(shiftRefreshNoticeProvider), isNull);
    },
  );

  testWidgets('factory reset requires typing StudyShift before clearing data', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        localReminderServiceProvider.overrideWithValue(
          _RecordingReminderService(),
        ),
      ],
    );
    addTearDown(container.dispose);
    await container
        .read(preferencesRepositoryProvider)
        .setWorkDirectory(
          WorkDirectoryPreferences.defaults.update(
            WorkDirectorySectionId.codes,
            label: 'Patterns',
          ),
        );
    await container
        .read(preferencesRepositoryProvider)
        .setPlannerPersonalization(
          PlannerPersonalizationPreferences(
            work: WorkProfilePreferences(occupation: 'Synthetic role'),
          ),
        );
    var nativeResetCalls = 0;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(resetChannel, (call) async {
      expect(call.method, 'clearAppOwnedState');
      nativeResetCalls++;
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(resetChannel, null));
    await container
        .read(scheduleRepositoryProvider)
        .save(
          ScheduleItem(
            id: 'synthetic-reset-event',
            kind: ScheduleKind.work,
            title: 'Synthetic reset test shift',
            workCategory: WorkCategory.shift,
            employerName: 'Synthetic employer',
            code: 'TEST',
            startDate: CivilDate(2026, 11, 17),
            intervals: [
              EventInterval.sameDay(startMinute: 600, endMinute: 660),
            ],
          ),
        );
    await container
        .read(workOvertimeRepositoryProvider)
        .setForOccurrence(
          (await container.read(scheduleRepositoryProvider).getItems()).single,
          CivilDate(2026, 11, 17),
          60,
        );
    await container.read(workOccurrenceCoworkerRepositoryProvider).restoreItems(
      [
        WorkOccurrenceCoworkers(
          shiftItemId: 'synthetic-reset-event',
          occurrenceDate: CivilDate(2026, 11, 17),
          rosterCode: 'TEST',
          employerName: 'Synthetic employer',
          coworkers: ['Synthetic coworker'],
        ),
      ],
      replaceExisting: true,
    );
    await container
        .read(academicTermRepositoryProvider)
        .save(
          AcademicTerm(
            id: 'synthetic-reset-term',
            institution: 'Synthetic institution',
            name: 'Synthetic term',
            startDate: CivilDate(2026, 9, 1),
            endDate: CivilDate(2026, 12, 31),
          ),
        );
    await container
        .read(scheduleImportHistoryRepositoryProvider)
        .record(
          ScheduleImportHistoryDraft(
            sourceType: ScheduleImportSourceType.csv,
            parserVersion: '1',
            proposedCount: 1,
            rejectedCount: 0,
            skippedCount: 0,
            warningsCount: 0,
            importedAt: DateTime.utc(2026, 11, 17),
          ),
          acceptedCount: 1,
        );
    await database.setPreference('theme', 'dark');
    await container
        .read(workCodeLegendRepositoryProvider)
        .save(
          const WorkCodeLegend(
            id: 'synthetic-reset-code',
            code: 'TEST',
            assignmentDetails: 'Synthetic reset fixture',
          ),
        );
    await container
        .read(supervisorRepositoryProvider)
        .save(
          const SupervisorProfile(
            id: 'synthetic-reset-supervisor',
            name: 'Synthetic supervisor',
          ),
        );

    // Warm UI-facing streams before reset. The schedule delete relies on
    // SQLite cascades for these child tables, which may not be reported as
    // direct updates to the overtime and coworker tables by Drift.
    final overtimeValues = <List<WorkOvertimeAdjustment>>[];
    final coworkerValues = <List<WorkOccurrenceCoworkers>>[];
    final overtimeSubscription = container.listen(
      workOvertimeAdjustmentsProvider,
      (_, next) {
        if (next.hasValue) overtimeValues.add(next.requireValue);
      },
    );
    final coworkerSubscription = container.listen(
      workOccurrenceCoworkersProvider,
      (_, next) {
        if (next.hasValue) coworkerValues.add(next.requireValue);
      },
    );
    addTearDown(overtimeSubscription.close);
    addTearDown(coworkerSubscription.close);
    await tester.pump();
    expect(overtimeValues.last, hasLength(1));
    expect(coworkerValues.last, hasLength(1));
    container.read(shiftRefreshNoticeProvider.notifier).show(const {});

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const BackupRestorePage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Reset app data'),
      260,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('Reset app data'));
    await tester.pumpAndSettle();
    expect(
      find.ancestor(
        of: find.text('Reset app data'),
        matching: find.bySubtype<TextButton>(),
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Reset app data'));
    await tester.pumpAndSettle();
    expect(find.text('Reset StudyShift?'), findsOneWidget);

    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('Type StudyShift to confirm'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, 'StudyShift ');
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Reset permanently'),
          )
          .onPressed,
      isNull,
    );
    await tester.enterText(find.byType(TextField).last, 'StudyShift');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reset permanently'));
    await tester.pumpAndSettle();

    expect(
      await container.read(scheduleRepositoryProvider).getItems(),
      isEmpty,
    );
    expect(
      await container.read(workCodeLegendRepositoryProvider).getItems(),
      isEmpty,
    );
    expect(
      await container.read(supervisorRepositoryProvider).getItems(),
      isEmpty,
    );
    expect(
      await container.read(academicTermRepositoryProvider).getItems(),
      isEmpty,
    );
    expect(
      await container
          .read(scheduleImportHistoryRepositoryProvider)
          .getEntries(),
      isEmpty,
    );
    expect(
      await container.read(workOvertimeRepositoryProvider).getAll(),
      isEmpty,
    );
    expect(
      await container.read(workOccurrenceCoworkerRepositoryProvider).getAll(),
      isEmpty,
    );
    expect(overtimeValues.last, isEmpty);
    expect(coworkerValues.last, isEmpty);
    expect(await database.getPreferences(), isEmpty);
    expect(container.read(shiftRefreshNoticeProvider), isNull);
    expect(nativeResetCalls, 1);
  });

  testWidgets('factory reset waits for owned reminders before deleting data', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final reminderStarted = Completer<void>();
    final finishReminderCleanup = Completer<void>();
    final reminderService = _RecordingReminderService(
      onReconcile: (items) async {
        if (items.isEmpty) {
          reminderStarted.complete();
          await finishReminderCleanup.future;
        }
      },
    );
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        localReminderServiceProvider.overrideWithValue(reminderService),
      ],
    );
    addTearDown(container.dispose);
    final event = ScheduleItem(
      id: 'synthetic-reset-reminder',
      kind: ScheduleKind.work,
      title: 'Synthetic shift with reminder',
      workCategory: WorkCategory.shift,
      startDate: CivilDate(2026, 11, 27),
      intervals: [EventInterval.sameDay(startMinute: 600, endMinute: 660)],
      timeZoneId: 'America/Barbados',
      reminderMinutesBefore: 15,
    );
    await container.read(scheduleRepositoryProvider).save(event);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(resetChannel, (_) async => true);
    addTearDown(() => messenger.setMockMethodCallHandler(resetChannel, null));

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const BackupRestorePage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Reset app data'),
      260,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('Reset app data'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reset app data'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'StudyShift');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reset permanently'));
    await tester.pump();
    await tester.pump();

    expect(reminderService.reconciliations, [isEmpty]);
    final preservedDuringCleanup = await container
        .read(scheduleRepositoryProvider)
        .getItems();
    expect(preservedDuringCleanup.map((item) => item.id), [event.id]);

    // The page can be removed while native cleanup is running. A confirmed
    // reset must finish in the app's provider scope even without its route.
    await tester.pumpWidget(const SizedBox.shrink());
    finishReminderCleanup.complete();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(
      await container.read(scheduleRepositoryProvider).getItems(),
      isEmpty,
    );
  });

  testWidgets('factory reset keeps the schedule if native cleanup fails', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        localReminderServiceProvider.overrideWithValue(
          _RecordingReminderService(),
        ),
      ],
    );
    addTearDown(container.dispose);
    final event = ScheduleItem(
      id: 'synthetic-preserve-on-reset-failure',
      kind: ScheduleKind.personal,
      title: 'Keep this synthetic event',
      startDate: CivilDate(2026, 11, 17),
      intervals: [EventInterval.sameDay(startMinute: 600, endMinute: 660)],
    );
    await container.read(scheduleRepositoryProvider).save(event);
    container.read(shiftRefreshNoticeProvider.notifier).show(const {});
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(resetChannel, (_) async => false);
    addTearDown(() => messenger.setMockMethodCallHandler(resetChannel, null));

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const BackupRestorePage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Reset app data'),
      260,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('Reset app data'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reset app data'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'StudyShift');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reset permanently'));
    await tester.pumpAndSettle();

    final preserved = await container
        .read(scheduleRepositoryProvider)
        .getItems();
    expect(preserved, hasLength(1));
    expect(preserved.single.id, event.id);
    expect(preserved.single.title, event.title);
    expect(container.read(shiftRefreshNoticeProvider), isEmpty);
    expect(
      find.text(
        'Android settings could not be fully cleared. Your schedule was kept and its reminders were re-synced.',
      ),
      findsOneWidget,
    );
    final reminderService = container.read(
      localReminderServiceProvider,
    ) as _RecordingReminderService;
    expect(reminderService.reconciliations, hasLength(1));
    expect(reminderService.reconciliations.single.map((item) => item.id), [
      event.id,
    ]);
  });

  testWidgets('factory reset re-syncs reminders if reminder cleanup fails', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final reminderService = _RecordingReminderService(
      onReconcile: (items) async {
        if (items.isEmpty) throw StateError('cancel failed');
      },
    );
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        localReminderServiceProvider.overrideWithValue(reminderService),
      ],
    );
    addTearDown(container.dispose);
    final event = ScheduleItem(
      id: 'synthetic-reminder-cleanup-failure',
      kind: ScheduleKind.work,
      title: 'Preserve reminder shift',
      workCategory: WorkCategory.shift,
      startDate: CivilDate(2026, 11, 27),
      intervals: [EventInterval.sameDay(startMinute: 600, endMinute: 660)],
      timeZoneId: 'America/Barbados',
      reminderMinutesBefore: 15,
    );
    await container.read(scheduleRepositoryProvider).save(event);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(resetChannel, (_) async => true);
    addTearDown(() => messenger.setMockMethodCallHandler(resetChannel, null));

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const BackupRestorePage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Reset app data'),
      260,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('Reset app data'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reset app data'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'StudyShift');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reset permanently'));
    await tester.pumpAndSettle();

    final preserved = await container
        .read(scheduleRepositoryProvider)
        .getItems();
    expect(preserved.map((item) => item.id), [event.id]);
    expect(reminderService.reconciliations, hasLength(2));
    expect(reminderService.reconciliations.first, isEmpty);
    expect(reminderService.reconciliations.last.map((item) => item.id), [
      event.id,
    ]);
    expect(
      find.text(
        'Reminder cleanup failed before schedule deletion. Your schedule was kept and its reminders were re-synced.',
      ),
      findsOneWidget,
    );
  });
}

Future<Uint8List> _syntheticLinkedBackup(
  String passphrase, {
  int extraMinutes = 45,
  bool completed = false,
}) => const ScheduleBackupCodec().encode(
  [
    ScheduleItem(
      id: 'synthetic-restored-shift',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.shift,
      title: 'Synthetic restored shift',
      isCompleted: completed,
      startDate: CivilDate(2026, 12, 3),
      intervals: [EventInterval.sameDay(startMinute: 600, endMinute: 1080)],
      employerName: 'Synthetic employer',
      code: 'SYN',
      academicTermId: null,
    ),
    ScheduleItem(
      id: 'synthetic-restored-class',
      kind: ScheduleKind.classSession,
      title: 'Synthetic restored class',
      startDate: CivilDate(2026, 12, 4),
      intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 600)],
      academicTermId: 'synthetic-restored-term',
    ),
  ],
  passphrase: passphrase,
  createdAt: DateTime.utc(2026, 12, 4),
  workCodeLegends: const [
    WorkCodeLegend(
      id: 'synthetic-restored-code',
      employer: 'Synthetic employer',
      code: 'SYN',
      assignmentDetails: 'Synthetic role',
    ),
  ],
  academicTerms: [
    AcademicTerm(
      id: 'synthetic-restored-term',
      institution: 'Synthetic institute',
      name: 'Synthetic restored term',
      startDate: CivilDate(2026, 9, 1),
      endDate: CivilDate(2026, 12, 31),
    ),
  ],
  supervisors: const [
    SupervisorProfile(
      id: 'synthetic-restored-supervisor',
      name: 'Synthetic restored supervisor',
    ),
  ],
  overtimeAdjustments: [
    WorkOvertimeAdjustment(
      shiftItemId: 'synthetic-restored-shift',
      occurrenceDate: CivilDate(2026, 12, 3),
      minutes: extraMinutes,
      isCompleted: extraMinutes == 0,
    ),
  ],
  occurrenceCoworkers: [
    WorkOccurrenceCoworkers(
      shiftItemId: 'synthetic-restored-shift',
      occurrenceDate: CivilDate(2026, 12, 3),
      rosterCode: 'SYN',
      employerName: 'Synthetic employer',
      coworkers: const ['Synthetic restored coworker'],
    ),
  ],
);

Future<void> _pumpUntilFound(WidgetTester tester, Finder finder) async {
  for (var attempt = 0; attempt < 150; attempt++) {
    if (finder.evaluate().isNotEmpty) return;
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(finder, findsOneWidget);
}

class _RecordingReminderService extends LocalReminderService {
  _RecordingReminderService({this.onReconcile});

  final Future<void> Function(List<ScheduleItem> items)? onReconcile;
  final reconciliations = <List<ScheduleItem>>[];

  @override
  Future<void> reconcile(List<ScheduleItem> items, {DateTime? now}) async {
    final snapshot = List<ScheduleItem>.unmodifiable(items);
    reconciliations.add(snapshot);
    await onReconcile?.call(snapshot);
  }
}
