import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/platform/approximate_location_bridge.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('app.shiftstudy/location');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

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
