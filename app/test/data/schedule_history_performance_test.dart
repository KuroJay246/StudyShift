import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/data/schedule_repository.dart';
import 'package:shift_study/data/work_session_repository.dart';
import 'package:shift_study/domain/schedule.dart';

void main() {
  test('10,001 shifts load in order per item with indexed lookups', () async {
    final db = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    await db.customStatement('''
      WITH RECURSIVE numbers(n) AS (
        SELECT 0 UNION ALL SELECT n + 1 FROM numbers WHERE n < 10000
      )
      INSERT INTO schedule_rows (id, kind, title, start_date, work_category)
      SELECT 's' || n, ${ScheduleKind.work.index}, 'Synthetic',
             date('2000-01-01', '+' || n || ' days'), ${WorkCategory.shift.index}
      FROM numbers
    ''');
    // Insert each split in reverse order to exercise the ordered read.
    await db.customStatement('''
      INSERT INTO interval_rows
        (item_id, start_day_offset, start_minute, end_day_offset, end_minute)
      SELECT id, 0, 780, 0, 1020 FROM schedule_rows
      UNION ALL SELECT id, 0, 480, 0, 720 FROM schedule_rows
    ''');
    await db.customStatement('''
      INSERT INTO work_session_rows
        (id, schedule_item_id, occurrence_date, title, category,
         intervals_json, completed_at)
      SELECT 'a' || id, id, start_date, title, work_category,
             '[{"startedAt":"' || start_date || 'T08:00:00Z","endedAt":"' ||
             start_date || 'T12:00:00Z"}]', start_date || 'T12:00:00Z'
      FROM schedule_rows
    ''');

    final timer = Stopwatch()..start();
    final items = await ScheduleRepository(db).getItems();
    timer.stop();
    debugPrint('Synthetic 10,001 shifts / 20,002 parts: ${timer.elapsed}');
    expect(items, hasLength(10001));
    expect(items.map((item) => item.id).toSet(), hasLength(10001));
    expect(
      items.every(
        (item) =>
            item.intervals.length == 2 &&
            item.intervals.first.startMinute == 480 &&
            item.intervals.last.startMinute == 780,
      ),
      isTrue,
    );
    final sessions = WorkSessionRepository(db);
    final first = CivilDate(2000, 1, 1);
    expect((await sessions.getForOccurrence('s0', first))?.id, 'as0');
    expect(await sessions.getForOccurrence('s1', first), isNull);
    expect((await db.getIntervals('s10000')).first.startMinute, 480);

    // Assert plan shape instead of imposing host-dependent timing limits.
    Future<String> plan(String sql) async {
      final rows = await db.customSelect('EXPLAIN QUERY PLAN $sql').get();
      return rows.map((row) => row.read<String>('detail')).join(' ');
    }

    final lookup = await plan('''
      SELECT * FROM interval_rows WHERE item_id = 's10000'
      ORDER BY start_day_offset, start_minute
    ''');
    expect(lookup, contains('SEARCH'));
    expect(lookup, contains('interval_item_start_idx'));
    expect(lookup, isNot(contains('TEMP B-TREE')));
    final history = await plan('''
      SELECT * FROM interval_rows ORDER BY item_id, start_day_offset, start_minute
    ''');
    expect(history, isNot(contains('TEMP B-TREE')));
    final occurrence = await plan('''
      SELECT * FROM work_session_rows WHERE schedule_item_id = 's0'
      AND occurrence_date = '2000-01-01'
    ''');
    expect(occurrence, contains('SEARCH'));
    expect(occurrence, contains('work_session_schedule_occurrence_uq'));
  });

  test('reopening an unindexed database indexes existing intervals', () async {
    final folder = await Directory.systemTemp.createTemp('schedule-index-');
    addTearDown(() => folder.delete(recursive: true));
    final file = File('${folder.path}/history.sqlite');
    final initial = ScheduleDatabase.forTesting(NativeDatabase(file));
    try {
      await ScheduleRepository(initial).save(
        ScheduleItem(
          id: 'existing',
          kind: ScheduleKind.work,
          title: 'Synthetic',
          startDate: CivilDate(2026, 1, 1),
          intervals: [EventInterval.sameDay(startMinute: 480, endMinute: 720)],
        ),
      );
      await initial.customStatement('DROP INDEX interval_item_start_idx');
    } finally {
      await initial.close();
    }
    final reopened = ScheduleDatabase.forTesting(NativeDatabase(file));
    addTearDown(reopened.close);
    expect((await reopened.getIntervals('existing')).single.startMinute, 480);
    final indexes = await reopened
        .customSelect(
          "SELECT name FROM sqlite_master WHERE type = 'index' "
          "AND name = 'interval_item_start_idx'",
        )
        .get();
    expect(indexes, hasLength(1));
  });
}
