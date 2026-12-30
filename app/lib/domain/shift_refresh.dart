import 'dart:convert';

import 'clock_time.dart';
import 'schedule.dart';

/// Each entry keeps its ID. Both captions are revalidated before writing.
class ShiftRefresh {
  const ShiftRefresh({
    required this.before,
    required this.after,
    required this.groupKey,
  });

  final ScheduleItem before;
  final ScheduleItem after;
  final String groupKey;
}

List<ShiftRefresh> shiftRefreshSuggestions(List<ScheduleItem> items) {
  final groups =
      <
        (String, CivilDate, String, String, String?, String?),
        List<ScheduleItem>
      >{};
  final byDay = <(CivilDate, String, String), List<ScheduleItem>>{};
  for (final item in items) {
    final employer = item.employerName;
    final code = item.code;
    final zone = item.timeZoneId;
    if (item.kind != ScheduleKind.work ||
        item.workCategory != WorkCategory.shift ||
        code == null ||
        code.trim().isEmpty ||
        zone == null ||
        zone.trim().isEmpty) {
      continue;
    }
    (byDay[(item.startDate, code, zone)] ??= []).add(item);
    if (employer == null || employer.trim().isEmpty) continue;
    final key = (
      employer,
      item.startDate,
      code,
      zone,
      item.jobRole,
      item.departmentName,
    );
    (groups[key] ??= []).add(item);
  }
  final suggestions = <ShiftRefresh>[];
  // Some early generated captions predate the employer field. Only an
  // isolated pair can qualify for a caption repair. Never derive an employer,
  // a shared assignment or a combined duration from a title.
  for (final group in groups.values.followedBy(
    byDay.values.where((rows) => rows.any((row) => row.employerName == null)),
  )) {
    // Check cardinality before filtering out custom text or split entries.
    // A third same-scope shift would make this association ambiguous.
    if (group.length != 2 ||
        group.first.id == group.last.id ||
        group.any(
          (s) =>
              s.recurrence != null ||
              s.intervals.length != 1 ||
              s.intervals.single.startDayOffset != 0 ||
              s.intervals.single.endDayOffset != 0,
        )) {
      continue;
    }
    group.sort(
      (a, b) => a.intervals.single.startMinute.compareTo(
        b.intervals.single.startMinute,
      ),
    );
    final morning = group.first, afternoon = group.last;
    final captionOnly =
        morning.employerName == null || afternoon.employerName == null;
    if (morning.intervals.single.endMinute >=
            afternoon.intervals.single.startMinute ||
        !_generated(morning, 'Morning') ||
        !_generated(afternoon, 'Afternoon') ||
        (captionOnly && !_legacyCaptions(morning, afternoon))) {
      continue;
    }
    final key = jsonEncode([
      morning.startDate.toString(),
      morning.id,
      afternoon.id,
    ]);
    final details = 'Split shift: ${_range(morning)} and ${_range(afternoon)}';
    for (final item in group) {
      suggestions.add(
        ShiftRefresh(
          before: item,
          after: item.copyWith(
            title: item.title.replaceFirst(RegExp(r' block$'), ' shift'),
            codeMeaning: captionOnly
                ? '${item == morning ? "Morning" : "Afternoon"} shift: ${_range(item)}'
                : details,
          ),
          groupKey: key,
        ),
      );
    }
  }
  return List.unmodifiable(suggestions);
}

bool _legacyCaptions(ScheduleItem first, ScheduleItem second) {
  // Exact early template is required on every unscoped entry. A scoped
  // counterpart must agree with its own employer and the full printed prefix.
  for (final (item, period) in [(first, 'morning'), (second, 'afternoon')]) {
    if (item.employerName == null &&
        item.codeMeaning != 'Split shift - $period block') {
      return false;
    }
  }
  if (first.employerName == second.employerName &&
      (first.departmentName != second.departmentName ||
          first.jobRole != second.jobRole)) {
    return false;
  }
  if ((first.departmentName != null &&
          second.departmentName != null &&
          first.departmentName != second.departmentName) ||
      (first.jobRole != null &&
          second.jobRole != null &&
          first.jobRole != second.jobRole)) {
    return false;
  }
  return first.title.substring(
        0,
        first.title.length - 'Morning block'.length,
      ) ==
      second.title.substring(0, second.title.length - 'Afternoon block'.length);
}

bool _generated(ScheduleItem item, String period) {
  final meaning = item.codeMeaning;
  final suffix = ' ${item.code} - $period block';
  final employer = item.employerName;
  final generatedTitle = employer == null
      ? item.title.endsWith(suffix) &&
            item.title
                .substring(0, item.title.length - suffix.length)
                .trim()
                .isNotEmpty
      : employer.trim().isNotEmpty && item.title == '$employer$suffix';
  return generatedTitle &&
      (meaning == null ||
          meaning.isEmpty ||
          meaning == 'Split shift' ||
          meaning == 'Split shift - $period block' ||
          // Early generated descriptions used a lowercase period. Match only
          // that exact template, never free text or the opposite half.
          meaning == 'Split shift - ${period.toLowerCase()} block');
}

String _range(ScheduleItem item) {
  final block = item.intervals.single;
  String time(int minute) => ClockTime(minute).format(use24Hour: true);
  return '${time(block.startMinute)}-${time(block.endMinute)}';
}
