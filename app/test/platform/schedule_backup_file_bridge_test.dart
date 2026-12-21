import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/platform/schedule_backup_file_bridge.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('app.shiftstudy/backup');
  const bridge = ScheduleBackupFileBridge();

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('an explicit false result remains a cancellation', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => false);

    final result = await bridge.save(
      Uint8List.fromList([1, 2, 3]),
      fileName: 'synthetic.ssbackup',
    );

    expect(result, isFalse);
  });

  test(
    'a missing native save result is an error rather than cancellation',
    () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async => null);

      await expectLater(
        bridge.save(
          Uint8List.fromList([1, 2, 3]),
          fileName: 'synthetic.ssbackup',
        ),
        throwsA(
          isA<PlatformException>().having(
            (error) => error.code,
            'code',
            'backup_save_result_missing',
          ),
        ),
      );
    },
  );

  test('pending save outcome is retrieved after app recreation', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          expect(call.method, 'consumeBackupSaveOutcome');
          return 'saved';
        });

    expect(await bridge.consumePendingSaveOutcome(), 'saved');
  });
}
