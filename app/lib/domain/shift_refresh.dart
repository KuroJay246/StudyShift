import 'dart:convert';

import 'clock_time.dart';
import 'schedule.dart';

/// Two suggestions share one review decision. Originals remain untouched
/// until the caller checks both records and explicitly applies the pair.
class ShiftRefresh {
  const ShiftRefresh({
    required this.before,
    required this.after,
    required this.groupKey,
    required this.reason,
  });

  final ScheduleItem before;
  final ScheduleItem after;
  final String groupKey;
  final String reason;
}

List<ShiftRefresh> shiftRefreshSuggestions(List<ScheduleItem> items) {
  final groups =
      <
        (String, CivilDate, String, String, String?, String?),
        List<ScheduleItem>
      >{};
  for (final item in items) {
    final employer = item.employerName;
    final code = item.code;
    final zone = item.timeZoneId;
    if (item.kind != ScheduleKind.work ||
        item.workCategory != WorkCategory.shift ||
        employer == null ||
        employer.trim().isEmpty ||
        code == null ||
        code.trim().isEmpty ||
        zone == null ||
        zone.trim().isEmpty) {
      continue;
    }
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
  for (final group in groups.values) {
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
    if (morning.intervals.single.endMinute >=
            afternoon.intervals.single.startMinute ||
        !_generated(morning, 'Morning') ||
        !_generated(afternoon, 'Afternoon')) {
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
            codeMeaning: details,
          ),
          groupKey: key,
          reason: 'Two saved shifts with the same code and work date. Only the titles and split times in the details change.',
        ),
      );
    }
  }
  return List.unmodifiable(suggestions);
}

bool _generated(ScheduleItem item, String period) {
  final meaning = item.codeMeaning;
  return item.title == '${item.employerName} ${item.code} - $period block' &&
      (meaning == null ||
          meaning.isEmpty ||
          meaning == 'Split shift' ||
          meaning == 'Split shift - $period block');
}

String _range(ScheduleItem item) {
  final block = item.intervals.single;
  String time(int minute) => ClockTime(minute).format(use24Hour: true);
  return '${time(block.startMinute)}-${time(block.endMinute)}';
}
