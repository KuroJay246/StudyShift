import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/data/schedule_repository.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/platform/android_update_bridge.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('updated install retains its existing schedule data', (
    tester,
  ) async {
    const seedSentinel = bool.fromEnvironment(
      'SEED_UPDATER_SENTINEL',
      defaultValue: false,
    );
    const expectedPackage = String.fromEnvironment(
      'EXPECTED_PACKAGE',
      defaultValue: 'app.shiftstudy.mobile',
    );
    const expectedVersionCode = int.fromEnvironment(
      'EXPECTED_VERSION_CODE',
      defaultValue: 62070,
    );
    const sentinelId = 'qa-update-preservation-sentinel';

    const bridge = AndroidUpdateBridge();
    final device = await bridge.readDeviceProfile();
    expect(device.packageName, expectedPackage);
    expect(device.versionCode, expectedVersionCode);

    final database = ScheduleDatabase();
    addTearDown(database.close);
    final repository = ScheduleRepository(database);
    if (seedSentinel) {
      await repository.save(
        ScheduleItem(
          id: sentinelId,
          kind: ScheduleKind.work,
          title: 'QA updater preservation sentinel',
          startDate: CivilDate.fromDateTime(DateTime.now()),
          intervals: [EventInterval.sameDay(startMinute: 0, endMinute: 1)],
        ),
      );
    }
    final items = await repository.getItems();
    final sentinel = items.where((item) => item.id == sentinelId);
    expect(sentinel, hasLength(1));
    expect(sentinel.single.title, 'QA updater preservation sentinel');
  });
}
