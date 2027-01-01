part of 'csv_schedule_import.dart';

// These fields are already mapped by the time the picker asks about columns.
const weeklyClassHeaders = [
  'date',
  'title',
  'category',
  'start',
  'end',
  'time_zone',
];

String _heading(String value) =>
    value.replaceFirst('\uFEFF', '').trim().toLowerCase().replaceAll(' ', '_');

bool isWeeklyClassGrid(List<String> fields) {
  if (fields.length < 5) return false;
  final keys = fields.map(_heading).toList();
  return keys.contains('term_start') &&
      keys.contains('term_end') &&
      keys.contains('time_zone') &&
      (keys.contains('time') != keys.contains('day'));
}

const _weekdays = [
  'monday',
  'tuesday',
  'wednesday',
  'thursday',
  'friday',
  'saturday',
  'sunday',
];
final _slot = RegExp(r'^(\d{2}:\d{2})\s*[-–]\s*(\d{2}:\d{2})$');

extension on CsvScheduleImportParser {
  Future<ScheduleImportPreview> _weeklyClasses(
    List<_CsvRecord> records,
    String sourceName,
    DateTime timestamp,
  ) async {
    final header = records.first.fields;
    final keys = header.map(_heading).toList();
    if (keys.toSet().length != keys.length || keys.contains('')) {
      throw const FormatException(
        'Use distinct, nonempty weekly timetable headings.',
      );
    }
    final across = keys.contains('time');
    final axis = keys.indexOf(across ? 'time' : 'day');
    final start = keys.indexOf('term_start');
    final end = keys.indexOf('term_end');
    final zone = keys.indexOf('time_zone');
    final metadata = {axis, start, end, zone};
    final notices = <ScheduleImportNotice>[];
    final proposals = <String, ScheduleImportProposal>{};
    var cells = 0;
    for (final row in records.skip(1)) {
      if (row.fields.every((field) => field.trim().isEmpty)) continue;
      final line = row.line;
      if (row.fields.length != keys.length) {
        notices.add(
          ScheduleImportNotice(
            'Keep blank cells in this weekly row so each class stays in its original column.',
            uid: 'Row $line',
          ),
        );
        continue;
      }
      for (var i = 0; i < header.length; i++) {
        if (metadata.contains(i)) continue;
        final title = row.fields[i].trim();
        if (title.isEmpty) continue;
        if (++cells > CsvScheduleImportParser.maxRows) {
          throw const FormatException(
            'Too many weekly classes. Select a smaller timetable.',
          );
        }
        final column = i + 1;
        final cell = 'Row $line, column $column';
        final day = (across ? header[i] : row.fields[axis])
            .trim()
            .toLowerCase();
        final time = (across ? row.fields[axis] : header[i]).trim();
        final weekday =
            _weekdays.indexWhere((d) => d == day || d.substring(0, 3) == day) +
            1;
        final slot = _slot.firstMatch(time);
        try {
          if (weekday == 0 || slot == null) {
            throw const FormatException(
              'Check the weekday and 24-hour class time range.',
            );
          }
          final from = CsvScheduleImportParser._date(
            row.fields[start],
            'term_start',
          );
          final until = CsvScheduleImportParser._date(
            row.fields[end],
            'term_end',
          );
          final first = from.addDays((weekday - from.weekday) % 7);
          if (first.compareTo(until) > 0) {
            throw const FormatException(
              'This weekday falls outside the term. Check both dates.',
            );
          }
          final evidence = '$cell · $day · $time · $title';
          final item = await _item(
            {
              'title': title,
              'category': 'class',
              'date': first.toString(),
              'start': slot[1]!,
              'end': slot[2]!,
              'time_zone': row.fields[zone],
              'term_start': from.toString(),
              'term_end': until.toString(),
            },
            sourceName: sourceName,
            sourceText: evidence,
            importedAt: timestamp,
          );
          if (proposals.containsKey(item.id)) {
            throw const FormatException(
              'Duplicate weekly class. Check the section before importing.',
            );
          }
          proposals[item.id] = ScheduleImportProposal(
            item: ScheduleItem(
              id: item.id,
              kind: item.kind,
              title: item.title,
              startDate: item.startDate,
              intervals: item.intervals,
              timeZoneId: item.timeZoneId,
              importProvenance: item.importProvenance,
              recurrence: WeeklyRecurrence(weekdays: {weekday}, until: until),
            ),
            sourceText: evidence,
          );
        } on FormatException catch (error) {
          notices.add(ScheduleImportNotice(error.message, uid: cell));
        } on ArgumentError {
          notices.add(
            ScheduleImportNotice(
              'Review this class time, time zone and term dates.',
              uid: cell,
            ),
          );
        }
      }
    }
    if (proposals.isEmpty && notices.isEmpty) {
      notices.add(
        const ScheduleImportNotice('No weekly class cells were filled in.'),
      );
    }
    return ScheduleImportPreview(
      proposals: proposals.values.toList(),
      notices: notices,
    );
  }
}
