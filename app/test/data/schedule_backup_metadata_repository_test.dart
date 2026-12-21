import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/data/schedule_backup_metadata_repository.dart';
import 'package:shift_study/data/schedule_database.dart';

void main() {
  test(
    'records successful backup save time without storing schedule content',
    () async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      final repository = ScheduleBackupMetadataRepository(database);
      final savedAt = DateTime.utc(2026, 12, 4, 18, 30);

      await repository.recordSuccess(savedAt);
      final metadata = await repository.load();

      expect(metadata.lastSuccessAt, savedAt);
      expect(metadata.lastFailureAt, isNull);
      expect(
        (await database.getPreferences()).keys,
        contains('backup_last_success_at'),
      );
      expect(
        (await database.getPreferences()).keys,
        isNot(contains('backup_passphrase')),
      );
    },
  );

  test(
    'records failed backup attempts separately from the last success',
    () async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      final repository = ScheduleBackupMetadataRepository(database);
      final savedAt = DateTime.utc(2026, 12, 3, 19, 0);
      final failedAt = DateTime.utc(2026, 12, 4, 19, 0);

      await repository.recordSuccess(savedAt);
      await repository.recordFailure(failedAt);
      final metadata = await repository.load();

      expect(metadata.lastSuccessAt, savedAt);
      expect(metadata.lastFailureAt, failedAt);
    },
  );

  test(
    'ignores malformed backup timestamps without failing preference reads',
    () async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      await database.setPreference('backup_last_success_at', 'invalid');
      final repository = ScheduleBackupMetadataRepository(database);

      final metadata = await repository.load();

      expect(metadata.lastSuccessAt, isNull);
      expect(metadata.lastFailureAt, isNull);
    },
  );
}
