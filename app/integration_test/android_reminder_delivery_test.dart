import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/platform/local_reminders.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('scheduled reminder is delivered with private content', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
    tzdata.initializeTimeZones();
    final barbados = tz.getLocation('America/Barbados');
    final target = tz.TZDateTime.now(barbados).add(const Duration(minutes: 1));
    final startMinute = target.hour * 60 + target.minute;
    final reminderId =
        'qa-reminder-delivery-${DateTime.now().microsecondsSinceEpoch}';
    final service = LocalReminderService(hideSensitiveContent: true);
    await service.reconcile(const []);
    final event = ScheduleItem(
      id: reminderId,
      kind: ScheduleKind.work,
      title: 'QA private roster title',
      startDate: CivilDate(target.year, target.month, target.day),
      timeZoneId: 'America/Barbados',
      intervals: [
        EventInterval.sameDay(
          startMinute: startMinute,
          endMinute: startMinute + 1,
        ),
      ],
      reminderMinutesBefore: 0,
      code: 'QA-RMD',
    );

    await service.reconcile([event]);

    final observer = FlutterLocalNotificationsPlugin();
    await observer.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('@drawable/ic_stat_schedule'),
      ),
    );
    final pending = await observer.pendingNotificationRequests();
    expect(
      pending.any(
        (request) =>
            request.payload?.contains(reminderId) ?? false,
      ),
      isTrue,
      reason: 'the current Review app should schedule the synthetic reminder',
    );

    await tester.runAsync(() async {
      final deadline = DateTime.now().add(const Duration(minutes: 2));
      while (DateTime.now().isBefore(deadline)) {
        final active = await observer.getActiveNotifications();
        final delivered = active.where(
          (notification) =>
              notification.channelId == 'schedule_reminders' &&
              (notification.tag?.contains(reminderId) ?? false),
        );
        if (delivered.isNotEmpty) {
          expect(delivered.single.title, 'StudyShift reminder');
          expect(delivered.single.title, isNot('QA private roster title'));
          expect(delivered.single.body, 'A scheduled item is coming up.');
          return;
        }
        await Future<void>.delayed(const Duration(seconds: 2));
      }
      fail('The scheduled local reminder did not appear within two minutes.');
    });
    await service.reconcile(const []);
  });
}
