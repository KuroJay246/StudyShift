import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/presentation/app_theme.dart';
import 'package:shift_study/presentation/widgets/today_hero.dart';

void main() {
  group('Today header layout', () {
    const date = 'Wednesday, September 10, 2031';
    const greeting = 'Good Afternoon';
    const weather = SizedBox(
      key: ValueKey('temperature'),
      width: 124,
      height: 48,
    );

    Widget screen({
      Widget? summary,
      double scale = 1,
      bool isToday = true,
      ValueChanged<int>? onWeatherSwipe,
      TextDirection direction = TextDirection.ltr,
      int hour = 14,
    }) => MaterialApp(
      builder: (_, child) =>
          Directionality(textDirection: direction, child: child!),
      home: Scaffold(
        body: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(scale)),
          child: SingleChildScrollView(
            child: SizedBox(
              width: 320,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: TodayHero(
                  greeting: greeting,
                  hour: hour,
                  dateLabel: date,
                  isToday: isToday,
                  onWeatherSwipe: onWeatherSwipe,
                  onChooseDay: () {},
                  onToday: () {},
                  weatherSummary: summary,
                ),
              ),
            ),
          ),
        ),
      ),
    );

    testWidgets('a date without weather cannot change the forecast area', (
      tester,
    ) async {
      final swipes = <int>[];
      await tester.pumpWidget(
        screen(isToday: false, onWeatherSwipe: swipes.add),
      );
      await tester.drag(find.text(greeting), const Offset(-110, 0));
      await tester.pumpAndSettle();
      expect(swipes, isEmpty);

      await tester.pumpWidget(
        screen(summary: weather, onWeatherSwipe: swipes.add),
      );
      await tester.drag(find.text(greeting), const Offset(-110, 0));
      await tester.pumpAndSettle();
      expect(swipes, [1]);
    });

    testWidgets('sun and moon stay beside the greeting in both directions', (
      tester,
    ) async {
      for (final direction in TextDirection.values) {
        await tester.pumpWidget(
          screen(
            direction: direction,
            hour: direction == TextDirection.ltr ? 14 : 21,
          ),
        );
        final art = find.descendant(
          of: find.byKey(const ValueKey('today-header-sky')),
          matching: find.byType(CustomPaint),
        );
        final bounds = tester.getRect(art);
        final x = bounds.width * (direction == TextDirection.rtl ? .18 : .82);
        expect(art, paints..translate(x: x, y: TodayHero.celestialCenterY));
        final center = bounds.topLeft + Offset(x, TodayHero.celestialCenterY);
        final title = tester.getRect(find.text(greeting));
        expect(center.dy, inInclusiveRange(title.top, title.bottom));
        expect(
          Rect.fromCircle(
            center: center,
            radius: TodayHero.sunHaloRadius,
          ).overlaps(title),
          isFalse,
        );
      }
    });

    testWidgets('greeting and date share the agenda edge and clear the sun', (
      tester,
    ) async {
      await tester.pumpWidget(screen());
      final title = tester.getRect(find.text(greeting));
      final label = tester.getRect(find.text(date));
      expect(title.left, 16);
      expect(label.left, title.left);
      expect(
        title.right,
        lessThanOrEqualTo(320 * .82 - TodayHero.sunHaloRadius),
      );
      expect(
        tester.getSize(find.byType(TextButton)).height,
        greaterThanOrEqualTo(48),
      );
    });

    testWidgets('enlarged Today text reclaims the decorative sky column', (
      tester,
    ) async {
      await tester.pumpWidget(screen());
      for (final scale in [1.3, 2.0]) {
        for (final direction in TextDirection.values) {
          await tester.pumpWidget(screen(scale: scale, direction: direction));
          await tester.pump(const Duration(milliseconds: 300));
          for (final value in [greeting, date]) {
            final label = tester.renderObject<RenderParagraph>(find.text(value));
            expect(label.constraints.maxWidth, closeTo(320 - 2 * 16, 1));
          }
          expect(tester.binding.transientCallbackCount, 0);
          expect(tester.takeException(), isNull);
        }
      }
    });

    testWidgets('weather state changes keep date and agenda anchored', (
      tester,
    ) async {
      await tester.runAsync(() async {
        final inter = FontLoader('Inter')
          ..addFont(rootBundle.load('assets/fonts/Inter.ttf'));
        await inter.load();
      });
      const agenda = ValueKey('agenda');
      const retry = 'Weather unavailable · Current area';
      for (final scale in [1.0, 2.0]) {
        Future<(double, double)> measure(bool ready) async {
          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.dark(),
              home: Scaffold(
                body: MediaQuery(
                  data: MediaQueryData(textScaler: TextScaler.linear(scale)),
                  child: SingleChildScrollView(
                    child: SizedBox(
                      width: 328,
                      child: TodayHero(
                        greeting: 'Good Morning',
                        hour: 8,
                        dateLabel: date,
                        isToday: true,
                        onChooseDay: () {},
                        onToday: () {},
                        weatherSummary: ready
                            ? const SizedBox(width: 80, height: 48)
                            : TextButton.icon(
                                onPressed: () {},
                                icon: const Icon(Icons.cloud_off_outlined),
                                label: const Text(retry),
                              ),
                        weatherCaption: ready
                            ? const SizedBox(height: 48, child: Text('Clear'))
                            : null,
                        featuredContent: const SizedBox(
                          key: agenda,
                          height: 64,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final day = tester.getRect(find.text(date));
          final status = tester.getRect(find.text(ready ? 'Clear' : retry));
          final schedule = tester.getRect(find.byKey(agenda));
          expect(status.top, greaterThanOrEqualTo(day.bottom));
          expect(status.bottom, lessThanOrEqualTo(schedule.top));
          expect(tester.takeException(), isNull);
          return (day.top, schedule.top);
        }

        final unavailable = await measure(false);
        final available = await measure(true);
        expect(available.$1, unavailable.$1);
        if (scale == 1) expect(available.$2, unavailable.$2);
      }
    });

    testWidgets('enlarged greeting gets the full width above weather', (
      tester,
    ) async {
      await tester.pumpWidget(screen(summary: weather, scale: 2));
      final title = tester.getRect(find.text(greeting));
      final summary = tester.getRect(find.byKey(const ValueKey('temperature')));
      expect(summary.top, greaterThanOrEqualTo(title.bottom));
      expect(tester.takeException(), isNull);
    });

    testWidgets('weather retry never splits the morning greeting on phones', (
      tester,
    ) async {
      await tester.runAsync(() async {
        final inter = FontLoader('Inter')
          ..addFont(rootBundle.load('assets/fonts/Inter.ttf'));
        await inter.load();
      });
      const morning = 'Good Morning';
      const error = 'Weather unavailable · Current area';
      var retries = 0;
      for (final width in [320.0, 360.0, 390.0, 720.0]) {
        final compact = width == 720;
        for (final scale in [1.0, 2.0]) {
          await tester.pumpWidget(
            MaterialApp(
              theme: scale == 1 ? AppTheme.light() : AppTheme.dark(),
              home: Scaffold(
                body: MediaQuery(
                  data: MediaQueryData(textScaler: TextScaler.linear(scale)),
                  child: SingleChildScrollView(
                    child: SizedBox(
                      width: width,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: TodayHero(
                          greeting: morning,
                          compact: compact,
                          featuredContent: const SizedBox(
                            key: ValueKey('featured'),
                            height: 60,
                            width: double.infinity,
                          ),
                          hour: 8,
                          dateLabel: date,
                          isToday: true,
                          onChooseDay: () {},
                          onToday: () {},
                          weatherPageKey: 'test-area',
                          weatherSummary: TextButton.icon(
                            onPressed: () => retries++,
                            icon: const Icon(Icons.cloud_off_outlined),
                            label: const Text(error),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final title = find.text(morning);
          final paragraph = tester.renderObject<RenderParagraph>(title);
          final sky = tester.getRect(
            find.byKey(const ValueKey('today-header-sky')),
          );
          final card = tester.getRect(find.byKey(const ValueKey('featured')));
          expect(sky.overlaps(card), isFalse);
          expect(sky.contains(tester.getCenter(title)), isTrue);
          expect(sky.contains(tester.getCenter(find.text(error))), isTrue);
          expect(sky.contains(tester.getCenter(find.text(date))), isTrue);
          for (final word in RegExp(r'\S+').allMatches(morning)) {
            expect(
              paragraph.getBoxesForSelection(
                TextSelection(baseOffset: word.start, extentOffset: word.end),
              ),
              hasLength(1),
            );
          }
          expect(
            tester.getRect(find.text(error)).top,
            greaterThanOrEqualTo(tester.getRect(title).bottom),
          );
          final before = retries;
          await tester.tap(find.text(error));
          await tester.pumpAndSettle();
          expect(retries, before + 1);
          expect(tester.takeException(), isNull);
        }
      }
    });

    testWidgets('twilight remains legible across weather states', (
      tester,
    ) async {
      final theme = AppTheme.dark();
      Future<List<Color>> skyAt(int hour, Widget? summary) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: Scaffold(
              body: TodayHero(
                greeting: 'Good Evening',
                hour: hour,
                dateLabel: date,
                isToday: true,
                weatherSummary: summary,
                onChooseDay: () {},
                onToday: () {},
              ),
            ),
          ),
        );
        final box = tester.widget<DecoratedBox>(
          find.byKey(const ValueKey('today-header-sky')),
        );
        final gradient = (box.decoration as BoxDecoration).gradient!;
        expect(
          find.byKey(const ValueKey('today-twilight-stars')),
          hour >= 17 || hour < 6 ? findsOneWidget : findsNothing,
        );
        final tint = (box.child! as DecoratedBox).decoration as BoxDecoration;
        // The sky meets the page surface above and below the greeting.
        final glow = tint.gradient! as RadialGradient;
        final center = glow.center.resolve(TextDirection.ltr);
        expect(center.y.abs() + glow.radius * 2, lessThanOrEqualTo(1));
        // The intermediate radial stop produced a dotted ring on Android.
        expect(glow.colors, hasLength(2));
        expect(glow.colors.first.a, greaterThan(0));
        expect(glow.colors.last.a, 0);
        expect(gradient.colors.first, theme.scaffoldBackgroundColor);
        expect(gradient.colors.last, theme.scaffoldBackgroundColor);
        return [
          for (final color in gradient.colors)
            Color.alphaBlend(tint.gradient!.colors.first, color),
        ];
      }

      final dusk = await skyAt(18, null);
      expect(dusk.any((color) => color.a == 1), isTrue);
      for (final status in [
        const Text('Loading weather'),
        const Text('Weather unavailable'),
        weather,
      ]) {
        expect(await skyAt(18, status), dusk);
      }
      expect(await skyAt(22, weather), isNot(dusk));
      expect(await skyAt(8, weather), isNot(dusk));
      for (final color in dusk) {
        final background = Color.alphaBlend(
          color,
          theme.scaffoldBackgroundColor,
        );
        final foreground = theme.colorScheme.onSurfaceVariant;
        expect(
          (foreground.computeLuminance() + .05) /
              (background.computeLuminance() + .05),
          greaterThanOrEqualTo(4.5),
        );
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('replacing the sky with weather stops its animation', (
      tester,
    ) async {
      await tester.pumpWidget(screen());
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpWidget(screen(summary: weather));
      await tester.pump();
      expect(tester.binding.transientCallbackCount, 0);
    });
  });

  testWidgets('weather swipe does not intercept the featured schedule card', (
    tester,
  ) async {
    var weatherSwipes = 0;
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: child!,
        ),
        home: Scaffold(
          body: SingleChildScrollView(
            child: TodayHero(
              greeting: 'Good Morning',
              hour: 9,
              dateLabel: 'Monday, November 23, 2026',
              isToday: true,
              onChooseDay: () {},
              onToday: () {},
              weatherPageKey: 'synthetic-place',
              weatherSummary: const SizedBox(
                key: ValueKey('weather-summary'),
                width: 96,
                height: 48,
              ),
              onWeatherSwipe: (_) => weatherSwipes++,
              featuredContent: const SizedBox(
                key: ValueKey('featured-schedule-card'),
                height: 110,
                child: Card(child: Center(child: Text('Next up'))),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.fling(
      find.byKey(const ValueKey('featured-schedule-card')),
      const Offset(-140, 0),
      900,
    );
    await tester.pump();

    expect(weatherSwipes, 0);
  });
}
