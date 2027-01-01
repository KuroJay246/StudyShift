import 'dart:async';
import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/data/open_meteo_weather_service.dart';
import 'package:shift_study/data/preferences_repository.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/data/weather_repository.dart';

class _PausedCache extends PreferencesRepository {
  _PausedCache(super.database);

  final written = Completer<void>();
  final resume = Completer<void>();

  @override
  Future<void> setWeatherSnapshot(String json) async {
    await super.setWeatherSnapshot(json);
    written.complete();
    await resume.future;
  }
}

class _Weather extends OpenMeteoWeatherService {
  bool offline = false;

  @override
  Future<WeatherSnapshot> currentWeather(WeatherPlace place, {ForecastRequest? request}) async {
    if (offline) throw const WeatherUnavailableException();
    return WeatherSnapshot(
      observedAt: DateTime.utc(2030, 1, 1),
      temperatureC: 21,
      apparentTemperatureC: 22,
      windSpeedKmh: 9,
      precipitationProbability: 0,
      weatherCode: 0,
      isDay: true,
      sunrise: DateTime.utc(2030, 1, 1, 6),
      sunset: DateTime.utc(2030, 1, 1, 18),
    );
  }
}

void main() {
  test(
    'superseded write leaves the last committed offline forecast intact',
    () async {
      final db = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final prefs = PreferencesRepository(db);
      const place = WeatherPlace(
        name: 'A',
        label: 'Area A',
        latitude: 1,
        longitude: 2,
      );
      await prefs.setWeatherEnabled(true);
      await prefs.setWeatherLocation(jsonEncode(encodeWeatherPlace(place)));
      final service = _Weather();
      final repo = WeatherRepository(preferences: prefs, service: service);
      await repo.load(await prefs.load());
      final settings = await prefs.load();
      final paused = _PausedCache(db);
      var current = true;
      final pending = WeatherRepository(
        preferences: paused,
        service: service,
      ).load(settings, isCurrent: () => current);
      await paused.written.future;
      current = false;
      paused.resume.complete();
      expect(await pending, isNull);
      final restored = await prefs.load();
      expect(restored.weatherSnapshotJson, settings.weatherSnapshotJson);
      service.offline = true;
      final offline = await repo.load(restored);
      expect(offline?.isCached, isTrue);
      expect(offline?.snapshot.temperatureC, 21);
    },
  );
}
