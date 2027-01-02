import 'dart:async';
import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/application/dependencies.dart';
import 'package:shift_study/data/open_meteo_weather_service.dart';
import 'package:shift_study/data/preferences_repository.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/data/weather_repository.dart';
import 'package:shift_study/presentation/app_theme.dart';
import 'package:shift_study/presentation/design/studyshift_spacing.dart';
import 'package:shift_study/presentation/screens/weather_settings_page.dart';

class _WeatherService extends OpenMeteoWeatherService {
  var searches = 0;
  var forecasts = 0;
  var failForecast = false;

  @override
  Future<List<WeatherPlace>> searchPlaces(String query) async {
    searches++;
    return const [
      WeatherPlace(
        name: 'Bridgetown',
        label: 'Bridgetown, Saint Michael, Barbados',
        latitude: 13.10732,
        longitude: -59.62021,
      ),
    ];
  }

  @override
  Future<WeatherSnapshot> currentWeather(WeatherPlace place, {ForecastRequest? request}) async {
    forecasts++;
    if (failForecast) throw StateError('Forecast unavailable');
    return WeatherSnapshot(
      observedAt: DateTime(2026, 11, 14, 12),
      temperatureC: 29.8,
      apparentTemperatureC: 30.7,
      windSpeedKmh: 17,
      precipitationProbability: 10,
      weatherCode: 2,
      isDay: true,
      sunrise: DateTime(2026, 11, 14, 5, 56),
      sunset: DateTime(2026, 11, 14, 17, 28),
    );
  }
}

class _DelayedFirstForecast extends _WeatherService {
  final release = Completer<void>();

  @override
  Future<WeatherSnapshot> currentWeather(WeatherPlace place, {ForecastRequest? request}) async {
    final first = forecasts == 0;
    final forecast = await super.currentWeather(place);
    if (!first) return forecast;
    await release.future;
    return WeatherSnapshot.fromJson({...forecast.toJson(), 'temperatureC': 10});
  }
}

class _DelayedPlaceSearch extends _WeatherService {
  final response = Completer<List<WeatherPlace>>();

  @override
  Future<List<WeatherPlace>> searchPlaces(String query) => response.future;
}

class _InterruptedWeatherPreferences extends PreferencesRepository {
  _InterruptedWeatherPreferences(super.database);

  final release = Completer<void>();
  int writes = 0;

  @override
  Future<void> setWeatherEnabled(bool value) async {
    writes++;
    await release.future;
    if (value) throw StateError('Synthetic interrupted write');
    await super.setWeatherEnabled(value);
  }
}

class _FollowVisits extends WeatherRepository {
  _FollowVisits(PreferencesRepository preferences)
    : super(preferences: preferences, service: _WeatherService());

  final visits = <bool Function()>[];

  @override
  Future<WeatherReading?> load(
    AppPreferences appPreferences, {
    bool Function()? isForeground,
    bool Function()? isCurrent,
    void Function()? onLocated,
    ForecastRequest? request,
  }) async {
    visits.add(isForeground!);
    return null;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged(
      AppLifecycleState.resumed,
    );
  });

  testWidgets('fixed weather waits for foreground before fetching once', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final prefs = PreferencesRepository(database);
    await prefs.setWeatherEnabled(true);
    await prefs.setWeatherLocation(jsonEncode(encodeWeatherPlace(
      const WeatherPlace(name: 'Lake', label: 'Lake', latitude: 46, longitude: 12),
    )));
    final service = _WeatherService();
    final container = ProviderContainer(overrides: [
      scheduleDatabaseProvider.overrideWithValue(database),
      openMeteoWeatherServiceProvider.overrideWithValue(service),
    ]);
    addTearDown(container.dispose);
    final transition = tester.binding.handleAppLifecycleStateChanged;
    transition(AppLifecycleState.inactive);
    transition(AppLifecycleState.hidden);
    transition(AppLifecycleState.paused);
    container.listen(weatherReadingProvider, (_, _) {});
    await tester.pump();
    expect(await container.read(weatherReadingProvider.future), isNull);
    expect(service.forecasts, 0);
    transition(AppLifecycleState.hidden);
    transition(AppLifecycleState.inactive);
    transition(AppLifecycleState.resumed);
    await tester.pump(Duration.zero);
    final reading = await container.read(weatherReadingProvider.future);
    expect(reading?.place.name, 'Lake');
    expect(service.forecasts, 1);
    service.failForecast = true;
    final cached = await container.refresh(weatherReadingProvider.future);
    expect(cached?.isCached, isTrue);
    service.failForecast = false;
    await tester.pump(const Duration(hours: 6));
    await tester.pump(Duration.zero);
    expect((await container.read(weatherReadingProvider.future))?.isCached, isFalse);
    expect(service.forecasts, 3);
  });

  testWidgets('forecast deadline retires a late result before cache write', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final prefs = PreferencesRepository(database);
    await prefs.setWeatherEnabled(true);
    await prefs.setWeatherLocation(jsonEncode(encodeWeatherPlace(
      const WeatherPlace(name: 'Lake', label: 'Lake', latitude: 46, longitude: 12),
    )));
    final service = _DelayedFirstForecast();
    final container = ProviderContainer(overrides: [
      scheduleDatabaseProvider.overrideWithValue(database),
      openMeteoWeatherServiceProvider.overrideWithValue(service),
    ]);
    addTearDown(container.dispose);
    container.listen(weatherReadingProvider, (_, _) {});
    await tester.pump();
    expect(service.forecasts, 1);
    await tester.pump(const Duration(seconds: 30));
    expect(container.read(weatherReadingProvider).error, isA<WeatherUnavailableException>());
    service.release.complete();
    await tester.pump();
    expect((await prefs.load()).weatherSnapshotJson, isNull);
    final retry = await container.refresh(weatherReadingProvider.future);
    await tester.pump(Duration.zero);
    expect(retry?.snapshot.temperatureC, 29.8);
  });

  testWidgets('late fixed-area refresh cannot replace newer offline weather', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final prefs = PreferencesRepository(database);
    await prefs.setWeatherEnabled(true);
    await prefs.setWeatherLocation(
      jsonEncode(
        encodeWeatherPlace(
          const WeatherPlace(
            name: 'Lake',
            label: 'Lake',
            latitude: 46,
            longitude: 12,
          ),
        ),
      ),
    );
    final service = _DelayedFirstForecast();
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWithValue(database),
        openMeteoWeatherServiceProvider.overrideWithValue(service),
      ],
    );
    addTearDown(container.dispose);
    final visit = container.listen(weatherReadingProvider, (_, _) {});
    await tester.pump(Duration.zero);
    expect(service.forecasts, 1);
    final fresh = await container.refresh(weatherReadingProvider.future);
    expect(fresh!.snapshot.temperatureC, 29.8);
    service.release.complete();
    await tester.pump(Duration.zero);
    service.failForecast = true;
    final offline = await container.refresh(weatherReadingProvider.future);
    await tester.pump(Duration.zero);
    expect(offline!.isCached, isTrue);
    expect(offline.snapshot.temperatureC, 29.8);
    visit.close();
    await tester.pump(Duration.zero);
    await tester.pump(const Duration(hours: 6));
    expect(service.forecasts, 3, reason: 'Leaving cancels the expiry timer.');
  });

  testWidgets('Follow callbacks retire across resume and disposal', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final repository = _FollowVisits(PreferencesRepository(database));
    final container = ProviderContainer(
      overrides: [
        appPreferencesProvider.overrideWith(
          (_) async => const AppPreferences(
            weatherEnabled: true,
            weatherFollowLocation: true,
          ),
        ),
        weatherRepositoryProvider.overrideWithValue(repository),
      ],
    );
    container.listen(weatherReadingProvider, (_, _) {});
    await tester.pump();
    final previous = repository.visits.single;
    expect(previous(), isTrue);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    expect(previous(), isFalse);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    // Check the original callback before the next provider build.
    expect(previous(), isFalse);
    // Standalone ProviderContainer schedules its reload with a zero timer.
    await tester.pump(Duration.zero);
    expect(repository.visits, hasLength(2));
    expect(repository.visits.last(), isTrue);
    container.dispose();
    expect(repository.visits.last(), isFalse);
  });

  testWidgets('display changes leave the current location fix running', (
    tester,
  ) async {
    const channel = MethodChannel('app.shiftstudy/location');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final fix = Completer<Map<String, Object?>>();
    var fixes = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      fixes++;
      if (!fix.isCompleted) return fix.future;
      return {'latitude': 46, 'longitude': 12, 'areaName': 'Lake'};
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final prefs = PreferencesRepository(database);
    await prefs.setWeatherEnabled(true);
    await prefs.setWeatherFollowLocation(true);
    final service = _WeatherService();
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWithValue(database),
        openMeteoWeatherServiceProvider.overrideWithValue(service),
      ],
    );
    addTearDown(database.close);
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: WeatherSettingsPage()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(fixes, 1);
    await prefs.setWeatherMetric(WeatherMetric.windSpeed, true);
    container.invalidate(appPreferencesProvider);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    fix.complete({'latitude': 46, 'longitude': 12, 'areaName': 'Lake'});
    await tester.pumpAndSettle();
    expect(fixes, 1);
    expect(service.forecasts, 1);
    await tester.tap(find.byTooltip('Refresh forecast'));
    await tester.pumpAndSettle();
    expect(fixes, 2);
    expect(service.forecasts, 2);
  });

  testWidgets(
    'interrupted fixed weather activation preserves the previous area',
    (tester) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      final prefs = _InterruptedWeatherPreferences(database)
        ..release.complete();
      const first =
          '{"name":"West","label":"West","latitude":40,"longitude":10}';
      const second =
          '{"name":"East","label":"East","latitude":40,"longitude":11}';
      await prefs.setWeatherLocation(first);
      await prefs.setWeatherLocations('[$first,$second]');
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            scheduleDatabaseProvider.overrideWithValue(database),
            preferencesRepositoryProvider.overrideWithValue(prefs),
            openMeteoWeatherServiceProvider.overrideWithValue(
              _WeatherService(),
            ),
          ],
          child: const MaterialApp(home: WeatherSettingsPage()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('East'), 220);
      await tester.pumpAndSettle();
      await tester.tap(find.text('East'));
      await tester.pumpAndSettle();
      expect(prefs.writes, 1);
      expect((await prefs.load()).weatherLocationJson, first);
      expect((await prefs.load()).weatherEnabled, isNot(true));
    },
  );

  testWidgets('weather switch finishes once after leaving the screen', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    await PreferencesRepository(database).setWeatherEnabled(true);
    final prefs = _InterruptedWeatherPreferences(database);
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWithValue(database),
        preferencesRepositoryProvider.overrideWithValue(prefs),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: WeatherSettingsPage()),
      ),
    );
    await tester.pumpAndSettle();
    final toggle = find.text('Show weather on Today');
    await tester.tap(toggle);
    await tester.pump();
    expect(
      find.descendant(
        of: find.widgetWithText(ListTile, 'Use my location'),
        matching: find.byType(CircularProgressIndicator),
      ),
      findsNothing,
    );
    await tester.tap(toggle);
    await tester.pumpWidget(const SizedBox.shrink());
    prefs.release.complete();
    await tester.pumpAndSettle();
    expect(prefs.writes, 1);
    expect(tester.takeException(), isNull);
    expect(
      (await container.read(appPreferencesProvider.future)).weatherEnabled,
      isFalse,
    );
  });

  testWidgets('same area retry recovers a failed fixed forecast', (
    tester,
  ) async {
    const channel = MethodChannel('app.shiftstudy/location');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => {'latitude': 46, 'longitude': 12, 'areaName': 'Lake'},
    );
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final service = _WeatherService()..failForecast = true;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          scheduleDatabaseProvider.overrideWithValue(database),
          openMeteoWeatherServiceProvider.overrideWithValue(service),
        ],
        child: const MaterialApp(home: WeatherSettingsPage()),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> selectLocation() async {
      final use = find.text('Use my location');
      await tester.ensureVisible(use);
      await tester.tap(use);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Use location'));
      await tester.pumpAndSettle();
    }

    await selectLocation();
    expect(service.forecasts, 1);
    service.failForecast = false;
    await selectLocation();
    expect(service.forecasts, 2);
    expect(find.textContaining('Updated ·'), findsOneWidget);
  });

  testWidgets('location recovery ignores a late search after a saved choice', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final preferences = PreferencesRepository(database);
    await preferences.setWeatherLocations(
      '[{"name":"Lake","label":"Lake","latitude":46,"longitude":12}]',
    );
    final service = _DelayedPlaceSearch();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          scheduleDatabaseProvider.overrideWithValue(database),
          openMeteoWeatherServiceProvider.overrideWithValue(service),
        ],
        child: const MaterialApp(home: WeatherSettingsPage()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Search for a place'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Harbour');
    await tester.tap(find.text('Search'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final saved = find.text('Lake');
    await tester.ensureVisible(saved);
    await tester.pump();
    await tester.tap(saved);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    service.response.completeError(StateError('Search offline'));
    await tester.pumpAndSettle();
    expect(service.forecasts, 1);
    expect((await preferences.load()).weatherLocationJson, contains('Lake'));
    expect(find.textContaining('Places could not be searched'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('location recovery handles a missing Android location bridge', (
    tester,
  ) async {
    const channel = MethodChannel('app.shiftstudy/location');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => throw MissingPluginException(),
    );
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final service = _WeatherService();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          scheduleDatabaseProvider.overrideWithValue(database),
          openMeteoWeatherServiceProvider.overrideWithValue(service),
        ],
        child: const MaterialApp(home: WeatherSettingsPage()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use my location'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use location'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.textContaining('Choose a place manually'), findsOneWidget);
    expect(find.text('Search for a place'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Retry'), 140,
        scrollable: find.byType(Scrollable).first);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('Use location'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(service.forecasts, 0);
    expect(
      (await PreferencesRepository(database).load()).weatherLocationJson,
      isNull,
    );
  });

  testWidgets('location recovery clears only a removed place cache offline', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(460, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final preferences = PreferencesRepository(database);
    const lake = '{"name":"Lake","label":"Lake","latitude":40,"longitude":11}';
    const bay = '{"name":"Bay","label":"Bay","latitude":41,"longitude":11}';
    const hill = '{"name":"Hill","label":"Hill","latitude":42,"longitude":11}';
    await preferences.activateWeatherPlace(
      lake,
      savedPlaces: '[$lake,$bay,$hill]',
    );
    final service = _WeatherService();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          scheduleDatabaseProvider.overrideWithValue(database),
          openMeteoWeatherServiceProvider.overrideWithValue(service),
        ],
        child: const MaterialApp(home: WeatherSettingsPage()),
      ),
    );
    await tester.pumpAndSettle();
    final cached = (await preferences.load()).weatherSnapshotJson;
    expect(cached, contains('Lake'));
    service.failForecast = true;
    Future<void> choose(Finder finder) async {
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    await choose(find.byTooltip('Remove Hill'));
    expect((await preferences.load()).weatherSnapshotJson, cached);
    await choose(find.text('Bay'));
    expect((await preferences.load()).weatherSnapshotJson, cached);
    await choose(find.byTooltip('Remove Lake'));
    final saved = await preferences.load();
    expect(saved.weatherLocationJson, contains('Bay'));
    expect(saved.weatherLocationsJson, isNot(contains('Lake')));
    expect(saved.weatherSnapshotJson, isNull);
    expect(service.forecasts, 2);
  });

  testWidgets('weather starts offline until a place is searched and selected', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final service = _WeatherService();
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        openMeteoWeatherServiceProvider.overrideWith((ref) => service),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: WeatherSettingsPage(clock: () => DateTime.utc(2026, 11, 14, 12)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.ancestor(
        of: find.text('Show weather on Today'),
        matching: find.byType(Card),
      ),
      findsOneWidget,
    );
    expect(find.text('Set the area for today’s forecast'), findsOneWidget);
    expect(find.text('Forecast area'), findsOneWidget);
    expect(find.text('Search for a place'), findsOneWidget);
    expect(find.text('Choose a place'), findsNothing);
    expect(
      find.textContaining('Approximate coordinates are sent'),
      findsNothing,
    );
    expect(service.searches, 0);
    expect(service.forecasts, 0);
    expect(
      (await PreferencesRepository(database).load()).weatherEnabled,
      isNot(true),
    );

    await tester.tap(find.text('Search for a place'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Bridgetown');
    await tester.tap(find.text('Search'));
    await tester.pumpAndSettle();

    expect(service.searches, 1);
    expect(service.forecasts, 0);
    expect(find.text('Bridgetown, Saint Michael, Barbados'), findsOneWidget);

    await tester.tap(find.text('Bridgetown, Saint Michael, Barbados'));
    await tester.pumpAndSettle();

    final saved = await PreferencesRepository(database).load();
    expect(saved.weatherEnabled, isTrue);
    expect(saved.weatherLocationJson, contains('13.10732'));
    expect(service.forecasts, 1);
    expect(find.textContaining('Updated ·'), findsOneWidget);
    await tester.drag(find.byType(ListView), const Offset(0, 2000));
    await tester.pumpAndSettle();
    expect(find.text('Today preview'), findsOneWidget);
    expect(find.text('Bridgetown · Partly cloudy'), findsOneWidget);
    expect(find.byKey(const ValueKey('today-weather-sun')), findsOneWidget);
    expect(find.byKey(const ValueKey('today-weather-cloud')), findsOneWidget);
  });

  testWidgets('weather detail controls save and apply to Today preferences', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(home: const WeatherSettingsPage()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('Layout'),
      240,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('More details'));
    await tester.pumpAndSettle();
    await Scrollable.ensureVisible(
      tester.element(find.widgetWithText(SwitchListTile, 'Wind speed')),
      alignment: 0.5,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(SwitchListTile, 'Wind speed'));
    await tester.pumpAndSettle();

    final saved = await PreferencesRepository(database).load();
    expect(saved.effectiveWeatherLayout, WeatherLayout.moreDetails);
    expect(saved.showWeatherWindSpeed, isTrue);
  });

  testWidgets('weather settings shows the configured current area by name', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    await PreferencesRepository(database).setWeatherLocation(
      jsonEncode({
        'name': 'Sample Bay',
        'label': 'Sample Bay, Sample Region',
        'latitude': 1.1,
        'longitude': 2.2,
      }),
    );
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(home: const WeatherSettingsPage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Forecast area'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('weather-current-area')),
        matching: find.text('Sample Bay, Sample Region'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('weather settings shows a concise fallback for an unnamed area', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    await PreferencesRepository(database).setWeatherLocation(
      jsonEncode({
        'name': 'Current area',
        'label': 'Approximate device location',
        'latitude': 13.1,
        'longitude': -59.6,
      }),
    );
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(home: const WeatherSettingsPage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Approximate location'), findsOneWidget);
    expect(find.text('Place name unavailable'), findsNothing);
  });

  testWidgets('Weather preview and layout keep words intact at 320dp and 2x', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final inter = FontLoader('Inter')
        ..addFont(rootBundle.load('assets/fonts/Inter.ttf'));
      await inter.load();
    });
    await tester.binding.setSurfaceSize(const Size(320, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final now = DateTime.utc(2034, 1, 1, 22);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appPreferencesProvider.overrideWith(
            (_) async => const AppPreferences(
              weatherEnabled: true,
              weatherFollowLocation: true,
            ),
          ),
          weatherReadingProvider.overrideWith(
            (_) async => WeatherReading(
              place: const WeatherPlace(
                name: 'North',
                label: 'North',
                latitude: 10,
                longitude: 20,
              ),
              snapshot: WeatherSnapshot(
                observedAt: now,
                temperatureC: -12,
                apparentTemperatureC: -13,
                windSpeedKmh: 4,
                precipitationProbability: 0,
                weatherCode: 0,
                isDay: false,
                sunrise: null,
                sunset: null,
              ),
              fetchedAt: now,
              isCached: false,
            ),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: WeatherSettingsPage(clock: () => now),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final split = <String>[];
    for (final label in ['Goodnight', '-12°', 'Compact', 'More details']) {
      await tester.scrollUntilVisible(
        find.text(label),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      final text = tester.renderObject<RenderParagraph>(find.text(label));
      expect(text.didExceedMaxLines, isFalse, reason: label);
      for (final word in RegExp(r'\S+').allMatches(label)) {
        final boxes = text.getBoxesForSelection(
          TextSelection(baseOffset: word.start, extentOffset: word.end),
        );
        if (boxes.map((box) => box.top).toSet().length != 1) {
          split.add(word.group(0)!);
        }
      }
    }
    expect(split, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('weather disclaimer clears the Android navigation bar', (
    tester,
  ) async {
    const size = Size(360, 720);
    const navigationBar = FakeViewPadding(bottom: 48);
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = size
      ..viewPadding = navigationBar
      ..padding = navigationBar;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appPreferencesProvider.overrideWith(
            (ref) async => AppPreferences.decode({}),
          ),
        ],
        child: const MaterialApp(home: WeatherSettingsPage()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.textContaining('Forecasts are informational'),
      320,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    final disclaimer = find.textContaining('Forecasts are informational');
    final bottom = tester.getBottomLeft(disclaimer).dy;
    expect(
      bottom,
      closeTo(
        size.height - navigationBar.bottom - StudyShiftSpacing.pageMargin,
        0.1,
      ),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('saved weather places stay evenly spaced on a narrow screen', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    await PreferencesRepository(database).setWeatherLocations(
      '[{"name":"Bristol","label":"Bristol, South West, United Kingdom",'
      '"latitude":51.4545,"longitude":-2.5879},'
      '{"name":"Cardiff","label":"Cardiff, Wales, United Kingdom",'
      '"latitude":51.4816,"longitude":-3.1791}]',
    );
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(home: const WeatherSettingsPage()),
      ),
    );
    await tester.pumpAndSettle();

    for (final key in const [
      ValueKey('weather-saved-place-51.4545,-2.5879'),
      ValueKey('weather-saved-place-51.4816,-3.1791'),
    ]) {
      await tester.scrollUntilVisible(
        find.byKey(key),
        240,
        scrollable: find.byType(Scrollable).first,
      );
      final card = tester.widget<Card>(find.byKey(key));
      expect(card.margin, EdgeInsets.zero);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('follow asks once and refreshes without prompting on resume', (
    tester,
  ) async {
    const channel = MethodChannel('app.shiftstudy/location');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <String>[];
    final nextFix = Completer<Map<String, Object?>>();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == 'requestFollowPermission') return null;
      if (calls.length > 2) return nextFix.future;
      return {'latitude': 12.5, 'longitude': -58.5, 'areaName': 'North'};
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final service = _WeatherService();
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        openMeteoWeatherServiceProvider.overrideWith((ref) => service),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(home: const WeatherSettingsPage()),
      ),
    );
    await tester.pumpAndSettle();

    final toggle = find.text('Follow my location');
    await tester.ensureVisible(toggle);
    await tester.pumpAndSettle();
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(calls, isEmpty);
    await tester.tap(find.text('Follow location'));
    await tester.pumpAndSettle();
    expect(calls, ['requestFollowPermission', 'getForegroundLocation']);
    expect(service.forecasts, 1);
    expect(
      (await PreferencesRepository(database).load()).weatherLocationJson,
      isNull,
    );
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pumpAndSettle();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    final pending = container.read(weatherReadingProvider);
    expect(pending.isLoading, isTrue);
    expect(pending.asData, isNull);
    expect(
      pending.when(
        skipLoadingOnRefresh: !pending.hasError,
        loading: () => 'checking',
        data: (reading) => reading?.place.name,
        error: (_, _) => 'error',
      ),
      'checking',
      reason: 'Today must not present the last area during a new fix.',
    );
    nextFix.completeError(PlatformException(code: 'location_permission_denied'));
    await tester.pumpAndSettle();
    expect(calls, [
      'requestFollowPermission',
      'getForegroundLocation',
      'getForegroundLocation',
    ]);
    expect(service.forecasts, 1);
    expect(find.text('Current area unavailable'), findsOneWidget);
  });

  testWidgets(
    'permission denial offers an explicit route to Android settings',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      const channel = MethodChannel('app.shiftstudy/location');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <String>[];
      var canOpen = false;
      var granted = false;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        if (call.method == 'openAppSettings') return canOpen;
        if (call.method == 'hasApproximateLocationPermission') return granted;
        throw PlatformException(code: 'location_permission_denied');
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      final container = ProviderContainer(
        overrides: [
          scheduleDatabaseProvider.overrideWith((ref) {
            ref.onDispose(database.close);
            return database;
          }),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: WeatherSettingsPage()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Follow my location'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Follow location'));
      await tester.pumpAndSettle();
      expect(calls, ['requestFollowPermission']);
      final settings = find.text('Open app settings');
      await tester.scrollUntilVisible(settings, 140, maxScrolls: 6);
      expect(settings, findsOneWidget);
      await tester.pumpAndSettle();
      await tester.tap(settings);
      await tester.pumpAndSettle();
      expect(calls, ['requestFollowPermission', 'openAppSettings']);
      expect(find.textContaining('Permissions'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      canOpen = true;
      for (final allow in [false, true]) {
        await tester.ensureVisible(settings);
        await tester.tap(settings);
        await tester.pumpAndSettle();
        final transition = tester.binding.handleAppLifecycleStateChanged;
        transition(AppLifecycleState.inactive);
        transition(AppLifecycleState.hidden);
        transition(AppLifecycleState.paused);
        granted = allow;
        transition(AppLifecycleState.hidden);
        transition(AppLifecycleState.inactive);
        transition(AppLifecycleState.resumed);
        await tester.pumpAndSettle();
        expect(settings, allow ? findsNothing : findsOneWidget);
      }
      expect(calls, [
        'requestFollowPermission',
        'openAppSettings',
        'openAppSettings',
        'hasApproximateLocationPermission',
        'openAppSettings',
        'hasApproximateLocationPermission',
      ]);
      expect(
        (await PreferencesRepository(database).load()).weatherFollowLocation,
        isFalse,
      );
    },
  );

  testWidgets('retry clears the previous location error while following', (
    tester,
  ) async {
    const channel = MethodChannel('app.shiftstudy/location');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final retry = Completer<Map<String, Object?>>();
    var requests = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'getForegroundLocation');
      if (++requests == 1) {
        throw PlatformException(code: 'location_permission_denied');
      }
      if (requests == 2) return retry.future;
      return {'latitude': 12.5, 'longitude': -58.5, 'areaName': 'North'};
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final preferences = PreferencesRepository(database);
    const saved =
        '[{"name":"West","label":"West","latitude":13,"longitude":-59}]';
    await preferences.setWeatherLocations(saved);
    await preferences.setWeatherEnabled(true);
    await preferences.setWeatherFollowLocation(true);
    final service = _WeatherService();
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        openMeteoWeatherServiceProvider.overrideWith((ref) => service),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: WeatherSettingsPage()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Current area unavailable'), findsOneWidget);
    expect(find.textContaining('Try refreshing later'), findsNothing);
    expect(find.textContaining('Android settings'), findsOneWidget);

    final refresh = find.byTooltip('Refresh forecast');
    await tester.tap(refresh);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(requests, 2);
    expect(find.text('Current area unavailable'), findsNothing);
    expect(find.textContaining('Weather is unavailable'), findsNothing);
    expect(find.textContaining('Check location access'), findsNothing);
    expect(find.textContaining('Android settings'), findsNothing);
    expect(find.text('Checking your area…'), findsOneWidget);
    expect(find.text('Loading your local forecast…'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(service.forecasts, 0);

    retry.completeError(PlatformException(code: 'location_timeout'));
    await tester.pumpAndSettle();
    expect(find.text('Current area unavailable'), findsOneWidget);
    expect(find.textContaining('Location is on'), findsOneWidget);
    service.failForecast = true;
    await tester.tap(refresh);
    await tester.pumpAndSettle();
    expect(requests, 3);
    expect(service.forecasts, 1);
    expect(find.text('Forecast unavailable'), findsOneWidget);
    expect(find.text('Current area unavailable'), findsNothing);
    expect(find.textContaining('Location is on'), findsNothing);
    service.failForecast = false;
    await tester.tap(refresh);
    await tester.pumpAndSettle();
    expect(requests, 4);
    expect(service.forecasts, 2);
    expect(find.text('North'), findsWidgets);
    expect(find.text('Current area unavailable'), findsNothing);
    final current = await preferences.load();
    expect(current.weatherFollowLocation, isTrue);
    expect(current.weatherLocationsJson, saved);
    expect(current.weatherLocationJson, isNull);
  });

  testWidgets('location is requested only after consent and then saved', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    const locationChannel = MethodChannel('app.shiftstudy/location');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var locationRequests = 0;
    final lateFix = Completer<Map<String, Object?>>();
    messenger.setMockMethodCallHandler(locationChannel, (call) async {
      locationRequests++;
      expect(call.method, 'getApproximateLocation');
      if (locationRequests == 3) return lateFix.future;
      if (locationRequests == 1) {
        // The permission dialog may temporarily cover the app.
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      }
      if (locationRequests == 2) {
        return {'latitude': 13.25, 'longitude': -59.5, 'areaName': 'North'};
      }
      return {'latitude': 13.1, 'longitude': -59.6};
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(locationChannel, null),
    );

    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final service = _WeatherService();
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        openMeteoWeatherServiceProvider.overrideWith((ref) => service),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(home: const WeatherSettingsPage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(locationRequests, 0);
    await tester.tap(find.text('Use my location'));
    await tester.pumpAndSettle();
    expect(locationRequests, 0);
    expect(
      find.text(
        'One-time approximate location for this forecast. Coordinates go to '
        'Open-Meteo; Android may use a geocoding service to name the area. '
        'No background tracking.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Use location'));
    await tester.pumpAndSettle();

    final saved = await PreferencesRepository(database).load();
    expect(locationRequests, 1);
    expect(saved.weatherLocationJson, contains('Approximate location'));
    expect(saved.weatherEnabled, isTrue);
    final refresh = find.byTooltip('Refresh forecast');
    await tester.ensureVisible(refresh);
    await tester.tap(refresh);
    await tester.pumpAndSettle();
    expect(locationRequests, 1);
    final use = find.text('Use my location');
    await tester.ensureVisible(use);
    await tester.tap(use);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use location'));
    await tester.pumpAndSettle();
    expect(locationRequests, 2);
    final moved = await PreferencesRepository(database).load();
    expect(moved.weatherLocationJson, contains('North'));
    expect(moved.weatherSnapshotJson, contains('North'));

    await tester.ensureVisible(use);
    await tester.tap(use);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use location'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(locationRequests, 3);
    final before = service.forecasts;
    final transition = tester.binding.handleAppLifecycleStateChanged;
    transition(AppLifecycleState.inactive);
    transition(AppLifecycleState.hidden);
    transition(AppLifecycleState.paused);
    lateFix.complete({'latitude': 12.0, 'longitude': 1.0, 'areaName': 'Late'});
    await tester.pump(const Duration(milliseconds: 50));
    transition(AppLifecycleState.hidden);
    transition(AppLifecycleState.inactive);
    transition(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    final after = await PreferencesRepository(database).load();
    expect(after.weatherLocationJson, moved.weatherLocationJson);
    expect(after.weatherLocationsJson, moved.weatherLocationsJson);
    expect(after.weatherSnapshotJson, moved.weatherSnapshotJson);
    expect(service.forecasts, before);
    expect(find.textContaining('Location check interrupted'), findsOneWidget);
  });

  testWidgets('follow timeout offers a fixed place without changing permission', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const channel = MethodChannel('app.shiftstudy/location');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'getForegroundLocation');
      throw PlatformException(code: 'location_timeout');
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final db = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final preferences = PreferencesRepository(db);
    await preferences.setWeatherLocations(
      '[{"name":"West","label":"West","latitude":40,"longitude":10}]',
    );
    await preferences.setWeatherEnabled(true);
    await preferences.setWeatherFollowLocation(true);
    final service = _WeatherService();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          scheduleDatabaseProvider.overrideWith((ref) {
            ref.onDispose(db.close);
            return db;
          }),
          openMeteoWeatherServiceProvider.overrideWith((ref) => service),
        ],
        child: const MaterialApp(home: WeatherSettingsPage()),
      ),
    );
    await tester.pumpAndSettle();
    final timeout = find.textContaining('Location check timed out');
    expect(timeout, findsOneWidget);
    expect(find.textContaining('Android settings'), findsNothing);
    expect((await preferences.load()).weatherFollowLocation, isTrue);
    expect(service.forecasts, 0);
    await tester.scrollUntilVisible(find.text('West'), 180);
    await tester.tap(find.text('West'));
    await tester.pumpAndSettle();
    expect(timeout, findsNothing);
    expect(service.forecasts, 1);
    expect((await preferences.load()).weatherFollowLocation, isFalse);
  });

  testWidgets('one-time fix failure clears on a follow retry', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 1100));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const channel = MethodChannel('app.shiftstudy/location');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final retry = Completer<Map<String, Object?>>();
    var follows = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getApproximateLocation') {
        throw PlatformException(code: 'location_timeout');
      }
      expect(call.method, 'getForegroundLocation');
      if (++follows == 1) {
        throw PlatformException(code: 'location_unavailable');
      }
      return retry.future;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final db = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final preferences = PreferencesRepository(db);
    await preferences.setWeatherEnabled(true);
    await preferences.setWeatherFollowLocation(true);
    final service = _WeatherService();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          scheduleDatabaseProvider.overrideWith((ref) {
            ref.onDispose(db.close);
            return db;
          }),
          openMeteoWeatherServiceProvider.overrideWith((ref) => service),
        ],
        child: const MaterialApp(home: WeatherSettingsPage()),
      ),
    );
    await tester.pumpAndSettle();
    final once = find.widgetWithText(ListTile, 'Use my location');
    await tester.tap(once);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use location'));
    await tester.pumpAndSettle();
    final oldError = find.textContaining('could not get a location fix');
    expect(oldError, findsOneWidget);

    await tester.tap(find.byTooltip('Refresh forecast'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Checking your area…'), findsOneWidget);
    expect(oldError, findsNothing);
    expect(tester.widget<ListTile>(once).onTap, isNull);
    expect(
      tester
          .widget<ListTile>(find.widgetWithText(ListTile, 'Search for a place'))
          .onTap,
      isNotNull,
    );

    retry.complete({'latitude': 12.5, 'longitude': -58.5, 'areaName': 'North'});
    await tester.pumpAndSettle();
    expect(oldError, findsNothing);
    expect(find.text('North'), findsWidgets);
    expect(tester.widget<ListTile>(once).onTap, isNotNull);
    expect(follows, 2);
    expect(service.forecasts, 1);
    final saved = await preferences.load();
    expect(saved.weatherFollowLocation, isTrue);
    expect(saved.weatherLocationJson, isNull);
  });

  testWidgets('an unavailable location explains the manual fallback', (
    tester,
  ) async {
    const locationChannel = MethodChannel('app.shiftstudy/location');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(locationChannel, (call) async {
      throw PlatformException(code: 'location_unavailable');
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(locationChannel, null),
    );

    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(home: const WeatherSettingsPage()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use my location'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use location'));
    await tester.pumpAndSettle();

    expect(
      find.text(
        'The device could not get a location fix. Check Location is on, '
        'or choose a place manually.',
      ),
      findsOneWidget,
    );
    expect(find.text('Search for a place'), findsOneWidget);
  });
}
