import 'package:flutter/services.dart';

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shift_study/data/preferences_repository.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/domain/work_overtime.dart';
import 'package:shift_study/domain/work_session.dart';
import 'package:shift_study/platform/local_reminders.dart';
import 'package:shift_study/platform/notification_settings_bridge.dart';
import 'package:shift_study/platform/reminder_refill.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tzdata.initializeTimeZones();
  const channel = MethodChannel('dexterous.com/flutter/local_notifications');

  test('reminder initialization recovers on the next reconciliation', () async {
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    var attempts = 0;
    var scheduled = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'initialize':
          if (++attempts == 1) throw PlatformException(code: 'transient_init');
          return true;
        case 'areNotificationsEnabled':
          return true;
        case 'canScheduleExactNotifications':
          return false;
        case 'pendingNotificationRequests':
        case 'getActiveNotifications':
          return const <Map<String, Object?>>[];
        case 'zonedSchedule':
          scheduled++;
      }
      return null;
    });
    final service = LocalReminderService();
    final item = ScheduleItem(
      id: 'synthetic-restart',
      title: 'Workshop',
      kind: ScheduleKind.work,
      startDate: const CivilDate(2096, 12, 28),
      timeZoneId: 'UTC',
      reminderMinutesBefore: 15,
      intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 600)],
    );
    final now = DateTime.utc(2096, 12, 28, 8);
    await expectLater(
      service.reconcile([item], now: now),
      throwsA(
        isA<PlatformException>().having(
          (e) => e.code,
          'code',
          'transient_init',
        ),
      ),
    );
    expect(attempts, 1);
    expect(scheduled, 0);

    await service.reconcile([item], now: now);
    await service.initialize();
    expect(attempts, 2);
    expect(scheduled, 1);
  });

  test(
    'day-before exam alert is optional, private and independently cancelled',
    () async {
      final exam = ScheduleItem(
        id: 'qa-exam',
        title: 'Mathematics',
        kind: ScheduleKind.deadline,
        startDate: CivilDate(2096, 12, 28),
        timeZoneId: 'America/Barbados',
        reminderMinutesBefore: 15,
        intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 600)],
      );
      final now = DateTime.utc(2096, 12, 26);
      final pending = <int, Map<String, Object?>>{};
      var issued = 0;
      AndroidFlutterLocalNotificationsPlugin.registerWith();
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'initialize':
          case 'areNotificationsEnabled':
          case 'canScheduleExactNotifications':
            return true;
          case 'pendingNotificationRequests':
            return pending.values.toList();
          case 'getActiveNotifications':
            return const <Map<String, Object?>>[];
          case 'zonedSchedule':
            issued++;
            final args = call.arguments as Map;
            pending[args['id'] as int] = {
              for (final key in ['id', 'title', 'body', 'payload'])
                key: args[key],
            };
          case 'cancel':
            pending.remove(call.arguments['id']);
        }
        return null;
      });
      final service = LocalReminderService(use24HourTime: true);
      await service.reconcile([exam], now: now);
      final regular = pending.values.single;
      service.studyDayBefore = true;
      await service.reconcile([exam], now: now);
      await service.reconcile([exam], now: now);
      expect(issued, 2);
      expect(pending, hasLength(2));
      final early = pending.values.singleWhere((a) => a != regular);
      expect(early['body'], 'Exam in 24 hours · 2096-12-28 · 09:00');
      final payload = early['payload'] as String;
      expect(Uri.decodeComponent(payload), endsWith('|1440'));
      expect(
        ReminderDestination.parse(payload)?.resolve([exam])?.date,
        exam.startDate,
      );
      final delayed = DateTime.utc(2096, 12, 27, 13, 1);
      await service.reconcile([exam], now: delayed);
      expect(pending, hasLength(2));
      service.studyDayBefore = false;
      await service.reconcile([exam], now: delayed);
      expect(pending.values.single, regular);
      service.studyDayBefore = true;
      await service.reconcile([
        exam.copyWith(reminderMinutesBefore: 1440),
      ], now: now);
      expect(pending.values.single['payload'], payload);
      await service.reconcile([
        exam.copyWith(reminderMinutesBefore: null),
      ], now: now);
      expect(pending, isEmpty);
      service.hideSensitiveContent = true;
      await service.reconcile([exam], now: now);
      expect(pending, hasLength(2));
      for (final alert in pending.values) {
        expect(alert['title'], 'StudyShift reminder');
        expect(alert['body'], 'Open StudyShift for details.');
      }
      await service.reconcile([exam.copyWith(isCompleted: true)], now: now);
      expect(pending, isEmpty);
    },
  );

  test(
    'shift check-ins follow the saved occurrence and cancel on early finish',
    () async {
      // The plugin validates against its real clock before reaching the mock.
      final day = CivilDate(2096, 12, 28);
      final item = ScheduleItem(
        id: 'split-qa',
        title: 'Split',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.shift,
        startDate: day,
        timeZoneId: 'America/Barbados',
        reminderMinutesBefore: 0,
        intervals: [
          EventInterval.sameDay(startMinute: 540, endMinute: 720),
          EventInterval(
            startDayOffset: 0,
            startMinute: 900,
            endDayOffset: 1,
            endMinute: 60,
          ),
        ],
      );
      final now = DateTime.utc(2096, 12, 28, 12, 55);
      final session = WorkSession(
        id: 'started',
        scheduleItemId: item.id,
        occurrenceDate: day,
        title: item.title,
        category: WorkCategory.shift,
        intervals: [WorkSessionInterval(startedAt: now)],
      );
      AndroidFlutterLocalNotificationsPlugin.registerWith();
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final pending = <int, Map<String, Object?>>{};
      var issued = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'initialize':
          case 'areNotificationsEnabled':
          case 'canScheduleExactNotifications':
            return true;
          case 'pendingNotificationRequests':
            return pending.values.toList();
          case 'getActiveNotifications':
            return const <Map<String, Object?>>[];
          case 'zonedSchedule':
            issued++;
            final args = call.arguments as Map;
            pending[args['id'] as int] = {
              for (final key in ['id', 'title', 'body', 'payload'])
                key: args[key],
            };
          case 'cancel':
            pending.remove(call.arguments['id']);
        }
        return null;
      });
      final service = LocalReminderService()..sessions = [session];
      await service.reconcile([item], now: now);
      expect(pending, isEmpty);
      service.shiftCheckIns = true;
      await service.reconcile([item], now: now);
      await service.reconcile([item], now: now);
      expect(issued, 2);
      expect(pending, hasLength(2));
      expect(
        pending.values.map((entry) {
          final key = Uri.decodeComponent(
            (entry['payload'] as String).substring(
              ReminderDestination.payloadPrefix.length,
            ),
          );
          return int.parse(key.split('|')[2]);
        }),
        [
          DateTime.utc(2096, 12, 28, 18, 55).millisecondsSinceEpoch,
          DateTime.utc(2096, 12, 29, 5).millisecondsSinceEpoch,
        ],
      );
      for (final alert in pending.values) {
        final destination = ReminderDestination.parse(
          alert['payload'] as String,
        );
        expect(destination?.resolve([item])?.date, day);
      }
      service.hideSensitiveContent = true;
      await service.reconcile([item], now: now);
      expect(pending, hasLength(2));
      expect(
        pending.values.every(
          (a) => a['body'] == 'Open StudyShift for details.',
        ),
        isTrue,
      );
      final finish = now.add(const Duration(hours: 1));
      service.sessions = [
        WorkSession(
          id: session.id,
          scheduleItemId: item.id,
          occurrenceDate: day,
          title: item.title,
          category: WorkCategory.shift,
          completedAt: finish,
          intervals: [WorkSessionInterval(startedAt: now, endedAt: finish)],
        ),
      ];
      await service.reconcile([item], now: finish);
      expect(pending, isEmpty);
    },
  );

  test(
    'untracked completion and undo affect only the chosen work date',
    () async {
      const day = CivilDate(2096, 12, 21);
      final next = day.addDays(7);
      final item = ScheduleItem(
        id: 'weekly-split',
        title: 'Weekly split',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.shift,
        startDate: day,
        timeZoneId: 'UTC',
        reminderMinutesBefore: 15,
        recurrence: WeeklyRecurrence(weekdays: {day.weekday}, until: next),
        intervals: [
          EventInterval.sameDay(startMinute: 540, endMinute: 720),
          EventInterval.sameDay(startMinute: 900, endMinute: 1020),
        ],
      );
      final pending = <int, Map<String, Object?>>{};
      final issued = <int>[];
      AndroidFlutterLocalNotificationsPlugin.registerWith();
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'initialize':
          case 'areNotificationsEnabled':
          case 'canScheduleExactNotifications':
            return true;
          case 'pendingNotificationRequests':
            return pending.values.toList();
          case 'getActiveNotifications':
            return const <Map<String, Object?>>[];
          case 'zonedSchedule':
            final args = call.arguments as Map;
            final id = args['id'] as int;
            issued.add(id);
            pending[id] = {
              for (final key in ['id', 'title', 'body', 'payload'])
                key: args[key],
            };
          case 'cancel':
            pending.remove(call.arguments['id']);
        }
        return null;
      });
      final service = LocalReminderService();
      final before = DateTime.utc(2096, 12, 21, 8);
      Future<void> sync(bool completed, {DateTime? now}) async {
        configureReminderService(service, AppPreferences.decode({}), const [], [
          WorkOvertimeAdjustment(
            shiftItemId: item.id,
            occurrenceDate: day,
            minutes: 15,
            isCompleted: completed,
            completedAt: completed ? before : null,
          ),
        ]);
        await service.reconcile([item], now: now ?? before);
      }

      await sync(false);
      expect(pending, hasLength(2));
      final first = issued.first;
      final second = issued.last;
      expect(
        ReminderDestination.parse(pending[second]!['payload'] as String)
            ?.occurrenceDate,
        next,
      );
      await sync(true);
      expect(pending.keys, [second]);
      await sync(true);
      expect(issued, [first, second]);
      await sync(false);
      expect(issued, [first, second, first]);
      // A delayed, already due notification must also be removed on completion.
      await sync(true, now: DateTime.utc(2096, 12, 21, 8, 46));
      expect(pending.keys, [second]);
    },
  );

  test('resume keeps a due inexact alarm only while still valid', () async {
    final item = _item(id: 'delayed', title: 'PM', startMinute: 638);
    final start = DateTime.utc(2026, 11, 6, 14, 38);
    final post = _active(
      item,
      startEpoch: start.millisecondsSinceEpoch,
      id: 21,
    );
    final actions = <String>[];
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'initialize':
        case 'areNotificationsEnabled':
          return true;
        case 'pendingNotificationRequests':
          return [
            {
              'id': 21,
              'title': post['title'],
              'body': post['body'],
              'payload': post['tag'],
            },
          ];
        case 'getActiveNotifications':
          return const <Map<String, Object?>>[];
        case 'cancel':
        case 'zonedSchedule':
          actions.add(call.method);
      }
      return null;
    });
    final service = LocalReminderService(use24HourTime: false);
    final resumed = start.add(const Duration(seconds: 25));
    await service.reconcile([item], now: resumed);
    expect(actions, isEmpty);
    // Each synthetic snapshot presents the original pending alarm again.
    await service.reconcile([item.copyWith(title: 'Edited')], now: resumed);
    await service.reconcile([item.copyWith(isCompleted: true)], now: resumed);
    await service.reconcile([item], now: start.add(const Duration(hours: 1)));
    await LocalReminderService(hideSensitiveContent: true)
        .reconcile([item], now: resumed);
    expect(actions, List.filled(4, 'cancel'));
  });

  test(
    'editing or completing a shift clears only the affected visible reminders',
    () async {
      final now = DateTime.utc(2026, 11, 6, 14, 10);
      final unchanged = _item(
        id: 'keep',
        title: 'Keep reminder',
        startMinute: 10 * 60 + 4,
      );
      final edited = _item(
        id: 'edited',
        title: 'Edited reminder',
        startMinute: 10 * 60 + 9,
      );
      final finished = _item(
        id: 'finished',
        title: 'Completed early',
        startMinute: 10 * 60 + 4,
      );
      final notifications = [
        _active(
          finished,
          startEpoch: DateTime.utc(2026, 11, 6, 14, 4).millisecondsSinceEpoch,
          id: 14,
        ),
        _active(
          unchanged,
          startEpoch: DateTime.utc(2026, 11, 6, 14, 4).millisecondsSinceEpoch,
          id: 11,
        ),
        _active(
          edited,
          startEpoch: DateTime.utc(2026, 11, 6, 14, 4).millisecondsSinceEpoch,
          id: 12,
        ),
        const {
          'id': 13,
          'channelId': 'schedule_reminders',
          'tag': null,
          'title': 'Unrelated notification',
          'body': 'Keep me',
        },
      ];
      final cancelled = <Map<Object?, Object?>>[];
      AndroidFlutterLocalNotificationsPlugin.registerWith();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'initialize':
              case 'areNotificationsEnabled':
                return true;
              case 'pendingNotificationRequests':
                return const <Map<String, Object?>>[];
              case 'getActiveNotifications':
                return notifications;
              case 'cancel':
                cancelled.add(
                  Map<Object?, Object?>.from(call.arguments as Map),
                );
                return true;
              default:
                return null;
            }
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      await LocalReminderService().reconcile([
        unchanged,
        edited,
        finished.copyWith(isCompleted: true),
      ], now: now);

      expect(cancelled.map((entry) => entry['id']), unorderedEquals([12, 14]));
      cancelled.clear();
      await LocalReminderService().reconcile([
        unchanged,
        edited,
        finished.copyWith(isCompleted: true),
      ], now: DateTime.utc(2026, 11, 6, 15, 4));
      expect(
        cancelled.map((entry) => entry['id']),
        unorderedEquals([11, 12, 14]),
      );
      for (final entry in cancelled) {
        expect(entry['tag'], startsWith('shift-study-reminder:'));
      }
    },
  );

  test(
    'empty reset reconciliation cancels only StudyShift reminders',
    () async {
      final notifications = [
        {
          'id': 41,
          'payload':
              'shift-study-reminder:old-event%7C2026-11-06%7C1793973600000%7C0',
          'title': 'Old StudyShift reminder',
          'body': 'Starting now',
        },
        {
          'id': 42,
          'payload': 'another-app:leave-me-alone',
          'title': 'Unrelated pending reminder',
          'body': 'Keep me',
        },
      ];
      final active = [
        {
          'id': 51,
          'channelId': 'schedule_reminders',
          'tag':
              'shift-study-reminder:old-event%7C2026-11-06%7C1793973600000%7C0',
          'title': 'Old StudyShift alert',
          'body': 'Starting now',
        },
        const {
          'id': 52,
          'channelId': 'calendar_alerts',
          'tag': 'calendar:reminder',
          'title': 'Unrelated active notification',
          'body': 'Keep me',
        },
      ];
      final cancelled = <Map<Object?, Object?>>[];
      AndroidFlutterLocalNotificationsPlugin.registerWith();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'initialize':
              case 'areNotificationsEnabled':
                return true;
              case 'pendingNotificationRequests':
                return notifications;
              case 'getActiveNotifications':
                return active;
              case 'cancel':
                cancelled.add(
                  Map<Object?, Object?>.from(call.arguments as Map),
                );
                return true;
              default:
                return null;
            }
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      await LocalReminderService().reconcile(
        const [],
        now: DateTime.utc(2026, 11, 1),
      );

      expect(cancelled.map((entry) => entry['id']), containsAll([41, 51]));
      expect(cancelled.map((entry) => entry['id']), hasLength(2));
      expect(
        cancelled.every((entry) => entry['id'] != 42 && entry['id'] != 52),
        isTrue,
      );
    },
  );

  test('permission revocation cancels app reminders and granting it restores them', () async {
    final now = DateTime.now();
    final startDate = CivilDate.fromDateTime(now.add(const Duration(days: 3)));
    final item = ScheduleItem(
      id: 'synthetic-permission-recovery',
      kind: ScheduleKind.work,
      title: 'Synthetic permission recovery',
      startDate: startDate,
      intervals: [EventInterval.sameDay(startMinute: 600, endMinute: 660)],
      timeZoneId: 'America/Barbados',
      reminderMinutesBefore: 30,
    );
    final start = tz.TZDateTime(
      tz.getLocation('America/Barbados'),
      startDate.year,
      startDate.month,
      startDate.day,
      10,
    );
    final payload =
        'shift-study-reminder:${Uri.encodeComponent('${item.id}|$startDate|${start.millisecondsSinceEpoch}|30')}';
    final pending = <Map<String, Object?>>[
      {
        'id': 81,
        'title': item.title,
        'body': 'Starts in 30 minutes',
        'payload': payload,
      },
      const {
        'id': 82,
        'title': 'Another app reminder',
        'body': 'Keep this reminder',
        'payload': 'another-app:reminder',
      },
    ];
    var notificationsAllowed = false;
    var exactAllowed = false;
    final cancelled = <int>[];
    final scheduled = <Map<Object?, Object?>>[];
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'initialize':
              return true;
            case 'areNotificationsEnabled':
              return notificationsAllowed;
            case 'pendingNotificationRequests':
              return pending;
            case 'getActiveNotifications':
              return const <Map<String, Object?>>[];
            case 'cancel':
              final id = (call.arguments as Map)['id'] as int;
              cancelled.add(id);
              pending.removeWhere((request) => request['id'] == id);
              return true;
            case 'canScheduleExactNotifications':
              return exactAllowed;
            case 'zonedSchedule':
              final arguments = Map<Object?, Object?>.from(
                call.arguments as Map,
              );
              scheduled.add(arguments);
              pending.add({
                'id': arguments['id'],
                'title': arguments['title'],
                'body': arguments['body'],
                'payload': arguments['payload'],
              });
              return null;
            default:
              return null;
          }
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    final service = LocalReminderService();
    await service.reconcile([item], now: now);

    expect(cancelled, [81]);
    expect(scheduled, isEmpty);
    expect(pending.single['id'], 82);

    notificationsAllowed = true;
    await service.reconcile([item], now: now);

    expect(scheduled, hasLength(1));
    expect(scheduled.single['title'], item.title);
    expect(scheduled.single['payload'], startsWith('shift-study-reminder:'));
    expect(pending.any((request) => request['id'] == 82), isTrue);

    // A class at exactly the same time must survive as a separate destination.
    final lesson = ScheduleItem(
      id: 'synthetic-class-recovery',
      kind: ScheduleKind.classSession,
      title: 'Synthetic class',
      startDate: startDate,
      intervals: [EventInterval.sameDay(startMinute: 600, endMinute: 660)],
      timeZoneId: 'America/Barbados',
      reminderMinutesBefore: 30,
    );
    final shiftId = scheduled.single['id'];
    await service.reconcile([item, lesson], now: now);
    await service.reconcile([lesson, item], now: now);
    expect(scheduled, hasLength(2));
    final classId = scheduled.last['id'];
    expect(classId, isNot(shiftId));
    final destination = ReminderDestination.parse(
      scheduled.last['payload'] as String?,
    );
    expect(destination?.itemId, lesson.id);
    expect(destination?.occurrenceDate, startDate);
    await service.reconcile([item], now: now);
    expect(cancelled, [81, classId]);
    expect(
      pending.map((request) => request['id']),
      unorderedEquals([82, shiftId]),
    );
    // Android keeps the plugin's pending list across process restarts.
    exactAllowed = true;
    final reopened = LocalReminderService();
    await reopened.reconcile([item], now: now);
    await reopened.reconcile([item], now: now);
    expect(scheduled, hasLength(3));
    expect(scheduled.last['payload'], scheduled.first['payload']);
    expect(scheduled.last['id'], isNot(shiftId));
    expect(pending, hasLength(2));
    exactAllowed = false;
    await reopened.reconcile([item], now: now);
    expect(scheduled, hasLength(4));
    expect(scheduled.last['id'], shiftId);
    expect(pending.map((entry) => entry['id']), unorderedEquals([82, shiftId]));
  });

  test(
    'notification permission flow does not request exact-alarm access',
    () async {
      final calls = <String>[];
      final settingsCalls = <String>[];
      AndroidFlutterLocalNotificationsPlugin.registerWith();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call.method);
            return switch (call.method) {
              'initialize' => true,
              'requestNotificationsPermission' => true,
              'areNotificationsEnabled' => true,
              'canScheduleExactNotifications' => false,
              _ => null,
            };
          });
      const settingsChannel = MethodChannel('app.shiftstudy/settings');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(settingsChannel, (call) async {
            settingsCalls.add(call.method);
            return null;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(settingsChannel, null);
      });

      final service = LocalReminderService(
        settingsBridge: const NotificationSettingsBridge(
          channel: settingsChannel,
          isWeb: false,
          platform: TargetPlatform.android,
        ),
      );
      final result = await service.requestPermissions();
      final notificationsOnlyAllowed = await service
          .requestNotificationPermission();

      expect(result.notificationsAllowed, isTrue);
      expect(result.exactTimingAllowed, isFalse);
      expect(notificationsOnlyAllowed, isTrue);
      expect(
        calls.where((call) => call == 'requestNotificationsPermission'),
        hasLength(2),
      );
      expect(calls, contains('canScheduleExactNotifications'));
      expect(calls, isNot(contains('requestExactAlarmsPermission')));
      expect(settingsCalls, [
        'recordNotificationPermissionRequest',
        'recordNotificationPermissionRequest',
      ]);
    },
  );

  test(
    'posted reminders show stable local times and expire after work',
    () async {
      final startDate = CivilDate.fromDateTime(
        DateTime.now().add(const Duration(days: 3)),
      );
      final item = ScheduleItem(
        id: 'visible-shift',
        kind: ScheduleKind.work,
        title: 'DA',
        code: 'DA',
        startDate: startDate,
        intervals: [
          EventInterval.sameDay(startMinute: 14 * 60, endMinute: 22 * 60),
        ],
        timeZoneId: 'America/Halifax',
        reminderMinutesBefore: 60,
      );
      final schedules = <Map<Object?, Object?>>[];
      AndroidFlutterLocalNotificationsPlugin.registerWith();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            return switch (call.method) {
              'initialize' ||
              'areNotificationsEnabled' ||
              'canScheduleExactNotifications' => true,
              'pendingNotificationRequests' ||
              'getActiveNotifications' => const <Map<String, Object?>>[],
              'zonedSchedule' => () {
                schedules.add(
                  Map<Object?, Object?>.from(call.arguments as Map),
                );
                return null;
              }(),
              _ => null,
            };
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final service = LocalReminderService(
        use24HourTime: false,
        defaultEmployerName: 'DEMO',
      );
      await service.reconcile([item], now: DateTime.now());

      expect(schedules, hasLength(1));
      expect(schedules.single['title'], 'DEMO DA');
      expect(schedules.single['body'], 'Shift · 2:00 PM–10:00 PM · $startDate');
      final details = schedules.single['platformSpecifics'] as Map;
      expect(details['timeoutAfter'], const Duration(hours: 9).inMilliseconds);

      schedules.clear();
      service.use24HourTime = true;
      await service.reconcile([item], now: DateTime.now());
      expect(schedules, hasLength(1));
      expect(schedules.single['body'], 'Shift · 14:00–22:00 · $startDate');
      schedules.clear();
      await service.reconcile([
        ScheduleItem(
          id: item.id,
          kind: item.kind,
          title: item.title,
          startDate: item.startDate,
          timeZoneId: item.timeZoneId,
          reminderMinutesBefore: 60,
          intervals: [
            EventInterval.sameDay(startMinute: 360, endMinute: 540),
            EventInterval.sameDay(startMinute: 720, endMinute: 960),
          ],
        ),
      ], now: DateTime.now());
      expect(
        schedules.single['body'],
        'Shift · 06:00–09:00, 12:00–16:00 · $startDate',
      );
      schedules.clear();
      await service.reconcile([
        ScheduleItem(
          id: item.id,
          kind: item.kind,
          title: item.title,
          startDate: item.startDate,
          timeZoneId: item.timeZoneId,
          reminderMinutesBefore: 60,
          intervals: [
            EventInterval.overnight(startMinute: 1320, endMinute: 360),
          ],
        ),
      ], now: DateTime.now());
      expect(
        schedules.single['body'],
        'Shift · 22:00–06:00 (+1 day) · $startDate',
      );
    },
  );

  test(
    'hidden notification content omits event titles and timing details',
    () async {
      final now = DateTime.now().toUtc();
      final startDate = CivilDate.fromDateTime(
        now.add(const Duration(days: 3)),
      );
      final item = ScheduleItem(
        id: 'private',
        kind: ScheduleKind.work,
        title: 'Private clinic shift',
        startDate: startDate,
        intervals: [
          EventInterval.sameDay(startMinute: 10 * 60, endMinute: 11 * 60),
        ],
        timeZoneId: 'America/Halifax',
        reminderMinutesBefore: 0,
      );
      final schedules = <Map<Object?, Object?>>[];
      AndroidFlutterLocalNotificationsPlugin.registerWith();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'initialize':
                return true;
              case 'areNotificationsEnabled':
                return true;
              case 'pendingNotificationRequests':
                return const <Map<String, Object?>>[];
              case 'getActiveNotifications':
                return const <Map<String, Object?>>[];
              case 'canScheduleExactNotifications':
                return false;
              case 'zonedSchedule':
                schedules.add(
                  Map<Object?, Object?>.from(call.arguments as Map),
                );
                return null;
              default:
                return null;
            }
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      await LocalReminderService(
        hideSensitiveContent: true,
        defaultEmployerName: 'Private clinic',
      ).reconcile([item], now: now);

      expect(schedules, hasLength(1));
      expect(schedules.single['title'], 'StudyShift reminder');
      expect(schedules.single['body'], 'Open StudyShift for details.');
      expect(schedules.single['title'], isNot(contains('Private clinic')));
      expect(schedules.single['body'], isNot(contains('minutes')));
    },
  );

  test(
    'enabling privacy replaces pending and clears detailed active alerts',
    () async {
      final now = DateTime.now().toUtc();
      final startDate = CivilDate.fromDateTime(
        now.add(const Duration(days: 3)),
      );
      final start = tz.TZDateTime(
        tz.getLocation('America/Halifax'),
        startDate.year,
        startDate.month,
        startDate.day,
        10,
      );
      final item = ScheduleItem(
        id: 'private-existing',
        kind: ScheduleKind.work,
        title: 'Private clinic shift',
        startDate: startDate,
        intervals: [
          EventInterval.sameDay(startMinute: 10 * 60, endMinute: 11 * 60),
        ],
        timeZoneId: 'America/Halifax',
        reminderMinutesBefore: 0,
      );
      final startEpoch = start.millisecondsSinceEpoch;
      final key = '${item.id}|$startDate|$startEpoch|0';
      final payload = 'shift-study-reminder:${Uri.encodeComponent(key)}';
      final cancelled = <Map<Object?, Object?>>[];
      final scheduled = <Map<Object?, Object?>>[];
      AndroidFlutterLocalNotificationsPlugin.registerWith();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'initialize':
              case 'areNotificationsEnabled':
              case 'canScheduleExactNotifications':
                return true;
              case 'pendingNotificationRequests':
                return [
                  {
                    'id': 71,
                    'title': item.title,
                    'body': 'Starting now',
                    'payload': payload,
                  },
                ];
              case 'getActiveNotifications':
                return [
                  {
                    'id': 72,
                    'channelId': 'schedule_reminders',
                    'tag': payload,
                    'title': item.title,
                    'body': 'Starting now',
                  },
                ];
              case 'cancel':
                cancelled.add(
                  Map<Object?, Object?>.from(call.arguments as Map),
                );
                return true;
              case 'zonedSchedule':
                scheduled.add(
                  Map<Object?, Object?>.from(call.arguments as Map),
                );
                return null;
              default:
                return null;
            }
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      await LocalReminderService(hideSensitiveContent: true)
          .reconcile([item], now: now);

      expect(cancelled.map((entry) => entry['id']), containsAll([71, 72]));
      expect(scheduled, hasLength(1));
      expect(scheduled.single['title'], 'StudyShift reminder');
      expect(scheduled.single['body'], 'Open StudyShift for details.');
    },
  );

  test('reconciliation does not overlap a newer schedule snapshot', () async {
    final now = DateTime.now();
    final item = ScheduleItem(
      id: 'synthetic-reminder-race',
      kind: ScheduleKind.work,
      title: 'Synthetic reminder race',
      startDate: CivilDate.fromDateTime(now.add(const Duration(days: 1))),
      intervals: [
        EventInterval.sameDay(startMinute: 9 * 60, endMinute: 17 * 60),
      ],
      timeZoneId: 'America/Barbados',
      reminderMinutesBefore: 0,
    );
    final firstPendingRead = Completer<void>();
    final releaseFirstPendingRead = Completer<void>();
    final calls = <String>[];
    var pendingReads = 0;
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'initialize':
              return true;
            case 'areNotificationsEnabled':
              return true;
            case 'pendingNotificationRequests':
              final read = ++pendingReads;
              calls.add('pending-$read-start');
              if (read == 1) {
                firstPendingRead.complete();
                await releaseFirstPendingRead.future;
              }
              calls.add('pending-$read-end');
              return const <Map<String, Object?>>[];
            case 'getActiveNotifications':
              return const <Map<String, Object?>>[];
            case 'canScheduleExactNotifications':
              return false;
            case 'zonedSchedule':
              calls.add('schedule');
              return null;
            default:
              return null;
          }
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    final service = LocalReminderService();
    final first = service.reconcile([item], now: now);
    await firstPendingRead.future;
    final second = service.reconcile(const [], now: now);
    await Future<void>.delayed(Duration.zero);
    final readsBeforeFirstCompleted = pendingReads;
    releaseFirstPendingRead.complete();
    await Future.wait([first, second]);

    expect(readsBeforeFirstCompleted, 1);
    expect(
      calls.indexOf('schedule'),
      lessThan(calls.indexOf('pending-2-start')),
    );
  });
}

ScheduleItem _item({
  required String id,
  required String title,
  required int startMinute,
}) => ScheduleItem(
  id: id,
  kind: ScheduleKind.work,
  title: title,
  startDate: CivilDate(2026, 11, 6),
  intervals: [
    EventInterval.sameDay(
      startMinute: startMinute,
      endMinute: startMinute + 60,
    ),
  ],
  timeZoneId: 'America/Halifax',
  reminderMinutesBefore: 0,
);

Map<String, Object?> _active(
  ScheduleItem item, {
  required int startEpoch,
  required int id,
}) {
  final key =
      '${item.id}|${item.startDate}|$startEpoch|${item.reminderMinutesBefore}';
  final startMinute = item.intervals.first.startMinute;
  final hour24 = startMinute ~/ 60;
  final hour12 = hour24 % 12 == 0 ? 12 : hour24 % 12;
  final minute = (startMinute % 60).toString().padLeft(2, '0');
  final period = hour24 < 12 ? 'AM' : 'PM';
  final end = item.intervals.first.endMinute ~/ 60;
  final endHour = end % 12 == 0 ? 12 : end % 12;
  final endPeriod = end < 12 ? 'AM' : 'PM';
  return {
    'id': id,
    'channelId': 'schedule_reminders',
    'tag': 'shift-study-reminder:${Uri.encodeComponent(key)}',
    'title': item.title,
    'body':
        'Shift · $hour12:$minute $period–$endHour:$minute $endPeriod · ${item.startDate}',
  };
}
