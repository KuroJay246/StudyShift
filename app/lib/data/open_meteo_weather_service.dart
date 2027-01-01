import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:http/http.dart' as http;
import 'package:timezone/timezone.dart' as tz;

import '../domain/civil_time_resolver.dart';
import '../domain/schedule.dart';

class WeatherPlace {
  const WeatherPlace({
    required this.name,
    required this.label,
    required this.latitude,
    required this.longitude,
  });

  final String name;
  final String label;
  final double latitude;
  final double longitude;

  static bool validCoordinates(num latitude, num longitude) =>
      latitude >= -90 && latitude <= 90 && longitude >= -180 && longitude <= 180;
}

class HourlyWeatherForecast {
  const HourlyWeatherForecast({
    required this.localTime,
    required this.temperatureC,
    required this.weatherCode,
    required this.isDay,
    required this.windSpeedKmh,
    required this.precipitationProbability,
  });

  final DateTime localTime;
  final double temperatureC;
  final int weatherCode;
  final bool isDay;
  final double windSpeedKmh;
  final int precipitationProbability;

  Map<String, Object?> toJson() => {
    'localTime': localTime.toIso8601String(),
    'temperatureC': temperatureC,
    'weatherCode': weatherCode,
    'isDay': isDay,
    'windSpeedKmh': windSpeedKmh,
    'precipitationProbability': precipitationProbability,
  };

  static HourlyWeatherForecast? fromJson(Object? value) {
    if (value is! Map<String, dynamic>) return null;
    final localTime = DateTime.tryParse(value['localTime']?.toString() ?? '');
    final temperature = value['temperatureC'];
    final weatherCode = value['weatherCode'];
    final isDay = value['isDay'];
    final wind = value['windSpeedKmh'];
    final rain = value['precipitationProbability'];
    if (localTime == null ||
        temperature is! num ||
        !temperature.toDouble().isFinite ||
        weatherCode is! num ||
        isDay is! bool ||
        wind is! num ||
        !wind.toDouble().isFinite ||
        rain is! num) {
      return null;
    }
    return HourlyWeatherForecast(
      localTime: localTime,
      temperatureC: temperature.toDouble(),
      weatherCode: weatherCode.toInt(),
      isDay: isDay,
      windSpeedKmh: wind.toDouble(),
      precipitationProbability: rain.toInt().clamp(0, 100),
    );
  }
}

class DailyWeatherForecast {
  const DailyWeatherForecast(this.date, this.lowC, this.highC, this.weatherCode);

  final DateTime date;
  final double lowC;
  final double highC;
  final int weatherCode;

  static DailyWeatherForecast? read(
    Object? date,
    Object? low,
    Object? high,
    Object? code,
  ) {
    final day = date is String ? DateTime.tryParse(date) : null;
    if (day == null ||
        low is! num || !low.isFinite ||
        high is! num || !high.isFinite || low > high ||
        code is! num || !code.isFinite || code != code.toInt()) {
      return null;
    }
    return DailyWeatherForecast(day, low.toDouble(), high.toDouble(), code.toInt());
  }

  Map<String, Object> toJson() => {
    'date': date.toIso8601String(),
    'low': lowC,
    'high': highC,
    'code': weatherCode,
  };
}

double? _bounded(Object? value, double max) =>
    value is num && value >= 0 && value <= max ? value.toDouble() : null;

class WeatherSnapshot {
  const WeatherSnapshot({
    required this.observedAt,
    required this.temperatureC,
    required this.apparentTemperatureC,
    required this.windSpeedKmh,
    required this.precipitationProbability,
    required this.weatherCode,
    required this.isDay,
    required this.sunrise,
    required this.sunset,
    this.utcOffsetSeconds = 0,
    this.timeZoneId,
    this.hourlyForecast = const [],
    this.dailyForecast = const [],
    this.windDirection,
    this.humidity,
    this.uvIndex,
  });

  final DateTime observedAt;
  final double temperatureC;
  final double apparentTemperatureC;
  final double windSpeedKmh;
  final int? precipitationProbability;
  final int weatherCode;
  final bool isDay;
  final DateTime? sunrise;
  final DateTime? sunset;

  /// UTC offset for the weather place at the observation time.
  /// Kept separate from the device and schedule time zones.
  final int utcOffsetSeconds;
  final String? timeZoneId;
  final List<HourlyWeatherForecast> hourlyForecast;
  final List<DailyWeatherForecast> dailyForecast;
  final double? windDirection;
  final double? humidity;
  final double? uvIndex;

  bool? daylightAt(DateTime now) {
    final clock = localClockAt(now);
    bool sameDay(DateTime? value) => value != null &&
        value.year == clock.year && value.month == clock.month && value.day == clock.day;
    if (sameDay(sunrise) && sameDay(sunset)) {
      int minute(DateTime time) => time.hour * 60 + time.minute;
      final dawn = minute(sunrise!);
      final dusk = minute(sunset!);
      if (dawn < dusk) return minute(clock) >= dawn && minute(clock) < dusk;
    }
    // A previous day's flag is not evidence for the new civil day.
    return sameDay(observedAt) ? isDay : null;
  }

  DateTime localClockAt(DateTime instant) {
    final zone = timeZoneId;
    if (zone != null) {
      CivilTimeResolver();
      try {
        return tz.TZDateTime.from(instant, CivilTimeResolver.locationFor(zone));
      } on tz.LocationNotFoundException {
        // A newer provider zone may not exist in the bundled IANA database.
      }
    }
    return instant.toUtc().add(Duration(seconds: utcOffsetSeconds));
  }

  Iterable<HourlyWeatherForecast> upcomingAt(DateTime instant) sync* {
    final zone = timeZoneId;
    final resolver = zone == null ? null : CivilTimeResolver();
    for (final forecast in hourlyForecast) {
      final hour = forecast.localTime;
      if (resolver != null && zone != null) {
        final resolution = resolver.resolve(
          CivilDate.fromDateTime(hour),
          hour.hour * 60 + hour.minute,
          zone,
        );
        // Don't assign a guessed offset to an ambiguous or nonexistent hour.
        if (resolution.status != CivilTimeStatus.invalidTimeZone) {
          if (resolution.select(null)?.isAfter(instant) == true) yield forecast;
          continue;
        }
      }
      final utc = DateTime.utc(hour.year, hour.month, hour.day, hour.hour, hour.minute)
          .subtract(Duration(seconds: utcOffsetSeconds));
      if (utc.isAfter(instant)) yield forecast;
    }
  }

  Map<String, Object?> toJson() => {
    'observedAt': observedAt.toIso8601String(),
    'temperatureC': temperatureC,
    'apparentTemperatureC': apparentTemperatureC,
    'windSpeedKmh': windSpeedKmh,
    'precipitationProbability': precipitationProbability,
    'weatherCode': weatherCode,
    'isDay': isDay,
    'sunrise': sunrise?.toIso8601String(),
    'sunset': sunset?.toIso8601String(),
    'utcOffsetSeconds': utcOffsetSeconds,
    if (timeZoneId != null) 'timezone': timeZoneId,
    'hourlyForecast': [for (final hour in hourlyForecast) hour.toJson()],
    'dailyForecast': [for (final day in dailyForecast) day.toJson()],
    'windDirection': windDirection,
    'humidity': humidity,
    'uvIndex': uvIndex,
  };

  factory WeatherSnapshot.fromJson(Map<String, Object?> json) {
    double number(String key) {
      final value = (json[key] as num?)?.toDouble();
      if (value == null || !value.isFinite) {
        throw const FormatException('Saved weather data is incomplete.');
      }
      return value;
    }

    DateTime? date(String key) => switch (json[key]) {
      final String value => DateTime.tryParse(value),
      _ => null,
    };

    final observedAt = date('observedAt');
    final hourlyForecastValues = json['hourlyForecast'];
    final daily = json['dailyForecast'];
    final weatherCode = (json['weatherCode'] as num?)?.toInt();
    final isDay = json['isDay'];
    if (observedAt == null || weatherCode == null || isDay is! bool) {
      throw const FormatException('Saved weather data is incomplete.');
    }
    return WeatherSnapshot(
      observedAt: observedAt,
      temperatureC: number('temperatureC'),
      apparentTemperatureC: number('apparentTemperatureC'),
      windSpeedKmh: number('windSpeedKmh'),
      precipitationProbability: (json['precipitationProbability'] as num?)
          ?.toInt(),
      weatherCode: weatherCode,
      isDay: isDay,
      sunrise: date('sunrise'),
      sunset: date('sunset'),
      utcOffsetSeconds: (json['utcOffsetSeconds'] as num?)?.toInt() ?? 0,
      timeZoneId: json['timezone'] as String?,
      windDirection: _bounded(json['windDirection'], 360),
      humidity: _bounded(json['humidity'], 100),
      uvIndex: _bounded(json['uvIndex'], double.maxFinite),
      dailyForecast: [
        if (daily is List)
          for (final row in daily.take(2))
            if (row is Map)
              ?DailyWeatherForecast.read(row['date'], row['low'], row['high'], row['code']),
      ],
      hourlyForecast: hourlyForecastValues is List
          ? [
              for (final value in hourlyForecastValues)
                ?HourlyWeatherForecast.fromJson(value),
            ]
          : const [],
    );
  }
}

/// Cancels only the HTTP transport belonging to this foreground read.
class ForecastRequest {
  bool _cancelled = false;
  http.Client? _client;

  bool get cancelled => _cancelled;

  void cancel() {
    _cancelled = true;
    _client?.close();
    _client = null;
  }
}

/// Keyless forecast client. Calls are made only after the user selects a place.
class OpenMeteoWeatherService {
  OpenMeteoWeatherService({
    http.Client Function()? clientFactory,
    Uri? geocodingEndpoint,
    Uri? forecastEndpoint,
  }) : _clientFactory = clientFactory ?? http.Client.new,
       _geocodingEndpoint =
           geocodingEndpoint ??
           Uri.https('geocoding-api.open-meteo.com', '/v1/search'),
       _forecastEndpoint =
           forecastEndpoint ?? Uri.https('api.open-meteo.com', '/v1/forecast');

  final http.Client Function() _clientFactory;
  final Uri _geocodingEndpoint;
  final Uri _forecastEndpoint;

  Future<List<WeatherPlace>> searchPlaces(String query) async {
    final name = query.trim();
    if (name.length < 2) return const [];
    final uri = _geocodingEndpoint.replace(
      queryParameters: {
        ..._geocodingEndpoint.queryParameters,
        'name': name,
        'count': '8',
        'language': 'en',
        'format': 'json',
      },
    );
    final body = await _getJson(uri);
    final results = body['results'];
    if (results is! List) return const [];
    return [
      for (final result in results)
        if (result is Map<String, dynamic>) ?_placeFromJson(result),
    ];
  }

  Future<WeatherSnapshot> currentWeather(WeatherPlace place, {ForecastRequest? request}) async {
    final uri = _forecastEndpoint.replace(
      queryParameters: {
        ..._forecastEndpoint.queryParameters,
        'latitude': place.latitude.toString(),
        'longitude': place.longitude.toString(),
        'current': 'temperature_2m,apparent_temperature,relative_humidity_2m,wind_direction_10m,wind_speed_10m,weather_code,is_day',
        'hourly': 'temperature_2m,weather_code,is_day,wind_speed_10m,precipitation_probability,uv_index',
        'daily': 'sunrise,sunset,temperature_2m_max,temperature_2m_min,weather_code',
        'forecast_days': '2',
        'timezone': 'auto',
      },
    );
    final body = await _getJson(uri, forecast: true, request: request);
    final current = body['current'];
    if (current is! Map<String, dynamic>) {
      throw const FormatException('Weather provider returned no current data.');
    }
    final observedAt = DateTime.tryParse(current['time']?.toString() ?? '');
    final temperature = _number(current['temperature_2m']);
    final apparent = _number(current['apparent_temperature']);
    final wind = _number(current['wind_speed_10m']);
    final weatherCode = _integer(current['weather_code']);
    final day = _integer(current['is_day']);
    if (observedAt == null ||
        temperature == null ||
        apparent == null ||
        wind == null ||
        weatherCode == null ||
        wind < 0 ||
        (day != 0 && day != 1)) {
      throw const FormatException('Weather provider returned incomplete data.');
    }
    final hourly = body['hourly'];
    final rainChance = hourly is Map<String, dynamic>
        ? _precipitationChance(hourly, observedAt)
        : null;
    final daily = body['daily'];
    final sunrise = daily is Map<String, dynamic>
        ? _firstDate(daily['sunrise'])
        : null;
    final sunset = daily is Map<String, dynamic>
        ? _firstDate(daily['sunset'])
        : null;
    return WeatherSnapshot(
      observedAt: observedAt,
      temperatureC: temperature,
      apparentTemperatureC: apparent,
      windSpeedKmh: wind,
      precipitationProbability: rainChance,
      weatherCode: weatherCode,
      isDay: day == 1,
      sunrise: sunrise,
      sunset: sunset,
      utcOffsetSeconds: (body['utc_offset_seconds'] as num?)?.toInt() ?? 0,
      timeZoneId: body['timezone'] as String?,
      humidity: _bounded(current['relative_humidity_2m'], 100),
      windDirection: _bounded(current['wind_direction_10m'], 360),
      uvIndex: hourly is Map<String, dynamic>
          ? _bounded(_currentHourValue(hourly, observedAt, 'uv_index'), double.maxFinite)
          : null,
      dailyForecast: daily is Map<String, dynamic> ? _daily(daily) : const [],
      hourlyForecast: hourly is Map<String, dynamic>
          ? _nextHours(hourly, observedAt)
          : const [],
    );
  }

  List<DailyWeatherForecast> _daily(Map<String, dynamic> daily) {
    Object? at(String key, int index) {
      final values = daily[key];
      return values is List && index < values.length ? values[index] : null;
    }
    return [
      for (var i = 0; i < 2; i++)
        ?DailyWeatherForecast.read(
          at('time', i),
          at('temperature_2m_min', i),
          at('temperature_2m_max', i),
          at('weather_code', i),
        ),
    ];
  }

  Future<Map<String, dynamic>> _getJson(Uri uri, {bool forecast = false, ForecastRequest? request}) async {
    if (request?.cancelled == true) throw StateError('Forecast cancelled');
    final client = _clientFactory();
    request?._client = client;
    try {
      Future<http.Response> fetch() async {
        final response = await client.get(uri);
        // Limit retries to transient service failures. A provider-imposed
        // cooldown and malformed data must wait for a later manual attempt.
        if (forecast && const {502, 503, 504}.contains(response.statusCode) &&
            !response.headers.containsKey('retry-after')) {
          await Future<void>.delayed(const Duration(milliseconds: 400));
          if (request?.cancelled == true) throw StateError('Forecast cancelled');
          return client.get(uri);
        }
        return response;
      }
      final response = await fetch().timeout(const Duration(seconds: 10));
      if (response.statusCode != 200) {
        throw StateError('Weather request failed (${response.statusCode}).');
      }
      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('Weather provider returned invalid data.');
      }
      return decoded;
    } on TimeoutException {
      throw TimeoutException('Weather request timed out.');
    } finally {
      if (request == null || identical(request._client, client)) {
        request?._client = null;
        client.close();
      }
    }
  }

  WeatherPlace? _placeFromJson(Map<String, dynamic> json) {
    final name = json['name'];
    final latitude = _number(json['latitude']);
    final longitude = _number(json['longitude']);
    if (name is! String ||
        name.trim().isEmpty ||
        latitude == null ||
        longitude == null ||
        !WeatherPlace.validCoordinates(latitude, longitude)) {
      return null;
    }
    final label = [name, json['admin1'], json['country']]
        .whereType<String>()
        .map((part) => part.trim())
        .where((part) => part.isNotEmpty)
        .toList();
    return WeatherPlace(
      name: name.trim(),
      label: label.toSet().join(', '),
      latitude: latitude,
      longitude: longitude,
    );
  }

  int? _precipitationChance(Map<String, dynamic> hourly, DateTime observedAt) {
    return _rainChance(_currentHourValue(hourly, observedAt, 'precipitation_probability'));
  }

  Object? _currentHourValue(Map<String, dynamic> hourly, DateTime observedAt, String key) {
    final times = hourly['time'];
    final probabilities = hourly[key];
    if (times is! List || probabilities is! List) return null;
    final expectedHour = observedAt.toIso8601String().substring(0, 13);
    final index = times.indexWhere(
      (value) => value is String && value.startsWith(expectedHour),
    );
    if (index < 0 || index >= probabilities.length) return null;
    return probabilities[index];
  }

  List<HourlyWeatherForecast> _nextHours(
    Map<String, dynamic> hourly,
    DateTime observedAt,
  ) {
    final times = hourly['time'];
    final temperatures = hourly['temperature_2m'];
    final codes = hourly['weather_code'];
    final dayFlags = hourly['is_day'];
    final winds = hourly['wind_speed_10m'];
    final rainChances = hourly['precipitation_probability'];
    if ([
      times,
      temperatures,
      codes,
      dayFlags,
      winds,
      rainChances,
    ].any((values) => values is! List)) {
      return const [];
    }
    final arrays = [
      times as List,
      temperatures as List,
      codes as List,
      dayFlags as List,
      winds as List,
      rainChances as List,
    ];
    final length = arrays.map((values) => values.length).reduce(math.min);
    final forecasts = <HourlyWeatherForecast>[];
    for (var index = 0; index < length; index++) {
      final localTime = DateTime.tryParse(times[index]?.toString() ?? '');
      final temperature = _number(temperatures[index]);
      final code = _integer(codes[index]);
      final isDay = _integer(dayFlags[index]);
      final wind = _number(winds[index]);
      final rain = _rainChance(rainChances[index]);
      if (localTime == null ||
          !localTime.isAfter(observedAt) ||
          temperature == null ||
          code == null ||
          (isDay != 0 && isDay != 1) ||
          wind == null ||
          wind < 0 ||
          rain == null) {
        continue;
      }
      forecasts.add(
        HourlyWeatherForecast(
          localTime: localTime,
          temperatureC: temperature,
          weatherCode: code,
          isDay: isDay == 1,
          windSpeedKmh: wind,
          precipitationProbability: rain,
        ),
      );
      if (forecasts.length == 6) break;
    }
    return forecasts;
  }

  DateTime? _firstDate(Object? values) =>
      values is List && values.isNotEmpty && values.first is String
      ? DateTime.tryParse(values.first as String)
      : null;

  double? _number(Object? value) =>
      value is num && value.toDouble().isFinite ? value.toDouble() : null;

  // Invalid readings must not turn into a different condition or a 100% alert.
  int? _integer(Object? value) =>
      value is num && value.isFinite && value == value.toInt()
      ? value.toInt()
      : null;

  int? _rainChance(Object? value) {
    final chance = _integer(value);
    return chance != null && chance >= 0 && chance <= 100 ? chance : null;
  }
}
