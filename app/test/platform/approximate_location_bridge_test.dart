import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/platform/approximate_location_bridge.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('app.shiftstudy/location');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  testWidgets('a silent fix times out, but the permission dialog does not', (
    tester,
  ) async {
    final grant = Completer<void>();
    final delayed = Completer<Map<String, Object?>>();
    var reads = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'requestFollowPermission') {
        await grant.future;
        return null;
      }
      reads++;
      if (reads == 1) {
        throw PlatformException(code: 'location_permission_required');
      }
      if (reads == 2) return delayed.future;
      return {'latitude': 1.0, 'longitude': 2.0};
    });
    const bridge = ApproximateWeatherLocationBridge();
    final result = expectLater(
      bridge.currentPlace(),
      throwsA(
        isA<PlatformException>().having(
          (error) => error.code,
          'code',
          'location_timeout',
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(minutes: 1));
    expect(reads, 1);
    grant.complete();
    await tester.pump();
    expect(reads, 2);
    await tester.pump(const Duration(seconds: 18));
    await result;
    final next = await bridge.foregroundPlace();
    delayed.complete({'latitude': 3.0, 'longitude': 4.0});
    await tester.pump();
    expect(next.latitude, 1);
  });

  test('uses a resolved area name without exposing address details', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'getApproximateLocation');
      return {
        'latitude': 13.1,
        'longitude': -59.6,
        'areaName': 'Bridgetown',
        'areaLabel': 'Bridgetown, Saint Michael, Barbados',
      };
    });

    final place = await const ApproximateWeatherLocationBridge().currentPlace();

    expect(place.name, 'Bridgetown');
    expect(place.label, 'Bridgetown, Saint Michael, Barbados');
    expect(place.latitude, 13.1);
    expect(place.longitude, -59.6);
  });

  test(
    'falls back to a concise approximate location when area lookup fails',
    () async {
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => {'latitude': 13.1, 'longitude': -59.6},
      );

      final place = await const ApproximateWeatherLocationBridge()
          .currentPlace();

      expect(place.name, 'Approximate location');
      expect(place.label, 'Approximate location');
    },
  );

  test('rejects invalid native coordinates', () async {
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => {'latitude': 91, 'longitude': -59.6},
    );

    expect(
      const ApproximateWeatherLocationBridge().currentPlace(),
      throwsFormatException,
    );
  });

  test('reads approximate-location permission without requesting it', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'hasApproximateLocationPermission');
      return true;
    });

    expect(
      await const ApproximateWeatherLocationBridge().hasPermission(),
      isTrue,
    );
  });
}
