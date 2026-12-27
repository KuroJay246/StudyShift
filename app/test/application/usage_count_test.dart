import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/application/usage_count.dart';

void main() {
  test(
    'opt-in only, retry with same token, monthly rotation and withdrawal',
    () async {
      final db = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final sent = <String>[];
      var now = DateTime.utc(2026, 12, 20);
      final counter = UsageCounter(db, (value) async {
        sent.add(value);
        if (sent.length == 1) throw TimeoutException('offline');
        return true;
      }, clock: () => now);
      expect(usageAvailable, isFalse);
      await counter.refresh();
      expect(sent, isEmpty);
      await counter.setEnabled(true);
      await Future.wait([counter.refresh(), counter.refresh()]);
      await counter.refresh();
      expect(sent.single, matches(r'^2026-12:[0-9a-f]{32}$'));
      now = now.add(const Duration(hours: 2));
      await counter.refresh();
      await counter.refresh();
      expect(sent, [sent.first, sent.first]);
      now = DateTime.utc(2027);
      await counter.refresh();
      expect(sent.last.substring(8), isNot(sent.first.substring(8)));
      await counter.setEnabled(false);
      now = DateTime.utc(2027, 2);
      await counter.refresh();
      expect(sent, hasLength(3));
      expect(await db.getPreferences(), isEmpty);
    },
  );
  test('late acknowledgement cannot restore consent', () async {
    final db = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final started = Completer<void>();
    final done = Completer<bool>();
    final counter = UsageCounter(db, (_) {
      started.complete();
      return done.future;
    });
    await counter.setEnabled(true);
    final pending = counter.refresh();
    await started.future;
    await counter.setEnabled(false);
    done.complete(true);
    await pending;
    expect(await counter.enabled(), isFalse);
  });
}
