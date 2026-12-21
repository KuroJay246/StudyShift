import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/domain/widget_configuration_profile.dart';
import 'package:shift_study/platform/widget_configuration_profile_bridge.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('app.shiftstudy/widget_profiles');
  const bridge = WidgetConfigurationProfileBridge();

  test(
    'profile restore parsing retains month and work-summary widget setups',
    () {
      for (final provider in ['month', 'work_summary', 'today_expanded']) {
        final profile = WidgetConfigurationProfile(
          provider: provider,
          type: switch (provider) {
            'month' => 3,
            'work_summary' => 4,
            _ => 5,
          },
          content: 1,
          appearance: 2,
          background: 3,
          opacity: 85,
        );

        expect(
          WidgetConfigurationProfile.tryParse(profile.toJson()),
          profile,
          reason: '$provider widget configuration should survive restore',
        );
      }
    },
  );

  test('bridge exports every supported widget family from a backup', () async {
    final profiles = <WidgetConfigurationProfile>[
      for (final entry in const <(String, int)>[
        ('schedule', 0),
        ('today', 1),
        ('today_expanded', 5),
        ('week', 2),
        ('month', 3),
        ('work_summary', 4),
        ('next_class', 0),
        ('deadline', 0),
      ])
        WidgetConfigurationProfile(
          provider: entry.$1,
          type: entry.$2,
          content: 1,
          appearance: 2,
          background: 3,
          opacity: 85,
        ),
    ];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          channel,
          (call) async => profiles.map((p) => p.toJson()).toList(),
        );
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );

    expect(await bridge.exportProfiles(), profiles);
    expect(await bridge.savedProfiles(), profiles);
  });

  test('bridge rejects partial widget profile lists instead of silently dropping entries', () async {
    final valid = const WidgetConfigurationProfile(
      provider: 'month',
      type: 3,
      content: 1,
      appearance: 2,
      background: 3,
      opacity: 85,
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          channel,
          (call) async => [
            valid.toJson(),
            {'provider': 'future-provider'},
          ],
        );
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );

    await expectLater(bridge.exportProfiles(), throwsFormatException);
    await expectLater(bridge.savedProfiles(), throwsFormatException);
  });

  test(
    'bridge exports and restores reusable profiles without widget IDs',
    () async {
      const profile = WidgetConfigurationProfile(
        provider: 'today',
        type: 1,
        content: 1,
        appearance: 2,
        background: 3,
        opacity: 80,
      );
      Map<Object?, Object?>? restoreArguments;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'exportProfiles':
              case 'savedProfiles':
                return [profile.toJson()];
              case 'restoreProfiles':
                restoreArguments = call.arguments as Map<Object?, Object?>;
                return true;
              default:
                fail('Unexpected profile method: ${call.method}');
            }
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );

      expect(await bridge.exportProfiles(), const [profile]);
      expect(await bridge.savedProfiles(), const [profile]);
      expect(
        await bridge.restoreProfiles(const [profile], replace: false),
        isTrue,
      );
      expect(restoreArguments?['replace'], isFalse);
      expect(restoreArguments?['profiles'], [profile.toJson()]);
      expect(
        restoreArguments?['profiles'].toString(),
        isNot(contains('widgetId')),
      );
    },
  );

  test(
    'profile write failure reports when restoring old profiles also fails',
    () async {
      const existing = WidgetConfigurationProfile(
        provider: 'today',
        type: 1,
        content: 0,
        appearance: 0,
        background: 0,
        opacity: 100,
      );
      const incoming = WidgetConfigurationProfile(
        provider: 'week',
        type: 2,
        content: 1,
        appearance: 2,
        background: 3,
        opacity: 80,
      );
      var scheduleRestoreStarted = false;
      final writeResults = <bool>[false, false];
      final calls = <bool>[];

      await expectLater(
        const WidgetConfigurationProfileRestoreCoordinator().restore<void>(
          previousProfiles: const [existing],
          incomingProfiles: const [incoming],
          replace: false,
          writeProfiles: (_, {required replace}) async {
            calls.add(replace);
            return writeResults.removeAt(0);
          },
          restoreScheduleData: () async {
            scheduleRestoreStarted = true;
          },
        ),
        throwsA(
          isA<WidgetConfigurationRestoreFailure>()
              .having(
                (failure) => failure.stage,
                'stage',
                WidgetConfigurationRestoreStage.widgetProfiles,
              )
              .having(
                (failure) => failure.previousProfilesRestored,
                'previous profiles restored',
                isFalse,
              )
              .having(
                (failure) => failure.message,
                'message',
                contains('schedule was not changed'),
              )
              .having(
                (failure) => failure.message,
                'rollback message',
                contains('could not be restored'),
              ),
        ),
      );

      expect(calls, [false, true]);
      expect(scheduleRestoreStarted, isFalse);
    },
  );

  test(
    'database transaction failure reports failed native profile rollback',
    () async {
      const existing = WidgetConfigurationProfile(
        provider: 'today',
        type: 1,
        content: 0,
        appearance: 0,
        background: 0,
        opacity: 100,
      );
      const incoming = WidgetConfigurationProfile(
        provider: 'week',
        type: 2,
        content: 1,
        appearance: 2,
        background: 3,
        opacity: 80,
      );
      final writeResults = <bool>[true, false];

      await expectLater(
        const WidgetConfigurationProfileRestoreCoordinator().restore<void>(
          previousProfiles: const [existing],
          incomingProfiles: const [incoming],
          replace: true,
          writeProfiles: (_, {required replace}) async =>
              writeResults.removeAt(0),
          restoreScheduleData: () async =>
              throw StateError('synthetic SQLite failure'),
        ),
        throwsA(
          isA<WidgetConfigurationRestoreFailure>()
              .having(
                (failure) => failure.previousProfilesRestored,
                'previous profiles restored',
                isFalse,
              )
              .having(
                (failure) => failure.stage,
                'stage',
                WidgetConfigurationRestoreStage.scheduleData,
              )
              .having(
                (failure) => failure.scheduleDataRolledBack,
                'SQLite transaction rolled back',
                isTrue,
              )
              .having(
                (failure) => failure.message,
                'message',
                contains('SQLite transaction rolled back'),
              )
              .having(
                (failure) => failure.message,
                'rollback message',
                contains('widget setups could not be restored'),
              ),
        ),
      );
    },
  );
}
