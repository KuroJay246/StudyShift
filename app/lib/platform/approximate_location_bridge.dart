import 'package:flutter/services.dart';

import '../data/open_meteo_weather_service.dart';

class InvalidWeatherFix extends FormatException {
  const InvalidWeatherFix() : super('The device returned an invalid location.');
}

/// Requests a one-time Android approximate location only after the user taps
/// “Use my location”. No background or precise-location access is requested.
class ApproximateWeatherLocationBridge {
  const ApproximateWeatherLocationBridge();

  static const _channel = MethodChannel('app.shiftstudy/location');

  /// Reads the current approximate-location permission without prompting.
  Future<bool?> hasPermission() async {
    try {
      return await _channel.invokeMethod<bool>(
        'hasApproximateLocationPermission',
      );
    } on MissingPluginException {
      return null;
    }
  }

  /// Opens this installation's Android app info without requesting access.
  Future<bool> openAppSettings() async {
    try {
      return await _channel.invokeMethod<bool>('openAppSettings') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<void> requestFollowPermission() async {
    await _channel.invokeMethod<void>('requestFollowPermission');
  }

  Future<WeatherPlace> currentPlace() async {
    try {
      return await _read('getApproximateLocation');
    } on PlatformException catch (error) {
      if (error.code != 'location_permission_required') rethrow;
      // The user's decision has no deadline. The fix starts only after it.
      await requestFollowPermission();
      return _read('getApproximateLocation');
    }
  }

  Future<WeatherPlace> foregroundPlace() => _read('getForegroundLocation');

  Future<WeatherPlace> _read(String method) async {
    // Native fix (12 s), optional area lookup (4 s) and channel delivery.
    // A late reply cannot resolve the next method invocation.
    final value = await _channel
        .invokeMapMethod<String, Object?>(method)
        .timeout(
          const Duration(seconds: 18),
          onTimeout: () => throw PlatformException(code: 'location_timeout'),
        );
    final latitude = value?['latitude'];
    final longitude = value?['longitude'];
    if (latitude is! num ||
        longitude is! num ||
        !WeatherPlace.validCoordinates(latitude, longitude)) {
      throw const InvalidWeatherFix();
    }
    final areaName = value?['areaName']?.toString().trim();
    final areaLabel = value?['areaLabel']?.toString().trim();
    final displayName = areaName == null || areaName.isEmpty
        ? 'Approximate location'
        : areaName;
    return WeatherPlace(
      name: displayName,
      label: areaLabel == null || areaLabel.isEmpty ? displayName : areaLabel,
      latitude: latitude.toDouble(),
      longitude: longitude.toDouble(),
    );
  }
}
