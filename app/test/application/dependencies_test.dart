import 'dart:async';
import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/application/dependencies.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/domain/work_session.dart';
import 'package:shift_study/platform/local_reminders.dart';

class _CheckInRecorder extends LocalReminderService {
  final calls = <bool>[];

  @override
  Future<void> reconcile(List<ScheduleItem> items, {DateTime? now}) async {
    calls.add(shiftCheckIns);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const widgetChannel = MethodChannel('app.shiftstudy/widget_snapshot');

  test('check-ins wait for session hydration and follow settings changes', () async {
    final db = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final sessions = StreamController<List<WorkSession>>();
    final service = _CheckInRecorder();
    final container = ProviderContainer(overrides: [
      scheduleDatabaseProvider.overrideWithValue(db),
      workSessionsProvider.overrideWith((ref) => sessions.stream),
      localReminderServiceProvider.overrideWithValue(service),
    ]);
    addTearDown(db.close);
    addTearDown(sessions.close);
    addTearDown(container.dispose);
    container.listen(localReminderSyncProvider, (_, _) {});
    await container.read(appPreferencesProvider.future);
    await container.read(scheduleItemsProvider.future);
    await container.pump();
    expect(service.calls, isEmpty);
    sessions.add([]);
    await container.read(workSessionsProvider.future);
    await container.pump();
    expect(service.calls, [false]);
    await container.read(preferencesRepositoryProvider).setShiftCheckIns(true);
    container.invalidate(appPreferencesProvider);
    await container.read(appPreferencesProvider.future);
    await container.pump();
    expect(service.calls, [false, true]);
  });

  test('widget startup waits for saved work sessions before publishing', () async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final sessions = StreamController<List<WorkSession>>();
    addTearDown(sessions.close);
    final firstSnapshot = Completer<Map<String, dynamic>>();
    var writes = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(widgetChannel, (call) async {
          writes++;
          if (!firstSnapshot.isCompleted) {
            firstSnapshot.complete(
              jsonDecode(call.arguments as String) as Map<String, dynamic>,
            );
          }
          return true;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(widgetChannel, null),
    );
    final now = DateTime.now();
    final date = CivilDate.fromDateTime(now);
    final shift = ScheduleItem(
      id: 'synthetic-widget-hydration',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.shift,
      title: 'Synthetic active shift',
      startDate: date,
      intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 1020)],
      timeZoneId: 'America/Barbados',
    );
    final session = WorkSession(
      id: 'synthetic-active-session',
      scheduleItemId: shift.id,
      occurrenceDate: date,
      title: shift.title,
      category: WorkCategory.shift,
      intervals: [
        WorkSessionInterval(
          startedAt: now.toUtc().subtract(const Duration(minutes: 30)),
        ),
      ],
    );
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        scheduleItemsProvider.overrideWith((ref) => Stream.value([shift])),
        workSessionsProvider.overrideWith((ref) => sessions.stream),
      ],
    );
    addTearDown(container.dispose);
    final subscription = container.listen(
      widgetSnapshotSyncProvider,
      (previous, next) {},
      fireImmediately: true,
    );
    addTearDown(subscription.close);
    await container.read(scheduleItemsProvider.future);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(writes, 0, reason: 'Partial startup data must not replace the saved widget snapshot.');

    sessions.add([session]);
    final snapshot = await firstSnapshot.future.timeout(const Duration(seconds: 2));
    final actual =
        (snapshot['actualWorkSessions'] as List).single as Map<String, dynamic>;
    expect(actual['state'], 'active');
  });

  test(
    'Riverpod wires the local database, repositories and shared queries',
    () async {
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

      expect(
        await container.read(scheduleRepositoryProvider).getItems(),
        isEmpty,
      );
      expect(
        await container.read(preferencesRepositoryProvider).load(),
        isNotNull,
      );
      expect(
        container.read(scheduleQueriesProvider),
        same(container.read(scheduleQueriesProvider)),
      );
    },
  );

  test(
    'app startup and schedule edits republish the local widget snapshot',
    () async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      final firstSnapshot = Completer<Map<String, dynamic>>();
      final editedSnapshot = Completer<Map<String, dynamic>>();
      var writeCount = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(widgetChannel, (call) async {
            expect(call.method, 'saveSnapshot');
            final snapshot =
                jsonDecode(call.arguments as String) as Map<String, dynamic>;
            writeCount++;
            if (writeCount == 1) firstSnapshot.complete(snapshot);
            final today = snapshot['today'] as List<dynamic>;
            if (today.any(
              (entry) =>
                  (entry as Map<String, dynamic>)['id'] == 'synthetic-work',
            )) {
              editedSnapshot.complete(snapshot);
            }
            return true;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(widgetChannel, null),
      );

      final container = ProviderContainer(
        overrides: [
          scheduleDatabaseProvider.overrideWith((ref) {
            ref.onDispose(database.close);
            return database;
          }),
        ],
      );
      addTearDown(container.dispose);
      final syncSubscription = container.listen(
        widgetSnapshotSyncProvider,
        (previous, next) {},
        fireImmediately: true,
      );
      addTearDown(syncSubscription.close);

      expect(
        (await firstSnapshot.future.timeout(
          const Duration(seconds: 2),
        ))['today'],
        isEmpty,
      );

      final now = DateTime.now();
      await container
          .read(scheduleRepositoryProvider)
          .save(
            ScheduleItem(
              id: 'synthetic-work',
              kind: ScheduleKind.work,
              title: 'Test shift',
              startDate: CivilDate.fromDateTime(now),
              intervals: [
                EventInterval.sameDay(startMinute: 600, endMinute: 660),
              ],
            ),
          );

      final updated = await editedSnapshot.future.timeout(
        const Duration(seconds: 2),
      );
      expect((updated['today'] as List).single['id'], 'synthetic-work');
    },
  );

  test(
    'completing a shift republishes its completed state to widgets',
    () async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      final publishedCompletion = Completer<Map<String, dynamic>>();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(widgetChannel, (call) async {
            expect(call.method, 'saveSnapshot');
            final snapshot =
                jsonDecode(call.arguments as String) as Map<String, dynamic>;
            final today = snapshot['today'] as List<dynamic>;
            final completedShift = today
                .whereType<Map<String, dynamic>>()
                .where(
                  (event) =>
                      event['id'] == 'synthetic-early-finish' &&
                      event['isCompleted'] == true,
                );
            if (completedShift.isNotEmpty && !publishedCompletion.isCompleted) {
              publishedCompletion.complete(snapshot);
            }
            return true;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(widgetChannel, null),
      );

      final container = ProviderContainer(
        overrides: [
          scheduleDatabaseProvider.overrideWith((ref) {
            ref.onDispose(database.close);
            return database;
          }),
        ],
      );
      addTearDown(container.dispose);
      final syncSubscription = container.listen(
        widgetSnapshotSyncProvider,
        (previous, next) {},
        fireImmediately: true,
      );
      addTearDown(syncSubscription.close);

      final now = DateTime.now();
      final shift = ScheduleItem(
        id: 'synthetic-early-finish',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.shift,
        title: 'Synthetic shift',
        startDate: CivilDate.fromDateTime(now),
        intervals: [
          EventInterval.sameDay(startMinute: 8 * 60, endMinute: 23 * 60 + 59),
        ],
      );
      await container.read(scheduleRepositoryProvider).save(shift);
      await container
          .read(workOvertimeRepositoryProvider)
          .completeOccurrence(shift, shift.startDate);

      final snapshot = await publishedCompletion.future.timeout(
        const Duration(seconds: 3),
      );
      final today = snapshot['today'] as List<dynamic>;
      expect(today.single['isCompleted'], isTrue);
      final upcoming = snapshot['upcoming'] as List<dynamic>;
      expect(
        upcoming.any((event) => event['id'] == 'synthetic-early-finish'),
        isFalse,
      );
    },
  );

  test('work-session lifecycle republishes Today widget actual state', () async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final activePublished = Completer<void>();
    final pausedPublished = Completer<void>();
    final resumedPublished = Completer<void>();
    final completedPublished = Completer<void>();
    var activePublicationCount = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(widgetChannel, (call) async {
          final snapshot =
              jsonDecode(call.arguments as String) as Map<String, dynamic>;
          final sessions = snapshot['actualWorkSessions'] as List<dynamic>;
          if (sessions.isEmpty) return true;
          final state =
              (sessions.single as Map<String, dynamic>)['state'] as String;
          if (state == 'active') {
            activePublicationCount++;
            if (activePublicationCount >= 2 && !resumedPublished.isCompleted) {
              resumedPublished.complete();
            }
          }
          final target = switch (state) {
            'active' => activePublished,
            'paused' => pausedPublished,
            'completed' => completedPublished,
            _ => null,
          };
          if (target != null && !target.isCompleted) target.complete();
          return true;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(widgetChannel, null),
    );
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
      ],
    );
    addTearDown(container.dispose);
    final syncSubscription = container.listen(
      widgetSnapshotSyncProvider,
      (previous, next) {},
      fireImmediately: true,
    );
    addTearDown(syncSubscription.close);

    // Let the watched Drift streams establish their initial snapshots before
    // mutating the session table; otherwise the test can race provider startup.
    await container.read(scheduleItemsProvider.future);
    await container.read(workSessionsProvider.future);

    final now = DateTime.now().toUtc();
    final occurrenceDate = CivilDate.fromDateTime(DateTime.now());
    final session = await container
        .read(workSessionRepositoryProvider)
        .startUnscheduled(
          title: 'Synthetic extra shift',
          category: WorkCategory.shift,
          occurrenceDate: occurrenceDate,
          startedAt: now.subtract(const Duration(minutes: 30)),
        );
    await activePublished.future.timeout(
      const Duration(seconds: 2),
      onTimeout: () =>
          throw StateError('Active widget snapshot was not published.'),
    );

    await container
        .read(workSessionRepositoryProvider)
        .pause(session.id, pausedAt: now.subtract(const Duration(minutes: 20)));
    await pausedPublished.future.timeout(
      const Duration(seconds: 2),
      onTimeout: () =>
          throw StateError('Paused widget snapshot was not published.'),
    );

    await container
        .read(workSessionRepositoryProvider)
        .resume(
          session.id,
          resumedAt: now.subtract(const Duration(minutes: 10)),
        );
    await resumedPublished.future.timeout(
      const Duration(seconds: 2),
      onTimeout: () =>
          throw StateError('Resumed widget snapshot was not published.'),
    );

    await container
        .read(workSessionRepositoryProvider)
        .finish(
          session.id,
          finishedAt: now.subtract(const Duration(minutes: 1)),
        );
    await completedPublished.future.timeout(
      const Duration(seconds: 2),
      onTimeout: () =>
          throw StateError('Completed widget snapshot was not published.'),
    );
  });
}
