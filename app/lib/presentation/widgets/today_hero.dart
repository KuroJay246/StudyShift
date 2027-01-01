import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../app_theme.dart';

/// Today identity, time-of-day greeting, date controls, and a restrained
/// local-time sky illustration inspired by the approved StudyShift concept.
class TodayHero extends StatefulWidget {
  const TodayHero({
    super.key,
    required this.greeting,
    required this.hour,
    required this.dateLabel,
    required this.isToday,
    required this.onChooseDay,
    required this.onToday,
    this.featuredContent,
    this.weatherPageKey,
    this.weatherSummary,
    this.weatherCaption,
    this.onWeatherSwipe,
    this.compact = false,
  });

  final String greeting;
  final int hour;
  final String dateLabel;
  final bool isToday;
  final VoidCallback onChooseDay;
  final VoidCallback onToday;
  final Widget? featuredContent;
  final Object? weatherPageKey;
  final Widget? weatherSummary;
  final Widget? weatherCaption;
  final ValueChanged<int>? onWeatherSwipe;
  final bool compact;

  static bool isNightForHour(int hour) => hour >= 19 || hour < 6;

  static List<Color> sunColorsForHour(int hour) => hour >= 17 && hour < 18
      ? const [Color(0xFFFFF1D0), Color(0xFFFFBE61), Color(0xFFF27A52)]
      : const [Color(0xFFFFF5C9), Color(0xFFFFD458), Color(0xFFFFA83D)];

  static const double sunHaloRadius = 32;
  static const double sunDiscRadius = 18;
  static const double sunRayOuterRadius = 28;
  // Anchor the sun/moon to the greeting even when the date wraps.
  static const double celestialCenterY = 38;

  static List<Color> sunColorsForPalette(
    int hour, {
    required Color featuredStart,
    required Color featuredEnd,
    required Color featuredWave,
  }) => sunColorsForHour(hour);

  /// Celestial bodies retain their natural palette; user themes tint the
  /// surrounding horizon and schedule surfaces, not the sun or moon itself.
  static Color moonColorForAppearance({required bool isDark}) =>
      isDark ? const Color(0xFFF3F6FF) : const Color(0xFFF2CC76);

  static Color moonOutlineColorForAppearance({required bool isDark}) =>
      isDark ? const Color(0xFF9AA8BF) : const Color(0xFF786038);

  /// Keep the greeting and date on calm space; the horizon ribbons crossed
  /// the date controls on compact Galaxy-sized layouts.
  static bool showsHorizonForTheme({required bool isDark}) => false;

  /// The live weather summary supplies its own condition icon. Keep the
  /// illustrated horizon off in that layout so it cannot visually collide
  /// with the weather summary or featured schedule card.
  static bool showsHorizonWithWeather({required bool isDark}) => false;

  /// Keeps the moon readable without a hard, full circular halo in light mode.
  static double moonGlowOpacity({required bool isDark}) => isDark ? .025 : 0;

  @override
  State<TodayHero> createState() => _TodayHeroState();
}

class _TodayHeroState extends State<TodayHero>
    with SingleTickerProviderStateMixin {
  late final AnimationController _glow = AnimationController(
    vsync: this,
    value: .5,
    duration: const Duration(milliseconds: 2600),
  );
  bool _reduceMotion = false;
  bool _stackHeader = false;
  bool get _showCelestial =>
      !widget.compact &&
      !_stackHeader &&
      widget.isToday &&
      widget.weatherSummary == null;
  double _weatherDragDistance = 0;
  bool _weatherDragHandled = false;
  int _weatherSwipeDirection = 1;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    // At enlarged sizes reserve the full line for the greeting and date.
    // The decorative sun and moon use the same space as inline weather.
    _stackHeader = MediaQuery.textScalerOf(context).scale(28) > 34;
    _syncSkyAnimation();
  }

  @override
  void didUpdateWidget(TodayHero oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncSkyAnimation();
  }

  void _syncSkyAnimation() {
    if (!_showCelestial || _reduceMotion) {
      _glow.stop();
      if (_glow.value != .5) _glow.value = .5;
    } else if (!_glow.isAnimating) {
      _glow.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _glow.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.compact) {
      return LayoutBuilder(
        builder: (context, constraints) {
          final sideBySide =
              constraints.maxWidth >= 640 &&
              MediaQuery.textScalerOf(context).scale(18) <= 24 &&
              widget.featuredContent != null;
          final header = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              _greeting(context),
              _dateControls(context, compact: true),
              if (widget.weatherCaption != null) ...[
                const SizedBox(height: 4),
                widget.weatherCaption!,
              ],
              if (widget.weatherSummary != null) ...[
                const SizedBox(height: 8),
                widget.weatherSummary!,
              ],
            ],
          );
          return Padding(
            padding: const EdgeInsets.only(top: 4),
            child: sideBySide
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        flex: 5,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [_header(context, header)],
                        ),
                      ),
                      const SizedBox(width: 16),
                      Expanded(flex: 7, child: widget.featuredContent!),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _header(context, header),
                      if (widget.featuredContent != null) ...[
                        const SizedBox(height: 4),
                        widget.featuredContent!,
                      ],
                    ],
                  ),
          );
        },
      );
    }

    // Keep status and retry controls below the date, in the same space used
    // by the forecast caption. Enlarged type needs its own temperature row.
    final inlineWeather = widget.weatherCaption != null && !_stackHeader;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        _header(
          context,
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              _greeting(context, inlineWeather: inlineWeather),
              const SizedBox(
                key: ValueKey('today-weather-swipe-gap'),
                height: 4,
              ),
              _dateControls(context, compact: !_showCelestial),
              if (!inlineWeather && widget.weatherSummary != null) ...[
                const SizedBox(height: 4),
                widget.weatherSummary!,
              ],
              if (widget.weatherCaption != null) ...[
                const SizedBox(height: 4),
                widget.weatherCaption!,
              ],
            ],
          ),
        ),
        if (widget.featuredContent != null) ...[
          const SizedBox(height: 8),
          widget.featuredContent!,
        ],
      ],
    );
  }

  Widget _header(BuildContext context, Widget content) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final night = TodayHero.isNightForHour(widget.hour);
    final rtl = Directionality.of(context) == TextDirection.rtl;
    // The first sliver starts one page margin below the viewport. Keep the
    // fade inside it so even a pure black theme meets the app bar smoothly.
    const skyBleed = 16.0;
    final scheme = Theme.of(context).colorScheme;
    final palette = Theme.of(context).extension<SchedulePalette>();
    final illustration = AnimatedBuilder(
      animation: _glow,
      builder: (context, _) => Semantics(
        label: _showCelestial
            ? night
                  ? 'Night sky with a softly glowing crescent moon'
                  : 'Sky with a softly glowing sun'
            : null,
        child: CustomPaint(
          painter: _TodaySkyPainter(
            isDark: dark,
            hour: widget.hour,
            showCelestial: _showCelestial,
            rtl: rtl,
            showHorizon: widget.weatherSummary == null
                ? TodayHero.showsHorizonForTheme(isDark: dark)
                : TodayHero.showsHorizonWithWeather(isDark: dark),
            glow: _glow.value,
            featuredStart: palette?.featuredStart ?? scheme.primary,
            featuredEnd: palette?.featuredEnd ?? scheme.primary,
            featuredWave: palette?.featuredWave ?? scheme.secondary,
          ),
        ),
      ),
    );
    // The sky belongs to the selected hour, independent of whether a
    // forecast is loading, unavailable or already on screen. Keep the
    // leading edge quiet for text and the warmer light at the trailing edge.
    final (zenith, middle, light) = switch (widget.hour) {
      >= 6 && < 10 =>
        dark
            ? (
                const Color(0xFF152637),
                const Color(0xFF392D37),
                const Color(0xFFFFAB65),
              )
            : (
                const Color(0xFFDCECF9),
                const Color(0xFFFFF0DB),
                const Color(0xFFFFB055),
              ),
      >= 10 && < 17 =>
        dark
            ? (
                const Color(0xFF10233E),
                const Color(0xFF113446),
                const Color(0xFF5DB9FC),
              )
            : (
                const Color(0xFFD0E9FD),
                const Color(0xFFE2F4FC),
                const Color(0xFFF8FCFF),
              ),
      >= 17 && < 21 =>
        dark
            ? (
                const Color(0xFF162341),
                const Color(0xFF362542),
                const Color(0xFFFF9563),
              )
            : (
                const Color(0xFFDDE3FA),
                const Color(0xFFFBE8E1),
                const Color(0xFFFF995F),
              ),
      _ =>
        dark
            ? (
                const Color(0xFF0C1831),
                const Color(0xFF19284B),
                const Color(0xFF91B7FA),
              )
            : (
                const Color(0xFFD8DDF5),
                const Color(0xFFE3EAFB),
                const Color(0xFFACBDF6),
              ),
    };
    final surface = Theme.of(context).scaffoldBackgroundColor;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(
          top: -skyBleed,
          left: -16,
          right: -16,
          child: IgnorePointer(
            child: DecoratedBox(
              key: const ValueKey('today-header-sky'),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    surface,
                    Color.lerp(surface, zenith, .62)!,
                    Color.lerp(surface, middle, .48)!,
                    surface,
                  ],
                  stops: const [0, .36, .58, 1],
                ),
              ),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    // Fade to the page surface before either horizontal edge.
                    // Keep the light behind the trailing sky at every text scale.
                    center: const AlignmentDirectional(.64, 0),
                    radius: .49,
                    // A continuous fade avoids a bright ring at the midpoint
                    // on Android while keeping the sky clear behind the text.
                    colors: [
                      light.withValues(alpha: dark ? .14 : .28),
                      light.withValues(alpha: 0),
                    ],
                  ),
                ),
                // Only the background extends above the greeting.
                child: Padding(
                  padding: const EdgeInsets.only(top: skyBleed),
                  child: illustration,
                ),
              ),
            ),
          ),
        ),
        // A small strip of stars sits above the text. Weather keeps the
        // only condition icon, including on narrow and large-text screens.
        if (!widget.compact &&
            widget.isToday &&
            (widget.hour < 6 || widget.hour >= 17))
          PositionedDirectional(
            top: -14,
            start: 0,
            end: 0,
            height: 24,
            child: IgnorePointer(
              child: CustomPaint(
                key: const ValueKey('today-twilight-stars'),
                painter: _TwilightStars(
                  rtl: rtl,
                  color: dark
                      ? const Color(0xFFFFEDCD)
                      : const Color(0xFF455B95),
                ),
              ),
            ),
          ),
        Padding(
          padding: EdgeInsets.only(top: widget.compact ? 0 : 12),
          child: _weatherSwipeTarget(_weatherPageTransition(content)),
        ),
      ],
    );
  }

  Widget _greeting(BuildContext context, {bool inlineWeather = false}) {
    final text = Theme.of(context).textTheme;
    final heading = Semantics(
      header: true,
      child: Text(
        widget.greeting,
        style: widget.compact ? text.titleLarge : text.headlineLarge,
      ),
    );
    if (widget.compact) return heading;
    if (widget.weatherSummary case final summary?) {
      final title = ConstrainedBox(
        constraints: const BoxConstraints(minHeight: kMinInteractiveDimension),
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          widthFactor: 1,
          heightFactor: 1,
          child: heading,
        ),
      );
      if (!inlineWeather) return title;
      // Stack at the natural width of the translated and scaled content.
      return OverflowBar(
        alignment: MainAxisAlignment.spaceBetween,
        overflowAlignment: OverflowBarAlignment.start,
        spacing: 8,
        overflowSpacing: 4,
        children: [title, summary],
      );
    }
    if (!_showCelestial) return heading;
    // Reserve the same trailing region as the date below the sun or moon.
    return Row(
      children: [
        Expanded(flex: 7, child: heading),
        const Spacer(flex: 3),
      ],
    );
  }

  Widget _weatherSwipeTarget(Widget child) {
    // A swipe can switch off Follow by selecting a fixed place. Never
    // interpret date navigation as a location change on a hidden forecast.
    if (!widget.isToday || widget.weatherSummary == null ||
        widget.onWeatherSwipe == null) {
      return child;
    }
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragStart: (_) {
        _weatherDragDistance = 0;
        _weatherDragHandled = false;
      },
      onHorizontalDragUpdate: (details) {
        if (_weatherDragHandled) return;
        _weatherDragDistance += details.primaryDelta ?? 0;
        if (_weatherDragDistance.abs() < 32) return;
        _weatherDragHandled = true;
        _weatherSwipeDirection = _weatherDragDistance < 0 ? 1 : -1;
        widget.onWeatherSwipe!(_weatherSwipeDirection);
      },
      child: child,
    );
  }

  Widget _weatherPageTransition(Widget child) {
    final pageKey = widget.weatherPageKey;
    if (pageKey == null) return child;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final incomingOffset = Offset(_weatherSwipeDirection.toDouble(), 0);
    return AnimatedSwitcher(
      duration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 220),
      reverseDuration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 180),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      layoutBuilder: (currentChild, previousChildren) => Stack(
        alignment: AlignmentDirectional.topStart,
        children: [...previousChildren, ?currentChild],
      ),
      transitionBuilder: (child, animation) {
        final startOffset = animation.status == AnimationStatus.reverse
            ? -incomingOffset
            : incomingOffset;
        final position = Tween<Offset>(
          begin: startOffset,
          end: Offset.zero,
        ).animate(animation);
        return FadeTransition(
          opacity: animation,
          child: SlideTransition(position: position, child: child),
        );
      },
      child: KeyedSubtree(key: ValueKey<Object>(pageKey), child: child),
    );
  }

  Widget _dateControls(BuildContext context, {bool compact = false}) {
    final dateButton = Align(
      alignment: AlignmentDirectional.centerStart,
      child: TextButton(
        onPressed: widget.onChooseDay,
        style: TextButton.styleFrom(
          alignment: AlignmentDirectional.centerStart,
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(vertical: 4),
        ),
        child: Text(
          widget.dateLabel,
          textAlign: TextAlign.start,
          style: Theme.of(context).textTheme.titleSmall?.copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
    return Row(
      children: [
        Expanded(flex: compact || !widget.isToday ? 1 : 7, child: dateButton),
        if (widget.isToday && !compact) const Spacer(flex: 3),
        if (!widget.isToday)
          TextButton(onPressed: widget.onToday, child: const Text('Today')),
      ],
    );
  }
}

class _TwilightStars extends CustomPainter {
  const _TwilightStars({required this.rtl, required this.color});

  final bool rtl;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final edge = math.min(320.0, size.width);
    Offset at(double fromEnd, double y) =>
        Offset(rtl ? fromEnd * edge : size.width - fromEnd * edge, y);
    final paint = Paint()..color = color.withValues(alpha: .58);
    for (final (x, y, radius) in const [
      (.04, 16.0, .9),
      (.15, 7.0, .7),
      (.24, 17.0, 1.2),
      (.32, 9.0, .8),
      (.48, 15.0, .65),
      (.67, 8.0, .7),
    ]) {
      canvas.drawCircle(at(x, y), radius, paint);
    }
    for (final (x, y, r) in const [(.1, 13.0, 4.6), (.4, 18.0, 2.7)]) {
      final star = Path()
        ..moveTo(0, -r)
        ..quadraticBezierTo(0, 0, r, 0)
        ..quadraticBezierTo(0, 0, 0, r)
        ..quadraticBezierTo(0, 0, -r, 0)
        ..quadraticBezierTo(0, 0, 0, -r)
        ..close();
      canvas.drawPath(
        star.shift(at(x, y)),
        paint..color = color.withValues(alpha: .91),
      );
    }
  }

  @override
  bool shouldRepaint(_TwilightStars oldDelegate) =>
      oldDelegate.color != color || oldDelegate.rtl != rtl;
}

class _TodaySkyPainter extends CustomPainter {
  const _TodaySkyPainter({
    required this.isDark,
    required this.hour,
    required this.showCelestial,
    required this.rtl,
    required this.showHorizon,
    required this.glow,
    required this.featuredStart,
    required this.featuredEnd,
    required this.featuredWave,
  });

  final bool isDark;
  final int hour;
  final bool showCelestial;
  final bool rtl;
  final bool showHorizon;
  final double glow;
  final Color featuredStart;
  final Color featuredEnd;
  final Color featuredWave;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    final isNight = TodayHero.isNightForHour(hour);
    final celestialCenter = Offset(
      size.width * (rtl ? .18 : .82),
      TodayHero.celestialCenterY,
    );
    final sunColors = TodayHero.sunColorsForPalette(
      hour,
      featuredStart: featuredStart,
      featuredEnd: featuredEnd,
      featuredWave: featuredWave,
    );
    final moonColor = TodayHero.moonColorForAppearance(isDark: isDark);
    final celestialColor = isNight ? moonColor : sunColors[1];
    final pulse = math.sin(glow * math.pi);
    if (showCelestial) {
      canvas.save();
      canvas.translate(celestialCenter.dx, celestialCenter.dy);
      canvas.scale(1 + pulse * (isNight ? .018 : .024));
      if (isNight) {
        final glowOpacity = TodayHero.moonGlowOpacity(isDark: isDark);
        if (glowOpacity > 0) {
          const glowRadius = 26.0;
          canvas.drawCircle(
            Offset.zero,
            glowRadius,
            Paint()
              ..shader =
                  RadialGradient(
                    colors: [
                      celestialColor.withValues(alpha: glowOpacity),
                      celestialColor.withValues(alpha: 0),
                    ],
                    stops: const [0, 1],
                  ).createShader(
                    Rect.fromCircle(center: Offset.zero, radius: glowRadius),
                  ),
          );
        }
      } else {
        canvas.drawCircle(
          Offset.zero,
          TodayHero.sunHaloRadius,
          Paint()
            ..shader =
                RadialGradient(
                  colors: [
                    celestialColor.withValues(
                      alpha: (isDark ? .16 : .12) + pulse * .04,
                    ),
                    celestialColor.withValues(alpha: .04),
                    celestialColor.withValues(alpha: 0),
                  ],
                  stops: const [0, .58, 1],
                ).createShader(
                  Rect.fromCircle(
                    center: Offset.zero,
                    radius: TodayHero.sunHaloRadius,
                  ),
                ),
        );
      }
      if (!isNight) {
        final rayPaint = Paint()
          ..color = sunColors[1].withValues(
            alpha: (isDark ? .62 : .72) + pulse * .1,
          )
          ..strokeWidth = 2
          ..strokeCap = StrokeCap.round;
        for (var index = 0; index < 8; index++) {
          final angle = index * math.pi / 4;
          final inner = Offset(math.cos(angle) * 22, math.sin(angle) * 22);
          final outer = Offset(
            math.cos(angle) * TodayHero.sunRayOuterRadius,
            math.sin(angle) * TodayHero.sunRayOuterRadius,
          );
          canvas.drawLine(inner, outer, rayPaint);
        }
      }
      if (isNight) {
        // Cut through to the gradient, including the outline, instead of
        // painting a flat disc in the page's surface color.
        canvas.clipPath(
          Path()
            ..fillType = PathFillType.evenOdd
            ..addRect(const Rect.fromLTRB(-48, -48, 48, 48))
            ..addOval(
              Rect.fromCircle(center: const Offset(12, -10), radius: 18),
            ),
        );
        canvas.drawCircle(
          Offset.zero,
          22,
          Paint()
            ..color = TodayHero.moonOutlineColorForAppearance(isDark: isDark)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.2,
        );
      }
      canvas.drawCircle(
        Offset.zero,
        isNight ? 22 : TodayHero.sunDiscRadius,
        Paint()
          ..shader =
              RadialGradient(
                colors: isNight
                    ? [
                        Color.lerp(
                          moonColor,
                          Colors.white,
                          isDark ? .18 : .04,
                        )!,
                        moonColor,
                      ]
                    : sunColors,
              ).createShader(
                Rect.fromCircle(
                  center: Offset.zero,
                  radius: isNight ? 22 : TodayHero.sunDiscRadius,
                ),
              ),
      );
      if (isNight) {
        for (final star in const [
          Offset(-34, -16),
          Offset(32, 21),
          Offset(-25, 30),
        ]) {
          canvas.drawCircle(
            star,
            1.4,
            Paint()..color = featuredWave.withValues(alpha: .4 + pulse * .3),
          );
        }
      }
      canvas.restore();
    }

    if (!showHorizon || !TodayHero.showsHorizonForTheme(isDark: isDark)) {
      canvas.restore();
      return;
    }

    // Paint two broad, closed horizon ribbons behind the featured card. Keep
    // their upper and lower contours separate so they read as soft hills,
    // rather than thin crossing strokes or filled wedges around the card.
    // The scene sits in a tall card stack, so anchor the horizon to a bounded
    // header-sized space instead of stretching it across the full card.
    final horizonHeight = math.min(size.height, 350.0);
    final waveLeft = -size.width * .18;
    final waveRight = size.width * 1.18;
    final backWave = Path()
      ..moveTo(waveLeft, horizonHeight * .56)
      ..cubicTo(
        size.width * .20,
        horizonHeight * .48,
        size.width * .70,
        horizonHeight * .64,
        waveRight,
        horizonHeight * .50,
      )
      ..cubicTo(
        size.width * .86,
        horizonHeight * .62,
        size.width * .18,
        horizonHeight * .76,
        waveLeft,
        horizonHeight * .70,
      )
      ..close();
    canvas.drawPath(
      backWave,
      Paint()
        ..shader =
            LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                featuredWave.withValues(alpha: .13),
                featuredEnd.withValues(alpha: .035),
              ],
            ).createShader(
              Rect.fromLTWH(
                0,
                horizonHeight * .48,
                size.width,
                horizonHeight * .28,
              ),
            ),
    );

    final frontWave = Path()
      ..moveTo(waveLeft, horizonHeight * .72)
      ..cubicTo(
        size.width * .20,
        horizonHeight * .62,
        size.width * .72,
        horizonHeight * .82,
        waveRight,
        horizonHeight * .66,
      )
      ..cubicTo(
        size.width * .78,
        horizonHeight * .78,
        size.width * .16,
        horizonHeight * .90,
        waveLeft,
        horizonHeight * .86,
      )
      ..close();
    canvas.drawPath(
      frontWave,
      Paint()
        ..shader =
            LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                featuredWave.withValues(alpha: .085),
                featuredWave.withValues(alpha: .025),
              ],
            ).createShader(
              Rect.fromLTWH(
                0,
                horizonHeight * .62,
                size.width,
                horizonHeight * .30,
              ),
            ),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _TodaySkyPainter oldDelegate) =>
      oldDelegate.isDark != isDark ||
      oldDelegate.hour != hour ||
      oldDelegate.showCelestial != showCelestial ||
      oldDelegate.rtl != rtl ||
      oldDelegate.showHorizon != showHorizon ||
      oldDelegate.glow != glow ||
      oldDelegate.featuredStart != featuredStart ||
      oldDelegate.featuredEnd != featuredEnd ||
      oldDelegate.featuredWave != featuredWave;
}
