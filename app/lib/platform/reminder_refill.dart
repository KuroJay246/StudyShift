import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../data/preferences_repository.dart';
import '../data/schedule_database.dart';
import '../data/schedule_repository.dart';
import '../data/work_overtime_repository.dart';
import '../data/work_session_repository.dart';
import '../domain/work_overtime.dart';
import '../domain/work_session.dart';
import 'local_reminders.dart';

const _channel = MethodChannel('app.shiftstudy/reminder_refill');

Future<void> scheduleReminderRefill(Duration? delay) async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
  await _channel.invokeMethod<void>('schedule', delay?.inMilliseconds);
}

void bindReminderRefill(Future<void> Function()? refresh) {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
  _channel.setMethodCallHandler(
    refresh == null
        ? null
        : (call) async {
            if (call.method != 'refresh') throw MissingPluginException();
            await refresh();
          },
  );
}

void configureReminderService(
  LocalReminderService service,
  AppPreferences preferences,
  List<WorkSession> sessions,
  List<WorkOvertimeAdjustment> adjustments,
) {
  service.hideSensitiveContent =
      preferences.hideSensitiveNotificationContent ?? false;
  service.use24HourTime = preferences.use24HourTime;
  service.shiftCheckIns = preferences.shiftCheckIns;
  service.studyDayBefore = preferences.studyDayBefore;
  service.sessions = sessions;
  service.completedOccurrences = {
    for (final adjustment in adjustments)
      if (adjustment.isCompleted)
        (adjustment.shiftItemId, adjustment.occurrenceDate),
  };
  service.defaultEmployerName = preferences.personalization.work.workplace;
}

// Headless entry point. Load a consistent local view without booting the UI,
// starting provider listeners, or enabling any network or usage services.
Future<void> runReminderRefill() async {
  WidgetsFlutterBinding.ensureInitialized();
  Duration? delay;
  try {
    final database = ScheduleDatabase();
    try {
      final service = LocalReminderService(
        hideSensitiveContent: true,
        onRefill: (next) async {
          delay = next;
        },
      );
      final items = await database.transaction(() async {
        configureReminderService(
          service,
          await PreferencesRepository(database).load(),
          await WorkSessionRepository(database).getAll(),
          await WorkOvertimeRepository(database).getAll(),
        );
        return ScheduleRepository(database).getItems();
      });
      await service.reconcile(items);
    } finally {
      await database.close();
    }
  } catch (_) {
    await _channel.invokeMethod<void>('failed');
    return;
  }
  await _channel.invokeMethod<void>('done', delay?.inMilliseconds);
}
