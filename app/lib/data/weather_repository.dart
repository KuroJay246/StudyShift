import 'dart:convert';

import 'open_meteo_weather_service.dart';
import 'preferences_repository.dart';

class WeatherReading {
  const WeatherReading({
    required this.place,
    required this.snapshot,
    required this.fetchedAt,
    required this.isCached,
  });

  final WeatherPlace place;
  final WeatherSnapshot snapshot;
  final DateTime fetchedAt;
  final bool isCached;
}

class WeatherUnavailableException implements Exception {
  const WeatherUnavailableException();
}

WeatherPlace? decodeWeatherPlace(Object? value) {
  if (value is! Map<String, dynamic>) return null;
  final name = value['name'];
  final label = value['label'];
  final latitude = value['latitude'];
  final longitude = value['longitude'];
  if (name is! String ||
      label is! String ||
      latitude is! num ||
      longitude is! num ||
      !WeatherPlace.validCoordinates(latitude, longitude)) {
    return null;
  }
  return WeatherPlace(
    name: name,
    label: label,
    latitude: latitude.toDouble(),
    longitude: longitude.toDouble(),
  );
}

Map<String, Object> encodeWeatherPlace(WeatherPlace place) => {
  'name': place.name,
  'label': place.label,
  'latitude': place.latitude,
  'longitude': place.longitude,
};

List<WeatherPlace> weatherPlacesFor(AppPreferences preferences) {
  final places = <WeatherPlace>[];
  final raw = preferences.weatherLocationsJson;
  if (raw != null) {
    try {
      final values = jsonDecode(raw);
      if (values is List) {
        for (final value in values) {
          final place = decodeWeatherPlace(value);
          if (place != null && !places.any((item) => _samePlace(item, place))) {
            places.add(place);
          }
        }
      }
    } on FormatException {
      // Fall through to the valid active location for legacy settings.
    }
  }
  final active = _decodePlaceString(preferences.weatherLocationJson);
  if (active != null && !places.any((item) => _samePlace(item, active))) {
    places.insert(0, active);
  }
  return places;
}

WeatherPlace? cycleWeatherPlace(
  AppPreferences preferences,
  WeatherPlace active,
  int direction,
) {
  final places = weatherPlacesFor(preferences);
  if (places.length < 2 || direction == 0) return null;
  final index = places.indexWhere((place) => _samePlace(place, active));
  if (index < 0) return places.first;
  return places[(index + direction) % places.length];
}

bool _samePlace(WeatherPlace a, WeatherPlace b) =>
    a.latitude.toStringAsFixed(4) == b.latitude.toStringAsFixed(4) &&
    a.longitude.toStringAsFixed(4) == b.longitude.toStringAsFixed(4);

WeatherPlace? _decodePlaceString(String? value) {
  if (value == null) return null;
  try {
    return decodeWeatherPlace(jsonDecode(value));
  } on FormatException {
    return null;
  }
}

class _SupersededForecast implements Exception {
  const _SupersededForecast();
}

class WeatherRepository {
  const WeatherRepository({
    required this.preferences,
    required this.service,
    this.followPlace,
  });

  final Future<WeatherPlace> Function()? followPlace;

  // The offline snapshot may still belong to an inactive place when a new
  // forecast failed. Forget it only when its own place is removed.
  Future<void> removeSavedPlace(WeatherPlace place) =>
      preferences.database.transaction(() async {
        final current = await preferences.load();
        final remaining = weatherPlacesFor(current)
            .where((saved) => !_samePlace(saved, place))
            .toList();
        final active = _decodePlace(current.weatherLocationJson);
        final removesActive = active != null && _samePlace(active, place);
        await preferences.removeWeatherPlace(
          remainingPlaces: jsonEncode(
            remaining.map(encodeWeatherPlace).toList(),
          ),
          removesFixedArea: removesActive,
          nextArea: remaining.isEmpty
              ? null
              : jsonEncode(encodeWeatherPlace(remaining.first)),
        );
        if (removesActive && remaining.isEmpty) return;
        // A damaged forecast must not prevent removal of its saved area.
        final cache = _snapshotMap(current.weatherSnapshotJson);
        final cachedPlace = decodeWeatherPlace(cache?['place']);
        if (cachedPlace != null && _samePlace(cachedPlace, place)) {
          await preferences.clearWeatherSnapshot();
        }
      });

  // A moving forecast is ephemeral. Never overwrite fixed places, store fixes,
  // or serve a previous town's cached reading as the user's current area.
  Future<WeatherReading?> _follow(bool Function()? isForeground) async {
    Future<bool> allowed() async {
      if (isForeground?.call() != true) return false;
      final current = await preferences.load();
      return current.weatherEnabled == true &&
          current.weatherFollowLocation &&
          isForeground?.call() == true;
    }

    if (!await allowed()) return null;
    final WeatherPlace place;
    final WeatherSnapshot snapshot;
    try {
      place = await followPlace!();
      if (!await allowed()) return null;
      snapshot = await service.currentWeather(place);
    } on Object {
      // Android may report cancellation after pause. Obsolete errors must
      // follow the same foreground and preference checks as late results.
      if (!await allowed()) return null;
      rethrow;
    }
    if (!await allowed()) return null;
    return WeatherReading(
      place: place,
      snapshot: snapshot,
      fetchedAt: DateTime.now(),
      isCached: false,
    );
  }

  final PreferencesRepository preferences;
  final OpenMeteoWeatherService service;

  Future<WeatherReading?> load(
    AppPreferences appPreferences, {
    bool Function()? isForeground,
    bool Function()? isCurrent,
  }) async {
    if (appPreferences.weatherEnabled != true) return null;
    if (appPreferences.weatherFollowLocation) {
      if (followPlace == null) throw const WeatherUnavailableException();
      return _follow(isForeground);
    }
    final place = _decodePlace(appPreferences.weatherLocationJson);
    if (place == null) return null;

    // A refresh may supersede an in-flight request for the very same place.
    bool stillSelected(AppPreferences current) =>
        (isCurrent?.call() ?? true) &&
        current.weatherEnabled == true &&
        !current.weatherFollowLocation &&
        current.weatherLocationJson == appPreferences.weatherLocationJson;

    // A delayed refresh may still carry settings captured before opt-out.
    if (!stillSelected(await preferences.load())) return null;

    final WeatherSnapshot snapshot;
    try {
      snapshot = await service.currentWeather(place);
    } on Object {
      // Only a failed fetch can fall back to a saved, matching forecast.
      final current = await preferences.load();
      if (!stillSelected(current)) return null;
      final cached = _decodeSnapshot(current.weatherSnapshotJson);
      if (cached != null && _samePlace(cached.place, place)) return cached;
      throw const WeatherUnavailableException();
    }

    final fetchedAt = DateTime.now();
    try {
      // Keep selection validation and cache replacement atomic. The network
      // request has already completed outside the transaction.
      final saved = await preferences.database.transaction(() async {
        if (!stillSelected(await preferences.load())) return false;
        await preferences.setWeatherSnapshot(
          jsonEncode({
            'place': encodeWeatherPlace(place),
            'snapshot': snapshot.toJson(),
            'fetchedAt': fetchedAt.toIso8601String(),
          }),
        );
        // A refresh can be invalidated while Drift is writing. Returning
        // false here would commit a stale snapshot, so roll back instead.
        if (isCurrent?.call() == false) throw const _SupersededForecast();
        return true;
      });
      if (!saved || isCurrent?.call() == false) return null;
    } on _SupersededForecast {
      return null;
    } on Object {
      // A failed optional cache write must not mask the live result.
      if (!stillSelected(await preferences.load())) return null;
    }
    return WeatherReading(
      place: place,
      snapshot: snapshot,
      fetchedAt: fetchedAt,
      isCached: false,
    );
  }

  WeatherPlace? _decodePlace(String? value) {
    return _decodePlaceString(value);
  }

  Map<String, dynamic>? _snapshotMap(String? value) {
    if (value == null) return null;
    try {
      final json = jsonDecode(value);
      return json is Map<String, dynamic> ? json : null;
    } on FormatException {
      return null;
    }
  }

  WeatherReading? _decodeSnapshot(String? value) {
    final json = _snapshotMap(value);
    if (json == null) return null;
    try {
      final place = decodeWeatherPlace(json['place']);
      final snapshotJson = json['snapshot'];
      final fetchedAt = DateTime.tryParse(json['fetchedAt']?.toString() ?? '');
      if (place == null ||
          snapshotJson is! Map<String, dynamic> ||
          fetchedAt == null) {
        return null;
      }
      return WeatherReading(
        place: place,
        snapshot: WeatherSnapshot.fromJson(snapshotJson),
        fetchedAt: fetchedAt,
        isCached: true,
      );
    } on TypeError {
      // Valid JSON may still contain a wrong-type cached weather field.
      return null;
    } on FormatException {
      return null;
    }
  }
}
