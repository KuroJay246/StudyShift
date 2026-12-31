import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/platform/notification_settings_bridge.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test.studyshift/notification_settings');

  test(
    'reads notification, reminder-channel, and exact-alarm status',
    () async {
      final calls = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call.method);
            expect(call.method, 'notificationDiagnostics');
            return {
              'notificationsEnabled': true,
              'reminderChannelExists': true,
              'reminderChannelEnabled': false,
              'exactAlarmsAllowed': true,
            };
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );

      final status = await NotificationSettingsBridge(
        channel: channel,
        platform: TargetPlatform.android,
        isWeb: false,
      ).readNotificationDiagnostics();

      expect(calls, ['notificationDiagnostics']);
      expect(status.notificationsEnabled, isTrue);
      expect(status.reminderChannelExists, isTrue);
      expect(status.reminderChannelEnabled, isFalse);
      expect(status.exactAlarmsAllowed, isTrue);
      expect(status.backgroundRestricted, isNull);
      expect(status.powerSaveMode, isNull);
      expect(status.locationEnabled, isNull);
      expect(status.approximateLocationAllowed, isNull);
    },
  );

  test('an unavailable device check leaves other statuses intact', () {
    final status = AndroidNotificationDiagnostics.fromPlatformValue({
      'notificationsEnabled': true,
      'reminderChannelExists': false,
      'exactAlarmsAllowed': true,
      'backgroundRestricted': false,
      'powerSaveMode': true,
      'locationEnabled': 'unknown',
      'approximateLocationAllowed': true,
    });
    expect(status.backgroundRestricted, isFalse);
    expect(status.powerSaveMode, isTrue);
    expect(status.locationEnabled, isNull);
    expect(status.approximateLocationAllowed, isTrue);
  });

  test('missing Android services do not hide independent device checks', () {
    final status = AndroidNotificationDiagnostics.fromPlatformValue({
      'notificationsEnabled': null,
      'reminderChannelExists': null,
      'reminderChannelEnabled': null,
      'exactAlarmsAllowed': null,
      'powerSaveMode': false,
      'locationEnabled': true,
    });
    expect(status.notificationsEnabled, isNull);
    expect(status.reminderChannelExists, isNull);
    expect(status.exactAlarmsAllowed, isNull);
    expect(status.powerSaveMode, isFalse);
    expect(status.locationEnabled, isTrue);
  });

  test('rejects malformed notification status instead of guessing', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          channel,
          (call) async => {
            'notificationsEnabled': true,
            'reminderChannelExists': true,
            'reminderChannelEnabled': 'enabled',
            'exactAlarmsAllowed': true,
          },
        );
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );

    await expectLater(
      NotificationSettingsBridge(
        channel: channel,
        platform: TargetPlatform.android,
        isWeb: false,
      ).readNotificationDiagnostics(),
      throwsFormatException,
    );
  });

  test('does not call Android settings channels on iOS or Web', () async {
    var calls = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls++;
          return true;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );

    expect(
      supportsAndroidNotificationControls(
        isWeb: false,
        platform: TargetPlatform.iOS,
      ),
      isFalse,
    );
    expect(
      supportsAndroidNotificationControls(
        isWeb: true,
        platform: TargetPlatform.android,
      ),
      isFalse,
    );
    expect(
      supportsAndroidNotificationControls(
        isWeb: false,
        platform: TargetPlatform.android,
      ),
      isTrue,
    );

    final bridge = NotificationSettingsBridge(
      channel: channel,
      platform: TargetPlatform.iOS,
      isWeb: false,
    );

    expect(await bridge.openNotificationSettings(), isFalse);
    expect(await bridge.openExactAlarmSettings(), isFalse);
    expect(await bridge.wasNotificationPermissionRequested(), isFalse);
    await bridge.recordNotificationPermissionRequest();
    await expectLater(
      bridge.readNotificationDiagnostics(),
      throwsUnsupportedError,
    );
    expect(calls, 0);
  });

  test('missing native settings channel returns safe results', () async {
    final bridge = NotificationSettingsBridge(
      channel: channel,
      platform: TargetPlatform.android,
      isWeb: false,
    );

    expect(await bridge.openNotificationSettings(), isFalse);
    expect(await bridge.openExactAlarmSettings(), isFalse);
    expect(await bridge.wasNotificationPermissionRequested(), isFalse);
    await expectLater(
      bridge.readNotificationDiagnostics(),
      throwsUnsupportedError,
    );
  });
}
