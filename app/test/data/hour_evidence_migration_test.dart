import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/data/schedule_repository.dart';
import 'package:shift_study/domain/schedule.dart';

void main() {
  test(
    'D1: schema 33 gains an empty evidence history and retains existing data',
    () async {
      final folder = await Directory.systemTemp.createTemp('synthetic-hours-');
      addTearDown(() => folder.delete(recursive: true));
      final file = File('${folder.path}/upgrade.sqlite');
      ScheduleDatabase open() =>
          ScheduleDatabase.forTesting(NativeDatabase(file));
      final source = open();
      try {
        await ScheduleRepository(source).save(
          ScheduleItem(
            id: 'existing-shift',
            kind: ScheduleKind.work,
            title: 'Example shift',
            startDate: const CivilDate(2030, 1, 8),
            intervals: [
              EventInterval.sameDay(startMinute: 480, endMinute: 720),
            ],
          ),
        );
        await source.setPreference('synthetic', 'kept');
        // The only schema difference from v33 is this independent table.
        await source.customStatement('DROP TABLE IF EXISTS hour_document_rows');
        await source.customStatement('PRAGMA user_version = 33');
      } finally {
        await source.close();
      }
      for (var attempt = 0; attempt < 2; attempt++) {
        final upgraded = open();
        try {
          final version = await upgraded
              .customSelect('PRAGMA user_version')
              .getSingle();
          expect(version.read<int>('user_version'), upgraded.schemaVersion);
          expect(
            await upgraded
                .customSelect('SELECT * FROM hour_document_rows')
                .get(),
            isEmpty,
          );
          final saved = (await ScheduleRepository(upgraded).getItems()).single;
          expect(saved.id, 'existing-shift');
          expect(saved.intervals.single.startMinute, 480);
          expect(saved.intervals.single.endMinute, 720);
          expect((await upgraded.getPreferences())['synthetic'], 'kept');
          expect(
            await upgraded.customSelect('PRAGMA foreign_key_check').get(),
            isEmpty,
          );
        } finally {
          await upgraded.close();
        }
      }
    },
  );
}
