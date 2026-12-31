import 'package:flutter/services.dart';

import '../data/open_meteo_weather_service.dart';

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

  Future<WeatherPlace> currentPlace() => _read('getApproximateLocation');

  Future<WeatherPlace> foregroundPlace() => _read('getForegroundLocation');

  Future<WeatherPlace> _read(String method) async {
    final value = await _channel.invokeMapMethod<String, Object?>(method);
    final latitude = (value?['latitude'] as num?)?.toDouble();
    final longitude = (value?['longitude'] as num?)?.toDouble();
    if (latitude == null ||
        longitude == null ||
        !latitude.isFinite ||
        !longitude.isFinite ||
        latitude < -90 ||
        latitude > 90 ||
        longitude < -180 ||
        longitude > 180) {
      throw const FormatException('The device returned an invalid location.');
    }
    final areaName = value?['areaName']?.toString().trim();
    final areaLabel = value?['areaLabel']?.toString().trim();
    final displayName = areaName == null || areaName.isEmpty
        ? 'Approximate location'
        : areaName;
    return WeatherPlace(
      name: displayName,
      label: areaLabel == null || areaLabel.isEmpty ? displayName : areaLabel,
      latitude: latitude,
      longitude: longitude,
    );
  }
}
