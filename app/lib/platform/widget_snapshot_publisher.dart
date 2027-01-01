import '../application/schedule_queries.dart';
import '../domain/schedule.dart';
import '../domain/work_overtime.dart';
import '../domain/work_session.dart';
import 'widget_snapshot.dart';
import 'widget_snapshot_store.dart';

/// Uses the same Today/next-event queries as application views before handing
/// the result to the native Android storage adapter.
class WidgetSnapshotPublisher {
  const WidgetSnapshotPublisher({required this.queries, required this.store});

  final ScheduleQueries queries;
  final WidgetSnapshotStore store;

  Future<void> publish(
    Iterable<ScheduleItem> items,
    DateTime now, {
    int? generation,
    String? deviceTimeZoneId,
    List<WorkOvertimeAdjustment> overtimeAdjustments = const [],
    List<WorkSession> workSessions = const [],
    String? Function(ScheduleItem item)? overtimeEmployerForItem,
    int? Function(ScheduleItem item)? overtimeThresholdForItem,
  }) {
    final snapshot = WidgetSnapshot.forSchedule(
      items: items,
      queries: queries,
      now: now,
      overtimeAdjustments: overtimeAdjustments,
      workSessions: workSessions,
      overtimeEmployerForItem: overtimeEmployerForItem,
      overtimeThresholdForItem: overtimeThresholdForItem,
    );
    return store.save(
      snapshot.encode(
        maxCodeUnits: WidgetSnapshotStore.maxCodeUnits,
        deviceTimeZoneId: deviceTimeZoneId,
      ),
      generation: generation,
    );
  }
}
