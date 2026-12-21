import 'schedule_database.dart';

const _lastSuccessKey = 'backup_last_success_at';
const _lastFailureKey = 'backup_last_failure_at';

class ScheduleBackupMetadata {
  const ScheduleBackupMetadata({this.lastSuccessAt, this.lastFailureAt});

  final DateTime? lastSuccessAt;
  final DateTime? lastFailureAt;
}

/// Stores only backup outcome timestamps. It never stores backup contents,
/// file paths, or passphrases.
class ScheduleBackupMetadataRepository {
  const ScheduleBackupMetadataRepository(this.database);

  final ScheduleDatabase database;

  Future<ScheduleBackupMetadata> load() async {
    final values = await database.getPreferences();
    return ScheduleBackupMetadata(
      lastSuccessAt: _readTimestamp(values[_lastSuccessKey]),
      lastFailureAt: _readTimestamp(values[_lastFailureKey]),
    );
  }

  Future<void> recordSuccess(DateTime at) =>
      database.setPreference(_lastSuccessKey, at.toUtc().toIso8601String());

  Future<void> recordFailure(DateTime at) =>
      database.setPreference(_lastFailureKey, at.toUtc().toIso8601String());

  DateTime? _readTimestamp(String? value) {
    if (value == null) return null;
    return DateTime.tryParse(value)?.toUtc();
  }
}
