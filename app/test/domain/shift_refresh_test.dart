import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/domain/shift_refresh.dart';
import 'package:shift_study/domain/work_details_text.dart';

const _day = CivilDate(2032, 3, 5);

ScheduleItem _shift({
  bool morning = false,
  String? id,
  CivilDate day = _day,
  String? zone = 'UTC',
  WorkCategory category = WorkCategory.shift,
  WeeklyRecurrence? recurrence,
  List<EventInterval>? intervals,
}) {
  final period = morning ? 'Morning' : 'Afternoon';
  return ScheduleItem(
    id: id ?? '$period-$day',
    kind: ScheduleKind.work,
    workCategory: category,
    employerName: 'Example Workshop',
    jobRole: 'Technician',
    departmentName: 'Repairs',
    code: 'T1',
    title: 'Example Workshop T1 - $period block',
    codeMeaning: 'Split shift - $period block',
    notes: 'Preserve this note',
    reportingInstruction: 'Check in at the desk',
    coworkers: const ['Example coworker'],
    reminderMinutesBefore: 15,
    startDate: day,
    timeZoneId: zone,
    recurrence: recurrence,
    intervals:
        intervals ??
        [
          if (morning)
            EventInterval.sameDay(startMinute: 425, endMinute: 595)
          else
            EventInterval.sameDay(startMinute: 765, endMinute: 960),
        ],
  );
}

void main() {
  final first = _shift(morning: true).copyWith(
    isCompleted: true,
    actualIntervals: [EventInterval.sameDay(startMinute: 425, endMinute: 630)],
  );
  final last = _shift();
  test(
    'one legacy pair uses its own scheduled times and preserves actual work',
    () {
      final rows = shiftRefreshSuggestions([last, first]);
      expect(rows.map((r) => r.before), [first, last]);
      expect(rows.first.groupKey, rows.last.groupKey);
      expect(rows.map((r) => r.after.title), [
        'Example Workshop T1 - Morning shift',
        'Example Workshop T1 - Afternoon shift',
      ]);
      for (final row in rows) {
        final after = row.after, before = row.before;
        expect(after.codeMeaning, 'Split shift: 07:05-09:55 and 12:45-16:00');
        expect(after.id, before.id);
        expect(after.intervals, before.intervals);
        expect(after.actualIntervals, before.actualIntervals);
        expect(after.isCompleted, before.isCompleted);
        expect(after.notes, before.notes);
        expect(after.coworkers, before.coworkers);
        expect(after.reportingInstruction, before.reportingInstruction);
        expect(after.reminderMinutesBefore, before.reminderMinutesBefore);
      }
      expect(first.title, 'Example Workshop T1 - Morning block');
      expect(
        shiftRefreshSuggestions([for (final row in rows) row.after]),
        isEmpty,
      );
    },
  );

  test(
    'different dates keep separate ranges, even with empty legacy descriptions',
    () {
      final next = _day.addDays(1);
      final rows = shiftRefreshSuggestions([
        first.copyWith(codeMeaning: 'Split shift'),
        _shift(morning: true, day: next).copyWith(codeMeaning: ''),
        _shift(
          day: next,
          intervals: [EventInterval.sameDay(startMinute: 780, endMinute: 975)],
        ),
        last.copyWith(codeMeaning: null),
      ]);
      expect(rows, hasLength(4));
      expect(rows.map((r) => r.groupKey).toSet(), hasLength(2));
      for (final row in rows) {
        expect(
          row.after.codeMeaning,
          row.before.startDate == _day
              ? 'Split shift: 07:05-09:55 and 12:45-16:00'
              : 'Split shift: 07:05-09:55 and 13:00-16:15',
        );
      }
    },
  );

  test(
    'legacy split captions can be repaired without assigning an employer',
    () {
      final morning = first.copyWith(
        employerName: null,
        jobRole: null,
        departmentName: null,
        codeMeaning: 'Split shift - morning block',
      );
      final afternoon = last.copyWith(
        employerName: null,
        jobRole: null,
        departmentName: null,
        codeMeaning: 'Split shift - afternoon block',
      );
      for (final second in [afternoon, last.copyWith(codeMeaning: null)]) {
        final edits = shiftRefreshSuggestions([second, morning]);
        expect(edits, hasLength(2));
        for (final edit in edits) {
          expect(edit.after.employerName, edit.before.employerName);
          expect(edit.after.jobRole, edit.before.jobRole);
          expect(edit.after.departmentName, edit.before.departmentName);
          expect(edit.after.intervals, edit.before.intervals);
          expect(edit.after.actualIntervals, edit.before.actualIntervals);
          expect(edit.after.title, endsWith(' shift'));
          expect(
            edit.after.codeMeaning,
            edit.before == morning
                ? 'Morning shift: 07:05-09:55'
                : 'Afternoon shift: 12:45-16:00',
          );
        }
        expect(
          shiftRefreshSuggestions(edits.map((e) => e.after).toList()),
          isEmpty,
        );
      }
      for (final other in [
        afternoon.copyWith(title: 'Other T1 - Afternoon block'),
        afternoon.copyWith(
          codeMeaning: 'Split shift - afternoon block plus extra duties',
        ),
        afternoon.copyWith(employerName: 'Other'),
        _shift(zone: 'Europe/London'),
        afternoon.copyWith(code: 'T2'),
        afternoon.copyWith(departmentName: 'Independent'),
        _shift(day: _day.addDays(1)),
      ]) {
        expect(shiftRefreshSuggestions([morning, other]), isEmpty);
      }
      expect(
        shiftRefreshSuggestions([morning, afternoon, _shift(id: 'third')]),
        isEmpty,
      );
      expect(shiftRefreshSuggestions([morning]), isEmpty);
    },
  );

  test(
    'repairs isolated short captions with complementary legacy metadata',
    () {
      final early = first.copyWith(
        employerName: null,
        codeMeaning: 'Split shift',
      );
      final late = last.copyWith(
        employerName: null,
        codeMeaning: 'Split shift',
      );
      final marked = early.copyWith(codeMeaning: 'Split shift - morning block');
      final blank = late.copyWith(codeMeaning: null);
      for (final (a, b) in [
        (early, late),
        (marked, blank),
        (marked, late.copyWith(codeMeaning: '')),
        (
          early.copyWith(codeMeaning: null),
          late.copyWith(codeMeaning: 'Split shift - afternoon block'),
        ),
        (early.copyWith(employerName: 'Example Workshop'), late),
      ]) {
        final updates = shiftRefreshSuggestions([b, a]);
        expect(updates.map((r) => r.after.title), [
          'Example Workshop T1 - Morning shift',
          'Example Workshop T1 - Afternoon shift',
        ]);
        expect(updates.map((r) => r.after.codeMeaning), [
          'Morning shift: 07:05-09:55',
          'Afternoon shift: 12:45-16:00',
        ]);
        for (final update in updates) {
          expect(update.after.employerName, update.before.employerName);
          expect(update.after.actualIntervals, update.before.actualIntervals);
          expect(update.after.intervals, update.before.intervals);
          expect(update.after.id, update.before.id);
        }
        expect(
          shiftRefreshSuggestions([for (final u in updates) u.after]),
          isEmpty,
        );
      }

      for (final (a, b) in [
        (early, blank),
        (early.copyWith(codeMeaning: null), blank),
        (marked, blank.copyWith(title: 'Other T1 - Afternoon block')),
        (marked, blank.copyWith(jobRole: 'Technician II')),
        (early, late.copyWith(codeMeaning: 'Split shift (custom)')),
        (early, late.copyWith(title: '${late.title} (cover)')),
        (early, late.copyWith(departmentName: 'Services')),
      ]) {
        expect(shiftRefreshSuggestions([a, b]), isEmpty);
      }
      expect(
        shiftRefreshSuggestions([early, late, _shift(id: 'third')]),
        isEmpty,
      );
    },
  );

  test('repairs paired titles generated from the full legacy meaning', () {
    for (final employer in ['Example Workshop', null]) {
      ScheduleItem imported(ScheduleItem item, String period) {
        final meaning = 'Split shift - $period block';
        return item.copyWith(
          employerName: employer,
          title: suggestWorkShiftTitle(
            code: item.code!,
            confirmedDescription: meaning,
            employer: employer,
          ),
          codeMeaning: meaning,
        );
      }

      final early = imported(first, 'morning');
      final late = imported(last, 'afternoon');
      final prefix = employer == null ? 'T1' : '$employer T1';
      expect(early.title, '$prefix - Split shift - morning block');
      final updates = shiftRefreshSuggestions([late, early]);
      expect(updates.map((r) => r.after.title), [
        '$prefix - Morning shift',
        '$prefix - Afternoon shift',
      ]);
      expect(updates.first.after.actualIntervals, first.actualIntervals);
      expect(
        updates.first.after.codeMeaning,
        employer == null
            ? 'Morning shift: 07:05-09:55'
            : 'Split shift: 07:05-09:55 and 12:45-16:00',
      );
      for (final update in updates) {
        expect(update.after.employerName, employer);
        expect(update.after.id, update.before.id);
        expect(update.after.notes, update.before.notes);
        expect(update.after.intervals, update.before.intervals);
      }
      expect(
        shiftRefreshSuggestions([for (final u in updates) u.after]),
        isEmpty,
      );

      for (final other in [
        late.copyWith(title: '${late.title} (cover)'),
        late.copyWith(codeMeaning: 'Split shift - afternoon block (cover)'),
        late.copyWith(title: '$prefix - Afternoon block'),
        late.copyWith(title: 'Other T1 - Split shift - afternoon block'),
        late.copyWith(jobRole: 'Coordinator'),
        late.copyWith(employerName: 'Other'),
      ]) {
        expect(shiftRefreshSuggestions([early, other]), isEmpty);
      }
      final third = imported(_shift(id: 'third'), 'afternoon');
      expect(shiftRefreshSuggestions([early, late, third]), isEmpty);
    }
  });

  test(
    'custom text, mismatched scopes and ambiguous records stay untouched',
    () {
      for (final other in [
        last.copyWith(title: 'Workshop appointment'),
        last.copyWith(codeMeaning: 'Split shift with a custom task'),
        last.copyWith(employerName: 'Other Workshop'),
        last.copyWith(employerName: ''),
        last.copyWith(code: 'T2'),
        last.copyWith(jobRole: 'Lead'),
        last.copyWith(departmentName: 'Support'),
        _shift(day: _day.addDays(1)),
        _shift(zone: 'Europe/Paris'),
        _shift(zone: null),
        _shift(id: first.id),
        _shift(category: WorkCategory.callOut),
        _shift(
          recurrence: WeeklyRecurrence(weekdays: {_day.weekday}, until: null),
        ),
        _shift(
          intervals: [EventInterval.sameDay(startMinute: 590, endMinute: 675)],
        ),
        _shift(
          intervals: [EventInterval.sameDay(startMinute: 595, endMinute: 675)],
        ),
        _shift(
          intervals: [EventInterval.overnight(startMinute: 805, endMinute: 5)],
        ),
        _shift(
          intervals: [
            EventInterval.sameDay(startMinute: 780, endMinute: 900),
            EventInterval.sameDay(startMinute: 930, endMinute: 990),
          ],
        ),
      ]) {
        expect(shiftRefreshSuggestions([first, other]), isEmpty);
      }
      expect(
        shiftRefreshSuggestions([first, last, _shift(id: 'third')]),
        isEmpty,
      );
    },
  );
}
