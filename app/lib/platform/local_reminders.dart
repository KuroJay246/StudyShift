import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import '../domain/civil_time_resolver.dart';
import '../domain/schedule.dart';
import '../domain/schedule_engine.dart';
import '../domain/work_details_text.dart';
import '../domain/work_session.dart';
import 'notification_settings_bridge.dart';

const reminderOffsets = <int?>[null, 0, 5, 15, 30, 60, 1440];

String reminderOffsetLabel(int? minutes) => switch (minutes) {
  null => 'No reminder',
  0 => 'At start time',
  60 => '1 hour before',
  1440 => '1 day before',
  _ => '$minutes minutes before',
};

class PlannedReminder {
  const PlannedReminder({
    required this.key,
    required this.item,
    required this.occurrenceDate,
    required this.triggerAt,
    required this.intervals,
    this.checkIn,
  });

  final String key;
  final ScheduleItem item;
  final CivilDate occurrenceDate;
  final DateTime triggerAt;
  final List<ResolvedInterval> intervals;
  final String? checkIn;
  DateTime get expiresAt => checkIn == null
      ? intervals.last.end
      : triggerAt.add(const Duration(minutes: 30));
  DateTime get eventStart => intervals.first.start;
}

Iterable<int> _eventOffsets(ScheduleItem item, bool studyDayBefore) sync* {
  final offset = item.reminderMinutesBefore;
  if (offset == null) return;
  yield offset;
  if (studyDayBefore && item.kind == ScheduleKind.deadline && offset < 1440) {
    yield 1440;
  }
}

class ReminderPlanner {
  const ReminderPlanner(this.engine);
  final ScheduleEngine engine;

  static const maxPending = 60;
  static const horizonDays = 32;

  // Only actual sessions have a check-in. A roster entry alone cannot start work.
  Iterable<PlannedReminder> checkIns(
    List<ScheduleItem> items,
    List<WorkSession> sessions,
  ) sync* {
    for (final session in sessions) {
      final id = session.scheduleItemId;
      if (id == null || session.isCompleted) continue;
      final date = session.occurrenceDate;
      final occurrence = ReminderDestination(
        itemId: id,
        occurrenceDate: date,
      ).resolve(items);
      if (occurrence == null) continue;
      final item = occurrence.item;
      if (item.kind != ScheduleKind.work ||
          item.isCompleted ||
          item.timeZoneId == null ||
          item.hasNoTime ||
          (item.workCategory != null &&
              item.workCategory != WorkCategory.shift &&
              item.workCategory != WorkCategory.callOut)) {
        continue;
      }
      final resolved = engine.resolveOccurrence(occurrence);
      final blocks = resolved.intervals;
      if (resolved.issues.isNotEmpty || blocks.isEmpty) continue;
      PlannedReminder alert(DateTime time, String message) => PlannedReminder(
        key: '$id|$date|${time.toUtc().millisecondsSinceEpoch}|0',
        item: item,
        occurrenceDate: date,
        triggerAt: time,
        intervals: blocks,
        checkIn: message,
      );
      for (var i = 1; i < blocks.length; i++) {
        final start = blocks[i].start;
        final gap = start.difference(blocks[i - 1].end);
        if (gap < const Duration(minutes: 5) ||
            !session.intervals.first.startedAt.isBefore(start)) {
          continue;
        }
        yield alert(
          start.subtract(const Duration(minutes: 5)),
          'Your next shift block is coming up. Check your return time.',
        );
      }
      yield alert(
        blocks.last.end,
        'Finished work? Check your actual finish time.',
      );
    }
  }

  List<PlannedReminder> plan(
    List<ScheduleItem> items,
    DateTime now, {
    Set<(String, CivilDate)> started = const {},
    bool studyDayBefore = false,
  }) => window(
    items,
    now,
    started: started,
    studyDayBefore: studyDayBefore,
  ).entries;

  ({List<PlannedReminder> entries, Duration? refillAfter}) window(
    List<ScheduleItem> items,
    DateTime now, {
    Set<(String, CivilDate)> started = const {},
    bool studyDayBefore = false,
    Iterable<PlannedReminder> checkIns = const [],
  }) {
    final today = CivilDate.fromDateTime(now);
    // A future alarm can belong to an earlier civil date in the event's
    // original zone (up to two dates across the international date line).
    // Keep the forward horizon unchanged and filter by trigger instant below.
    final earliest = today.addDays(-2);
    final occurrences = engine.expand(
      items,
      earliest.isValid ? earliest : const CivilDate(1, 1, 1),
      today.addDays(horizonDays),
    );
    final planned = <PlannedReminder>[];
    for (final occurrence in occurrences) {
      final item = occurrence.item;
      if (item.isCompleted || started.contains((item.id, occurrence.date))) {
        continue;
      }
      if (item.reminderMinutesBefore == null ||
          item.hasNoTime ||
          item.timeZoneId == null) {
        continue;
      }
      final resolved = engine.resolveOccurrence(occurrence);
      if (resolved.intervals.isEmpty ||
          resolved.issues.any((issue) => issue.intervalIndex == 0)) {
        continue;
      }
      final start = resolved.intervals.first.start;
      for (final minutesBefore in _eventOffsets(item, studyDayBefore)) {
        final trigger = start.subtract(Duration(minutes: minutesBefore));
        if (!trigger.isAfter(now)) continue;
        planned.add(
          PlannedReminder(
            key:
                '${item.id}|${occurrence.date}|${start.toUtc().millisecondsSinceEpoch}|$minutesBefore',
            item: item,
            occurrenceDate: occurrence.date,
            triggerAt: trigger,
            intervals: resolved.intervals,
          ),
        );
      }
    }
    planned.addAll(checkIns.where((entry) => entry.triggerAt.isAfter(now)));
    planned.sort((a, b) => a.triggerAt.compareTo(b.triggerAt));
    Duration? refill;
    if (planned.length > maxPending) {
      // Wait for free slots, batching dense schedules while leaving most
      // alarms queued as a buffer against OS deferral.
      final batch = (planned.length - maxPending).clamp(1, maxPending ~/ 4);
      refill =
          planned[batch - 1].triggerAt.difference(now) +
          const Duration(seconds: 10);
    }
    final last = today.addDays(horizonDays);
    for (final item in items) {
      if (item.isCompleted ||
          item.reminderMinutesBefore == null ||
          item.hasNoTime ||
          item.timeZoneId == null) {
        continue;
      }
      final recurrence = item.recurrence;
      if (recurrence == null && item.startDate.compareTo(last) <= 0) continue;
      if (recurrence?.until != null &&
          recurrence!.until!.compareTo(last) <= 0) {
        continue;
      }
      // A distant event needs no daily poll. Recheck established weekly
      // series halfway through the current window, even across exceptions.
      final day = item.startDate.compareTo(last) > 0
          ? item.startDate.addDays(-horizonDays)
          : today.addDays(horizonDays ~/ 2);
      final boundary = now.isUtc
          ? DateTime.utc(day.year, day.month, day.day)
          : day.toDateTime();
      final delay = boundary.difference(now) + const Duration(minutes: 5);
      if (refill == null || delay < refill) refill = delay;
    }
    return (
      entries: planned.take(maxPending).toList(growable: false),
      refillAfter: refill,
    );
  }
}

class ReminderPermissionResult {
  const ReminderPermissionResult({
    required this.notificationsAllowed,
    required this.exactTimingAllowed,
  });

  final bool notificationsAllowed;
  final bool exactTimingAllowed;
}

/// The safe in-app destination carried by a local schedule reminder.
class ReminderDestination {
  const ReminderDestination({
    required this.itemId,
    required this.occurrenceDate,
  });

  static const payloadPrefix = 'shift-study-reminder:';

  final String itemId;
  final CivilDate occurrenceDate;

  /// Existing reminder payloads wrap `eventId|date|epochMillis|offset` in URI
  /// encoding. Keep that payload stable for notification reconciliation while
  /// exposing only the identity and civil occurrence date to navigation.
  static ReminderDestination? parse(String? payload) {
    if (payload == null || !payload.startsWith(payloadPrefix)) return null;
    try {
      final key = Uri.decodeComponent(payload.substring(payloadPrefix.length));
      final parts = key.split('|');
      if (parts.length != 4 || parts[0].trim().isEmpty) return null;
      final dateParts = parts[1].split('-');
      if (dateParts.length != 3 ||
          dateParts[0].length != 4 ||
          dateParts[1].length != 2 ||
          dateParts[2].length != 2) {
        return null;
      }
      final values = dateParts.map(int.tryParse).toList(growable: false);
      if (values.any((value) => value == null)) return null;
      final date = CivilDate(values[0]!, values[1]!, values[2]!);
      final epoch = int.tryParse(parts[2]);
      final offset = int.tryParse(parts[3]);
      if (!date.isValid ||
          epoch == null ||
          epoch <= 0 ||
          offset == null ||
          offset < 0 ||
          offset > 1440) {
        return null;
      }
      return ReminderDestination(itemId: parts[0], occurrenceDate: date);
    } on FormatException {
      return null;
    } on ArgumentError {
      return null;
    }
  }

  /// Resolve against current persisted records so stale/deleted or skipped
  /// occurrences never open a misleading detail sheet.
  EventOccurrence? resolve(List<ScheduleItem> items) {
    final matches = items.where((item) => item.id == itemId).toList();
    if (matches.length != 1) return null;
    final occurrences = const ScheduleEngine().expand(
      matches,
      occurrenceDate,
      occurrenceDate,
    );
    if (occurrences.length != 1 || occurrences.single.item.id != itemId) {
      return null;
    }
    return occurrences.single;
  }
}

class LocalReminderService {
  LocalReminderService({
    FlutterLocalNotificationsPlugin? plugin,
    this.onRefill,
    this.settingsBridge = const NotificationSettingsBridge(),
    this.hideSensitiveContent = false,
    this.use24HourTime,
    this.defaultEmployerName,
  }) : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  static const _payloadPrefix = ReminderDestination.payloadPrefix;
  static const _channelId = 'schedule_reminders';
  static const _channelName = 'Schedule reminders';

  final FlutterLocalNotificationsPlugin _plugin;
  final Future<void> Function(Duration?)? onRefill;
  final NotificationSettingsBridge settingsBridge;
  bool hideSensitiveContent;
  bool? use24HourTime;
  String? defaultEmployerName;
  bool shiftCheckIns = false;
  bool studyDayBefore = false;
  List<WorkSession> sessions = const [];
  Set<(String, CivilDate)> completedOccurrences = const {};
  final StreamController<ReminderDestination> _destinations =
      StreamController<ReminderDestination>.broadcast();
  Future<void>? _initialized;
  Future<void> _reconcileQueue = Future<void>.value();
  ReminderDestination? _initialDestination;

  /// Emits taps received while running and replays one cold-start tap.
  Stream<ReminderDestination> get destinations async* {
    await initialize();
    final initial = _initialDestination;
    _initialDestination = null;
    if (initial != null) yield initial;
    yield* _destinations.stream;
  }

  // Share in-flight and successful initialization. A transient platform
  // failure must leave the next refresh free to try again.
  Future<void> initialize() =>
      _initialized ??= _initialize().onError<Object>((error, stack) {
        _initialized = null;
        Error.throwWithStackTrace(error, stack);
      });

  Future<void> _initialize() async {
    tzdata.initializeTimeZones();
    await _plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('@drawable/ic_stat_schedule'),
        iOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
        ),
        macOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
        ),
      ),
      onDidReceiveNotificationResponse: (response) {
        final destination = ReminderDestination.parse(response.payload);
        if (destination != null) _destinations.add(destination);
      },
    );
    final launch = await _plugin.getNotificationAppLaunchDetails();
    if (launch?.didNotificationLaunchApp ?? false) {
      _initialDestination = ReminderDestination.parse(
        launch?.notificationResponse?.payload,
      );
    }
  }

  Future<ReminderPermissionResult> requestPermissions() async {
    await initialize();
    final android = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    if (android == null) {
      return const ReminderPermissionResult(
        notificationsAllowed: false,
        exactTimingAllowed: false,
      );
    }
    final notificationsAllowed = await _requestNotificationAccess(android);
    if (!notificationsAllowed) {
      return const ReminderPermissionResult(
        notificationsAllowed: false,
        exactTimingAllowed: false,
      );
    }
    final exact = await android.canScheduleExactNotifications() ?? true;
    return ReminderPermissionResult(
      notificationsAllowed: true,
      exactTimingAllowed: exact,
    );
  }

  Future<bool> requestNotificationPermission() async {
    await initialize();
    final android = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    if (android == null) return false;
    return _requestNotificationAccess(android);
  }

  Future<bool> _requestNotificationAccess(
    AndroidFlutterLocalNotificationsPlugin android,
  ) async {
    final allowed =
        await android.requestNotificationsPermission() ??
        await android.areNotificationsEnabled() ??
        false;
    // Keep the troubleshooting screen's request history accurate regardless
    // of whether access was requested from Settings, Smart Import or an editor.
    // This history is diagnostic only and must never make reminder setup fail.
    try {
      await settingsBridge.recordNotificationPermissionRequest();
    } on Object catch (_) {}
    return allowed;
  }

  /// Reads Android reminder capabilities without displaying any permission UI.
  Future<ReminderPermissionResult> currentPermissions() async {
    await initialize();
    final android = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    if (android == null) {
      return const ReminderPermissionResult(
        notificationsAllowed: false,
        exactTimingAllowed: false,
      );
    }
    return ReminderPermissionResult(
      notificationsAllowed: await android.areNotificationsEnabled() ?? false,
      exactTimingAllowed: await android.canScheduleExactNotifications() ?? true,
    );
  }

  Future<void> reconcile(List<ScheduleItem> items, {DateTime? now}) {
    final operation = _reconcileQueue.then<void>(
      (_) => _reconcileItems(items, now: now),
      onError: (_, _) => _reconcileItems(items, now: now),
    );
    _reconcileQueue = operation.then<void>((_) {}, onError: (_, _) {});
    return operation;
  }

  Future<void> _reconcileItems(
    List<ScheduleItem> items, {
    DateTime? now,
  }) async {
    await initialize();
    final android = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    if (android == null) return;
    final enabled = await android.areNotificationsEnabled() ?? false;
    final pending = await _plugin.pendingNotificationRequests();
    final ownedPending = pending
        .where(
          (request) => request.payload?.startsWith(_payloadPrefix) ?? false,
        )
        .toList(growable: false);
    final active = await _plugin.getActiveNotifications();
    final ownedActive = active
        .where(
          (notification) =>
              notification.channelId == _channelId &&
              notification.id != null &&
              (notification.tag?.startsWith(_payloadPrefix) ?? false),
        )
        .toList(growable: false);
    if (!enabled) {
      for (final request in ownedPending) {
        await _plugin.cancel(id: request.id);
      }
      for (final notification in ownedActive) {
        await _plugin.cancel(id: notification.id!, tag: notification.tag);
      }
      await onRefill?.call(null);
      return;
    }

    final instant = now ?? DateTime.now();
    const planner = ReminderPlanner(ScheduleEngine());
    // Suppress the ordinary alert for this work date, never the whole series.
    final suppressed = <(String, CivilDate)>{
      ...completedOccurrences,
      for (final session in sessions)
        if (session.scheduleItemId case final String id)
          (id, session.occurrenceDate),
    };
    final checkIns = <String, PlannedReminder>{
      if (shiftCheckIns)
        for (final alert in planner.checkIns(items, sessions)) alert.key: alert,
    };
    // Android cancellation by tag also cancels the alarm with that ID.
    // Remove stale posts before scheduling a replacement for the same event.
    final cancelledIds = <int>{};
    for (final notification in ownedActive) {
      if (!_dueReminderIsCurrent(
        checkIns,
        suppressed,
        items,
        instant,
        notification.tag,
        notification.title,
        notification.body,
      )) {
        await _plugin.cancel(id: notification.id!, tag: notification.tag);
        cancelledIds.add(notification.id!);
      }
    }
    final window = planner.window(
      items,
      instant,
      started: suppressed,
      studyDayBefore: studyDayBefore,
      checkIns: checkIns.values,
    );
    final planned = window.entries;
    final requestsByPayload = <String, PendingNotificationRequest>{
      for (final request in ownedPending)
        if (request.payload != null && !cancelledIds.contains(request.id))
          request.payload!: request,
    };
    final expectedPayloads = <String>{};
    final expectedIds = <int, String>{};
    final exact = planned.isNotEmpty && await _exactAllowed(android);
    for (final reminder in planned) {
      final payload = '$_payloadPrefix${Uri.encodeComponent(reminder.key)}';
      expectedPayloads.add(payload);
      // PendingNotificationRequest omits Android's timing mode. Encode it
      // in the alarm ID so a settings change survives a process restart.
      // Keep the tap payload and occurrence identity unchanged.
      var base = _notificationId('v2:${reminder.key}');
      var salt = 0;
      while (expectedIds.containsKey(base) &&
          expectedIds[base] != reminder.key) {
        base = _notificationId('v2:${reminder.key}#${++salt}');
      }
      expectedIds[base] = reminder.key;
      final id = exact ? base | _exactBit : base;
      final old = requestsByPayload[payload];
      final title = _title(reminder.item);
      final body = _body(reminder);
      if (old != null &&
          old.id == id &&
          old.title == title &&
          old.body == body) {
        continue;
      }
      if (old != null) await _plugin.cancel(id: old.id);
      await _schedule(id, reminder, payload, title, body, exact);
    }
    for (final request in ownedPending) {
      // An inexact alarm can still be queued after its requested time. On
      // resume keep the original alarm, without creating a second alert.
      if (!expectedPayloads.contains(request.payload) &&
          !_dueReminderIsCurrent(
            checkIns,
            suppressed,
            items,
            instant,
            request.payload,
            request.title,
            request.body,
          )) {
        await _plugin.cancel(id: request.id);
      }
    }
    await onRefill?.call(window.refillAfter);
  }

  bool _dueReminderIsCurrent(
    Map<String, PlannedReminder> checkIns,
    Set<(String, CivilDate)> suppressed,
    List<ScheduleItem> items,
    DateTime now,
    String? tag,
    String? title,
    String? body,
  ) {
    if (tag == null || !tag.startsWith(_payloadPrefix)) return false;
    final String key;
    try {
      key = Uri.decodeComponent(tag.substring(_payloadPrefix.length));
    } on FormatException {
      return false;
    }
    final checkIn = checkIns[key];
    if (checkIn != null) {
      return !now.isBefore(checkIn.triggerAt) &&
          now.isBefore(checkIn.expiresAt) &&
          title == _title(checkIn.item) &&
          body == _body(checkIn);
    }
    final parts = key.split('|');
    if (parts.length != 4) return false;
    final matches = items.where((item) => item.id == parts[0]);
    if (matches.isEmpty) return false;
    final item = matches.first;
    if (item.isCompleted ||
        item.reminderMinutesBefore == null ||
        item.hasNoTime ||
        title != _title(item)) {
      return false;
    }
    final dateParts = parts[1].split('-');
    if (dateParts.length != 3) return false;
    final dateValues = dateParts.map(int.tryParse).toList();
    if (dateValues.any((value) => value == null)) return false;
    final date = CivilDate(dateValues[0]!, dateValues[1]!, dateValues[2]!);
    if (!date.isValid || suppressed.contains((item.id, date))) return false;
    final occurrence = const ScheduleEngine().expand([item], date, date);
    if (occurrence.isEmpty) return false;
    final resolution = const ScheduleEngine().resolveOccurrence(
      occurrence.single,
    );
    if (resolution.issues.isNotEmpty || resolution.intervals.isEmpty) {
      return false;
    }
    final start = resolution.intervals.first.start;
    final offset = int.tryParse(parts.last);
    if (offset == null ||
        !_eventOffsets(item, studyDayBefore).contains(offset)) {
      return false;
    }
    final trigger = start.subtract(Duration(minutes: offset));
    if (now.isBefore(trigger) || !now.isBefore(resolution.intervals.last.end)) {
      return false;
    }
    final currentKey =
        '${item.id}|$date|${start.toUtc().millisecondsSinceEpoch}|$offset';
    return key == currentKey &&
        body == _reminderBody(item, resolution.intervals, offset);
  }

  String _title(ScheduleItem item) {
    if (hideSensitiveContent) return 'StudyShift reminder';
    if (item.kind != ScheduleKind.work) return item.title;
    return displayWorkShiftTitle(
      title: item.title,
      code: item.code,
      employer: item.employerName ?? defaultEmployerName,
      codeMeaning: item.codeMeaning,
    );
  }

  Future<bool> _exactAllowed(
    AndroidFlutterLocalNotificationsPlugin android,
  ) async => await android.canScheduleExactNotifications() ?? true;

  Future<void> _schedule(
    int id,
    PlannedReminder reminder,
    String payload,
    String title,
    String body,
    bool exact,
  ) async {
    final zone = CivilTimeResolver.locationFor(reminder.item.timeZoneId!);
    final scheduledDate = tz.TZDateTime.from(reminder.triggerAt.toUtc(), zone);
    final details = NotificationDetails(
      android: AndroidNotificationDetails(
        _channelId,
        _channelName,
        channelDescription: 'Local reminders you choose for schedule events.',
        importance: Importance.high,
        priority: Priority.high,
        icon: '@drawable/ic_stat_schedule',
        tag: payload,
        timeoutAfter: reminder.expiresAt
            .difference(reminder.triggerAt)
            .inMilliseconds,
      ),
    );
    try {
      await _plugin.zonedSchedule(
        id: id,
        title: title,
        body: body,
        payload: payload,
        scheduledDate: scheduledDate,
        notificationDetails: details,
        androidScheduleMode: exact
            ? AndroidScheduleMode.exactAllowWhileIdle
            : AndroidScheduleMode.inexactAllowWhileIdle,
      );
    } on PlatformException catch (error, stack) {
      if (!exact || error.code != 'exact_alarms_not_permitted') rethrow;
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'local reminder scheduling',
          context: ErrorDescription('Falling back to an inexact reminder.'),
        ),
      );
      await _plugin.zonedSchedule(
        id: id & ~_exactBit,
        title: title,
        body: body,
        payload: payload,
        scheduledDate: scheduledDate,
        notificationDetails: details,
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      );
    }
  }

  String _body(PlannedReminder reminder) => hideSensitiveContent
      ? 'Open StudyShift for details.'
      : reminder.checkIn ??
            _reminderBody(
              reminder.item,
              reminder.intervals,
              reminder.eventStart.difference(reminder.triggerAt).inMinutes,
            );

  String _reminderBody(
    ScheduleItem item,
    List<ResolvedInterval> intervals,
    int offset,
  ) {
    if (hideSensitiveContent) return 'Open StudyShift for details.';
    final date = CivilDate.fromDateTime(intervals.first.start);
    final twentyFourHour =
        use24HourTime ?? ui.PlatformDispatcher.instance.alwaysUse24HourFormat;
    String time(DateTime value) {
      final minute = value.minute.toString().padLeft(2, '0');
      if (twentyFourHour) {
        return "${value.hour.toString().padLeft(2, '0')}:$minute";
      }
      final hour = value.hour % 12 == 0 ? 12 : value.hour % 12;
      return '$hour:$minute ${value.hour < 12 ? 'AM' : 'PM'}';
    }

    final startTime = time(intervals.first.start);
    if (item.kind == ScheduleKind.deadline && offset == 1440) {
      return 'Exam in 24 hours · $date · $startTime';
    }
    if (item.kind == ScheduleKind.work ||
        item.kind == ScheduleKind.classSession) {
      final type = item.kind == ScheduleKind.classSession
          ? 'Class'
          : switch (item.workCategory) {
              WorkCategory.callOut => 'Call-out',
              WorkCategory.training => 'Training',
              WorkCategory.overtime => 'Overtime',
              WorkCategory.leave => 'Leave',
              WorkCategory.dayOff => 'Day off',
              WorkCategory.restDay => 'Rest day',
              _ => 'Shift',
            };
      final ranges = intervals
          .map((block) {
            final nextDay =
                CivilDate.fromDateTime(block.start) ==
                    CivilDate.fromDateTime(block.end)
                ? ''
                : ' (+1 day)';
            return '${time(block.start)}–${time(block.end)}$nextDay';
          })
          .join(', ');
      return '$type · $ranges · $date';
    }
    return '$date · $startTime';
  }

  static const _exactBit = 1 << 30;

  int _notificationId(String value) {
    var hash = 0x811c9dc5;
    for (final unit in utf8.encode(value)) {
      hash = ((hash ^ unit) * 0x01000193) & 0x7fffffff;
    }
    final base = hash & (_exactBit - 1);
    return base == 0 ? 1 : base;
  }
}
