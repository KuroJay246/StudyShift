import 'dart:async';
import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/application/dependencies.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/data/preferences_repository.dart';
import 'package:shift_study/data/open_meteo_weather_service.dart';
import 'package:shift_study/data/weather_repository.dart';
import 'package:shift_study/data/schedule_repository.dart';
import 'package:shift_study/data/work_session_repository.dart';
import 'package:shift_study/data/work_overtime_repository.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/platform/device_time_zone.dart';
import 'package:shift_study/presentation/app_theme.dart';
import 'package:shift_study/presentation/design/studyshift_spacing.dart';
import 'package:shift_study/presentation/screens/schedule_pages.dart';
import 'package:shift_study/presentation/widgets/schedule_event_tile.dart';
import 'package:shift_study/presentation/widgets/today_hero.dart';

class _TestTimeZone implements DeviceTimeZone {
  @override
  Future<String> getLocalIanaId() async => 'America/Barbados';
}

WeatherReading _weatherReading(
  DateTime now, {
  double temperatureC = 29,
  List<HourlyWeatherForecast> hourly = const [],
}) => WeatherReading(
  place: const WeatherPlace(
    name: 'Bridgetown',
    label: 'Bridgetown, Barbados',
    latitude: 13.1,
    longitude: -59.6,
  ),
  snapshot: WeatherSnapshot(
    observedAt: now,
    utcOffsetSeconds: now.timeZoneOffset.inSeconds,
    hourlyForecast: hourly,
    temperatureC: temperatureC,
    apparentTemperatureC: 33,
    windSpeedKmh: 18,
    precipitationProbability: 40,
    weatherCode: 2,
    isDay: true,
    sunrise: null,
    sunset: null,
  ),
  fetchedAt: now,
  isCached: false,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    TestWidgetsFlutterBinding
        .instance
        .platformDispatcher
        .accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
      disableAnimations: true,
    );
  });
  tearDown(() {
    TestWidgetsFlutterBinding.instance.platformDispatcher
        .clearAccessibilityFeaturesTestValue();
  });

  test('local greeting follows the complete clock-day cycle', () {
    expect(greetingForLocalHour(0), 'Goodnight');
    expect(greetingForLocalHour(5), 'Goodnight');
    expect(greetingForLocalHour(6), 'Good Morning');
    expect(greetingForLocalHour(11), 'Good Morning');
    expect(greetingForLocalHour(12), 'Good Afternoon');
    expect(greetingForLocalHour(14), 'Good Afternoon');
    expect(greetingForLocalHour(16), 'Good Afternoon');
    expect(greetingForLocalHour(17), 'Good Evening');
    expect(greetingForLocalHour(20), 'Good Evening');
    expect(greetingForLocalHour(21), 'Goodnight');
    expect(greetingForLocalHour(23), 'Goodnight');
    expect(TodayHero.isNightForHour(5), isTrue);
    expect(TodayHero.isNightForHour(6), isFalse);
    expect(TodayHero.isNightForHour(20), isTrue);
    expect(TodayHero.isNightForHour(21), isTrue);
  });

  test('night forecast changes an evening greeting to Goodnight', () {
    expect(greetingForWeather(localHour: 19, isDay: false), 'Goodnight');
    expect(greetingForWeather(localHour: 19, isDay: true), 'Good Evening');
    expect(greetingForWeather(localHour: 10, isDay: false), 'Goodnight');
  });

  for (final scale in [1.0, 2.0]) {
    testWidgets('Open forecast refreshes and recovers at scale $scale', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 700);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final now = DateTime(2034, 4, 5, 10);
      var requests = 0;
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            scheduleDatabaseProvider.overrideWith((ref) {
              ref.onDispose(database.close);
              return database;
            }),
            deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
            appPreferencesProvider.overrideWith(
              (ref) async => const AppPreferences(weatherEnabled: true),
            ),
            weatherReadingProvider.overrideWith((ref) async {
              requests++;
              if (requests == 3) throw StateError('Offline');
              return _weatherReading(
                now,
                temperatureC: 20.0 + requests,
                hourly: [
                  HourlyWeatherForecast(
                    localTime: now.add(const Duration(hours: 1)),
                    temperatureC: 17,
                    weatherCode: 2,
                    isDay: true,
                    windSpeedKmh: 12,
                    precipitationProbability: 100,
                  ),
                ],
              );
            }),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: TodayPage(
              selectedDay: CivilDate.fromDateTime(now),
              clock: () => now,
              onSelectedDateChanged: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('today-weather-place-pager')));
      await tester.pumpAndSettle();
      Finder inSheet(String text) => find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text(text),
      );
      expect(inSheet('21°'), findsOneWidget);
      expect(inSheet('Rain 100%'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('Refresh weather'));
      await tester.pumpAndSettle();
      expect(inSheet('22°'), findsOneWidget);
      await tester.tap(find.byTooltip('Refresh weather'));
      await tester.pumpAndSettle();
      expect(inSheet('22°'), findsNothing);
      await tester.tap(inSheet('Retry'));
      await tester.pumpAndSettle();
      expect(inSheet('24°'), findsOneWidget);
      expect(requests, 4);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(Duration.zero);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Today labels cached weather in the visible summary', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final now = DateTime(2026, 11, 17, 10);
    final fetched = now.subtract(const Duration(hours: 3));
    final reading = WeatherReading(
      place: const WeatherPlace(
        name: 'Bridgetown',
        label: 'Bridgetown, Barbados',
        latitude: 13.1,
        longitude: -59.6,
      ),
      snapshot: _weatherReading(fetched, hourly: [
        HourlyWeatherForecast(
          localTime: fetched.add(const Duration(hours: 1)),
          temperatureC: 20,
          weatherCode: 2,
          isDay: true,
          windSpeedKmh: 12,
          precipitationProbability: 35,
        ),
      ]).snapshot,
      fetchedAt: fetched,
      isCached: true,
    );
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
        appPreferencesProvider.overrideWith(
          (ref) async => const AppPreferences(
            weatherEnabled: true,
            weatherShowLocationAndCondition: false,
            use24HourTime: true,
          ),
        ),
        weatherReadingProvider.overrideWith((ref) async => reading),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: TodayPage(
            selectedDay: CivilDate.fromDateTime(now),
            clock: () => now,
            onSelectedDateChanged: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Saved 3 h 0 min ago · may be out of date'), findsOneWidget);
    await tester.tap(find.text('Saved 3 h 0 min ago · may be out of date'));
    await tester.pumpAndSettle();
    expect(find.text('Coming up'), findsNothing);
    expect(find.text('Saved hourly forecast'), findsNothing);
    expect(find.text('20°'), findsNothing);
    final date = MaterialLocalizations.of(
      tester.element(find.byTooltip('Refresh weather')),
    ).formatShortDate(fetched);
    expect(find.text('Saved forecast · $date · 07:00'), findsOneWidget);
  });

  test(
    'weather icon reflects conditions and switches clear sky from sun to moon',
    () {
      expect(
        weatherIconFor(code: 0, isDay: true, windSpeedKmh: 0),
        Icons.wb_sunny_rounded,
      );
      expect(
        weatherIconFor(code: 0, isDay: false, windSpeedKmh: 0),
        Icons.dark_mode_rounded,
      );
      expect(
        weatherIconFor(code: 1, isDay: true, windSpeedKmh: 0),
        Icons.wb_sunny_rounded,
      );
      expect(
        weatherIconFor(code: 2, isDay: true, windSpeedKmh: 0),
        Icons.wb_cloudy_rounded,
      );
      expect(
        weatherIconFor(code: 2, isDay: false, windSpeedKmh: 0),
        Icons.dark_mode_rounded,
      );
      expect(
        weatherIconFor(code: 3, isDay: true, windSpeedKmh: 0),
        Icons.cloud_rounded,
      );
      expect(
        weatherIconFor(code: 61, isDay: false, windSpeedKmh: 0),
        Icons.water_drop_rounded,
      );
      expect(
        weatherIconColorFor(code: 61, isDay: false, windSpeedKmh: 0),
        const Color(0xFF3487D8),
      );
      expect(
        weatherIconColorFor(code: 0, isDay: false, windSpeedKmh: 0),
        const Color(0xFF788498),
      );
    },
  );

  test('daylight hero sun keeps a warm color through the theme system', () {
    final noonSun = TodayHero.sunColorsForHour(12);
    final sunsetSun = TodayHero.sunColorsForHour(17);

    expect(noonSun, hasLength(3));
    expect(sunsetSun, hasLength(3));
    for (final color in [...noonSun, ...sunsetSun]) {
      expect(color.r, greaterThan(color.b));
    }
    expect(noonSun.last, isNot(sunsetSun.last));
  });

  test('sun artwork stays inside the greeting header above the date', () {
    expect(TodayHero.sunHaloRadius, 32);
    expect(TodayHero.sunDiscRadius, 18);
    expect(TodayHero.sunRayOuterRadius, 28);
    expect(TodayHero.celestialCenterY, 38);
    expect(
      TodayHero.celestialCenterY + TodayHero.sunRayOuterRadius,
      lessThanOrEqualTo(68),
    );
  });

  test('horizon waves stay out of the greeting and date area', () {
    expect(TodayHero.showsHorizonForTheme(isDark: false), isFalse);
    expect(TodayHero.showsHorizonForTheme(isDark: true), isFalse);
  });

  test(
    'weather summary owns the sky so no horizon overlaps the featured card',
    () {
      expect(TodayHero.showsHorizonWithWeather(isDark: false), isFalse);
      expect(TodayHero.showsHorizonWithWeather(isDark: true), isFalse);
    },
  );

  testWidgets('greeting and date area swipes change weather location', (
    tester,
  ) async {
    final swipes = <int>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: TodayHero(
            greeting: 'Good Morning',
            hour: 9,
            dateLabel: 'Monday, November 16, 2026',
            isToday: true,
            onChooseDay: () {},
            onToday: () {},
            weatherSummary: const Text('30°'),
            weatherCaption: const Text('Bridgetown · Mainly clear'),
            onWeatherSwipe: swipes.add,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.drag(find.text('Good Morning'), const Offset(-100, 0));
    await tester.pumpAndSettle();
    expect(swipes, [1]);

    await tester.drag(
      find.byKey(const ValueKey('today-weather-swipe-gap')),
      const Offset(-100, 0),
      warnIfMissed: false,
    );
    await tester.pumpAndSettle();
    expect(swipes, [1, 1]);

    await tester.drag(
      find.text('Monday, November 16, 2026'),
      const Offset(100, 0),
    );
    await tester.pumpAndSettle();
    expect(swipes, [1, 1, -1]);
  });

  testWidgets('weather location swipe transitions between summaries', (
    tester,
  ) async {
    const places = ['Bristol · 10°', 'Bridgetown · 27°'];
    var placeIndex = 0;
    var swipeCount = 0;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: false),
          child: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => TodayHero(
                greeting: 'Good Morning',
                hour: 9,
                dateLabel: 'Monday, November 16, 2026',
                isToday: true,
                onChooseDay: () {},
                onToday: () {},
                weatherPageKey: places[placeIndex],
                weatherSummary: Text(places[placeIndex]),
                onWeatherSwipe: (direction) {
                  swipeCount++;
                  setState(() => placeIndex = (placeIndex + direction) % 2);
                },
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));

    final gesture = await tester.startGesture(
      tester.getCenter(find.text('Good Morning')),
    );
    await tester.pump();
    await gesture.moveBy(
      const Offset(-100, 0),
      timeStamp: const Duration(milliseconds: 50),
    );
    await tester.pump(const Duration(milliseconds: 50));

    expect(swipeCount, 1);
    expect(find.text('Bristol · 10°'), findsOneWidget);
    expect(find.text('Bridgetown · 27°'), findsOneWidget);
    final oldLocation = tester.getTopLeft(find.text('Bristol · 10°'));
    final newLocation = tester.getTopLeft(find.text('Bridgetown · 27°'));
    expect(newLocation.dx, greaterThan(oldLocation.dx));

    await gesture.up();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Bristol · 10°'), findsNothing);
    expect(find.text('Bridgetown · 27°'), findsOneWidget);
  });

  testWidgets('weather swipe leaves the featured schedule card untouched', (
    tester,
  ) async {
    const places = ['Bristol · 10°', 'Bridgetown · 27°'];
    var placeIndex = 0;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: false),
          child: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => TodayHero(
                greeting: 'Good Morning',
                hour: 9,
                dateLabel: 'Monday, November 16, 2026',
                isToday: true,
                onChooseDay: () {},
                onToday: () {},
                weatherPageKey: places[placeIndex],
                weatherSummary: Text(places[placeIndex]),
                onWeatherSwipe: (direction) =>
                    setState(() => placeIndex = (placeIndex + direction) % 2),
                featuredContent: const Card(
                  child: SizedBox(
                    key: Key('today-featured-card'),
                    height: 96,
                    child: Center(child: Text('Next up')),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));

    await tester.drag(
      find.byKey(const Key('today-featured-card')),
      const Offset(-100, 0),
    );
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Bristol · 10°'), findsOneWidget);
    expect(find.text('Bridgetown · 27°'), findsNothing);
  });

  test('sun and moon keep natural celestial colors across accent palettes', () {
    final naturalSun = TodayHero.sunColorsForHour(16);
    for (final accentTheme in AccentTheme.values.where(
      (theme) => theme != AccentTheme.studyShiftBlue,
    )) {
      final palette = AppTheme.light(accentTheme: accentTheme)
          .extension<SchedulePalette>()!;
      final colors = TodayHero.sunColorsForPalette(
        16,
        featuredStart: palette.featuredStart,
        featuredEnd: palette.featuredEnd,
        featuredWave: palette.featuredWave,
      );

      expect(colors, naturalSun, reason: accentTheme.name);
      expect(
        TodayHero.moonColorForAppearance(isDark: false),
        const Color(0xFFF2CC76),
        reason: accentTheme.name,
      );
      expect(
        TodayHero.moonOutlineColorForAppearance(isDark: false),
        const Color(0xFF786038),
        reason: accentTheme.name,
      );
    }

    final bluePalette = AppTheme.light().extension<SchedulePalette>()!;
    expect(
      TodayHero.sunColorsForPalette(
        12,
        featuredStart: bluePalette.featuredStart,
        featuredEnd: bluePalette.featuredEnd,
        featuredWave: bluePalette.featuredWave,
      ),
      TodayHero.sunColorsForHour(12),
    );
  });

  testWidgets('event cards separate event type from its original code', (
    tester,
  ) async {
    final date = CivilDate.fromDateTime(DateTime.now());
    final training = ScheduleItem(
      id: 'qa-training-card',
      kind: ScheduleKind.work,
      title: 'QA training',
      startDate: date,
      workCategory: WorkCategory.training,
      code: 'QA-TR',
      codeMeaning: 'Synthetic training detail',
      reportingInstruction: 'Synthetic report at north gate',
      intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 720)],
    );
    final exam = ScheduleItem(
      id: 'qa-exam-card',
      kind: ScheduleKind.deadline,
      title: 'QA examination',
      startDate: date,
      deadlineType: DeadlineType.examination,
      code: 'QA-COMP',
      intervals: [EventInterval.sameDay(startMinute: 780, endMinute: 900)],
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: ListView(
            children: [
              ScheduleEventTile(
                item: training,
                use24Hour: false,
                showExtendedWorkDetails: true,
                onTap: () {},
              ),
              ScheduleEventTile(item: exam, use24Hour: false, onTap: () {}),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Training'), findsOneWidget);
    expect(find.text('QA-TR'), findsOneWidget);
    expect(find.text('Report: Synthetic report at north gate'), findsOneWidget);
    expect(
      find.text('Code assignment: Synthetic training detail'),
      findsOneWidget,
    );
    expect(find.text('Examination'), findsOneWidget);
    expect(find.text('Course code: QA-COMP'), findsOneWidget);
  });

  testWidgets('all-day personal event renders without a deadline type', (
    tester,
  ) async {
    final item = ScheduleItem(
      id: 'synthetic-all-day-personal',
      kind: ScheduleKind.personal,
      title: 'Synthetic personal event',
      startDate: CivilDate.fromDateTime(DateTime.now()),
      intervals: const [],
      allDay: true,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: ScheduleEventTile(item: item, use24Hour: false, onTap: () {}),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Synthetic personal event'), findsOneWidget);
    expect(find.text('Personal · all day'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'mixed all-day personal, work day-off, and assignment labels coexist',
    (tester) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      final today = CivilDate.fromDateTime(DateTime.now());
      final repository = ScheduleRepository(database);
      await repository.save(
        ScheduleItem(
          id: 'synthetic-mixed-personal',
          kind: ScheduleKind.personal,
          title: 'Synthetic personal event',
          startDate: today,
          intervals: const [],
          allDay: true,
        ),
      );
      await repository.save(
        ScheduleItem(
          id: 'synthetic-mixed-day-off',
          kind: ScheduleKind.work,
          title: 'Synthetic work day off',
          startDate: today,
          intervals: const [],
          workCategory: WorkCategory.dayOff,
        ),
      );
      await repository.save(
        ScheduleItem(
          id: 'synthetic-mixed-assignment',
          kind: ScheduleKind.deadline,
          title: 'Synthetic assignment',
          startDate: today,
          intervals: const [],
          deadlineType: DeadlineType.assignment,
        ),
      );
      final container = ProviderContainer(
        overrides: [
          scheduleDatabaseProvider.overrideWith((ref) {
            ref.onDispose(database.close);
            return database;
          }),
          deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.light(),
            home: TodayPage(
              selectedDay: today,
              clock: () => DateTime(today.year, today.month, today.day, 9),
              onSelectedDateChanged: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Synthetic personal event'), findsOneWidget);
      expect(find.text('Personal · all day'), findsOneWidget);
      expect(find.text('Synthetic work day off'), findsOneWidget);
      expect(find.text('Day off · all day'), findsOneWidget);
      expect(find.text('Synthetic assignment'), findsOneWidget);
      expect(find.text('Assignment · due this day'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('work schedule cards lead with essential roster details', (
    tester,
  ) async {
    final item = ScheduleItem(
      id: 'compact-roster-card',
      kind: ScheduleKind.work,
      title: 'Synthetic ramp shift',
      startDate: CivilDate.fromDateTime(DateTime.now()),
      intervals: [EventInterval.sameDay(startMinute: 600, endMinute: 1020)],
      code: 'AC',
      codeMeaning: 'Synthetic arrival and departure duties',
      reportingInstruction: 'Report at synthetic operations desk',
      location: 'Synthetic BGI ramp',
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: ScheduleEventTile(
            item: item,
            use24Hour: false,
            dateLabel: 'Mon, Nov 16',
            onTap: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Synthetic ramp shift'), findsOneWidget);
    expect(find.text('AC · Mon, Nov 16 · 10:00 AM – 5:00 PM'), findsOneWidget);
    expect(find.text('Shift'), findsNothing);
    expect(find.text('Synthetic BGI ramp'), findsNothing);
    expect(
      find.text('Code assignment: Synthetic arrival and departure duties'),
      findsNothing,
    );
    expect(
      find.text('Report: Report at synthetic operations desk'),
      findsNothing,
    );
  });

  testWidgets('event card semantics include visible schedule status and date', (
    tester,
  ) async {
    final item = ScheduleItem(
      id: 'qa-accessible-active-shift',
      kind: ScheduleKind.work,
      title: 'Synthetic active shift',
      startDate: CivilDate(2026, 11, 16),
      intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 1020)],
      code: 'SYN',
      location: 'Synthetic ramp',
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: ScheduleEventTile(
            item: item,
            use24Hour: false,
            statusLabel: 'Happening now',
            countdownLabel: 'Ends in 6h 32m',
            dateLabel: 'Monday, November 16, 2026',
            conflict: true,
            onTap: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final accessibleCard = find.byWidgetPredicate(
      (widget) =>
          widget is Semantics &&
          widget.properties.button == true &&
          widget.properties.label?.contains('Synthetic active shift') == true,
    );
    expect(accessibleCard, findsOneWidget);
    final semanticsLabel = tester
        .widget<Semantics>(accessibleCard)
        .properties
        .label!;
    expect(semanticsLabel, contains('Happening now'));
    expect(semanticsLabel, contains('Schedule conflict'));
    expect(semanticsLabel, contains('Ends in 6h 32m'));
    expect(semanticsLabel, contains('Monday, November 16, 2026'));
    expect(semanticsLabel, contains('Synthetic ramp'));
  });

  testWidgets('long countdown text wraps within a narrow event card', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(720, 1800);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final item = ScheduleItem(
      id: 'synthetic-narrow-countdown',
      kind: ScheduleKind.work,
      title: 'Synthetic shift',
      startDate: CivilDate.fromDateTime(DateTime.now()),
      workCategory: WorkCategory.shift,
      intervals: [
        EventInterval.sameDay(startMinute: 9 * 60, endMinute: 17 * 60),
      ],
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.8)),
          child: child!,
        ),
        home: Scaffold(
          body: ScheduleEventTile(
            item: item,
            use24Hour: false,
            countdownLabel:
                'Ends in 10 hours and 45 minutes before the next shift',
            onTap: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.text('Ends in 10 hours and 45 minutes before the next shift'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('compact Today hero uses a side-by-side layout in landscape', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1800, 1080);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final featured = SizedBox(
      key: const ValueKey('landscape-featured'),
      height: 120,
      child: const ColoredBox(color: Colors.blue),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: ListView(
            children: [
              TodayHero(
                greeting: 'Goodnight',
                hour: 21,
                dateLabel: 'Friday, November 13, 2026',
                isToday: true,
                onChooseDay: () {},
                onToday: () {},
                featuredContent: featured,
                compact: true,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final greeting = tester.getRect(find.text('Goodnight'));
    final featuredRect = tester.getRect(
      find.byKey(const ValueKey('landscape-featured')),
    );
    final dateButton = find.ancestor(
      of: find.text('Friday, November 13, 2026'),
      matching: find.byType(TextButton),
    );
    expect(
      greeting.right,
      lessThan(featuredRect.left),
      reason: 'The landscape greeting/date should share a row with Next up.',
    );
    expect(tester.getSize(dateButton).width, greaterThan(250));
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty Today shows the next event once with its actual date', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final today = CivilDate.fromDateTime(DateTime.now());
    final tomorrow = today.addDays(1);
    await ScheduleRepository(database).save(
      ScheduleItem(
        id: 'next-day-event',
        kind: ScheduleKind.work,
        title: 'QA next-day shift',
        startDate: tomorrow,
        intervals: [
          EventInterval(
            startDayOffset: 0,
            startMinute: 540,
            endDayOffset: 0,
            endMinute: 1020,
          ),
        ],
      ),
    );
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: TodayPage(
            selectedDay: today,
            clock: () => DateTime(today.year, today.month, today.day, 9),
            onSelectedDateChanged: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('QA next-day shift'), findsOneWidget);
    expect(find.text('Next up'), findsOneWidget);
    expect(find.text('Nothing scheduled today.'), findsOneWidget);
    final context = tester.element(find.byType(TodayPage));
    final date = MaterialLocalizations.of(context).formatShortDate(
      DateTime(tomorrow.year, tomorrow.month, tomorrow.day),
    );
    expect(find.textContaining(date), findsOneWidget);
    expect(find.text('0 events'), findsOneWidget);
  });

  testWidgets('shows one clear empty state on an empty day', (tester) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final today = CivilDate.fromDateTime(DateTime.now());
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: TodayPage(
            selectedDay: today,
            clock: () => DateTime(today.year, today.month, today.day, 9),
            onSelectedDateChanged: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Next up'), findsNothing);
    expect(find.text('Good Morning'), findsOneWidget);
    expect(find.text('Nothing scheduled today.'), findsOneWidget);
    expect(find.text('Your schedule is saved on this device.'), findsNothing);
    final todayList = tester.widget<CustomScrollView>(
      find.byKey(const ValueKey('today-schedule-list')),
    );
    expect(todayList.physics, isA<AlwaysScrollableScrollPhysics>());
    expect(
      tester
          .widgetList<SliverPadding>(find.byType(SliverPadding))
          .last
          .padding
          .resolve(TextDirection.ltr)
          .bottom,
      lessThanOrEqualTo(32),
    );
  });

  testWidgets('keeps the Today empty state close to the schedule heading', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.8125;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final today = CivilDate.fromDateTime(DateTime.now());
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: TodayPage(
              selectedDay: today,
              clock: () => DateTime(today.year, today.month, today.day, 9),
              onSelectedDateChanged: (_) {},
            ),
            bottomNavigationBar: const SizedBox(height: 80),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final headerBottom = tester.getBottomLeft(find.text('Today’s schedule')).dy;
    final emptyStateCenter = tester
        .getCenter(find.text('Nothing scheduled today.'))
        .dy;

    expect(
      emptyStateCenter,
      lessThan(headerBottom + 128),
      reason: 'The empty state should sit below the heading instead of being pushed into the unused screen area.',
    );
  });

  testWidgets('long upcoming agenda titles wrap without clipping on a narrow phone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.8125;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final today = CivilDate.fromDateTime(DateTime.now());
    const title = 'Entrepreneurship Final Examination';
    await ScheduleRepository(database).save(
      ScheduleItem(
        id: 'synthetic-long-next-title',
        kind: ScheduleKind.deadline,
        deadlineType: DeadlineType.examination,
        title: title,
        startDate: today,
        intervals: [
          EventInterval.sameDay(startMinute: 9 * 60, endMinute: 11 * 60),
        ],
      ),
    );
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: TodayPage(
            selectedDay: today,
            clock: () => DateTime(today.year, today.month, today.day, 8),
            onSelectedDateChanged: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final paragraph = tester.renderObject<RenderParagraph>(find.text(title));
    expect(paragraph.didExceedMaxLines, isFalse);
    final boxes = paragraph.getBoxesForSelection(
      TextSelection(baseOffset: 0, extentOffset: title.length),
    );
    // The agenda intentionally allows the full title to grow on small screens.
    expect(boxes.map((box) => box.top).toSet().length, greaterThan(1));
    expect(boxes.every((box) => box.right <= paragraph.size.width), isTrue);
    expect(paragraph.text.toPlainText(), title);
    expect(boxes.last.bottom, lessThanOrEqualTo(paragraph.size.height));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Today distinguishes event time from local availability across zones',
    (tester) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      final today = CivilDate.fromDateTime(DateTime.now());
      await ScheduleRepository(database).save(
        ScheduleItem(
          id: 'synthetic-study-gap-shift',
          kind: ScheduleKind.work,
          title: 'Synthetic afternoon shift',
          startDate: today,
          timeZoneId: 'UTC',
          intervals: [
            EventInterval.sameDay(startMinute: 16 * 60, endMinute: 17 * 60),
          ],
        ),
      );
      final container = ProviderContainer(
        overrides: [
          scheduleDatabaseProvider.overrideWith((ref) {
            ref.onDispose(database.close);
            return database;
          }),
          deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.light(),
            home: TodayPage(
              selectedDay: today,
              clock: () => DateTime(today.year, today.month, today.day, 9),
              onSelectedDateChanged: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('UTC'), findsOneWidget);
      expect(find.textContaining('local time'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('available periods do not create a fixed study block draft', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final today = CivilDate.fromDateTime(DateTime.now());
    await ScheduleRepository(database).save(
      ScheduleItem(
        id: 'synthetic-study-gap-shift',
        kind: ScheduleKind.work,
        title: 'Synthetic afternoon shift',
        startDate: today,
        timeZoneId: 'America/Barbados',
        intervals: [
          EventInterval.sameDay(startMinute: 12 * 60, endMinute: 13 * 60),
        ],
      ),
    );
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: TodayPage(
            selectedDay: today,
            clock: () => DateTime(today.year, today.month, today.day, 9),
            onSelectedDateChanged: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('local time'), findsNothing);
    expect(find.textContaining('Available'), findsOneWidget);
    expect(
      tester.getBottomLeft(find.textContaining('Available')).dy,
      lessThan(tester.getTopLeft(find.text('Synthetic afternoon shift')).dy),
    );
    expect(find.text('Plan 60-minute study block'), findsNothing);
    expect(
      await container.read(scheduleRepositoryProvider).getItems(),
      hasLength(1),
    );
    await WorkSessionRepository(database).startUnscheduled(
      title: 'Synthetic call-out',
      category: WorkCategory.callOut,
      startedAt: DateTime(today.year, today.month, today.day, 8).toUtc(),
      occurrenceDate: today,
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Available'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('past events remain in the agenda without a duplicate panel', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final today = CivilDate.fromDateTime(DateTime.now());
    for (final (id, start, end) in [
      ('finished-first', 9 * 60, 10 * 60),
      ('finished-second', 11 * 60, 12 * 60),
    ]) {
      await ScheduleRepository(database).save(
        ScheduleItem(
          id: id,
          kind: ScheduleKind.work,
          title: 'Synthetic $id',
          startDate: today,
          intervals: [
            EventInterval.sameDay(startMinute: start, endMinute: end),
          ],
        ),
      );
    }
    await ScheduleRepository(database).save(
      ScheduleItem(
        id: 'tomorrow-upcoming',
        kind: ScheduleKind.work,
        title: 'Synthetic tomorrow shift',
        startDate: today.addDays(1),
        intervals: [
          EventInterval.sameDay(startMinute: 9 * 60, endMinute: 17 * 60),
        ],
      ),
    );
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: TodayPage(
            selectedDay: today,
            clock: () => DateTime(today.year, today.month, today.day, 20),
            onSelectedDateChanged: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Next up'), findsNothing);
    expect(find.text('Nothing scheduled yet'), findsNothing);
    expect(find.text('Synthetic finished-first'), findsOneWidget);
    expect(find.text('Synthetic finished-second'), findsOneWidget);
  });

  testWidgets('compact Work shows each split interval below the date', (
    tester,
  ) async {
    final item = ScheduleItem(
      id: 'split',
      kind: ScheduleKind.work,
      title: 'Split shift',
      startDate: const CivilDate(2026, 12, 16),
      intervals: [
        EventInterval.sameDay(startMinute: 480, endMinute: 720),
        EventInterval.sameDay(startMinute: 900, endMinute: 1140),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: SizedBox(
            width: 320,
            child: ScheduleEventTile(
              item: item,
              dateLabel: 'Wed, Dec 16',
              use24Hour: false,
              onTap: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final times = find.text('8:00 AM – 12:00 PM\n3:00 PM – 7:00 PM');
    expect(times, findsOneWidget);
    expect(
      tester.getTopLeft(times).dy,
      greaterThanOrEqualTo(tester.getBottomLeft(find.text('Wed, Dec 16')).dy),
    );
    expect(tester.takeException(), isNull);
  });

  for (final running in [false, true]) {
    testWidgets('overnight spillover on day off, running=$running', (
      tester,
    ) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      final today = CivilDate.fromDateTime(DateTime.now());
      final yesterday = today.addDays(-1);
      final repository = ScheduleRepository(database);
      final shift = ScheduleItem(
        id: 'overnight',
        kind: ScheduleKind.work,
        title: 'Night work',
        startDate: yesterday,
        intervals: const [
          EventInterval(
            startDayOffset: 0,
            startMinute: 1320,
            endDayOffset: 1,
            endMinute: 360,
          ),
        ],
      );
      await repository.save(shift);
      await repository.save(
        ScheduleItem(
          id: 'rest',
          kind: ScheduleKind.work,
          title: 'Synthetic day off',
          startDate: today,
          workCategory: WorkCategory.dayOff,
          intervals: const [],
        ),
      );
      if (running) {
        await WorkSessionRepository(database).startScheduled(
          shift,
          yesterday,
          startedAt: DateTime.utc(
            yesterday.year,
            yesterday.month,
            yesterday.day,
            22,
          ),
        );
      }
      final container = ProviderContainer(
        overrides: [
          scheduleDatabaseProvider.overrideWith((ref) {
            ref.onDispose(database.close);
            return database;
          }),
          deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.light(),
            home: TodayPage(
              selectedDay: today,
              clock: () => DateTime(today.year, today.month, today.day, 20),
              onSelectedDateChanged: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Synthetic day off'), findsOneWidget);
      expect(find.text('Night work'), findsOneWidget);
      expect(
        find.text('Earlier today'),
        running ? findsNothing : findsOneWidget,
      );
      expect(find.text(running ? '2 events' : '1 event'), findsOneWidget);
      if (running) {
        expect(find.text('Working'), findsOneWidget);
      } else {
        expect(
          tester.getTopLeft(find.text('Earlier today')).dy,
          greaterThan(tester.getTopLeft(find.text('Synthetic day off')).dy),
        );
      }
    });
  }

  testWidgets('does not duplicate tomorrow after an all-day day off', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final today = CivilDate.fromDateTime(DateTime.now());
    final tomorrow = today.addDays(1);
    await ScheduleRepository(database).save(
      ScheduleItem(
        id: 'synthetic-day-off-today',
        kind: ScheduleKind.work,
        title: 'Synthetic day off',
        startDate: today,
        workCategory: WorkCategory.dayOff,
        intervals: const [],
      ),
    );
    await ScheduleRepository(database).save(
      ScheduleItem(
        id: 'synthetic-next-morning-shift',
        kind: ScheduleKind.work,
        title: 'Synthetic next morning shift',
        startDate: tomorrow,
        workCategory: WorkCategory.shift,
        intervals: [
          EventInterval.sameDay(startMinute: 9 * 60, endMinute: 17 * 60),
        ],
      ),
    );
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: TodayPage(
            selectedDay: today,
            clock: () => DateTime(today.year, today.month, today.day, 20),
            onSelectedDateChanged: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Synthetic day off'), findsOneWidget);
    expect(find.text('Synthetic next morning shift'), findsNothing);
    expect(find.text('Next up'), findsNothing);
  });

  testWidgets('Today keeps a day off and study unit in separate cards', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final today = CivilDate.fromDateTime(DateTime.now());
    await ScheduleRepository(database).save(
      ScheduleItem(
        id: 'synthetic-day-off-with-class',
        kind: ScheduleKind.work,
        title: 'Synthetic day off',
        startDate: today,
        workCategory: WorkCategory.dayOff,
        intervals: const [],
      ),
    );
    await ScheduleRepository(database).save(
      ScheduleItem(
        id: 'synthetic-unit-with-day-off',
        kind: ScheduleKind.classSession,
        title: 'Synthetic Computer Systems unit',
        startDate: today,
        intervals: [
          EventInterval.sameDay(startMinute: 9 * 60, endMinute: 11 * 60),
        ],
      ),
    );

    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: TodayPage(
            selectedDay: today,
            clock: () => DateTime(today.year, today.month, today.day, 8),
            onSelectedDateChanged: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final dayOffCard = tester.getRect(
      find.byKey(ValueKey('synthetic-day-off-with-class|$today')),
    );
    final unitCard = tester.getRect(
      find.byKey(ValueKey('synthetic-unit-with-day-off|$today')),
    );
    expect(
      unitCard.top - dayOffCard.bottom,
      greaterThanOrEqualTo(StudyShiftSpacing.x2),
      reason: 'The Day Off and study event surfaces need a visible 8 dp gap.',
    );
    expect(find.text('Synthetic day off'), findsWidgets);
    expect(find.text('Synthetic Computer Systems unit'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Today groups overlapping events in an expandable summary', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final today = CivilDate.fromDateTime(DateTime.now());
    final entries = [
      ('conflict-a', 'Synthetic early shift', 9 * 60, 11 * 60),
      ('conflict-b', 'Synthetic overlapping class', 10 * 60, 12 * 60),
      ('conflict-c', 'Synthetic later appointment', 11 * 60, 13 * 60),
    ];
    for (final (id, title, start, end) in entries) {
      await ScheduleRepository(database).save(
        ScheduleItem(
          id: id,
          kind: id == 'conflict-b'
              ? ScheduleKind.classSession
              : ScheduleKind.work,
          title: title,
          startDate: today,
          intervals: [
            EventInterval.sameDay(startMinute: start, endMinute: end),
          ],
        ),
      );
    }
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: TodayPage(
            selectedDay: today,
            clock: () => DateTime(today.year, today.month, today.day, 8),
            onSelectedDateChanged: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('2 schedule conflicts'), findsOneWidget);
    expect(
      find.text('View overlapping events'),
      findsOneWidget,
    );
    expect(find.textContaining('overlaps with'), findsNothing);
    await tester.tap(find.text('2 schedule conflicts'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Synthetic early shift overlaps with Synthetic overlapping class.',
      ),
      findsOneWidget,
    );
    expect(
      find.text(
        'Synthetic overlapping class overlaps with Synthetic later appointment.',
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'keeps a compact weather placeholder visible while the forecast loads',
    (tester) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      final now = DateTime.now();
      final pendingWeather = Completer<WeatherReading?>();
      final container = ProviderContainer(
        overrides: [
          scheduleDatabaseProvider.overrideWith((ref) {
            ref.onDispose(database.close);
            return database;
          }),
          deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
          appPreferencesProvider.overrideWith(
            (ref) async => const AppPreferences(weatherEnabled: true),
          ),
          weatherReadingProvider.overrideWith((ref) => pendingWeather.future),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.light(),
            home: TodayPage(
              selectedDay: CivilDate.fromDateTime(now),
              clock: () => now,
              onSelectedDateChanged: (_) {},
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Loading weather'), findsOneWidget);
      expect(find.byIcon(Icons.cloud_outlined), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);

      pendingWeather.complete(null);
    },
  );

  testWidgets(
    'shows the saved weather area when its forecast is unavailable offline',
    (tester) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      final now = DateTime.now();
      const place = WeatherPlace(
        name: 'Bridgetown',
        label: 'Bridgetown, Barbados',
        latitude: 13.1,
        longitude: -59.6,
      );
      final retry = Completer<WeatherReading?>();
      var requests = 0;
      final container = ProviderContainer(
        overrides: [
          scheduleDatabaseProvider.overrideWith((ref) {
            ref.onDispose(database.close);
            return database;
          }),
          deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
          appPreferencesProvider.overrideWith(
            (ref) async => AppPreferences(
              weatherEnabled: true,
              weatherLocationJson: jsonEncode(encodeWeatherPlace(place)),
            ),
          ),
          weatherReadingProvider.overrideWith((ref) async {
            if (++requests == 1) throw StateError('offline');
            return retry.future;
          }),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.light(),
            home: TodayPage(
              selectedDay: CivilDate.fromDateTime(now),
              clock: () => now,
              onSelectedDateChanged: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Weather unavailable · Bridgetown'), findsOneWidget);
      expect(
        find.byTooltip('Choose a weather location').hitTestable(),
        findsOneWidget,
      );
      expect(find.text('Set up weather'), findsNothing);
      await tester.tap(find.textContaining('Weather unavailable'));
      await tester.pumpAndSettle();
      expect(requests, 2);
      expect(find.text('Loading weather'), findsOneWidget);
      expect(find.textContaining('Weather unavailable'), findsNothing);
      retry.complete(_weatherReading(now));
      await tester.pumpAndSettle();
      expect(find.text('Loading weather'), findsNothing);
      expect(find.textContaining('Weather unavailable'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  for (final count in [2, 40]) {
    testWidgets(
      'weather indicator respects reduced motion with $count places',
      (tester) async {
        tester.view.physicalSize = const Size(320, 840);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
        addTearDown(database.close);
        final now = DateTime(2030, 5, 7, 11);
        final reading = _weatherReading(now);
        final preferences = AppPreferences(
          weatherEnabled: true,
          weatherLocationJson: jsonEncode(encodeWeatherPlace(reading.place)),
          weatherLocationsJson: jsonEncode([
            for (int i = 1; i < count; i++)
              {
                'name': 'Area $i',
                'label': 'Area $i',
                'latitude': i,
                'longitude': 20,
              },
            encodeWeatherPlace(reading.place),
          ]),
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              scheduleDatabaseProvider.overrideWithValue(database),
              deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
              appPreferencesProvider.overrideWith((ref) async => preferences),
              weatherReadingProvider.overrideWith((ref) async => reading),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: TodayPage(
                selectedDay: CivilDate.fromDateTime(now),
                clock: () => now,
                onSelectedDateChanged: (_) {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          find.bySemanticsLabel('Weather location $count of $count'),
          findsOneWidget,
        );
        if (count == 2) {
          final dot = find.byKey(const ValueKey('today-weather-place-dot-1'));
          expect(tester.widget<AnimatedContainer>(dot).duration, Duration.zero);
        } else {
          expect(find.text('$count / $count'), findsOneWidget);
        }
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(Duration.zero);
      },
    );
  }

  testWidgets(
    'shows saved opt-in weather in Today in the local display style',
    (tester) async {
      tester.view.physicalSize = const Size(393, 852);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      final now = DateTime(2030, 4, 15, 12);
      final place = WeatherPlace(
        name: 'Bridgetown',
        label: 'Bridgetown, Saint Michael, Barbados',
        latitude: 13.1,
        longitude: -59.6,
      );
      final reading = WeatherReading(
        place: place,
        snapshot: WeatherSnapshot(
          observedAt: now,
          utcOffsetSeconds: now.timeZoneOffset.inSeconds,
          temperatureC: 29,
          apparentTemperatureC: 33,
          windSpeedKmh: 18,
          precipitationProbability: 40,
          weatherCode: 2,
          isDay: true,
          sunrise: DateTime(now.year, now.month, now.day, 5, 42),
          sunset: DateTime(now.year, now.month, now.day, 17, 31),
          hourlyForecast: [
            HourlyWeatherForecast(
              localTime: now.add(const Duration(hours: 1)),
              temperatureC: 28,
              weatherCode: 61,
              isDay: true,
              windSpeedKmh: 15,
              precipitationProbability: 65,
            ),
          ],
        ),
        fetchedAt: now,
        isCached: false,
      );
      final container = ProviderContainer(
        overrides: [
          scheduleDatabaseProvider.overrideWith((ref) {
            ref.onDispose(database.close);
            return database;
          }),
          deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
          appPreferencesProvider.overrideWith(
            (ref) async => const AppPreferences(weatherEnabled: true),
          ),
          weatherReadingProvider.overrideWith((ref) async => reading),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.light(),
            home: TodayPage(
              selectedDay: CivilDate.fromDateTime(now),
              clock: () => now,
              onSelectedDateChanged: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('Bridgetown ·'), findsOneWidget);
      expect(find.text('29°'), findsOneWidget);
      expect(find.text('Bridgetown · Partly cloudy'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('today-weather-summary-transition')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('today-weather-caption-transition')),
        findsOneWidget,
      );
      for (final key in [
        'today-weather-summary-transition',
        'today-weather-caption-transition',
      ]) {
        final target = find
            .ancestor(
              of: find.byKey(ValueKey(key)),
              matching: find.byType(InkWell),
            )
            .first;
        expect(
          tester.getSize(target).height,
          greaterThanOrEqualTo(kMinInteractiveDimension),
          reason: key,
        );
      }
      final dateLabel = MaterialLocalizations.of(
        tester.element(find.byType(TodayHero)),
      ).formatFullDate(DateTime(now.year, now.month, now.day));
      expect(
        tester.getSize(find.text(dateLabel)).height,
        lessThanOrEqualTo(48),
      );
      expect(
        tester.getRect(find.text(dateLabel)).bottom,
        lessThanOrEqualTo(
          tester.getRect(find.text('Bridgetown · Partly cloudy')).top,
        ),
        reason: 'The place and condition belong below the full date.',
      );
      expect(
        tester.getRect(find.text('Bridgetown · Partly cloudy')).bottom,
        lessThan(tester.getRect(find.text('Today’s schedule')).top),
        reason: 'The weather caption must finish before the daily agenda.',
      );
      expect(find.byKey(const ValueKey('today-weather-sun')), findsOneWidget);
      expect(find.byKey(const ValueKey('today-weather-cloud')), findsOneWidget);
      final sunGlyph = tester.getRect(
        find.byKey(const ValueKey('today-weather-sun')),
      );
      final cloudGlyph = tester.getRect(
        find.byKey(const ValueKey('today-weather-cloud')),
      );
      expect(
        sunGlyph.overlaps(cloudGlyph),
        isTrue,
        reason: 'The cloud should layer in front of the sun.',
      );
      expect(
        cloudGlyph.top,
        greaterThan(sunGlyph.top),
        reason: 'The sun should remain visible above the cloud.',
      );
      expect(
        find.bySemanticsLabel('Sky with a softly glowing sun'),
        findsNothing,
        reason: 'The weather condition already supplies the celestial icon.',
      );
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is Semantics &&
              (widget.properties.label?.contains('softly glowing sun') ??
                  false),
        ),
        findsNothing,
        reason: 'A hidden decorative sun must not contradict live weather.',
      );
      expect(
        find.descendant(
          of: find.byType(TodayHero),
          matching: find.textContaining('Bridgetown ·'),
        ),
        findsOneWidget,
        reason: 'The compact weather summary sits in the Today hero.',
      );
      await tester.tap(find.text('Bridgetown · Partly cloudy'));
      await tester.pumpAndSettle();
      expect(find.text('Partly cloudy'), findsOneWidget);
      expect(find.text('Feels like 33°C'), findsOneWidget);
      expect(find.textContaining('Rain 40%'), findsOneWidget);
      expect(find.textContaining('Sunrise 5:42 AM'), findsOneWidget);
      expect(find.textContaining('Sunset 5:31 PM'), findsOneWidget);
      expect(find.text('Coming up'), findsOneWidget);
      expect(find.textContaining('Rain 65%'), findsOneWidget);
    },
  );

  testWidgets('Today refreshes weather when the app resumes', (tester) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    // Keep the lifecycle refresh inside the same selected civil day even when
    // the test suite is run close to local midnight.
    var now = DateTime(2026, 11, 16, 10);
    var weatherLoads = 0;
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
        appPreferencesProvider.overrideWith(
          (ref) async => const AppPreferences(weatherEnabled: true),
        ),
        weatherReadingProvider.overrideWith((ref) async {
          weatherLoads++;
          return _weatherReading(
            now.add(Duration(minutes: weatherLoads)),
            temperatureC: 28 + weatherLoads.toDouble(),
          );
        }),
      ],
    );
    addTearDown(container.dispose);

    Widget page(bool visible) => UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: TickerMode(
            enabled: visible,
            child: TodayPage(
              selectedDay: CivilDate.fromDateTime(now),
              clock: () => now,
              onSelectedDateChanged: (_) {},
            ),
          ),
        ),
      );
    await tester.pumpWidget(page(false));
    await tester.pumpAndSettle();
    expect(weatherLoads, 0, reason: 'Hidden Today must not request weather.');
    await tester.pumpWidget(page(true));
    await tester.pumpAndSettle();
    expect(weatherLoads, 1);

    now = now.add(const Duration(minutes: 16));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();

    expect(weatherLoads, 2);
    expect(find.text('30°'), findsOneWidget);

    now = now.add(const Duration(minutes: 5));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(weatherLoads, 2, reason: 'Resume refreshes are throttled.');

    // A clock correction must not suppress forecasts until the old time.
    now = now.subtract(const Duration(hours: 2));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(weatherLoads, 3);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(weatherLoads, 3, reason: 'Only rebase once after a correction.');
  });

  testWidgets('Follow hides the old forecast during pull and detail refresh', (
    tester,
  ) async {
    var now = DateTime(2034, 5, 6, 10);
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final pull = Completer<WeatherReading?>();
    final detail = Completer<WeatherReading?>();
    var requests = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          scheduleDatabaseProvider.overrideWith((ref) {
            ref.onDispose(database.close);
            return database;
          }),
          deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
          appPreferencesProvider.overrideWith(
            (_) async => const AppPreferences(
              weatherEnabled: true,
              weatherFollowLocation: true,
            ),
          ),
          weatherReadingProvider.overrideWith((_) async {
            if (++requests == 1) return _weatherReading(now);
            return requests == 2 ? pull.future : detail.future;
          }),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: TodayPage(
            selectedDay: CivilDate.fromDateTime(now),
            clock: () => now,
            onSelectedDateChanged: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('29°'), findsOneWidget);
    now = now.add(const Duration(minutes: 16));
    await tester.pump(const Duration(minutes: 16));
    expect(requests, 1, reason: 'Clock ticks must not poll location.');
    await tester.drag(
      find.byType(CustomScrollView).first,
      const Offset(0, 450),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(milliseconds: 400));
    expect(requests, 2);
    expect(find.text('29°'), findsNothing);
    expect(find.text('Checking your area…'), findsOneWidget);
    pull.complete(_weatherReading(now, temperatureC: 23));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('today-weather-place-pager')));
    await tester.pumpAndSettle();
    expect(find.text('23°'), findsWidgets);
    await tester.tap(find.byTooltip('Refresh weather'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(requests, 3);
    expect(find.text('23°'), findsNothing);
    expect(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('Checking your area…'),
      ),
      findsOneWidget,
    );
    detail.complete(_weatherReading(now, temperatureC: 19));
    await tester.pumpAndSettle();
    expect(find.text('19°'), findsWidgets);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
  });

  testWidgets('Today pull to refresh reloads weather and schedule', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    var now = DateTime.now();
    var weatherLoads = 0;
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
        appPreferencesProvider.overrideWith(
          (ref) async => const AppPreferences(weatherEnabled: true),
        ),
        weatherReadingProvider.overrideWith((ref) async {
          weatherLoads++;
          return _weatherReading(
            now.add(Duration(minutes: weatherLoads)),
            temperatureC: 28 + weatherLoads.toDouble(),
          );
        }),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: TodayPage(
            selectedDay: CivilDate.fromDateTime(now),
            clock: () => now,
            onSelectedDateChanged: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(weatherLoads, 1);

    await tester.drag(
      find.byType(CustomScrollView).first,
      const Offset(0, 450),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();

    expect(weatherLoads, 2);
    expect(find.text('30°'), findsOneWidget);
  });

  testWidgets(
    'Today distinguishes a location timeout and offers a fresh attempt',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 690));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final now = DateTime(2034, 3, 3, 18);
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      var requests = 0;
      var denied = false;
      final container = ProviderContainer(
        overrides: [
          scheduleDatabaseProvider.overrideWith((ref) {
            ref.onDispose(database.close);
            return database;
          }),
          deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
          appPreferencesProvider.overrideWith(
            (_) async => const AppPreferences(
              weatherEnabled: true,
              weatherFollowLocation: true,
            ),
          ),
          weatherReadingProvider.overrideWith((_) async {
            if (denied) {
              requests++;
              throw PlatformException(code: 'location_permission_denied');
            }
            if (++requests == 1) {
              throw PlatformException(code: 'location_timeout');
            }
            if (requests == 2) {
              throw PlatformException(code: 'location_disabled');
            }
            return _weatherReading(now);
          }),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: Scaffold(
              body: TodayPage(
                selectedDay: CivilDate.fromDateTime(now),
                clock: () => now,
                onSelectedDateChanged: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byTooltip('Choose a weather location').hitTestable(),
        findsOneWidget,
      );
      await tester.tap(find.text('Location unavailable · Retry'));
      await tester.pumpAndSettle();
      expect(requests, 2);
      await tester.tap(find.text('Location is off · Retry'));
      await tester.pumpAndSettle();
      expect(requests, 3);
      expect(find.textContaining('Location unavailable'), findsNothing);
      expect(
        find.bySemanticsLabel(RegExp('Swipe to change location')),
        findsNothing,
      );
      await tester.tap(find.byKey(const ValueKey('today-weather-place-pager')));
      await tester.pumpAndSettle();
      // A revoked permission cannot be repaired by retrying the same fix.
      denied = true;
      await tester.tap(find.byTooltip('Refresh weather'));
      await tester.pumpAndSettle();
      expect(find.text('Retry'), findsNothing);
      await tester.tap(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.text('Manage location access'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Open app settings'), findsOneWidget);
      expect(requests, 4);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
      expect(find.text('Location unavailable · Retry'), findsNothing);
      await tester.tap(find.text('Manage location access'));
      await tester.pumpAndSettle();
      expect(find.text('Local weather'), findsOneWidget);
      expect(find.text('Open app settings'), findsOneWidget);
      expect(requests, 4);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Today retries a failed saved-place swipe without a stale placeholder',
    (tester) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      final preferences = PreferencesRepository(database);
      const places = [
        WeatherPlace(name: 'West', label: 'West', latitude: 11, longitude: 22),
        WeatherPlace(name: 'East', label: 'East', latitude: 12, longitude: 23),
      ];
      await preferences.setWeatherEnabled(true);
      await preferences.setWeatherLocations(
        jsonEncode(places.map(encodeWeatherPlace).toList()),
      );
      await preferences.setWeatherLocation(
        jsonEncode(encodeWeatherPlace(places.first)),
      );
      final now = DateTime(2034, 3, 3, 18);
      var attempts = 0;
      final container = ProviderContainer(
        overrides: [
          scheduleDatabaseProvider.overrideWith((ref) {
            ref.onDispose(database.close);
            return database;
          }),
          deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
          weatherReadingProvider.overrideWith((ref) async {
            final current = await ref.watch(appPreferencesProvider.future);
            final place = decodeWeatherPlace(
              jsonDecode(current.weatherLocationJson!),
            )!;
            if (place.name == 'East' && ++attempts == 1) {
              throw StateError('offline');
            }
            return WeatherReading(
              place: place,
              snapshot: _weatherReading(now).snapshot,
              fetchedAt: now,
              isCached: false,
            );
          }),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: TodayPage(
              selectedDay: CivilDate.fromDateTime(now),
              clock: () => now,
              onSelectedDateChanged: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.fling(
        find.text('West · Partly cloudy'),
        const Offset(-260, 0),
        1000,
      );
      await tester.pumpAndSettle();
      final retry = find.text('Weather unavailable · East');
      expect(retry.hitTestable(), findsOneWidget);
      await tester.tap(retry);
      await tester.pumpAndSettle();
      expect(attempts, 2);
      expect(find.text('East · Partly cloudy'), findsOneWidget);
      expect(find.textContaining('Weather unavailable'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('swiping Today weather switches and saves the active place', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(393, 852);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final preferencesRepository = PreferencesRepository(database);
    const places = [
      WeatherPlace(
        name: 'Bridgetown',
        label: 'Bridgetown, Barbados',
        latitude: 13.1,
        longitude: -59.6,
      ),
      WeatherPlace(
        name: 'Bristol',
        label: 'Bristol, United Kingdom',
        latitude: 51.45,
        longitude: -2.59,
      ),
    ];
    await preferencesRepository.setWeatherEnabled(true);
    await preferencesRepository.setWeatherLocations(
      jsonEncode(places.map(encodeWeatherPlace).toList()),
    );
    await preferencesRepository.setWeatherLocation(
      jsonEncode(encodeWeatherPlace(places.first)),
    );
    expect(weatherPlacesFor(await preferencesRepository.load()), hasLength(2));
    final now = DateTime(2026, 11, 16, 10);
    final bristolWeather = Completer<WeatherReading?>();
    WeatherReading readingFor(WeatherPlace place) => WeatherReading(
      place: place,
      snapshot: WeatherSnapshot(
        observedAt: now,
        temperatureC: place.name == 'Bristol' ? 12 : 29,
        apparentTemperatureC: place.name == 'Bristol' ? 10 : 33,
        windSpeedKmh: 8,
        precipitationProbability: 20,
        weatherCode: 2,
        isDay: true,
        sunrise: DateTime(now.year, now.month, now.day, 6),
        sunset: DateTime(now.year, now.month, now.day, 18),
        utcOffsetSeconds: place.name == 'Bristol' ? 0 : -4 * 60 * 60,
      ),
      fetchedAt: now,
      isCached: false,
    );
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
        weatherReadingProvider.overrideWith((ref) async {
          final preferences = await ref.watch(appPreferencesProvider.future);
          final place = decodeWeatherPlace(
            jsonDecode(preferences.weatherLocationJson!),
          )!;
          if (place.name == 'Bristol') return bristolWeather.future;
          return readingFor(place);
        }),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: TodayPage(
            selectedDay: CivilDate.fromDateTime(now),
            clock: () => now,
            onSelectedDateChanged: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Bridgetown · Partly cloudy'), findsOneWidget);
    expect(find.bySemanticsLabel('Weather location 1 of 2'), findsOneWidget);
    expect(find.textContaining('Local '), findsNothing);
    await tester.fling(find.text('Good Morning'), const Offset(-260, 0), 1000);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(find.text('Bristol · Updating weather'), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Semantics &&
            widget.properties.liveRegion == true &&
            widget.properties.label == 'Updating weather for Bristol',
      ),
      findsOneWidget,
    );
    bristolWeather.complete(readingFor(places.last));
    await tester.pumpAndSettle();

    final saved = await preferencesRepository.load();
    expect(saved.weatherLocationJson, contains('Bristol'));
    expect(find.text('Bristol · Partly cloudy'), findsOneWidget);
    expect(find.bySemanticsLabel('Weather location 2 of 2'), findsOneWidget);
    expect(find.textContaining('Local '), findsNothing);
    await tester.fling(
      find.text('Bristol · Partly cloudy'),
      const Offset(260, 0),
      1000,
    );
    await tester.pumpAndSettle();
    final switchedBack = await preferencesRepository.load();
    expect(switchedBack.weatherLocationJson, contains('Bridgetown'));
    expect(find.text('Bridgetown · Partly cloudy'), findsOneWidget);
    await tester.timedDrag(
      find.byKey(const ValueKey('today-weather-place-pager')),
      const Offset(-100, 0),
      const Duration(seconds: 2),
    );
    await tester.pumpAndSettle();
    final wrappedToLastPlace = await preferencesRepository.load();
    expect(wrappedToLastPlace.weatherLocationJson, contains('Bristol'));
    expect(find.text('Bristol · Partly cloudy'), findsOneWidget);
  });

  testWidgets('shows an active duty instead of an empty Next up panel', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final today = CivilDate.fromDateTime(DateTime.now());
    await ScheduleRepository(database).save(
      ScheduleItem(
        id: 'active-shift-today',
        kind: ScheduleKind.work,
        title: 'Synthetic active shift',
        startDate: today,
        workCategory: WorkCategory.shift,
        intervals: [
          EventInterval.sameDay(startMinute: 9 * 60, endMinute: 17 * 60),
        ],
      ),
    );
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: TodayPage(
            selectedDay: today,
            clock: () => DateTime(today.year, today.month, today.day, 12),
            onSelectedDateChanged: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Scheduled now'), findsOneWidget);
    expect(find.text('Synthetic active shift'), findsOneWidget);
    expect(find.text('ends in 5h'), findsOneWidget);
    expect(find.text('Nothing scheduled yet'), findsNothing);
  });

  testWidgets('Today distinguishes continuous work from a paused split gap', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    const day = CivilDate(2034, 3, 8);
    final shift = ScheduleItem(
      id: 'split-coverage',
      kind: ScheduleKind.work,
      title: 'Workshop coverage',
      timeZoneId: 'UTC',
      startDate: day,
      workCategory: WorkCategory.shift,
      intervals: [
        EventInterval.sameDay(startMinute: 480, endMinute: 660),
        EventInterval.sameDay(startMinute: 810, endMinute: 990),
      ],
    );
    await ScheduleRepository(database).save(shift);
    final sessions = WorkSessionRepository(database);
    DateTime at(int hour, int minute) => DateTime.utc(2034, 3, 8, hour, minute);
    final live = await sessions.startScheduled(shift, day, startedAt: at(8, 0));
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
      ],
    );
    addTearDown(container.dispose);
    Future<void> render(DateTime now) async {
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: TodayPage(
              selectedDay: day,
              clock: () => now,
              onSelectedDateChanged: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Workshop coverage'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }

    await render(at(13, 4));
    expect(find.text('Working'), findsOneWidget);
    expect(find.text('5h 4m worked · Outside roster · 3h scheduled left'), findsOneWidget);
    await sessions.pause(live.id, pausedAt: at(13, 4));
    await render(at(13, 20));
    expect(find.text('Paused'), findsOneWidget);
    expect(find.text('5h 4m worked · 3h scheduled left'), findsOneWidget);
    await sessions.resume(live.id, resumedAt: at(13, 30));
    await render(at(14, 0));
    expect(find.text('5h 34m worked · 2h 30m scheduled left'), findsOneWidget);
    await render(at(16, 45));
    expect(find.text('8h 19m worked · Outside roster'), findsOneWidget);
    expect(find.textContaining('scheduled left'), findsNothing);
  });

  testWidgets('an early-started shift shows Working after a fresh load', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final today = CivilDate.fromDateTime(DateTime.now());
    final shift = ScheduleItem(
      id: 'early-started-shift',
      kind: ScheduleKind.work,
      title: 'Synthetic early shift',
      startDate: today,
      workCategory: WorkCategory.shift,
      intervals: [
        EventInterval.sameDay(startMinute: 9 * 60, endMinute: 17 * 60),
      ],
    );
    await ScheduleRepository(database).save(shift);
    await WorkSessionRepository(database).startScheduled(
      shift,
      today,
      startedAt: DateTime.utc(today.year, today.month, today.day, 7, 30),
    );
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: TodayPage(
            selectedDay: today,
            clock: () => DateTime(today.year, today.month, today.day, 8),
            onSelectedDateChanged: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Working'), findsOneWidget);
    expect(find.text('Synthetic early shift'), findsOneWidget);
    expect(find.text('Next up'), findsNothing);
    expect(find.text('starts in 1h'), findsNothing);
    expect(find.textContaining('Available'), findsNothing);
  });

  testWidgets('Today realigns its minute timer after sleep', (tester) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
      ],
    );
    addTearDown(container.dispose);
    var now = DateTime(2026, 12, 22, 8);
    var ticks = 0;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: TodayPage(
            selectedDay: CivilDate.fromDateTime(now),
            clock: () => now,
            onClockTick: () => ticks++,
            onSelectedDateChanged: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Android can leave the Dart isolate running before the device sleeps.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    now = now.add(const Duration(minutes: 1));
    await tester.pump(const Duration(minutes: 1));
    final ticksWhilePaused = ticks;
    // Civil time can then advance while timer time is suspended.
    now = DateTime(2026, 12, 22, 12, 59, 59);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(ticksWhilePaused, 0, reason: 'Today should be idle while paused.');
    now = now.add(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(ticks, 1);
    now = now.add(const Duration(seconds: 59));
    await tester.pump(const Duration(seconds: 59));
    expect(ticks, 1, reason: 'The pre-sleep timer must be cancelled.');
  });

  testWidgets('Today refreshes an upcoming shift when it starts', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final today = CivilDate.fromDateTime(DateTime.now());
    await ScheduleRepository(database).save(
      ScheduleItem(
        id: 'upcoming-shift-today-refresh',
        kind: ScheduleKind.work,
        title: 'Synthetic shift crosses start time',
        startDate: today,
        workCategory: WorkCategory.shift,
        intervals: [
          EventInterval.sameDay(startMinute: 10 * 60, endMinute: 17 * 60),
        ],
      ),
    );
    var now = DateTime(today.year, today.month, today.day, 9, 59);
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: TodayPage(
            selectedDay: today,
            clock: () => now,
            onSelectedDateChanged: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Synthetic shift crosses start time'), findsOneWidget);
    expect(find.text('Scheduled now'), findsNothing);

    now = DateTime(today.year, today.month, today.day, 10, 1);
    await tester.pump(const Duration(minutes: 1));
    await tester.pumpAndSettle();

    expect(find.text('Scheduled now'), findsOneWidget);
    expect(find.text('Synthetic shift crosses start time'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a completed active shift leaves the Happening now panel', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final today = CivilDate.fromDateTime(DateTime.now());
    await ScheduleRepository(database).save(
      ScheduleItem(
        id: 'completed-active-shift-today',
        kind: ScheduleKind.work,
        title: 'Synthetic completed shift',
        startDate: today,
        isCompleted: true,
        workCategory: WorkCategory.shift,
        intervals: [
          EventInterval.sameDay(startMinute: 9 * 60, endMinute: 17 * 60),
        ],
      ),
    );
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: TodayPage(
            selectedDay: today,
            clock: () => DateTime(today.year, today.month, today.day, 12),
            onSelectedDateChanged: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Scheduled now'), findsNothing);
    expect(find.text('Synthetic completed shift'), findsOneWidget);
    expect(find.text('Completed'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an early-finished shift is not featured as Next up', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final today = CivilDate.fromDateTime(DateTime.now());
    final shift = ScheduleItem(
      id: 'synthetic-finished-before-rostered-start',
      kind: ScheduleKind.work,
      title: 'Early-finished synthetic shift',
      workCategory: WorkCategory.shift,
      startDate: today,
      intervals: [
        EventInterval.sameDay(startMinute: 9 * 60, endMinute: 17 * 60),
      ],
    );
    await ScheduleRepository(database).save(shift);
    await WorkOvertimeRepository(database).completeOccurrence(shift, today);
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: TodayPage(
            selectedDay: today,
            clock: () => DateTime(today.year, today.month, today.day, 2, 34),
            onSelectedDateChanged: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Next up'), findsNothing);
    expect(find.text('Early-finished synthetic shift'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Today recovers missing tracking without hiding the roster', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 900);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final now = DateTime(2034, 4, 5, 12);
    final today = CivilDate.fromDateTime(now);
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    await ScheduleRepository(database).save(
      ScheduleItem(
        id: 'counter',
        kind: ScheduleKind.work,
        title: 'Counter duty',
        startDate: today,
        workCategory: WorkCategory.shift,
        intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 900)],
      ),
    );
    var attempts = 0;
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          scheduleDatabaseProvider.overrideWith((_) => database),
          workSessionsProvider.overrideWith(
            (_) => attempts++ == 0
                ? Stream.error(StateError('offline'))
                : Stream.value(const []),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: Scaffold(
            body: TodayPage(
              selectedDay: today,
              clock: () => now,
              onSelectedDateChanged: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Could not load tracked time.'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Counter duty'),
      160,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Counter duty'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Retry').hitTestable(),
      -160,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Retry').hitTestable());
    await tester.pumpAndSettle();
    expect(attempts, 2);
    expect(find.text('Could not load tracked time.'), findsNothing);
    await tester.scrollUntilVisible(
      find.text('Counter duty'),
      160,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Scheduled now'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
  });

  testWidgets(
    'a completed active occurrence does not hide another active shift',
    (tester) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      final today = CivilDate.fromDateTime(DateTime.now());
      await ScheduleRepository(database).save(
        ScheduleItem(
          id: 'synthetic-still-active-shift',
          kind: ScheduleKind.work,
          title: 'Synthetic still active shift',
          startDate: today,
          workCategory: WorkCategory.shift,
          intervals: [
            EventInterval.sameDay(startMinute: 9 * 60, endMinute: 16 * 60),
          ],
        ),
      );
      await ScheduleRepository(database).save(
        ScheduleItem(
          id: 'synthetic-completed-overlap-shift',
          kind: ScheduleKind.work,
          title: 'Synthetic completed overlap shift',
          startDate: today,
          isCompleted: true,
          workCategory: WorkCategory.shift,
          intervals: [
            EventInterval.sameDay(startMinute: 10 * 60, endMinute: 17 * 60),
          ],
        ),
      );
      final container = ProviderContainer(
        overrides: [
          scheduleDatabaseProvider.overrideWith((ref) {
            ref.onDispose(database.close);
            return database;
          }),
          deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.light(),
            home: TodayPage(
              selectedDay: today,
              clock: () => DateTime(today.year, today.month, today.day, 12),
              onSelectedDateChanged: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Scheduled now'), findsOneWidget);
      expect(
        find.text('Synthetic still active shift'),
        findsOneWidget,
        reason: 'The active occurrence appears once in the Today agenda.',
      );
      final activeOccurrenceTile = tester
          .widgetList<ScheduleEventTile>(find.byType(ScheduleEventTile))
          .firstWhere((tile) => tile.item.id == 'synthetic-still-active-shift');
      expect(
        activeOccurrenceTile.key,
        ValueKey('synthetic-still-active-shift|$today'),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('uses Goodnight and the night sky for a local night time', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final today = CivilDate.fromDateTime(DateTime.now());
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: TodayPage(
            selectedDay: today,
            clock: () => DateTime(today.year, today.month, today.day, 21, 24),
            onSelectedDateChanged: (_) {},
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 1300));

    expect(find.text('Goodnight'), findsOneWidget);
    expect(find.text('Nothing scheduled today.'), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Semantics &&
            widget.properties.label ==
                'Night sky with a softly glowing crescent moon',
      ),
      findsOneWidget,
    );
    expect(find.text('Nothing planned tonight'), findsNothing);
    expect(TodayHero.isNightForHour(21), isTrue);
    expect(TodayHero.isNightForHour(20), isTrue);
    expect(TodayHero.isNightForHour(19), isTrue);
    expect(TodayHero.isNightForHour(17), isFalse);
  });

  testWidgets(
    'night weather keeps the compact Today layout and uses a moon icon',
    (tester) async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      final now = DateTime(2030, 4, 15, 19);
      final reading = WeatherReading(
        place: const WeatherPlace(
          name: 'Bridgetown',
          label: 'Bridgetown, Barbados',
          latitude: 13.1,
          longitude: -59.6,
        ),
        snapshot: WeatherSnapshot(
          observedAt: now,
          utcOffsetSeconds: now.timeZoneOffset.inSeconds,
          temperatureC: 26,
          apparentTemperatureC: 28,
          windSpeedKmh: 12,
          precipitationProbability: 20,
          weatherCode: 2,
          isDay: false,
          sunrise: DateTime(now.year, now.month, now.day, 5, 42),
          sunset: DateTime(now.year, now.month, now.day, 17, 31),
        ),
        fetchedAt: now,
        isCached: false,
      );
      final today = CivilDate.fromDateTime(now);
      final container = ProviderContainer(
        overrides: [
          scheduleDatabaseProvider.overrideWith((ref) {
            ref.onDispose(database.close);
            return database;
          }),
          deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
          appPreferencesProvider.overrideWith(
            (ref) async => const AppPreferences(weatherEnabled: true),
          ),
          weatherReadingProvider.overrideWith((ref) async => reading),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.light(),
            home: TodayPage(
              selectedDay: today,
              clock: () => DateTime(now.year, now.month, now.day, 19),
              onSelectedDateChanged: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Goodnight'), findsOneWidget);
      expect(find.text('Nothing scheduled today.'), findsOneWidget);
      expect(find.text('26°'), findsOneWidget);
      expect(find.byKey(const ValueKey('today-weather-moon')), findsOneWidget);
      expect(find.byKey(const ValueKey('today-weather-cloud')), findsOneWidget);
      final moonGlyph = tester.getRect(
        find.byKey(const ValueKey('today-weather-moon')),
      );
      final cloudGlyph = tester.getRect(
        find.byKey(const ValueKey('today-weather-cloud')),
      );
      expect(moonGlyph.overlaps(cloudGlyph), isTrue);
      expect(cloudGlyph.top, greaterThan(moonGlyph.top));
      expect(find.text('Bridgetown · Partly cloudy'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(TodayHero),
          matching: find.textContaining('Bridgetown ·'),
        ),
        findsOneWidget,
        reason: 'Day and night use the same compact weather layout.',
      );
    },
  );

  testWidgets('weather greeting uses the selected place local daylight', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final now = DateTime.utc(2026, 11, 17, 4, 23);
    final reading = WeatherReading(
      place: const WeatherPlace(
        name: 'Bristol',
        label: 'Bristol, United Kingdom',
        latitude: 51.45,
        longitude: -2.59,
      ),
      snapshot: WeatherSnapshot(
        observedAt: now,
        temperatureC: 12,
        apparentTemperatureC: 10,
        windSpeedKmh: 8,
        precipitationProbability: 0,
        weatherCode: 0,
        isDay: true,
        sunrise: DateTime(2026, 11, 17, 7, 30),
        sunset: DateTime(2026, 11, 17, 16, 20),
        utcOffsetSeconds: 4 * 60 * 60,
      ),
      fetchedAt: now,
      isCached: false,
    );
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
        appPreferencesProvider.overrideWith(
          (ref) async => const AppPreferences(weatherEnabled: true),
        ),
        weatherReadingProvider.overrideWith((ref) async => reading),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: TodayPage(
            selectedDay: CivilDate(2026, 11, 17),
            clock: () => now,
            onSelectedDateChanged: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Good Morning'), findsOneWidget);
    expect(find.byIcon(Icons.wb_sunny_rounded), findsOneWidget);
    expect(find.byIcon(Icons.dark_mode_rounded), findsNothing);
  });

  test('moon glow stays subtle and does not draw a light-mode disc', () {
    expect(TodayHero.moonGlowOpacity(isDark: false), 0);
    expect(TodayHero.moonGlowOpacity(isDark: true), lessThanOrEqualTo(.025));
  });

  testWidgets('today date opens its picker without arrows crossing the sky', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
      ],
    );
    addTearDown(container.dispose);
    final selectedDay = CivilDate.fromDateTime(DateTime.now());

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: TodayPage(
            selectedDay: selectedDay,
            onSelectedDateChanged: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final dateLabel =
        MaterialLocalizations.of(tester.element(find.byType(TodayPage)))
            .formatFullDate(
              DateTime(selectedDay.year, selectedDay.month, selectedDay.day),
            );
    expect(find.byTooltip('Previous day'), findsNothing);
    expect(find.byTooltip('Next day'), findsNothing);
    final dateButton = find.ancestor(
      of: find.text(dateLabel),
      matching: find.byType(TextButton),
    );
    final renderedDate = tester.renderObject<RenderParagraph>(
      find.text(dateLabel),
    );
    expect(
      renderedDate.didExceedMaxLines,
      isFalse,
      reason:
          'The Galaxy width must show the complete local date: '
          'paragraph=${renderedDate.size}, button=${tester.getSize(dateButton)}.',
    );
    expect(
      tester.getRect(dateButton).right,
      lessThan(
        tester.view.physicalSize.width / tester.view.devicePixelRatio * .8,
      ),
      reason: 'The date tap target must leave the painted sun area clear.',
    );
    await tester.tap(find.text(dateLabel));
    await tester.pumpAndSettle();
    expect(find.byType(DatePickerDialog), findsOneWidget);
  });

  testWidgets('completed deadline leaves today agenda but remains saved', (
    tester,
  ) async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    final today = CivilDate.fromDateTime(DateTime.now());
    final repository = ScheduleRepository(database);
    await repository.save(
      ScheduleItem(
        id: 'completed-study-deadline',
        kind: ScheduleKind.deadline,
        title: 'Completed synthetic assignment',
        startDate: today,
        intervals: const [],
        deadlineType: DeadlineType.assignment,
        isCompleted: true,
      ),
    );
    await repository.save(
      ScheduleItem(
        id: 'still-planned-work',
        kind: ScheduleKind.work,
        title: 'Still planned synthetic shift',
        startDate: today,
        intervals: [
          EventInterval.sameDay(startMinute: 9 * 60, endMinute: 17 * 60),
        ],
      ),
    );
    final container = ProviderContainer(
      overrides: [
        scheduleDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        deviceTimeZoneProvider.overrideWith((ref) => _TestTimeZone()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: TodayPage(
            selectedDay: today,
            clock: () => DateTime(today.year, today.month, today.day, 12),
            onSelectedDateChanged: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Completed synthetic assignment'), findsNothing);
    expect(find.text('Still planned synthetic shift'), findsOneWidget);
    expect(find.text('1 event'), findsOneWidget);
    expect(
      (await repository.getItems()).any(
        (item) => item.id == 'completed-study-deadline' && item.isCompleted,
      ),
      isTrue,
    );
  });
}
