import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/data/open_meteo_weather_service.dart';
import 'package:shift_study/data/preferences_repository.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/data/weather_repository.dart';

void main() {
  late ScheduleDatabase database;
  late PreferencesRepository preferences;
  late _FakeWeatherService service;
  late WeatherRepository repository;
  final place = WeatherPlace(
    name: 'Bridgetown',
    label: 'Bridgetown, Barbados',
    latitude: 13.0975,
    longitude: -59.6167,
  );
  final snapshot = WeatherSnapshot(
    observedAt: DateTime(2026, 11, 14, 12),
    temperatureC: 29,
    apparentTemperatureC: 32,
    windSpeedKmh: 18,
    precipitationProbability: 20,
    weatherCode: 2,
    isDay: true,
    sunrise: DateTime(2026, 11, 14, 5, 52),
    sunset: DateTime(2026, 11, 14, 17, 30),
    hourlyForecast: [
      HourlyWeatherForecast(
        localTime: DateTime(2026, 11, 14, 13),
        temperatureC: 28,
        weatherCode: 61,
        isDay: true,
        windSpeedKmh: 15,
        precipitationProbability: 65,
      ),
    ],
  );

  setUp(() {
    database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    preferences = PreferencesRepository(database);
    service = _FakeWeatherService(snapshot);
    repository = WeatherRepository(preferences: preferences, service: service);
  });
  tearDown(() async => database.close());

  Future<void> configure({required bool enabled}) async {
    await preferences.setWeatherEnabled(enabled);
    await preferences.setWeatherLocation(
      jsonEncode({
        'name': place.name,
        'label': place.label,
        'latitude': place.latitude,
        'longitude': place.longitude,
      }),
    );
  }

  test('following is optional and never persists moving forecasts', () async {
    await configure(enabled: true);
    final fixed = await preferences.load();
    expect(fixed.weatherFollowLocation, isFalse);
    await repository.load(fixed);
    final cached = (await preferences.load()).weatherSnapshotJson;
    await preferences.setWeatherFollowLocation(true);
    final settings = await preferences.load();
    var fixes = 0;
    final moving = WeatherRepository(
      preferences: preferences,
      service: service,
      followPlace: () async => WeatherPlace(
        name: 'Area ${++fixes}',
        label: 'Approximate',
        latitude: 14,
        longitude: -60,
      ),
    );
    expect(await moving.load(settings, isForeground: () => false), isNull);
    expect(fixes, 0);
    for (var i = 1; i <= 2; i++) {
      final forecast = await moving.load(settings, isForeground: () => true);
      expect(forecast?.place.name, 'Area $i');
    }
    final saved = await preferences.load();
    expect(saved.weatherLocationJson, fixed.weatherLocationJson);
    expect(saved.weatherLocationsJson, isNull);
    expect(saved.weatherSnapshotJson, cached);
    service.shouldFail = true;
    await expectLater(
      moving.load(settings, isForeground: () => true),
      throwsA(isA<SocketException>()),
    );
    await preferences.setWeatherLocation(fixed.weatherLocationJson!);
    expect((await preferences.load()).weatherFollowLocation, isFalse);
    expect(await moving.load(settings, isForeground: () => true), isNull);
    expect(fixes, 3);
  });

  test('opting out during a fix prevents sharing coordinates', () async {
    await preferences.setWeatherEnabled(true);
    await preferences.setWeatherFollowLocation(true);
    final moving = WeatherRepository(
      preferences: preferences,
      service: service,
      followPlace: () async {
        await preferences.setWeatherEnabled(false);
        return place;
      },
    );
    expect(
      await moving.load(await preferences.load(), isForeground: () => true),
      isNull,
    );
    expect(service.requestCount, 0);
    expect((await preferences.load()).weatherFollowLocation, isFalse);
  });

  test('a late Follow failure after pause leaves the next fix usable', () async {
    await preferences.setWeatherEnabled(true);
    await preferences.setWeatherFollowLocation(true);
    final settings = await preferences.load();
    final started = Completer<void>();
    final first = Completer<WeatherPlace>();
    var foreground = true;
    final moving = WeatherRepository(
      preferences: preferences,
      service: service,
      followPlace: () async {
        if (started.isCompleted) return place;
        started.complete();
        return first.future;
      },
    );
    final pending = moving.load(settings, isForeground: () => foreground);
    await started.future;
    foreground = false;
    first.completeError(StateError('Synthetic interrupted Android lookup'));
    expect(await pending, isNull);
    expect(service.requestCount, 0);

    foreground = true;
    final next = await moving.load(settings, isForeground: () => foreground);
    expect(next?.place, place);
    expect(service.requestCount, 1);
    expect((await preferences.load()).weatherSnapshotJson, isNull);
  });

  test('disabled weather never makes a provider request', () async {
    await configure(enabled: false);

    expect(await repository.load(await preferences.load()), isNull);
    expect(service.requestCount, 0);
  });

  test('opted-in weather is fetched and saved for offline fallback', () async {
    await configure(enabled: true);

    final reading = await repository.load(await preferences.load());
    final saved = await preferences.load();

    expect(reading?.place.label, 'Bridgetown, Barbados');
    expect(reading?.snapshot.temperatureC, 29);
    expect(reading?.isCached, isFalse);
    expect(saved.weatherSnapshotJson, contains('Bridgetown'));
    expect(saved.weatherSnapshotJson, contains('29.0'));
  });

  test(
    'stale fixed settings respect a later weather opt-out before fetch',
    () async {
      await configure(enabled: true);
      final previous = await preferences.load();
      await preferences.setWeatherEnabled(false);
      expect(await repository.load(previous), isNull);
      expect(service.requestCount, 0);
    },
  );

  test(
    'cache write failure keeps the fresh forecast for the same place',
    () async {
      await configure(enabled: true);
      final interrupted = WeatherRepository(
        preferences: _CacheInterrupted(database),
        service: service,
      );
      final settings = await preferences.load();
      final reading = await interrupted.load(settings);
      expect(reading?.isCached, isFalse);
      expect(reading?.snapshot, same(snapshot));
      expect((await preferences.load()).weatherSnapshotJson, isNull);
      await preferences.setWeatherEnabled(false);
      expect(await interrupted.load(settings), isNull);
    },
  );

  test('a stale request cannot replace the new area cache', () async {
    await configure(enabled: true);
    final old = await preferences.load();
    await preferences.setWeatherLocation(
      jsonEncode({
        'name': 'North',
        'label': 'North',
        'latitude': 13.25,
        'longitude': -59.5,
      }),
    );
    await repository.load(await preferences.load());
    expect(await repository.load(old), isNull);
    expect((await preferences.load()).weatherSnapshotJson, contains('North'));
  });

  test(
    'offline saved places survive switching and removal evicts only that place',
    () async {
      await configure(enabled: true);
      const other = WeatherPlace(
        name: 'Other',
        label: 'Other',
        latitude: 21,
        longitude: 11,
      );
      await preferences.setWeatherLocations(
        jsonEncode([encodeWeatherPlace(place), encodeWeatherPlace(other)]),
      );
      await repository.load(await preferences.load());
      await preferences.setWeatherLocation(
        jsonEncode(encodeWeatherPlace(other)),
      );
      await repository.load(await preferences.load());
      service.shouldFail = true;
      await preferences.setWeatherLocation(
        jsonEncode(encodeWeatherPlace(place)),
      );
      final first = await repository.load(await preferences.load());
      expect(first?.place.name, place.name);
      expect(first?.isCached, true);
      await repository.removeSavedPlace(place);
      final saved = await preferences.load();
      expect(saved.weatherSnapshotJson, isNot(contains(place.name)));
      expect((await repository.load(saved))?.place.name, other.name);
    },
  );

  test(
    'fixed forecasts expire after six hours and reject future cache timestamps',
    () async {
      await configure(enabled: true);
      service.shouldFail = true;
      for (final hours in [-6, 1]) {
        await preferences.setWeatherSnapshot(
          jsonEncode({
            'place': encodeWeatherPlace(place),
            'snapshot': snapshot.toJson(),
            'fetchedAt': DateTime.now()
                .add(Duration(hours: hours))
                .toIso8601String(),
          }),
        );
        await expectLater(
          repository.load(await preferences.load()),
          throwsA(isA<WeatherUnavailableException>()),
        );
      }
    },
  );

  test('provider failure returns the last locally cached conditions', () async {
    await configure(enabled: true);
    final settings = await preferences.load();
    await repository.load(settings);
    service.shouldFail = true;

    final reading = await repository.load(settings);

    expect(reading?.snapshot.temperatureC, 29);
    expect(reading?.isCached, isTrue);
    expect(reading?.snapshot.hourlyForecast.single.weatherCode, 61);
    expect(
      reading?.snapshot.hourlyForecast.single.precipitationProbability,
      65,
    );
  });

  test(
    'a wrong-type forecast cannot block removing a saved place',
    () async {
      const next = WeatherPlace(
        name: 'North',
        label: 'North',
        latitude: 10,
        longitude: 20,
      );
      await configure(enabled: true);
      await preferences.setWeatherLocations(
        jsonEncode([encodeWeatherPlace(place), encodeWeatherPlace(next)]),
      );
      await preferences.setWeatherSnapshot(
        jsonEncode({
          'place': encodeWeatherPlace(place),
          'snapshot': {...snapshot.toJson(), 'weatherCode': 'unknown'},
          'fetchedAt': snapshot.observedAt.toIso8601String(),
        }),
      );
      service.shouldFail = true;
      await expectLater(
        repository.load(await preferences.load()),
        throwsA(isA<WeatherUnavailableException>()),
      );

      await repository.removeSavedPlace(place);

      final saved = await preferences.load();
      expect(weatherPlacesFor(saved).single.name, next.name);
      expect(saved.weatherLocationJson, jsonEncode(encodeWeatherPlace(next)));
      expect(saved.weatherEnabled, isTrue);
      expect(saved.weatherSnapshotJson, isNull);
      expect(service.requestCount, 1);
    },
  );

  test(
    'provider failure never shows a different saved place as current',
    () async {
      await configure(enabled: true);
      await repository.load(await preferences.load());
      await preferences.setWeatherLocation(
        jsonEncode({
          'name': 'Bristol',
          'label': 'Bristol, United Kingdom',
          'latitude': 51.4545,
          'longitude': -2.5879,
        }),
      );
      service.shouldFail = true;

      expect(
        repository.load(await preferences.load()),
        throwsA(isA<WeatherUnavailableException>()),
      );
    },
  );

  test(
    'saved weather places can be cycled without changing schedule time',
    () async {
      final bristol = const WeatherPlace(
        name: 'Bristol',
        label: 'Bristol, United Kingdom',
        latitude: 51.4545,
        longitude: -2.5879,
      );
      await preferences.setWeatherLocations(
        jsonEncode([
          {
            'name': place.name,
            'label': place.label,
            'latitude': place.latitude,
            'longitude': place.longitude,
          },
          {
            'name': bristol.name,
            'label': bristol.label,
            'latitude': bristol.latitude,
            'longitude': bristol.longitude,
          },
        ]),
      );
      await configure(enabled: true);
      final loaded = await preferences.load();

      final places = weatherPlacesFor(loaded);
      expect(places.map((p) => p.name), ['Bridgetown', 'Bristol']);
      expect(cycleWeatherPlace(loaded, place, 1)?.name, 'Bristol');
      expect(cycleWeatherPlace(loaded, bristol, 1)?.name, 'Bridgetown');
      expect(cycleWeatherPlace(loaded, place, -1)?.name, 'Bristol');
      expect(loaded.weatherLocationJson, contains('Bridgetown'));
    },
  );

  test(
    'weather local clock applies the saved place offset to a UTC instant',
    () {
      final local = WeatherSnapshot(
        observedAt: snapshot.observedAt,
        temperatureC: snapshot.temperatureC,
        apparentTemperatureC: snapshot.apparentTemperatureC,
        windSpeedKmh: snapshot.windSpeedKmh,
        precipitationProbability: snapshot.precipitationProbability,
        weatherCode: snapshot.weatherCode,
        isDay: snapshot.isDay,
        sunrise: snapshot.sunrise,
        sunset: snapshot.sunset,
        utcOffsetSeconds: -14400,
      ).localClockAt(DateTime.utc(2026, 11, 14, 16, 30));

      expect(local, DateTime.utc(2026, 11, 14, 12, 30));
    },
  );

  test(
    'invalid saved coordinates are ignored before any network call',
    () async {
      await preferences.setWeatherEnabled(true);
      await preferences.setWeatherLocation(
        '{"name":"Unknown","label":"Unknown","latitude":999,"longitude":0}',
      );

      expect(await repository.load(await preferences.load()), isNull);
      expect(service.requestCount, 0);
    },
  );
}

class _CacheInterrupted extends PreferencesRepository {
  _CacheInterrupted(super.database);

  @override
  Future<void> setWeatherSnapshot(String json) async {
    throw StateError('Synthetic interrupted cache write');
  }
}

class _FakeWeatherService extends OpenMeteoWeatherService {
  _FakeWeatherService(this.snapshot)
    : super(
        geocodingEndpoint: Uri.parse('http://127.0.0.1/geocoding'),
        forecastEndpoint: Uri.parse('http://127.0.0.1/forecast'),
      );

  final WeatherSnapshot snapshot;
  bool shouldFail = false;
  int requestCount = 0;

  @override
  Future<WeatherSnapshot> currentWeather(WeatherPlace place, {ForecastRequest? request}) async {
    requestCount++;
    if (shouldFail) throw const SocketException('offline');
    return snapshot;
  }
}
