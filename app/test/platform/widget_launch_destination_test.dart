import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/platform/widget_launch_destination.dart';

import 'dart:async';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('app.shiftstudy/widget');

  test('widget launch arguments preserve only supported destinations', () {
    final parse = WidgetLaunchDestinationBridge.fromEntrypointArgs;
    expect(parse(['dark', 'blue']), isNull);
    expect(parse(['dark', 'blue', 'settings']), isNull);
    expect(parse(['dark', 'blue', '']), isNull);
    for (final value in ['today', 'week', 'work', 'study', 'plans']) {
      expect(parse(['dark', 'blue', value]), value);
    }
  });

  test(
    'widget row passes an opaque ID and exact civil date through launch',
    () {
      const raw = 'event/work/2032-02-29/team/a|b';
      expect(
        WidgetLaunchDestinationBridge.fromEntrypointArgs(['', '', raw]),
        raw,
      );
      final target = WidgetDestinationTap.parse(raw)!;
      expect(target.destination, 'work');
      expect(target.occurrence!.itemId, 'team/a|b');
      expect(target.occurrence!.occurrenceDate.toString(), '2032-02-29');
      for (final value in [
        'event/work/2031-02-29/a',
        'event/settings/2032-02-29/a',
        'event/work/2032-02-29/',
        'event/study/2032-02-29/ ',
      ]) {
        expect(
          WidgetLaunchDestinationBridge.fromEntrypointArgs(['', '', value]),
          isNull,
        );
      }
    },
  );

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('accepts a supported Week destination from Android', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          expect(call.method, 'initialDestination');
          return 'week';
        });

    expect(
      await const WidgetLaunchDestinationBridge().getInitialDestination(),
      'week',
    );
  });

  test('rejects unknown widget destinations', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => 'unknown');

    expect(
      await const WidgetLaunchDestinationBridge().getInitialDestination(),
      isNull,
    );
  });

  test(
    'falls back when the native widget destination never responds',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            channel,
            (_) => Completer<Object?>().future,
          );

      expect(
        const WidgetLaunchDestinationBridge().getInitialDestination().timeout(
          const Duration(seconds: 2),
        ),
        completion(isNull),
      );
    },
  );
}
