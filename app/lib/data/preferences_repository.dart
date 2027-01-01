import '../domain/work_directory_preferences.dart';
import '../domain/planner_personalization.dart';
import '../domain/work_overtime.dart';
import 'schedule_database.dart';

const _overtimeThresholdPrefix = 'overtime_threshold_minutes:';
const _overtimeEmployerLabelPrefix = 'overtime_threshold_employer:';
const _overtimeMultiplierPrefix = 'overtime_rate_multiplier:';
const _callOutMultiplierPrefix = 'call_out_rate_multiplier:';

String _normalizeEmployer(String employer) =>
    employer.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

String _overtimeThresholdKey(String employer) =>
    '$_overtimeThresholdPrefix${Uri.encodeComponent(_normalizeEmployer(employer))}';
String _overtimeEmployerLabelKey(String employer) =>
    '$_overtimeEmployerLabelPrefix${Uri.encodeComponent(_normalizeEmployer(employer))}';
String _callOutMultiplierKey(String employer) =>
    '$_callOutMultiplierPrefix${Uri.encodeComponent(_normalizeEmployer(employer))}';

enum ScheduleMode { workOnly, schoolOnly, workAndSchool, personalPlanner }

enum ThemePreference { system, light, dark }

enum AccentTheme { studyShiftBlue, teal, violet, amber, red }

enum WeatherLayout { compact, moreDetails }

enum WeatherMetric {
  temperature,
  windDirection,
  humidity,
  uvIndex,
  hourly,
  daily,
  locationAndCondition,
  feelsLike,
  rainChance,
  windSpeed,
  sunriseSunset,
  lastUpdated,
}

enum CalendarColorCategory { work, training, school, deadline, personal }

class AppPreferences {
  const AppPreferences({
    this.scheduleMode,
    this.use24HourTime,
    this.theme,
    this.accentTheme,
    this.workColor,
    this.trainingColor,
    this.schoolColor,
    this.deadlineColor,
    this.personalColor,
    this.weatherEnabled,
    this.weatherLocationJson,
    this.weatherLocationsJson,
    this.weatherSnapshotJson,
    this.weatherLayout,
    this.weatherShowLocationAndCondition,
    this.weatherShowFeelsLike,
    this.weatherShowRainChance,
    this.weatherShowWindSpeed,
    this.weatherShowSunriseSunset,
    this.weatherShowLastUpdated,
    this.weatherShowTemperature,
    this.weatherShowWindDirection,
    this.weatherShowHumidity,
    this.weatherShowUvIndex,
    this.weatherShowHourly,
    this.weatherShowDaily,
    this.secureScreenEnabled,
    this.hideSensitiveNotificationContent,
    this.workPayPeriod,
    this.shiftCheckIns = false,
    this.weatherFollowLocation = false,
    this.studyDayBefore = false,
    this.workDirectoryJson,
    this.personalizationJson,
    this.overtimeThresholdsByEmployer = const {},
    this.overtimeEmployerLabels = const {},
    this.overtimeMultipliersByEmployer = const {},
    this.callOutMultipliersByEmployer = const {},
  });

  final ScheduleMode? scheduleMode;
  final bool? use24HourTime;
  final ThemePreference? theme;
  final AccentTheme? accentTheme;
  final int? workColor;
  final int? trainingColor;
  final int? schoolColor;
  final int? deadlineColor;
  final int? personalColor;
  final bool? weatherEnabled;
  final String? weatherLocationJson;
  final String? weatherLocationsJson;
  final String? weatherSnapshotJson;
  final WeatherLayout? weatherLayout;
  final bool? weatherShowLocationAndCondition;
  final bool? weatherShowFeelsLike;
  final bool? weatherShowRainChance;
  final bool? weatherShowWindSpeed;
  final bool? weatherShowSunriseSunset;
  final bool? weatherShowLastUpdated;
  final bool? weatherShowTemperature;
  final bool? weatherShowWindDirection;
  final bool? weatherShowHumidity;
  final bool? weatherShowUvIndex;
  final bool? weatherShowHourly;
  final bool? weatherShowDaily;
  final bool? secureScreenEnabled;
  final bool? hideSensitiveNotificationContent;
  final String? workPayPeriod;
  final bool shiftCheckIns;
  final bool weatherFollowLocation;
  final bool studyDayBefore;
  final String? workDirectoryJson;
  final String? personalizationJson;
  final Map<String, int> overtimeThresholdsByEmployer;
  final Map<String, String> overtimeEmployerLabels;
  final Map<String, double> overtimeMultipliersByEmployer;
  final Map<String, double> callOutMultipliersByEmployer;

  WorkDirectoryPreferences get workDirectory =>
      WorkDirectoryPreferences.tryDecode(workDirectoryJson);
  PlannerPersonalizationPreferences get personalization =>
      PlannerPersonalizationPreferences.tryDecode(personalizationJson);

  int? overtimeThresholdForEmployer(String? employer) {
    if (employer == null || employer.trim().isEmpty) return null;
    return overtimeThresholdsByEmployer[_normalizeEmployer(employer)];
  }

  double overtimeMultiplierForEmployer(String? employer) {
    if (employer == null || employer.trim().isEmpty) return 1.5;
    return overtimeMultipliersByEmployer[_normalizeEmployer(employer)] ?? 1.5;
  }

  double callOutMultiplierForEmployer(String? employer) {
    if (employer == null || employer.trim().isEmpty) {
      return callOutOvertimeMultiplier;
    }
    return callOutMultipliersByEmployer[_normalizeEmployer(employer)] ??
        callOutOvertimeMultiplier;
  }

  String? overtimeEmployerFor({String? employer, required String title}) {
    final explicitEmployer = employer?.trim() ?? '';
    if (explicitEmployer.isNotEmpty) return explicitEmployer;

    final normalizedTitle = _normalizeEmployer(title);
    final configuredEmployers = overtimeThresholdsByEmployer.keys.toList()
      ..sort((left, right) => right.length.compareTo(left.length));
    for (final configuredEmployer in configuredEmployers) {
      if (normalizedTitle == configuredEmployer ||
          normalizedTitle.startsWith('$configuredEmployer ')) {
        return overtimeEmployerLabel(configuredEmployer);
      }
    }
    return null;
  }

  String overtimeEmployerLabel(String normalizedEmployer) =>
      overtimeEmployerLabels[normalizedEmployer] ?? normalizedEmployer;

  bool get showWeatherLocationAndCondition =>
      weatherShowLocationAndCondition ?? true;
  bool get showWeatherFeelsLike => weatherShowFeelsLike ?? false;
  bool get showWeatherRainChance => weatherShowRainChance ?? true;
  bool get showWeatherWindSpeed => weatherShowWindSpeed ?? false;
  bool get showWeatherSunriseSunset => weatherShowSunriseSunset ?? false;
  bool get showWeatherLastUpdated => weatherShowLastUpdated ?? true;
  bool get showWeatherTemperature => weatherShowTemperature ?? true;
  bool get showWeatherWindDirection => weatherShowWindDirection ?? false;
  bool get showWeatherHumidity => weatherShowHumidity ?? false;
  bool get showWeatherUvIndex => weatherShowUvIndex ?? false;
  bool get showWeatherHourly => weatherShowHourly ?? true;
  bool get showWeatherDaily => weatherShowDaily ?? true;
  WeatherLayout get effectiveWeatherLayout =>
      weatherLayout ?? WeatherLayout.compact;

  static AppPreferences decode(Map<String, String> values) => AppPreferences(
    scheduleMode: _enumValue(ScheduleMode.values, values['schedule_mode']),
    use24HourTime: switch (values['use_24_hour_time']) {
      'true' => true,
      'false' => false,
      _ => null,
    },
    theme: _enumValue(ThemePreference.values, values['theme']),
    accentTheme: _enumValue(AccentTheme.values, values['accent_theme']),
    workColor: _colorValue(values['calendar_color_work']),
    trainingColor: _colorValue(values['calendar_color_training']),
    schoolColor: _colorValue(values['calendar_color_school']),
    deadlineColor: _colorValue(values['calendar_color_deadline']),
    personalColor: _colorValue(values['calendar_color_personal']),
    weatherEnabled: switch (values['weather_enabled']) {
      'true' => true,
      'false' => false,
      _ => null,
    },
    weatherLocationJson: values['weather_location'],
    weatherLocationsJson: values['weather_locations'],
    weatherSnapshotJson: values['weather_snapshot'],
    weatherLayout: _enumValue(WeatherLayout.values, values['weather_layout']),
    weatherShowLocationAndCondition: _boolValue(
      values['weather_metric_location'],
    ),
    weatherShowFeelsLike: _boolValue(values['weather_metric_feels_like']),
    weatherShowRainChance: _boolValue(values['weather_metric_rain_chance']),
    weatherShowWindSpeed: _boolValue(values['weather_metric_wind_speed']),
    weatherShowSunriseSunset: _boolValue(
      values['weather_metric_sunrise_sunset'],
    ),
    weatherShowLastUpdated: _boolValue(values['weather_metric_last_updated']),
    weatherShowTemperature: _boolValue(values['weather_metric_temperature']),
    weatherShowWindDirection: _boolValue(values['weather_metric_wind_direction']),
    weatherShowHumidity: _boolValue(values['weather_metric_humidity']),
    weatherShowUvIndex: _boolValue(values['weather_metric_uv_index']),
    weatherShowHourly: _boolValue(values['weather_metric_hourly']),
    weatherShowDaily: _boolValue(values['weather_metric_daily']),
    secureScreenEnabled: _boolValue(values['secure_screen_enabled']) ?? false,
    workPayPeriod: values['work_pay_period'],
    shiftCheckIns: _boolValue(values['shift_check_ins']) ?? false,
    weatherFollowLocation:
        _boolValue(values['weather_follow_location']) ?? false,
    studyDayBefore: _boolValue(values['study_day_before']) ?? false,
    hideSensitiveNotificationContent:
        _boolValue(values['hide_sensitive_notification_content']) ?? false,
    workDirectoryJson: values['work_directory'],
    personalizationJson: values['planner_personalization'],
    overtimeThresholdsByEmployer: {
      for (final entry in values.entries)
        if (entry.key.startsWith(_overtimeThresholdPrefix) &&
            int.tryParse(entry.value) != null &&
            int.parse(entry.value) > 0 &&
            int.parse(entry.value) <= 24 * 60)
          Uri.decodeComponent(
            entry.key.substring(_overtimeThresholdPrefix.length),
          ): int.parse(
            entry.value,
          ),
    },
    overtimeEmployerLabels: {
      for (final entry in values.entries)
        if (entry.key.startsWith(_overtimeEmployerLabelPrefix) &&
            entry.value.trim().isNotEmpty)
          Uri.decodeComponent(
            entry.key.substring(_overtimeEmployerLabelPrefix.length),
          ): entry.value
              .trim(),
    },
    overtimeMultipliersByEmployer: {
      for (final entry in values.entries)
        if (entry.key.startsWith(_overtimeMultiplierPrefix) &&
            double.tryParse(entry.value) != null &&
            double.parse(entry.value) >= 1 &&
            double.parse(entry.value) <= 3)
          Uri.decodeComponent(
            entry.key.substring(_overtimeMultiplierPrefix.length),
          ): double.parse(
            entry.value,
          ),
    },
    callOutMultipliersByEmployer: {
      for (final entry in values.entries)
        if (entry.key.startsWith(_callOutMultiplierPrefix) &&
            double.tryParse(entry.value) != null &&
            double.parse(entry.value) >= 1 &&
            double.parse(entry.value) <= 3)
          Uri.decodeComponent(
            entry.key.substring(_callOutMultiplierPrefix.length),
          ): double.parse(
            entry.value,
          ),
    },
  );

  static bool? _boolValue(String? value) => switch (value) {
    'true' => true,
    'false' => false,
    _ => null,
  };

  static int? _colorValue(String? value) {
    if (value == null || value.length != 8) return null;
    return int.tryParse(value, radix: 16);
  }

  static T? _enumValue<T extends Enum>(List<T> values, String? name) {
    for (final value in values) {
      if (value.name == name) return value;
    }
    return null;
  }
}

class PreferencesRepository {
  const PreferencesRepository(this.database);
  final ScheduleDatabase database;

  Future<AppPreferences> load() async =>
      AppPreferences.decode(await database.getPreferences());

  Future<void> setScheduleMode(ScheduleMode value) =>
      database.setPreference('schedule_mode', value.name);
  Future<void> setWorkPayPeriod(String value) =>
      database.setPreference('work_pay_period', value);
  Future<void> setShiftCheckIns(bool value) =>
      database.setPreference('shift_check_ins', value.toString());
  Future<void> setWeatherFollowLocation(bool value) =>
      database.setPreference('weather_follow_location', value.toString());
  Future<void> setStudyDayBefore(bool value) =>
      database.setPreference('study_day_before', value.toString());
  Future<void> setWorkDirectory(WorkDirectoryPreferences value) =>
      database.setPreference('work_directory', value.encode());
  Future<void> setPlannerPersonalization(
    PlannerPersonalizationPreferences value,
  ) => database.setPreference('planner_personalization', value.encode());
  Future<void> set24HourTime(bool value) =>
      database.setPreference('use_24_hour_time', value.toString());
  Future<void> setTheme(ThemePreference value) =>
      database.setPreference('theme', value.name);
  Future<void> setAccentTheme(AccentTheme value) =>
      database.setPreference('accent_theme', value.name);

  Future<void> setSecureScreenEnabled(bool value) =>
      database.setPreference('secure_screen_enabled', value.toString());

  Future<void> setHideSensitiveNotificationContent(bool value) => database
      .setPreference('hide_sensitive_notification_content', value.toString());

  Future<void> setCalendarColor(CalendarColorCategory category, int value) =>
      database.setPreference(
        'calendar_color_${category.name}',
        value.toRadixString(16).padLeft(8, '0'),
      );

  Future<void> clearCalendarColor(CalendarColorCategory category) =>
      database.deletePreference('calendar_color_${category.name}');

  Future<void> setWeatherEnabled(bool value) => database.transaction(() async {
    if (!value) await setWeatherFollowLocation(false);
    await database.setPreference('weather_enabled', value.toString());
  });

  Future<void> setWeatherLocation(String json, {bool activate = true}) =>
      database.transaction(() async {
        if (activate) await setWeatherFollowLocation(false);
        await database.setPreference('weather_location', json);
      });

  // Weather should never be left half-enabled or following a different
  // source when a place write fails. Keep the user's choice atomic.
  Future<void> activateWeatherPlace(String json, {String? savedPlaces}) =>
      database.transaction(() async {
        if (savedPlaces != null) await setWeatherLocations(savedPlaces);
        await setWeatherLocation(json);
        await setWeatherEnabled(true);
      });

  Future<void> startFollowingWeather() => database.transaction(() async {
    await setWeatherEnabled(true);
    await setWeatherFollowLocation(true);
  });

  Future<void> removeWeatherPlace({
    required String remainingPlaces,
    required bool removesFixedArea,
    required String? nextArea,
  }) => database.transaction(() async {
    await setWeatherLocations(remainingPlaces);
    if (!removesFixedArea) return;
    if (nextArea == null) {
      await clearWeatherLocation();
      await clearWeatherSnapshot();
    } else {
      await setWeatherLocation(nextArea, activate: false);
    }
  });

  Future<void> setWeatherLocations(String json) =>
      database.setPreference('weather_locations', json);

  Future<void> clearWeatherLocation() =>
      database.deletePreference('weather_location');

  Future<void> clearWeatherLocations() =>
      database.deletePreference('weather_locations');

  Future<void> setWeatherLayout(WeatherLayout value) =>
      database.setPreference('weather_layout', value.name);

  Future<void> setWeatherMetric(WeatherMetric metric, bool value) =>
      database.setPreference(
        'weather_metric_${_weatherMetricKey(metric)}',
        value.toString(),
      );

  static String _weatherMetricKey(WeatherMetric metric) => switch (metric) {
    WeatherMetric.temperature => 'temperature',
    WeatherMetric.windDirection => 'wind_direction',
    WeatherMetric.humidity => 'humidity',
    WeatherMetric.uvIndex => 'uv_index',
    WeatherMetric.hourly => 'hourly',
    WeatherMetric.daily => 'daily',
    WeatherMetric.locationAndCondition => 'location',
    WeatherMetric.feelsLike => 'feels_like',
    WeatherMetric.rainChance => 'rain_chance',
    WeatherMetric.windSpeed => 'wind_speed',
    WeatherMetric.sunriseSunset => 'sunrise_sunset',
    WeatherMetric.lastUpdated => 'last_updated',
  };

  Future<void> setWeatherSnapshot(String json) =>
      database.setPreference('weather_snapshot', json);

  Future<void> setOvertimeThreshold(
    String employer,
    int minutes, {
    double multiplier = 1.5,
    double? callOutMultiplier,
  }) {
    final normalizedEmployer = _normalizeEmployer(employer);
    if (normalizedEmployer.isEmpty ||
        minutes <= 0 ||
        minutes > 24 * 60 ||
        !multiplier.isFinite ||
        multiplier < 1 ||
        multiplier > 3 ||
        (callOutMultiplier != null &&
            (!callOutMultiplier.isFinite ||
                callOutMultiplier < 1 ||
                callOutMultiplier > 3))) {
      throw ArgumentError(
        'Choose an employer, a threshold up to 24 hours, and a multiplier from 1 to 3.',
      );
    }
    return database.transaction(() async {
      await database.setPreference(
        _overtimeThresholdKey(normalizedEmployer),
        minutes.toString(),
      );
      await database.setPreference(
        _overtimeEmployerLabelKey(normalizedEmployer),
        employer.trim(),
      );
      await database.setPreference(
        '$_overtimeMultiplierPrefix${Uri.encodeComponent(normalizedEmployer)}',
        multiplier.toString(),
      );
      if (callOutMultiplier != null) {
        await database.setPreference(
          _callOutMultiplierKey(normalizedEmployer),
          callOutMultiplier.toString(),
        );
      }
    });
  }

  Future<void> clearOvertimeThreshold(String employer) {
    final normalizedEmployer = _normalizeEmployer(employer);
    if (normalizedEmployer.isEmpty) return Future<void>.value();
    return database.transaction(() async {
      await database.deletePreference(
        _overtimeThresholdKey(normalizedEmployer),
      );
      await database.deletePreference(
        _overtimeEmployerLabelKey(normalizedEmployer),
      );
      await database.deletePreference(
        '$_overtimeMultiplierPrefix${Uri.encodeComponent(normalizedEmployer)}',
      );
      await database.deletePreference(
        _callOutMultiplierKey(normalizedEmployer),
      );
    });
  }

  Future<void> clearWeatherSnapshot() =>
      database.deletePreference('weather_snapshot');

  Future<void> clear(String key) => database.deletePreference(key);
}
