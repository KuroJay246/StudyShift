import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/data/csv_schedule_import.dart';
import 'package:shift_study/data/roster_import_processing.dart';
import 'package:shift_study/domain/schedule.dart';

void main() {
  const parser = CsvScheduleImportParser();
  const across =
      'term_start,term_end,time_zone,Time,Monday,Tuesday,Wednesday\n'
      '2030-01-01,2030-04-30,UTC,17:10-19:00,Lab A,,Tutorial B';
  test(
    'weekly grid keeps blanks, exact minutes and first matching day',
    () async {
      final inspection = await inspectCsvRoster(across);
      expect(inspection.matrix.candidates, isEmpty);
      expect(inspection.headers, contains('category'));
      final result = await parser.parse(across, sourceName: 'classes.csv');
      expect(result.notices, isEmpty);
      expect(result.proposals, hasLength(2));
      final item = result.proposals.last.item;
      expect(item.kind, ScheduleKind.classSession);
      expect(item.intervals.single.startMinute, 1030);
      expect(item.intervals.single.endMinute, 1140);
      expect(item.startDate, const CivilDate(2030, 1, 2));
      expect(item.recurrence!.weekdays, {DateTime.wednesday});
      expect(item.recurrence!.until, const CivilDate(2030, 4, 30));
      expect(result.proposals.last.sourceText, contains('column 7'));
    },
  );
  test('time columns share identity with equivalent day columns', () async {
    final first = await parser.parse(across, sourceName: 'classes.csv');
    final second = await parser.parse(
      'Term Start,Term End,Time Zone,Day,09:00-10:00,17:10-19:00\n'
      '2030-01-01,2030-04-30,UTC,Wed,,Tutorial B',
      sourceName: 'other.csv',
    );
    expect(second.proposals.single.item.id, first.proposals.last.item.id);
  });
  test(
    'missing term, duplicate and shifted rows produce review notices',
    () async {
      final result = await parser.parse(
        '$across\n2030-01-01,,UTC,17:10-19:00,Other,,\n'
        '2030-01-01,2030-04-30,UTC,17:10-19:00,Lab A,,\n'
        '2030-01-01,2030-04-30,UTC,17:10-19:00,,Wrong',
        sourceName: 'classes.csv',
      );
      expect(result.proposals, hasLength(2));
      expect(result.notices, hasLength(3));
    },
  );
}
