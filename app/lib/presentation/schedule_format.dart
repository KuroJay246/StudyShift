import 'package:flutter/material.dart';

import '../data/preferences_repository.dart';
import '../data/weather_repository.dart';
import '../domain/schedule.dart';

String? workListCode(ScheduleItem item, String title) =>
    entryListCode(item, title);

String? entryListCode(ScheduleItem item, String title) {
  final code = item.code?.trim();
  if (code == null || code.isEmpty) return null;
  if (item.workCategory == WorkCategory.callOut &&
      code.toLowerCase().replaceAll(RegExp(r'[\s-]'), '') == 'callout') {
    return null;
  }
  final inTitle = RegExp(
    r'(^|[\s(\[])' + RegExp.escape(code) + r'($|[\s)\]:,])',
    caseSensitive: false,
  );
  return inTitle.hasMatch(title) ? null : code;
}

String formatMinute(int minute, {required bool use24Hour}) {
  final time = TimeOfDay(hour: (minute ~/ 60) % 24, minute: minute % 60);
  final hour = use24Hour
      ? time.hour.toString().padLeft(2, '0')
      : (time.hourOfPeriod == 0 ? 12 : time.hourOfPeriod).toString();
  final minutes = time.minute.toString().padLeft(2, '0');
  return use24Hour
      ? '$hour:$minutes'
      : '$hour:$minutes ${time.period == DayPeriod.am ? 'AM' : 'PM'}';
}

List<String> weatherMetrics(
  WeatherReading reading,
  AppPreferences preferences, {
  required bool use24Hour,
  bool expanded = false,
}) {
  final weather = reading.snapshot;
  final direction = weather.windDirection;
  final humidity = weather.humidity;
  final uv = weather.uvIndex;
  final fetched = reading.fetchedAt.toLocal();
  String time(DateTime value) =>
      formatMinute(value.hour * 60 + value.minute, use24Hour: use24Hour);
  return [
    if (preferences.showWeatherFeelsLike && !expanded)
      'Feels like ${weather.apparentTemperatureC.round()}°C',
    if ((expanded || preferences.showWeatherRainChance) &&
        weather.precipitationProbability != null)
      'Rain ${weather.precipitationProbability}%',
    if (expanded || preferences.showWeatherWindSpeed)
      'Wind ${weather.windSpeedKmh.round()} km/h',
    if ((expanded || preferences.showWeatherWindDirection) && direction != null)
      'Wind from ${direction.round()}°',
    if ((expanded || preferences.showWeatherHumidity) && humidity != null)
      'Humidity ${humidity.round()}%',
    if ((expanded || preferences.showWeatherUvIndex) && uv != null)
      'UV index ${uv.toStringAsFixed(1)}',
    if ((expanded || preferences.showWeatherSunriseSunset) && weather.sunrise != null)
      'Sunrise ${time(weather.sunrise!)}',
    if ((expanded || preferences.showWeatherSunriseSunset) && weather.sunset != null)
      'Sunset ${time(weather.sunset!)}',
    if (preferences.showWeatherLastUpdated && !reading.isCached && !expanded)
      'Updated ${time(fetched)}',
  ];
}

String formatForecastTimestamp(
  BuildContext context,
  DateTime fetchedAt, {
  required bool use24Hour,
  required bool cached,
}) {
  final local = fetchedAt.toLocal();
  final date = MaterialLocalizations.of(context).formatShortDate(local);
  final time = formatMinute(
    local.hour * 60 + local.minute,
    use24Hour: use24Hour,
  );
  return '${cached ? 'Saved forecast' : 'Updated'} · $date · $time';
}

String formatInterval(
  EventInterval interval, {
  required bool use24Hour,
  bool includeEndDay = true,
  bool relativeToOccurrence = false,
}) {
  final start = formatMinute(interval.startMinute, use24Hour: use24Hour);
  final end = formatMinute(interval.endMinute, use24Hour: use24Hour);
  // A later split block may lie entirely on the following civil day.
  // Only rows anchored to the occurrence date need both offsets.
  final origin = relativeToOccurrence ? 0 : interval.startDayOffset;
  final startDay = interval.startDayOffset - origin;
  final endDay = interval.endDayOffset - origin;
  final startSuffix = startDay > 0 ? ' +${startDay}d' : '';
  final endSuffix = includeEndDay && endDay > 0 ? ' +${endDay}d' : '';
  return '$start$startSuffix – $end$endSuffix';
}

bool preferenceUses24Hour(AppPreferences? preferences, BuildContext context) =>
    preferences?.use24HourTime ?? MediaQuery.alwaysUse24HourFormatOf(context);

String workRateText(double multiplier) {
  final rate = multiplier.toString().replaceFirst(RegExp(r'\.0$'), '');
  return '$rate\u00d7';
}

String callOutRateLabel(double multiplier) =>
    'Call-out at ${workRateText(multiplier)}';

String overtimeRateName(double multiplier) {
  if (multiplier == 1.5) return 'Time-and-a-half';
  final rate = multiplier.toString().replaceFirst(RegExp(r'\.0$'), '');
  if (multiplier > 1) return 'Premium ($rate×)';
  return 'Hours above threshold ($rate×)';
}

String overtimeRateHoursLabel(double multiplier) {
  if (multiplier == 1.5) return 'Time-and-a-half hours';
  final rate = multiplier.toString().replaceFirst(RegExp(r'\.0$'), '');
  if (multiplier > 1) return 'Premium hours ($rate×)';
  return 'Hours above threshold ($rate×)';
}

String formatWeekRange(
  MaterialLocalizations localizations,
  CivilDate weekStart,
) {
  final weekEnd = weekStart.addDays(6);
  final start = DateTime(weekStart.year, weekStart.month, weekStart.day);
  final end = DateTime(weekEnd.year, weekEnd.month, weekEnd.day);
  if (weekStart.year == weekEnd.year && weekStart.month == weekEnd.month) {
    return '${localizations.formatShortMonthDay(start)} – ${weekEnd.day}, ${weekEnd.year}';
  }
  if (weekStart.year == weekEnd.year) {
    return '${localizations.formatShortMonthDay(start)} – ${localizations.formatShortMonthDay(end)}, ${weekEnd.year}';
  }
  return '${localizations.formatShortDate(start)} – ${localizations.formatShortDate(end)}';
}

String scheduleKindName(ScheduleKind kind) => switch (kind) {
  ScheduleKind.work => 'Work',
  ScheduleKind.classSession => 'School',
  ScheduleKind.personal => 'Personal',
  ScheduleKind.deadline => 'Deadline',
};

String deadlineTypeName(DeadlineType type) => switch (type) {
  DeadlineType.assignment => 'Assignment',
  DeadlineType.examination => 'Examination',
};

/// Human-readable countdown for deadlines, calculated from local civil dates
/// so daylight-saving transitions cannot add or remove a displayed day.
String? deadlineCountdownLabel(ScheduleItem item, CivilDate today) {
  if (item.kind != ScheduleKind.deadline || item.isCompleted) return null;

  final date = item.startDate;
  final days = DateTime.utc(
    date.year,
    date.month,
    date.day,
  ).difference(DateTime.utc(today.year, today.month, today.day)).inDays;
  final isExam = item.deadlineType == DeadlineType.examination;
  final subject = isExam ? 'Exam' : 'Due';

  if (days == 0) return '$subject today';
  if (days == 1) return '$subject tomorrow';
  if (days > 1) return '$subject in $days days';
  if (isExam) {
    return days == -1
        ? 'Exam date passed yesterday'
        : 'Exam date passed ${days.abs()} days ago';
  }
  final overdueDays = days.abs();
  return 'Overdue by $overdueDays ${overdueDays == 1 ? 'day' : 'days'}';
}

String workCategoryName(WorkCategory category) => switch (category) {
  WorkCategory.shift => 'Shift',
  WorkCategory.training => 'Training',
  WorkCategory.restDay => 'Rest day',
  WorkCategory.leave => 'Leave',
  WorkCategory.dayOff => 'Day off',
  WorkCategory.overtime => 'Overtime',
  WorkCategory.callOut => 'Call-out',
};

String scheduleItemContextLabel(ScheduleItem item) => switch (item.kind) {
  ScheduleKind.work => workCategoryName(item.workCategory!),
  ScheduleKind.classSession => 'Class',
  ScheduleKind.personal => 'Personal',
  ScheduleKind.deadline => deadlineTypeName(item.deadlineType!),
};

IconData scheduleKindIcon(ScheduleKind kind) => switch (kind) {
  ScheduleKind.work => Icons.work_outline_rounded,
  ScheduleKind.classSession => Icons.school_outlined,
  ScheduleKind.personal => Icons.event_outlined,
  ScheduleKind.deadline => Icons.flag_outlined,
};

String scheduleKindIconAsset(ScheduleKind kind) => switch (kind) {
  ScheduleKind.work => 'briefcase-business',
  ScheduleKind.classSession => 'graduation-cap',
  ScheduleKind.personal => 'calendar-plus-2',
  ScheduleKind.deadline => 'calendar-check',
};
