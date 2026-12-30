import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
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

    Widget screen({Widget? summary, double scale = 1}) => MaterialApp(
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
                  hour: 14,
                  dateLabel: date,
                  isToday: true,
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

    testWidgets('enlarged greeting gets the full width above weather', (
      tester,
    ) async {
      await tester.pumpWidget(screen(summary: weather, scale: 2));
      final title = tester.getRect(find.text(greeting));
      final summary = tester.getRect(find.byKey(const ValueKey('temperature')));
      expect(summary.top, greaterThanOrEqualTo(title.bottom));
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
