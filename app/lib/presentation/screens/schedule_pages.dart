export '../weather_condition_icon.dart'
    show weatherIconFor, weatherIconColorFor, greetingForWeather;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;

import 'hour_reconciliation_page.dart';
import '../widgets/guide_highlight.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'dart:async';
import 'dart:convert';

import '../../application/dependencies.dart';
import '../../application/day_availability.dart';
import '../../domain/schedule.dart';
import '../../domain/pay_period.dart';
import '../widgets/pay_period_picker.dart';
import '../../domain/planner_personalization.dart';
import '../../domain/schedule_engine.dart';
import '../../domain/tracked_roster.dart';
import '../../domain/work_details_text.dart';
import '../../domain/work_overtime.dart';
import '../../domain/work_session.dart';
import '../../domain/work_session_projection.dart';
import '../../domain/work_directory_preferences.dart';
import '../../data/preferences_repository.dart';
import '../../data/weather_repository.dart';
import '../../platform/approximate_location_bridge.dart' show InvalidWeatherFix;
import '../app_theme.dart' show SchedulePalette;
import '../../data/open_meteo_weather_service.dart';
import '../design/studyshift_spacing.dart';
import '../schedule_format.dart';
import '../study_terminology.dart';
import '../weather_condition_icon.dart';
import '../motion.dart';
import '../widgets/calendar_conflict_summary.dart';
import '../widgets/schedule_event_tile.dart';
import '../widgets/schedule_details_sheet.dart';
import '../widgets/shift_icon.dart';
import '../widgets/today_hero.dart';
import '../widgets/week_grid.dart';
import 'academic_terms_page.dart';
import 'event_editor_page.dart';
import 'work_code_legend_page.dart';
import 'work_hours_page.dart';
import 'weather_settings_page.dart';

String greetingForLocalHour(int hour) =>
    greetingForWeather(localHour: hour, isDay: null);

String _hoursLabel(int minutes) {
  final hours = minutes ~/ 60;
  final remainingMinutes = minutes % 60;
  if (remainingMinutes == 0) return '${hours}h';
  if (hours == 0) return '${remainingMinutes}m';
  return '${hours}h ${remainingMinutes}m';
}

class TodayPage extends ConsumerStatefulWidget {
  const TodayPage({
    super.key,
    required this.selectedDay,
    required this.onSelectedDateChanged,
    this.mode = ScheduleMode.workAndSchool,
    this.onAdd,
    this.onClockTick,
    this.clock,
  });

  final CivilDate selectedDay;
  final ValueChanged<CivilDate> onSelectedDateChanged;
  final ScheduleMode mode;
  final VoidCallback? onAdd;
  final VoidCallback? onClockTick;
  final DateTime Function()? clock;

  @override
  ConsumerState<TodayPage> createState() => _TodayPageState();
}

class _TodayPageState extends ConsumerState<TodayPage>
    with WidgetsBindingObserver {
  static const _weatherRefreshInterval = Duration(minutes: 15);

  CivilDate get selectedDay => widget.selectedDay;
  ValueChanged<CivilDate> get onSelectedDateChanged =>
      widget.onSelectedDateChanged;
  DateTime Function()? get clock => widget.clock;

  Timer? _clockRefresh;
  bool _weatherVisible = false;
  DateTime? _lastWeatherRefreshAttempt;
  WeatherPlace? _pendingWeatherPlace;

  static bool _sameWeatherPlace(WeatherPlace first, WeatherPlace second) =>
      first.latitude.toStringAsFixed(4) == second.latitude.toStringAsFixed(4) &&
      first.longitude.toStringAsFixed(4) == second.longitude.toStringAsFixed(4);

  static WeatherPlace? _savedWeatherPlace(AppPreferences? preferences) {
    final encoded = preferences?.weatherLocationJson;
    if (encoded == null) return null;
    try {
      return decodeWeatherPlace(jsonDecode(encoded));
    } on FormatException {
      return null;
    }
  }

  void _selectWeatherPlace(WeatherPlace place) {
    setState(() => _pendingWeatherPlace = place);
    unawaited(_persistWeatherPlace(place));
  }

  Future<void> _persistWeatherPlace(WeatherPlace place) async {
    final container = ProviderScope.containerOf(context, listen: false);
    try {
      await container
          .read(preferencesRepositoryProvider)
          .setWeatherLocation(jsonEncode(encodeWeatherPlace(place)));
      container.invalidate(appPreferencesProvider);
    } on Object {
      if (!mounted || _pendingWeatherPlace != place) return;
      setState(() => _pendingWeatherPlace = null);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Could not save this weather location. Swipe to try again.',
          ),
        ),
      );
    }
  }

  DateTime _now() => clock?.call() ?? DateTime.now();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scheduleClockRefresh();
  }

  void _scheduleClockRefresh() {
    final state = WidgetsBinding.instance.lifecycleState;
    if (state == AppLifecycleState.hidden || state == AppLifecycleState.paused) {
      return;
    }
    final now = _now();
    final delay =
        const Duration(minutes: 1) -
        Duration(
          seconds: now.second,
          milliseconds: now.millisecond,
          microseconds: now.microsecond,
        );
    _clockRefresh = Timer(delay, () {
      if (!mounted) return;
      widget.onClockTick?.call();
      _refreshWeatherIfDue();
      setState(() {});
      _scheduleClockRefresh();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden || state == AppLifecycleState.paused) {
      // Native reminders and widgets refresh separately from the Today UI.
      _clockRefresh?.cancel();
      return;
    }
    if (state == AppLifecycleState.resumed && mounted) {
      // A timer armed before sleep can miss the next wall-clock minute.
      _clockRefresh?.cancel();
      _scheduleClockRefresh();
      if (ref.read(appPreferencesProvider).value?.weatherFollowLocation == true) {
        // The weather provider refreshes a moving forecast on every resume.
        _lastWeatherRefreshAttempt = _now();
      } else {
        _refreshWeatherIfDue();
      }
      setState(() {});
    }
  }

  void _refreshWeatherIfDue() {
    if (!_weatherVisible) return;
    final prefs = ref.read(appPreferencesProvider).value;
    // Clock ticks may update fixed forecasts, never request a movement fix.
    if (prefs?.weatherEnabled != true || prefs?.weatherFollowLocation == true) {
      return;
    }
    final now = _now();
    final lastAttempt = _lastWeatherRefreshAttempt;
    if (lastAttempt == null) {
      _lastWeatherRefreshAttempt = now;
      return;
    }
    // Rebase a future timestamp after a wall-clock correction. The next
    // refresh still observes the normal interval from the corrected time.
    final elapsed = now.difference(lastAttempt);
    if (!elapsed.isNegative && elapsed < _weatherRefreshInterval) return;
    _invalidateWeatherReading();
  }

  void _invalidateWeatherReading() {
    _lastWeatherRefreshAttempt = _now();
    _reloadWeather(ref);
  }

  // A moving forecast belongs to the last fix. Keep fixed-place weather
  // visible during refresh, but never label an earlier area as current.
  void _reloadWeather(WidgetRef target) {
    target.invalidate(
      weatherReadingProvider,
      asReload:
          target.read(appPreferencesProvider).value?.weatherFollowLocation ==
          true,
    );
  }

  Future<void> _refreshToday() async {
    try {
      final refreshedSchedule = ref.refresh(scheduleItemsProvider.future);
      await refreshedSchedule;
      if (!mounted) return;
      final preferences = await ref.read(appPreferencesProvider.future);
      if (!mounted || !_weatherVisible || preferences.weatherEnabled != true) return;
      _invalidateWeatherReading();
      await ref.read(weatherReadingProvider.future);
    } on Object {
      // The individual providers surface their own retry states.
    }
  }

  @override
  void dispose() {
    _clockRefresh?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _chooseDay(BuildContext context) async {
    final selected = await showDatePicker(
      context: context,
      initialDate: DateTime(
        selectedDay.year,
        selectedDay.month,
        selectedDay.day,
      ),
      firstDate: DateTime(1900),
      lastDate: DateTime(2100),
    );
    if (selected != null) {
      onSelectedDateChanged(CivilDate.fromDateTime(selected));
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = ref.watch(scheduleItemsProvider);
    final sessions = ref.watch(workSessionsProvider);
    final sessionData = sessions.asData;
    final workSessions = sessionData?.value ?? const <WorkSession>[];
    final preferences = ref.watch(appPreferencesProvider).value;
    return items.when(
      loading: () => const _PageLoading(),
      error: (_, _) => _PageError(
        onRetry: () => ref.invalidate(scheduleItemsProvider),
      ),
      data: (allItems) {
        final compactLayout = MediaQuery.sizeOf(context).height < 500;
        final now = clock?.call() ?? DateTime.now();
        final today = CivilDate.fromDateTime(now);
        final isToday = selectedDay == today;
        _weatherVisible = isToday && TickerMode.valuesOf(context).enabled &&
            preferences?.weatherEnabled == true;
        if (_weatherVisible) {
          _lastWeatherRefreshAttempt ??= now;
        } else {
          _lastWeatherRefreshAttempt = null;
        }
        final queries = ref.read(scheduleQueriesProvider);
        final occurrences = queries.forDay(allItems, selectedDay);
        final analysis = queries.analyzeRange(
          allItems,
          selectedDay,
          selectedDay,
        );
        final conflictedIds = <String>{
          for (final conflict in analysis.conflicts) ...[
            conflict.first.item.id,
            conflict.second.item.id,
          ],
        };
        final issuesById = <String, List<ScheduleTimeIssue>>{};
        for (final issue in analysis.timeIssues) {
          (issuesById[issue.occurrence.item.id] ??= []).add(issue);
        }
        final use24 = preferenceUses24Hour(preferences, context);
        final weatherPreferences = preferences;
        final weatherReading = _weatherVisible
            ? ref.watch(weatherReadingProvider)
            : const AsyncData<WeatherReading?>(null);
        final adjustments = ref.watch(workOvertimeAdjustmentsProvider);
        final overtimeAdjustments =
            adjustments.asData?.value ?? const <WorkOvertimeAdjustment>[];
        final missingWorkData = (sessions.hasError || adjustments.hasError) &&
            occurrences.any((entry) =>
                entry.item.kind == ScheduleKind.work && !entry.item.isDayOff);
        final completedOccurrenceKeys = {
          for (final session in workSessions)
            if (session.isCompleted && session.scheduleItemId != null)
              '${session.scheduleItemId}|${session.occurrenceDate}',
          for (final item in allItems)
            if (item.isCompleted) '${item.id}|${item.startDate}',
          for (final adjustment in overtimeAdjustments)
            if (adjustment.isCompleted)
              '${adjustment.shiftItemId}|${adjustment.occurrenceDate}',
        };
        bool isCompletedOccurrence(EventOccurrence occurrence) =>
            occurrence.item.isCompleted ||
            completedOccurrenceKeys.contains(
              '${occurrence.item.id}|${occurrence.date}',
            );
        WorkSession? sessionFor(EventOccurrence occurrence) {
          for (final session in workSessions) {
            if (session.scheduleItemId == occurrence.item.id &&
                session.occurrenceDate == occurrence.date) {
              return session;
            }
          }
          return null;
        }

        final workingOccurrence = occurrences
            .cast<EventOccurrence?>()
            .firstWhere(
              (occurrence) =>
                  occurrence != null &&
                  !isCompletedOccurrence(occurrence) &&
                  (sessionFor(occurrence)?.isActive == true ||
                      sessionFor(occurrence)?.isPaused == true),
              orElse: () => null,
            );
        final activeEntries = queries
            .currentlyHappeningEntries(allItems, now)
            .where((entry) => !isCompletedOccurrence(entry.occurrence))
            .toList(growable: false);
        final active = activeEntries.isEmpty ? null : activeEntries.first;
        final next =
            active ??
            queries.nextUpcoming(
              allItems,
              now,
              includeOccurrence: (occurrence) =>
                  !isCompletedOccurrence(occurrence),
            );
        final deviceZone = ref.watch(deviceTimeZoneIdProvider).value;
        // Availability is local. Agenda times retain the original wall clock.
        String? otherZone(ScheduleItem item) =>
            deviceZone == null ||
                item.hasNoTime ||
                item.timeZoneId == deviceZone
            ? null
            : item.timeZoneId;

        final availabilityOccurrences = queries.forRange(
          allItems,
          selectedDay.addDays(-1),
          selectedDay.addDays(1),
        );
        final availability = deviceZone == null
            ? null
            : ref
                  .read(dayAvailabilityProvider)
                  .calculate(
                    occurrences: availabilityOccurrences.where(
                      (entry) => !isToday || !isCompletedOccurrence(entry),
                    ),
                    date: selectedDay,
                    deviceTimeZoneId: deviceZone,
                    now: now,
                  );
        final localizations = MaterialLocalizations.of(context);
        final date = DateTime(
          selectedDay.year,
          selectedDay.month,
          selectedDay.day,
        );
        bool endedOvernightShift(EventOccurrence entry) {
          if (!isToday ||
              entry.item.workCategory != WorkCategory.shift ||
              entry.date.compareTo(today) >= 0) {
            return false;
          }
          final session = sessionFor(entry);
          if (session?.isActive == true || session?.isPaused == true) {
            return false;
          }
          final resolved = queries.resolveOccurrence(entry);
          // The engine resolves legacy entries without a zone in local time.
          // Keep all other time issues visible in the main agenda.
          return resolved.issues.every(
                (issue) => issue.kind == ScheduleTimeIssueKind.missingTimeZone,
              ) &&
              resolved.intervals.isNotEmpty &&
              resolved.intervals.every((part) => !part.end.isAfter(now));
        }

        final agendaOccurrences = <EventOccurrence>[];
        final earlier = <EventOccurrence>[];
        for (final entry in occurrences) {
          if (isToday &&
              entry.item.kind == ScheduleKind.deadline &&
              isCompletedOccurrence(entry)) {
            continue;
          }
          if (endedOvernightShift(entry) ||
              (isToday &&
                  entry.item.kind == ScheduleKind.work &&
                  isCompletedOccurrence(entry))) {
            earlier.add(entry);
          } else {
            agendaOccurrences.add(entry);
          }
        }
        final scheduledCount = agendaOccurrences.length;
        agendaOccurrences.addAll(earlier);
        final onlyEarlier = scheduledCount == 0 && earlier.isNotEmpty;
        final headerCount = onlyEarlier ? earlier.length : scheduledCount;
        final featuredNext =
            active ??
            (next != null &&
                    (agendaOccurrences.isEmpty ||
                        agendaOccurrences.every(
                          (entry) => entry.item.isDayOff,
                        ) ||
                        CivilDate.fromDateTime(next.interval.start) == today)
                ? next
                : null);
        String occurrenceKey(EventOccurrence occurrence) =>
            '${occurrence.item.id}|${occurrence.date}';
        final nextOccurrenceKey = isToday && workingOccurrence != null
            ? occurrenceKey(workingOccurrence)
            : isToday &&
                  featuredNext != null &&
                  agendaOccurrences.any(
                    (occurrence) =>
                        occurrence.item.id == featuredNext.occurrence.item.id &&
                        occurrence.date == featuredNext.occurrence.date,
                  )
            ? occurrenceKey(featuredNext.occurrence)
            : null;

        String? agendaStatus(EventOccurrence entry) {
          final work = entry.item.kind == ScheduleKind.work;
          if (work && isCompletedOccurrence(entry)) return 'Completed';
          final session = sessionFor(entry);
          if (session?.isActive == true) return 'Working';
          if (session?.isPaused == true) return 'Paused';
          if (occurrenceKey(entry) != nextOccurrenceKey) return null;
          if (active == null) return 'Next up';
          return work ? 'Scheduled now' : 'Happening now';
        }

        String? agendaProgress(EventOccurrence entry) {
          final session = sessionFor(entry);
          if (session != null && !session.isCompleted) {
            if (session.intervals.last.startedAt.isAfter(now) ||
                (session.intervals.last.endedAt?.isAfter(now) ?? false)) {
              return 'Check recorded times';
            }
            final tracking = TrackedRoster.resolve(entry, session, now);
            final worked = session.workedDurationAt(now).inMinutes;
            final inside = tracking?.planned.any(
              (span) =>
                  span.kind != RosterSpanKind.gap &&
                  !span.start.isAfter(now) &&
                  span.end.isAfter(now),
            );
            return [
              '${_hoursLabel(worked)} worked',
              if (session.isActive && inside == false) 'Outside roster',
              if (tracking != null && tracking.remaining > 0)
                '${_hoursLabel(tracking.remaining)} scheduled left',
            ].join(' · ');
          }
          if (occurrenceKey(entry) == nextOccurrenceKey && featuredNext != null) {
            final boundary = active == null
                ? featuredNext.interval.start
                : featuredNext.interval.end;
            return _countdown(boundary.difference(now), ending: active != null);
          }
          return deadlineCountdownLabel(entry.item, selectedDay);
        }

        final weatherReadingValue = weatherReading.asData?.value;
        if (_weatherVisible) {
          ref.listen<AsyncValue<WeatherReading?>>(weatherReadingProvider, (
            _,
            next,
          ) {
            // Pending belongs only to the transition. A terminal error must
            // expose the normal retry action, just as a successful read exposes
            // the forecast. A later settings selection also supersedes a swipe.
            final pending = _pendingWeatherPlace;
            if (pending == null || next.isLoading) return;
            final current = ref.read(appPreferencesProvider).asData?.value;
            if (current == null) return;
            final selected = _savedWeatherPlace(current);
            final loaded = next.asData?.value?.place;
            if (next.hasError ||
                current.weatherEnabled != true ||
                current.weatherFollowLocation ||
                selected == null ||
                !_sameWeatherPlace(pending, selected) ||
                loaded == null ||
                _sameWeatherPlace(pending, loaded)) {
              setState(() => _pendingWeatherPlace = null);
            }
          });
        }
        final pendingPlace = _pendingWeatherPlace;
        final following = weatherPreferences?.weatherFollowLocation == true;
        final weatherPlaces = weatherPreferences?.weatherEnabled == true
            ? weatherPlacesFor(weatherPreferences!)
            : const <WeatherPlace>[];
        final activeWeatherPlace =
            pendingPlace ??
            weatherReadingValue?.place ??
            (following ? null : _savedWeatherPlace(weatherPreferences));
        if (following && activeWeatherPlace != null &&
            !weatherPlaces.any((place) => _sameWeatherPlace(place, activeWeatherPlace))) {
          weatherPlaces.insert(0, activeWeatherPlace);
        }
        final waitingForWeatherPlace =
            pendingPlace != null &&
            (weatherReadingValue == null ||
                !_sameWeatherPlace(pendingPlace, weatherReadingValue.place));
        final showAvailability = !missingWorkData && (!isToday ||
            (sessionData != null &&
                !workSessions.any((session) => session.isActive || session.isPaused)));
        final later = isToday &&
                agendaOccurrences.isEmpty &&
                next != null &&
                next.occurrence.date.compareTo(today) > 0
            ? next.occurrence
            : null;
        String shortDate(CivilDate day) => localizations.formatShortDate(
          DateTime(day.year, day.month, day.day),
        );
        bool endsTomorrow(EventOccurrence entry) =>
            isToday &&
            entry.date == today &&
            entry.item.intervals.length == 1 &&
            entry.item.intervals.single.endDayOffset == 1;
        String? agendaDateLabel(EventOccurrence entry) {
          if (entry.date.compareTo(selectedDay) < 0) {
            return 'Started ${shortDate(entry.date)}';
          }
          if (endsTomorrow(entry)) {
            return 'Ends tomorrow';
          }
          return null;
        }
        final greetingHour = weatherReadingValue?.snapshot.localClockAt(now).hour ?? now.hour;
        final daylight = weatherReadingValue?.snapshot.daylightAt(now);
        final weatherSummary =
            isToday &&
                weatherPreferences != null &&
                weatherPreferences.weatherEnabled == true
            ? waitingForWeatherPlace
                  ? _WeatherLoadingSummary(
                      placeName: pendingPlace.name,
                      pageIndex: weatherPlaces.indexWhere(
                        (place) => _sameWeatherPlace(place, pendingPlace),
                      ),
                      pageCount: weatherPlaces.length,
                    )
                  : weatherReading.when(
                      // Keep usable data visible, but retire a failed attempt
                      // as soon as the user starts a new one.
                      skipLoadingOnRefresh: !weatherReading.hasError,
                      loading: () => _WeatherLoadingSummary(
                        locating: following && !ref.watch(weatherFixReadyProvider),
                      ),
                      error: (error, _) {
                        if (following && (error is PlatformException || error is InvalidWeatherFix)) {
                          if (error is PlatformException && error.code == 'location_permission_denied') {
                            return _manageLocationAccess(
                              () => _openWeatherSettings(context),
                            );
                          }
                          return _WeatherUnavailableSummary(
                            label: '${_locationErrorTitle(error)} · Retry',
                            onRetry: _invalidateWeatherReading,
                            onChoose: () => _openWeatherSettings(context),
                          );
                        }
                        if (activeWeatherPlace == null && !following) {
                          return _WeatherSetupSummary(
                            onTap: () => _openWeatherSettings(context),
                          );
                        }
                        return _WeatherUnavailableSummary(
                          label: 'Weather unavailable · '
                              '${activeWeatherPlace?.name ?? 'Current area'}',
                          onRetry: _invalidateWeatherReading,
                          onChoose: () => _openWeatherSettings(context),
                        );
                      },
                      data: (reading) => reading == null
                          ? _WeatherSetupSummary(
                              onTap: () => _openWeatherSettings(context),
                            )
                          : _TodayWeatherSummary(
                              reading: reading,
                              isDay: daylight ?? (greetingHour >= 6 && greetingHour < 18),
                              showTemperature: preferences?.showWeatherTemperature ?? true,
                              places: weatherPlaces,
                              onPlaceChanged: _selectWeatherPlace,
                              onTap: () => _openWeatherDetails(context, use24),
                            ),
                    )
            : null;
        final weatherCaption = isToday && waitingForWeatherPlace
            ? _WeatherLoadingCaption(
                placeName: pendingPlace.name,
                enabled:
                    weatherPreferences?.showWeatherLocationAndCondition ?? true,
              )
            : isToday && weatherReadingValue != null
            ? _TodayWeatherCaption(
                reading: weatherReadingValue,
                now: now,
                preferences: preferences!,
                places: weatherPlaces,
                use24Hour: use24,
                onPlaceChanged: _selectWeatherPlace,
                onTap: () => _openWeatherDetails(context, use24),
              )
            : null;

        return RefreshIndicator(
          onRefresh: _refreshToday,
          child: CustomScrollView(
            key: const ValueKey('today-schedule-list'),
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(
                  StudyShiftSpacing.pageMargin,
                  StudyShiftSpacing.pageMargin,
                  StudyShiftSpacing.pageMargin,
                  0,
                ),
                sliver: SliverList(
                  delegate: SliverChildListDelegate([
                    TodayHero(
                      greeting: _greeting(greetingHour, daylight),
                      hour: greetingHour,
                      dateLabel: localizations.formatFullDate(date),
                      isToday: isToday,
                      weatherPageKey: activeWeatherPlace == null
                          ? null
                          : '${activeWeatherPlace.latitude}:${activeWeatherPlace.longitude}',
                      weatherSummary: weatherSummary,
                      weatherCaption: weatherCaption,
                      onWeatherSwipe:
                          !_weatherVisible ||
                              weatherPreferences?.weatherEnabled != true ||
                              activeWeatherPlace == null ||
                              weatherPlaces.length < 2
                          ? null
                          : (direction) {
                              if (following) {
                                final index = weatherPlaces.indexWhere(
                                  (place) => _sameWeatherPlace(place, activeWeatherPlace),
                                );
                                _selectWeatherPlace(weatherPlaces[(index + direction) % weatherPlaces.length]);
                                return;
                              }
                              final place = cycleWeatherPlace(
                                weatherPreferences!,
                                activeWeatherPlace,
                                direction,
                              );
                              if (place != null) _selectWeatherPlace(place);
                            },
                      compact: compactLayout,
                      onChooseDay: () => _chooseDay(context),
                      onToday: () => onSelectedDateChanged(today),
                    ),
                    if (missingWorkData) ...[
                      const SizedBox(height: 12),
                      const _WorkHoursRecovery(),
                    ],
                    if (analysis.conflicts.isNotEmpty) ...[
                      const SizedBox(height: 16),
                      ConflictSummaryPanel(
                        conflicts: analysis.conflicts,
                        onSelect: (occurrence) => showScheduleDetails(
                          context,
                          ref,
                          occurrence.item,
                          occurrenceDate: occurrence.date,
                        ),
                      ),
                    ],
                    if (issuesById.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      _TimeReviewPanel(
                        issues: analysis.timeIssues,
                        onSelect: (occurrence) => showScheduleDetails(
                          context,
                          ref,
                          occurrence.item,
                          occurrenceDate: occurrence.date,
                        ),
                      ),
                    ],
                    SizedBox(height: compactLayout ? 8 : 20),
                    GuideHighlight(
                      hint: 'Your schedule for the selected day',
                      inset: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              onlyEarlier
                                  ? 'Earlier today'
                                  : isToday
                                  ? 'Today’s schedule'
                                  : 'Schedule',
                              style: Theme.of(context).textTheme.titleLarge
                                  ?.copyWith(fontWeight: FontWeight.w700),
                            ),
                          ),
                          Text(
                            '$headerCount ${headerCount == 1 ? 'event' : 'events'}',
                            style: Theme.of(context).textTheme.labelLarge,
                          ),
                        ],
                      ),
                    ),
                    if (showAvailability &&
                        availability != null &&
                        availability.isNotEmpty &&
                        agendaOccurrences.isNotEmpty)
                      _AvailablePeriodsPanel(
                        periods: availability,
                        showLocalTime: agendaOccurrences.any(
                          (entry) => otherZone(entry.item) != null,
                        ),
                        use24Hour: use24,
                      ),
                    SizedBox(height: compactLayout ? 4 : 12),
                  ]),
                ),
              ),
              if (agendaOccurrences.isEmpty)
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(
                    StudyShiftSpacing.pageMargin,
                    8,
                    StudyShiftSpacing.pageMargin,
                    20,
                  ),
                  sliver: SliverList.list(
                    children: [
                      if (later == null)
                        _TodayEmptyState(
                          mode: widget.mode,
                          onAdd: widget.onAdd,
                          title: isToday
                              ? 'Nothing scheduled today.'
                              : 'Nothing scheduled for this date.',
                        )
                      else ...[
                        Text(
                          'Nothing scheduled today.',
                          style: Theme.of(context).textTheme.bodyLarge,
                        ),
                        const SizedBox(height: 16),
                        ScheduleEventTile(
                          item: later.item,
                          zoneLabel: otherZone(later.item),
                          use24Hour: use24,
                          isNext: true,
                          statusLabel: 'Next up',
                          dateLabel: shortDate(later.date),
                          onTap: () => showScheduleDetails(
                            context,
                            ref,
                            later.item,
                            occurrenceDate: later.date,
                          ),
                        ),
                      ],
                    ],
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(
                    StudyShiftSpacing.pageMargin,
                    0,
                    StudyShiftSpacing.pageMargin,
                    24,
                  ),
                  sliver: SliverList(
                    delegate: SliverChildListDelegate([
                      for (
                        var index = 0;
                        index < agendaOccurrences.length;
                        index++
                      ) ...[
                        if (index == scheduledCount && !onlyEarlier)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            child: Text(
                              'Earlier today',
                              style: Theme.of(context).textTheme.titleLarge
                                  ?.copyWith(fontWeight: FontWeight.w700),
                            ),
                          ),
                        ScheduleEventTile(
                          key: ValueKey(
                            '${agendaOccurrences[index].item.id}|'
                            '${agendaOccurrences[index].date}',
                          ),
                          item: agendaOccurrences[index].item,
                          zoneLabel: otherZone(agendaOccurrences[index].item),
                          use24Hour: use24,
                          isNext:
                              occurrenceKey(agendaOccurrences[index]) ==
                              nextOccurrenceKey,
                          statusLabel: agendaStatus(agendaOccurrences[index]),
                          countdownLabel: agendaProgress(agendaOccurrences[index]),
                          staggerIndex: index,
                          conflict: conflictedIds.contains(
                            agendaOccurrences[index].item.id,
                          ),
                          reviewTime: issuesById.containsKey(
                            agendaOccurrences[index].item.id,
                          ),
                          dateLabel: agendaDateLabel(agendaOccurrences[index]),
                          showEndDayOffset: !endsTomorrow(agendaOccurrences[index]),
                          onTap: () => showScheduleDetails(
                            context,
                            ref,
                            agendaOccurrences[index].item,
                            occurrenceDate: agendaOccurrences[index].date,
                          ),
                        ),
                        if (index < agendaOccurrences.length - 1)
                          const SizedBox(height: StudyShiftSpacing.x2),
                      ],
                    ]),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  String _greeting(int localHour, bool? isDay) =>
      greetingForWeather(localHour: localHour, isDay: isDay);

  Widget _manageLocationAccess(VoidCallback onPressed) => TextButton.icon(
    onPressed: onPressed,
    icon: const Icon(Icons.location_off_outlined),
    label: const Text('Manage location access'),
  );

  void _openWeatherDetails(BuildContext context, bool use24Hour) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
          child: Consumer(
            builder: (_, sheetRef, _) {
              final forecast = sheetRef.watch(weatherReadingProvider);
              final settings = sheetRef.watch(appPreferencesProvider).value ?? const AppPreferences();
              void retry() {
                if (mounted) _lastWeatherRefreshAttempt = _now();
                _reloadWeather(sheetRef);
              }

              void chooseLocation() {
                Navigator.pop(sheet);
                if (context.mounted) _openWeatherSettings(context);
              }

              return forecast.when(
                skipLoadingOnRefresh: !forecast.hasError,
                loading: () => _WeatherLoadingSummary(
                  locating:
                      sheetRef.watch(appPreferencesProvider).value?.weatherFollowLocation == true &&
                      !sheetRef.watch(weatherFixReadyProvider),
                ),
                error: (error, _) => Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      error is PlatformException || error is InvalidWeatherFix
                          ? _locationErrorTitle(error)
                          : 'Weather unavailable',
                      style: Theme.of(sheet).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      alignment: WrapAlignment.center,
                      children: [
                        if (error is PlatformException &&
                            error.code == 'location_permission_denied')
                          _manageLocationAccess(chooseLocation)
                        else ...[
                          FilledButton.tonal(
                            onPressed: retry,
                            child: const Text('Retry'),
                          ),
                          TextButton(
                            onPressed: chooseLocation,
                            child: const Text('Choose location'),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
                data: (reading) => reading == null
                    ? _WeatherSetupSummary(onTap: chooseLocation)
                    : _WeatherSummaryCard(
                        reading: reading,
                        preferences: settings,
                        chooseLocation: chooseLocation,
                        now: _now(),
                        use24Hour: use24Hour,
                        onRefresh: forecast.isLoading ? null : retry,
                      ),
              );
            },
          ),
        ),
      ),
    );
  }

  void _openWeatherSettings(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const WeatherSettingsPage()),
    );
  }

  String _countdown(Duration remaining, {bool ending = false}) {
    if (remaining.isNegative) {
      return ending ? 'Ending now' : 'Starting now';
    }
    final hours = remaining.inHours;
    final minutes = remaining.inMinutes.remainder(60);
    if (hours == 0 && minutes == 0) {
      return ending ? 'Ending now' : 'Starting now';
    }
    final duration = hours == 0
        ? '${minutes}m'
        : minutes == 0
        ? '${hours}h'
        : '${hours}h ${minutes}m';
    return ending ? 'ends in $duration' : 'in $duration';
  }
}

class _TodayWeatherSummary extends StatelessWidget {
  const _TodayWeatherSummary({
    required this.reading,
    required this.isDay,
    required this.showTemperature,
    required this.places,
    required this.onPlaceChanged,
    required this.onTap,
  });

  final WeatherReading reading;
  final bool isDay;
  final bool showTemperature;
  final List<WeatherPlace> places;
  final ValueChanged<WeatherPlace> onPlaceChanged;
  final VoidCallback onTap;

  void _changePlace(int direction) {
    final activeIndex = places.indexWhere(
      (place) =>
          place.latitude == reading.place.latitude &&
          place.longitude == reading.place.longitude,
    );
    if (places.length < 2) return;
    final current = activeIndex < 0 ? 0 : activeIndex;
    onPlaceChanged(places[(current + direction) % places.length]);
  }

  @override
  Widget build(BuildContext context) {
    final weather = reading.snapshot;
    final description = weatherDescription(weather.weatherCode);
    final activeIndex = places.indexWhere(
      (place) =>
          place.latitude == reading.place.latitude &&
          place.longitude == reading.place.longitude,
    );
    final pageIndex = activeIndex < 0 ? 0 : activeIndex;
    return SizedBox(
      key: const ValueKey('today-weather-place-pager'),
      child: Semantics(
        button: true,
        explicitChildNodes: true,
        onIncrease: places.length < 2 ? null : () => _changePlace(1),
        onDecrease: places.length < 2 ? null : () => _changePlace(-1),
        label:
            'Weather in ${reading.place.name}: $description.'
            '${showTemperature ? ' ${weather.temperatureC.round()} degrees.' : ''}'
            '${places.length > 1 ? ' Swipe to change location.' : ''} Show details.',
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(12),
            child: Container(
              constraints: const BoxConstraints(
                minHeight: kMinInteractiveDimension,
                minWidth: kMinInteractiveDimension,
              ),
              padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
              child: AnimatedSwitcher(
                key: const ValueKey('today-weather-summary-transition'),
                duration: AppMotion.duration(context, AppMotion.change),
                reverseDuration: AppMotion.duration(context, AppMotion.exit),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                transitionBuilder: AppMotion.sharedFadeSlide,
                child: Column(
                  key: ValueKey(
                    '${reading.place.latitude}:${reading.place.longitude}',
                  ),
                  crossAxisAlignment: CrossAxisAlignment.end,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        WeatherConditionIcon(
                          code: weather.weatherCode,
                          isDay: isDay,
                          windSpeedKmh: weather.windSpeedKmh,
                        ),
                        if (showTemperature) ...[
                        const SizedBox(width: 4),
                        Text(
                          '${weather.temperatureC.round()}°',
                          style: Theme.of(context).textTheme.titleLarge
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                        ],
                      ],
                    ),
                    if (places.length > 1) ...[
                      const SizedBox(height: 4),
                      _WeatherPlaceIndicator(
                        pageIndex: pageIndex,
                        pageCount: places.length,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _WeatherPlaceIndicator extends StatelessWidget {
  const _WeatherPlaceIndicator({
    required this.pageIndex,
    required this.pageCount,
  });

  final int pageIndex;
  final int pageCount;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      container: true,
      label: 'Weather location ${pageIndex + 1} of $pageCount',
      child: ExcludeSemantics(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Keep the indicator compact even with many saved places.
            if (pageCount > 5)
              Flexible(
                child: Text(
                  '${pageIndex + 1} / $pageCount',
                  style: Theme.of(context).textTheme.labelSmall
                      ?.copyWith(color: colors.onSurfaceVariant),
                ),
              )
            else
              for (var index = 0; index < pageCount; index++) ...[
                if (index > 0) const SizedBox(width: 4),
                AnimatedContainer(
                  key: ValueKey('today-weather-place-dot-$index'),
                  duration: AppMotion.duration(
                    context,
                    const Duration(milliseconds: 180),
                  ),
                  curve: Curves.easeOutCubic,
                  width: index == pageIndex ? 14 : 5,
                  height: 5,
                  decoration: BoxDecoration(
                    color: index == pageIndex
                        ? colors.primary
                        : colors.onSurfaceVariant.withValues(alpha: .5),
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
              ],
          ],
        ),
      ),
    );
  }
}

class _TodayWeatherCaption extends StatelessWidget {
  const _TodayWeatherCaption({
    required this.reading,
    required this.now,
    required this.preferences,
    required this.places,
    required this.use24Hour,
    required this.onPlaceChanged,
    required this.onTap,
  });

  final WeatherReading reading;
  final DateTime now;
  final AppPreferences preferences;
  final List<WeatherPlace> places;
  final bool use24Hour;
  final ValueChanged<WeatherPlace> onPlaceChanged;
  final VoidCallback onTap;

  void _changePlace(int direction) {
    if (places.length < 2) return;
    final activeIndex = places.indexWhere(
      (place) =>
          place.latitude == reading.place.latitude &&
          place.longitude == reading.place.longitude,
    );
    final current = activeIndex < 0 ? 0 : activeIndex;
    onPlaceChanged(
      places[(current + direction + places.length) % places.length],
    );
  }

  @override
  Widget build(BuildContext context) {
    final weather = reading.snapshot;
    final details = weatherMetrics(reading, preferences, use24Hour: use24Hour);
    final caption = preferences.showWeatherLocationAndCondition
        ? '${reading.place.name} · ${weatherDescription(weather.weatherCode)}'
        : null;
    if (caption == null &&
        (preferences.effectiveWeatherLayout != WeatherLayout.moreDetails ||
            details.isEmpty) &&
        !reading.isCached) {
      return const SizedBox.shrink();
    }

    return Semantics(
      button: true,
      onIncrease: places.length < 2 ? null : () => _changePlace(1),
      onDecrease: places.length < 2 ? null : () => _changePlace(-1),
      label:
          'Weather details for ${reading.place.name}.'
          '${reading.isCached ? ' Saved weather may be out of date.' : ''}'
          '${places.length > 1 ? ' Swipe to change location.' : ''}',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: Container(
            constraints: const BoxConstraints(
              minHeight: kMinInteractiveDimension,
              minWidth: kMinInteractiveDimension,
            ),
            alignment: AlignmentDirectional.centerStart,
            child: AnimatedSwitcher(
              key: const ValueKey('today-weather-caption-transition'),
              duration: AppMotion.duration(context, AppMotion.change),
              reverseDuration: AppMotion.duration(context, AppMotion.exit),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              transitionBuilder: AppMotion.sharedFadeSlide,
              child: Column(
                key: ValueKey(
                  '${reading.place.latitude}:${reading.place.longitude}',
                ),
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (caption != null)
                    Text(
                      caption,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  if (reading.isCached)
                    Text(
                      '${reading.savedAgeAt(now)} · may be out of date',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  if (preferences.effectiveWeatherLayout ==
                          WeatherLayout.moreDetails &&
                      details.isNotEmpty)
                    Text(
                      details.join('  ·  '),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _WeatherLoadingSummary extends StatelessWidget {
  const _WeatherLoadingSummary({
    this.locating = false,
    this.placeName,
    this.pageIndex = 0,
    this.pageCount = 0,
  });

  final bool locating;
  final String? placeName;
  final int pageIndex;
  final int pageCount;

  @override
  Widget build(BuildContext context) => Semantics(
    label: placeName == null
        ? locating ? 'Checking your area' : 'Loading local weather'
        : 'Updating weather for $placeName',
    excludeSemantics: true,
    liveRegion: true,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      mainAxisSize: MainAxisSize.min,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: kMinInteractiveDimension,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.cloud_outlined,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  placeName ?? (locating ? 'Checking your area…' : 'Loading weather'),
                  maxLines: placeName == null ? null : 1,
                  overflow: placeName == null ? null : TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
            ],
          ),
        ),
        if (pageCount > 1) ...[
          const SizedBox(height: 4),
          _WeatherPlaceIndicator(pageIndex: pageIndex, pageCount: pageCount),
        ],
      ],
    ),
  );
}

class _WeatherLoadingCaption extends StatelessWidget {
  const _WeatherLoadingCaption({
    required this.placeName,
    required this.enabled,
  });

  final String placeName;
  final bool enabled;

  @override
  Widget build(BuildContext context) => enabled
      ? ExcludeSemantics(
          child: Text(
            '$placeName · Updating weather',
            key: const ValueKey('today-weather-updating-caption'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        )
      : const SizedBox.shrink();
}

class _WeatherSetupSummary extends StatelessWidget {
  const _WeatherSetupSummary({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => TextButton.icon(
    onPressed: onTap,
    icon: const Icon(Icons.cloud_off_outlined),
    label: const Text('Set up weather'),
  );
}

String _locationErrorTitle(Object error) => switch (error) {
  InvalidWeatherFix() => 'Invalid device location',
  PlatformException(code: 'location_disabled') => 'Location is off',
  _ => 'Location unavailable',
};

class _WeatherUnavailableSummary extends StatelessWidget {
  const _WeatherUnavailableSummary({
    required this.label,
    required this.onRetry,
    required this.onChoose,
  });

  final String label;
  final VoidCallback onRetry;
  final VoidCallback onChoose;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Flexible(
        child: TextButton.icon(
          onPressed: onRetry,
          icon: const Icon(Icons.refresh_rounded),
          label: Text(label),
        ),
      ),
      IconButton(
        onPressed: onChoose,
        tooltip: 'Choose a weather location',
        icon: const Icon(Icons.location_on_outlined),
      ),
    ],
  );
}

class _WeatherSummaryCard extends StatelessWidget {
  const _WeatherSummaryCard({
    required this.reading,
    required this.preferences,
    required this.chooseLocation,
    required this.now,
    required this.use24Hour,
    required this.onRefresh,
  });

  final WeatherReading reading;
  final AppPreferences preferences;
  final VoidCallback chooseLocation;
  final DateTime now;
  final bool use24Hour;
  final VoidCallback? onRefresh;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final weather = reading.snapshot;
    final upcoming = weather.upcomingAt(now).toList();
    final local = weather.localClockAt(now);
    final today = CivilDate.fromDateTime(local);
    final isDay = weather.daylightAt(now) ?? (local.hour >= 6 && local.hour < 18);
    final daily = weather.dailyForecast.where((day) => CivilDate.fromDateTime(day.date).compareTo(today) >= 0);
    final icon = weatherIconFor(
      code: weather.weatherCode,
      isDay: isDay,
      windSpeedKmh: weather.windSpeedKmh,
    );
    final iconColor = weatherIconColorFor(
      code: weather.weatherCode,
      isDay: isDay,
      windSpeedKmh: weather.windSpeedKmh,
      isDark: Theme.of(context).brightness == Brightness.dark,
    );
    final metrics = weatherMetrics(reading, preferences, use24Hour: use24Hour, expanded: true);

    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, color: iconColor),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    reading.place.name,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Refresh weather',
                  onPressed: onRefresh,
                  icon: onRefresh == null
                      ? const SizedBox.square(
                          dimension: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            semanticsLabel: 'Updating weather',
                          ),
                        )
                      : const Icon(Icons.refresh_rounded),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Wrap(
                spacing: 12,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    '${weather.temperatureC.round()}°',
                    style: theme.textTheme.headlineMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        weatherDescription(weather.weatherCode),
                        style: theme.textTheme.titleSmall,
                      ),
                      Text(
                        'Feels like ${weather.apparentTemperatureC.round()}°C',
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (metrics.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 16,
                  runSpacing: 4,
                  children: [
                    for (final value in metrics)
                      Text(value, style: theme.textTheme.bodySmall),
                  ],
                ),
              ],
            const SizedBox(height: 8),
            Text(
              formatForecastTimestamp(
                context,
                reading.fetchedAt,
                use24Hour: use24Hour,
                cached: reading.isCached,
              ),
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            if (weather.timeZoneId case final areaZone?)
              Text('Forecast times · $areaZone', style: theme.textTheme.labelMedium),
            if (preferences.showWeatherHourly && upcoming.isNotEmpty) ...[
              Text(
                reading.isCached ? 'Saved hourly forecast' : 'Coming up',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: upcoming.map((forecast) {
                    final forecastIcon = weatherIconFor(
                      code: forecast.weatherCode,
                      isDay: forecast.isDay,
                      windSpeedKmh: forecast.windSpeedKmh,
                    );
                    final forecastColor = weatherIconColorFor(
                      code: forecast.weatherCode,
                      isDay: forecast.isDay,
                      windSpeedKmh: forecast.windSpeedKmh,
                      isDark: Theme.of(context).brightness == Brightness.dark,
                    );
                    return Container(
                      constraints: const BoxConstraints(minWidth: 82),
                      margin: const EdgeInsetsDirectional.only(end: 8),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        spacing: 4,
                        children: [
                          if (CivilDate.fromDateTime(forecast.localTime) != today)
                            Text(MaterialLocalizations.of(context).formatShortDate(forecast.localTime), style: theme.textTheme.labelSmall),
                          Text(
                            formatMinute(
                              forecast.localTime.hour * 60 +
                                  forecast.localTime.minute,
                              use24Hour: use24Hour,
                            ),
                            style: theme.textTheme.labelSmall,
                          ),
                          Icon(forecastIcon, color: forecastColor, size: 20),
                          Text(
                            '${forecast.temperatureC.round()}°',
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            'Rain ${forecast.precipitationProbability}%',
                            style: theme.textTheme.labelSmall,
                          ),
                        ],
                      ),
                    );
                  }).toList(),
                ),
              ),
            ],
            if (preferences.showWeatherDaily && daily.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text('Daily forecast', style: theme.textTheme.titleSmall),
              for (final day in daily)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Wrap(
                    spacing: 12,
                    runSpacing: 4,
                    children: [
                      Text(MaterialLocalizations.of(context).formatShortDate(day.date)),
                      Text(weatherDescription(day.weatherCode)),
                      Text('${day.lowC.round()}° – ${day.highC.round()}°C'),
                    ],
                  ),
                ),
            ],
            if (reading.isCached) ...[
              const SizedBox(height: 6),
              Text(
                '${reading.savedAgeAt(now)} · may be out of date',
                style: theme.textTheme.labelSmall,
              ),
            ],
            TextButton.icon(
              onPressed: chooseLocation,
              icon: const Icon(Icons.location_on_outlined),
              label: const Text('Choose a place or follow location'),
            ),
          ],
        ),
      ),
    );
  }
}

class WeekPage extends ConsumerStatefulWidget {
  const WeekPage({
    super.key,
    required this.focusDate,
    required this.onFocusDateChanged,
  });

  final CivilDate focusDate;
  final ValueChanged<CivilDate> onFocusDateChanged;

  @override
  ConsumerState<WeekPage> createState() => _WeekPageState();
}

class _WeekPageState extends ConsumerState<WeekPage> {
  bool _monthView = false;

  @override
  Widget build(BuildContext context) {
    final ref = this.ref;
    final focusDate = widget.focusDate;
    final weekStart = _mondayOf(focusDate);
    final items = ref.watch(scheduleItemsProvider);
    final preferences = ref.watch(appPreferencesProvider).value;
    return items.when(
      loading: () => const _PageLoading(),
      error: (_, _) => _PageError(
        onRetry: () => ref.invalidate(scheduleItemsProvider),
      ),
      data: (allItems) {
        final compactHeight = MediaQuery.sizeOf(context).height < 500;
        final queries = ref.read(scheduleQueriesProvider);
        final monthStart = CivilDate(focusDate.year, focusDate.month, 1);
        final monthGridStart = _mondayOf(monthStart);
        final rangeStart = _monthView ? monthGridStart : weekStart;
        final rangeEnd = _monthView
            ? monthGridStart.addDays(41)
            : weekStart.addDays(6);
        final occurrences = queries.forRange(allItems, rangeStart, rangeEnd);
        final analysis = queries.analyzeRange(allItems, rangeStart, rangeEnd);
        final summaryConflicts = _monthView
            ? monthConflictSummary(analysis.conflicts, monthStart)
            : analysis.conflicts;
        final conflicts = <(String, CivilDate)>{
          for (final conflict in analysis.conflicts) ...[
            (conflict.first.item.id, conflict.first.date),
            (conflict.second.item.id, conflict.second.date),
          ],
        };
        final use24 = preferenceUses24Hour(preferences, context);
        final localizations = MaterialLocalizations.of(context);
        final weekRange = _monthView
            ? localizations.formatMonthYear(
                DateTime(focusDate.year, focusDate.month),
              )
            : formatWeekRange(localizations, weekStart);
        final compactHeading =
            MediaQuery.sizeOf(context).width <
            MediaQuery.textScalerOf(context).scale(16) * 14;
        final compactRange = !_monthView && compactHeading;
        // Leave the full month intact at large text sizes. The navigation
        // buttons already provide their own horizontal inset.
        final headerInset = _monthView && compactHeading ? 0.0 : 16.0;
        final weekHeaderUsesIconToday =
            MediaQuery.sizeOf(context).width < 360 ||
            MediaQuery.textScalerOf(context).scale(16) > 20;
        final compactToggle =
            summaryConflicts.isNotEmpty && weekHeaderUsesIconToday;
        final toggle = SegmentedButton<bool>(
          showSelectedIcon: !compactToggle,
          segments: [
            ButtonSegment(
              value: false,
              label: const Text('Week'),
              icon: compactToggle ? null : const ShiftIcon('calendar-range'),
            ),
            ButtonSegment(
              value: true,
              label: const Text('Month'),
              icon: compactToggle ? null : const ShiftIcon('calendar-days'),
            ),
          ],
          selected: {_monthView},
          onSelectionChanged: (selection) =>
              setState(() => _monthView = selection.first),
          style: ButtonStyle(
            backgroundColor: WidgetStateProperty.resolveWith((states) {
              final scheme = Theme.of(context).colorScheme;
              return states.contains(WidgetState.selected)
                  ? scheme.primary
                  : Colors.transparent;
            }),
            foregroundColor: WidgetStateProperty.resolveWith((states) {
              final scheme = Theme.of(context).colorScheme;
              return states.contains(WidgetState.selected)
                  ? scheme.onPrimary
                  : scheme.onSurface;
            }),
            side: WidgetStateProperty.resolveWith((states) {
              final scheme = Theme.of(context).colorScheme;
              return BorderSide(
                color: states.contains(WidgetState.selected)
                    ? scheme.primary
                    : scheme.outlineVariant,
              );
            }),
          ),
        );
        return Column(
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(
                headerInset,
                compactHeight ? 2 : 6,
                headerInset,
                compactHeight ? 2 : 8,
              ),
              child: Row(
                key: const ValueKey('week-range-navigation-header'),
                children: [
                  IconButton(
                    tooltip: _monthView ? 'Previous month' : 'Previous week',
                    onPressed: () => widget.onFocusDateChanged(
                      _monthView
                          ? _shiftMonth(focusDate, -1)
                          : focusDate.addDays(-7),
                    ),
                    icon: const Icon(Icons.chevron_left_rounded),
                  ),
                  Expanded(
                    child: AnimatedSwitcher(
                      duration: AppMotion.duration(context, AppMotion.change),
                      reverseDuration: AppMotion.duration(
                        context,
                        AppMotion.exit,
                      ),
                      switchInCurve: Curves.easeOutCubic,
                      switchOutCurve: Curves.easeInOutCubic,
                      transitionBuilder: AppMotion.sharedFadeSlide,
                      child: KeyedSubtree(
                        key: ValueKey(weekStart),
                        child: Text(
                          compactRange
                              ? '${localizations.formatShortMonthDay(weekStart.toDateTime())} –\n'
                                    '${localizations.formatShortMonthDay(weekStart.addDays(6).toDateTime())}'
                              : weekRange,
                          textAlign: TextAlign.center,
                          key: const Key('week-range-label'),
                          maxLines: 2,
                          softWrap: true,
                          overflow: TextOverflow.ellipsis,
                          style:
                              (compactHeading
                                      ? Theme.of(context).textTheme.titleSmall
                                      : Theme.of(context).textTheme.titleMedium)
                                  ?.copyWith(fontWeight: FontWeight.w700),
                          semanticsLabel: weekRange,
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: _monthView ? 'Next month' : 'Next week',
                    onPressed: () => widget.onFocusDateChanged(
                      _monthView
                          ? _shiftMonth(focusDate, 1)
                          : focusDate.addDays(7),
                    ),
                    icon: const Icon(Icons.chevron_right_rounded),
                  ),
                  if (weekHeaderUsesIconToday)
                    IconButton(
                      tooltip: 'Today',
                      onPressed: () => widget.onFocusDateChanged(
                        CivilDate.fromDateTime(DateTime.now()),
                      ),
                      icon: const Icon(Icons.today_outlined),
                    )
                  else
                    TextButton(
                      onPressed: () => widget.onFocusDateChanged(
                        CivilDate.fromDateTime(DateTime.now()),
                      ),
                      child: const Text('Today'),
                    ),
                ],
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, compactHeight ? 2 : 8),
              child: summaryConflicts.isEmpty
                  ? toggle
                  : Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Flexible(child: toggle),
                        const SizedBox(width: 8),
                        CalendarConflictButton(
                          conflicts: summaryConflicts,
                          onSelect: (occurrence) => showScheduleDetails(
                            context,
                            ref,
                            occurrence.item,
                            occurrenceDate: occurrence.date,
                          ),
                        ),
                      ],
                    ),
            ),
            if (!_monthView && occurrences.isEmpty)
              Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: StudyShiftSpacing.pageMargin,
                  vertical: compactHeight ? 2 : StudyShiftSpacing.x2,
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.calendar_view_week_outlined,
                      size: 20,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                    const SizedBox(width: StudyShiftSpacing.x3),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'This week is open',
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                          if (!compactHeight)
                            Text(
                              'Add a shift, class or plan to start filling in your week.',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            Expanded(
              child: _monthView
                  ? _MonthCalendar(
                      firstDay: monthGridStart,
                      month: monthStart,
                      focusDate: focusDate,
                      occurrences: occurrences,
                      selectedOccurrences: queries.forDay(allItems, focusDate),
                      conflictedIds: conflicts,
                      use24Hour: use24,
                      onSelectDate: widget.onFocusDateChanged,
                      onSelectEvent: (occurrence) => showScheduleDetails(
                        context,
                        ref,
                        occurrence.item,
                        occurrenceDate: occurrence.date,
                      ),
                    )
                  : AnimatedSwitcher(
                      duration: AppMotion.duration(context, AppMotion.change),
                      reverseDuration: AppMotion.duration(
                        context,
                        AppMotion.exit,
                      ),
                      switchInCurve: Curves.easeInOutCubic,
                      switchOutCurve: Curves.easeInOutCubic,
                      transitionBuilder: AppMotion.sharedFadeSlide,
                      child: WeekGrid(
                        key: ValueKey(weekStart),
                        weekStart: weekStart,
                        focusDate: focusDate,
                        occurrences: occurrences,
                        conflictedIds: const {},
                        conflictedOccurrences: conflicts,
                        use24Hour: use24,
                        onFocusDateChanged: widget.onFocusDateChanged,
                        onSelect: (occurrence) => showScheduleDetails(
                          context,
                          ref,
                          occurrence.item,
                          occurrenceDate: occurrence.date,
                        ),
                      ),
                    ),
            ),
            if (analysis.timeIssues.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: _TimeReviewPanel(
                  issues: analysis.timeIssues,
                  onSelect: (occurrence) => showScheduleDetails(
                    context,
                    ref,
                    occurrence.item,
                    occurrenceDate: occurrence.date,
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _MonthCalendar extends StatelessWidget {
  const _MonthCalendar({
    required this.firstDay,
    required this.month,
    required this.focusDate,
    required this.occurrences,
    required this.selectedOccurrences,
    required this.conflictedIds,
    required this.use24Hour,
    required this.onSelectDate,
    required this.onSelectEvent,
  });

  final CivilDate firstDay;
  final CivilDate month;
  final CivilDate focusDate;
  final List<EventOccurrence> occurrences;
  final List<EventOccurrence> selectedOccurrences;
  final Set<(String, CivilDate)> conflictedIds;
  final bool use24Hour;
  final ValueChanged<CivilDate> onSelectDate;
  final ValueChanged<EventOccurrence> onSelectEvent;

  @override
  Widget build(BuildContext context) {
    final today = CivilDate.fromDateTime(DateTime.now());
    final cellCount = ((month.weekday - 1 + month.daysInMonth + 6) ~/ 7) * 7;
    bool hasConflict(EventOccurrence event) =>
        conflictedIds.contains((event.item.id, event.date));
    final localizations = MaterialLocalizations.of(context);
    // Month columns follow the same Monday-first order as the week grid.
    final weekdays = [
      ...localizations.narrowWeekdays.skip(1),
      localizations.narrowWeekdays.first,
    ];
    final dayEvents = <CivilDate, List<EventOccurrence>>{};
    final monthOccurrences = occurrences
        .where(
          (entry) =>
              entry.date.year == month.year && entry.date.month == month.month,
        )
        .toList(growable: false);
    final monthSummary = _monthSummary(monthOccurrences);
    for (var index = 0; index < cellCount; index++) {
      final day = firstDay.addDays(index);
      dayEvents[day] = occurrences.where((entry) {
        if (entry.item.hasNoTime) return entry.date == day;
        return entry.item.intervals.any((interval) {
          final start = entry.date.addDays(interval.startDayOffset);
          final end = entry.date.addDays(interval.endDayOffset);
          return day.compareTo(start) >= 0 &&
              (day.compareTo(end) < 0 ||
                  (day == end && interval.endMinute > 0));
        });
      }).toList();
    }
    final dateLabel = localizations.formatFullDate(
      DateTime(focusDate.year, focusDate.month, focusDate.day),
    );
    final compactHeight = MediaQuery.sizeOf(context).height < 750 ||
        MediaQuery.sizeOf(context).width >= 550 ||
        MediaQuery.textScalerOf(context).scale(16) > 20;
    final calendar = <Widget>[
      ExcludeSemantics(
        child: Row(
          children: [
            for (final weekday in weekdays)
              Expanded(
                child: Center(
                  child: Text(
                    weekday,
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                ),
              ),
          ],
        ),
      ),
      GridView.count(
        crossAxisCount: 7,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        mainAxisExtent: MediaQuery.textScalerOf(context).scale(22) + 26,
        padding: const EdgeInsets.symmetric(vertical: 2),
        children: [
          for (var index = 0; index < cellCount; index++)
            Builder(
              builder: (context) {
                final day = firstDay.addDays(index);
                final events = dayEvents[day]!;
                final inMonth =
                    day.month == month.month && day.year == month.year;
                return Semantics(
                  button: true,
                  selected: day == focusDate,
                  excludeSemantics: true,
                  onTap: () => onSelectDate(day),
                  label:
                      '${localizations.formatFullDate(DateTime(day.year, day.month, day.day))}, ${events.length} ${events.length == 1 ? 'event' : 'events'}'
                      '${day == today ? ', Today' : ''}'
                      '${events.any(hasConflict) ? ', Schedule conflict' : ''}'
                      '${events.any((event) => event.item.isDayOff) ? ', Day off' : ''}',
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () => onSelectDate(day),
                    child: Container(
                      margin: const EdgeInsets.all(2),
                      decoration: BoxDecoration(
                        color: day == focusDate
                            ? Theme.of(context).colorScheme.primary
                            : null,
                        border: day == today && day != focusDate
                            ? Border.all(color: Theme.of(context).colorScheme.primary)
                            : null,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            '${day.day}',
                            style: Theme.of(context).textTheme.bodyMedium
                                ?.copyWith(
                                  color: !inMonth
                                      ? Theme.of(context)
                                            .colorScheme
                                            .onSurfaceVariant
                                            .withValues(alpha: .55)
                                      : day == focusDate
                                      ? Theme.of(context).colorScheme.onPrimary
                                      : null,
                                  fontWeight: day == focusDate
                                      ? FontWeight.w700
                                      : null,
                                ),
                          ),
                          const SizedBox(height: 3),
                          CalendarDateMarkers(
                            events: events,
                            conflict: events.any(hasConflict),
                            onPrimary: day == focusDate,
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
        ],
      ),
    ];
    final monthContents = <Widget>[
      _MonthGridViewport(
        focusDate: focusDate,
        child: Column(children: calendar),
      ),
      Padding(
        key: const Key('month-workload-summary'),
        padding: const EdgeInsets.fromLTRB(
          StudyShiftSpacing.pageMargin,
          4,
          StudyShiftSpacing.pageMargin,
          StudyShiftSpacing.x2,
        ),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text(
            monthSummary.isEmpty
                ? 'No events this month yet'
                : 'This month · ${monthSummary.join(' · ')}',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
      const Divider(height: 1),
      Padding(
        padding: const EdgeInsets.fromLTRB(
          StudyShiftSpacing.pageMargin,
          StudyShiftSpacing.x3,
          StudyShiftSpacing.pageMargin,
          StudyShiftSpacing.x2,
        ),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text(
            dateLabel,
            style: Theme.of(context).textTheme.titleMedium
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
        ),
      ),
    ];
    final agenda = selectedOccurrences.isEmpty
        ? Padding(
            padding: const EdgeInsets.symmetric(vertical: StudyShiftSpacing.x4),
            child: Center(
              child: Text(
                'No events on this day',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ),
          )
        : ListView.separated(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
            shrinkWrap: compactHeight,
            physics: compactHeight
                ? const NeverScrollableScrollPhysics()
                : null,
            itemCount: selectedOccurrences.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (context, index) {
              final occurrence = selectedOccurrences[index];
              return ScheduleEventTile(
                item: occurrence.item,
                use24Hour: use24Hour,
                conflict: hasConflict(occurrence),
                onTap: () => onSelectEvent(occurrence),
              );
            },
          );

    if (compactHeight) {
      return SingleChildScrollView(
        key: const Key('month-calendar-scroll'),
        child: Column(children: [...monthContents, agenda]),
      );
    }
    return Column(
      children: [
        ...monthContents,
        Expanded(child: agenda),
      ],
    );
  }
}

/// Keep weekday labels and dates aligned when seven tap targets cannot fit.
class _MonthGridViewport extends StatefulWidget {
  const _MonthGridViewport({required this.focusDate, required this.child});

  final CivilDate focusDate;
  final Widget child;

  @override
  State<_MonthGridViewport> createState() => _MonthGridViewportState();
}

class _MonthGridViewportState extends State<_MonthGridViewport> {
  final _controller = ScrollController(keepScrollOffset: false);
  (CivilDate, double, int)? _layout;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final numberWidth = TextPainter.computeWidth(
      text: TextSpan(
        text: '28',
        style: Theme.of(context).textTheme.bodyMedium
            ?.copyWith(fontWeight: FontWeight.w700),
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    );
    // Include the day margin and today's outline around two-digit dates.
    final minimum = (numberWidth + 8).clamp(
      kMinInteractiveDimension,
      double.infinity,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final slots = (width ~/ minimum).clamp(1, 7);
        if (slots == 7) {
          _layout = null;
          return Padding(
            padding: EdgeInsets.symmetric(
              horizontal: ((width - minimum * 7) / 2).clamp(0.0, 8.0),
            ),
            child: widget.child,
          );
        }

        // Only reposition after navigation or resize, never on a data refresh.
        final layout = (widget.focusDate, width, slots);
        final cell = width / slots;
        if (_layout != layout) {
          _layout = layout;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted || _layout != layout || !_controller.hasClients) {
              return;
            }
            final column = widget.focusDate.weekday - 1;
            final first = (_controller.offset / cell)
                .round()
                .clamp(column - slots + 1, column)
                .clamp(0, 7 - slots);
            _controller.jumpTo(first * cell);
          });
        }
        // This viewport sits inside the page. A system inset here would
        // draw the horizontal thumb across the last row of dates.
        return MediaQuery.removePadding(
          context: context,
          removeBottom: true,
          child: Scrollbar(
            controller: _controller,
            thumbVisibility: true,
            child: SingleChildScrollView(
              key: const Key('month-grid-horizontal'),
              scrollDirection: Axis.horizontal,
              controller: _controller,
              padding: const EdgeInsets.only(bottom: 8),
              child: SizedBox(width: cell * 7, child: widget.child),
            ),
          ),
        );
      },
    );
  }
}

List<String> _monthSummary(List<EventOccurrence> occurrences) {
  final summary = <String>[];
  for (final category in WorkCategory.values) {
    final count = occurrences
        .where(
          (entry) =>
              entry.item.kind == ScheduleKind.work &&
              entry.item.workCategory == category,
        )
        .length;
    if (count == 0) continue;
    final label = switch (category) {
      WorkCategory.shift => count == 1 ? 'shift' : 'shifts',
      WorkCategory.training =>
        count == 1 ? 'training session' : 'training sessions',
      WorkCategory.restDay => count == 1 ? 'rest day' : 'rest days',
      WorkCategory.leave => count == 1 ? 'leave day' : 'leave days',
      WorkCategory.dayOff => count == 1 ? 'day off' : 'days off',
      WorkCategory.overtime =>
        count == 1 ? 'overtime entry' : 'overtime entries',
      WorkCategory.callOut => count == 1 ? 'call-out' : 'call-outs',
    };
    summary.add('$count $label');
  }
  final classes = occurrences
      .where((entry) => entry.item.kind == ScheduleKind.classSession)
      .length;
  if (classes > 0) {
    summary.add('$classes ${classes == 1 ? 'class' : 'classes'}');
  }
  for (final type in DeadlineType.values) {
    final count = occurrences
        .where(
          (entry) =>
              entry.item.kind == ScheduleKind.deadline &&
              entry.item.deadlineType == type,
        )
        .length;
    if (count == 0) continue;
    final label = switch (type) {
      DeadlineType.assignment => count == 1 ? 'assignment' : 'assignments',
      DeadlineType.examination => count == 1 ? 'exam' : 'exams',
    };
    summary.add('$count $label');
  }
  final plans = occurrences
      .where((entry) => entry.item.kind == ScheduleKind.personal)
      .length;
  if (plans > 0) {
    summary.add('$plans ${plans == 1 ? 'plan' : 'plans'}');
  }
  return summary;
}

class _ScheduleCollectionPage extends ConsumerStatefulWidget {
  const _ScheduleCollectionPage({
    required this.kind,
    required this.emptyTitle,
    required this.emptyDetail,
    this.kinds,
    this.clock,
    this.heading,
    this.afterWorkSummary,
  });
  final ScheduleKind kind;
  final Set<ScheduleKind>? kinds;
  final String emptyTitle;
  final String emptyDetail;
  final DateTime Function()? clock;
  final Widget? heading;
  final Widget? afterWorkSummary;

  @override
  ConsumerState<_ScheduleCollectionPage> createState() =>
      _ScheduleCollectionPageState();
}

class _ScheduleCollectionPageState
    extends ConsumerState<_ScheduleCollectionPage>
    with WidgetsBindingObserver {
  String? _selectedFilter;
  bool _showAllClasses = false;
  bool _showAllWork = false;
  bool _showAllPastEntries = false;
  CivilDate? _browsingPeriod;
  String? _browsingCycle;

  Future<void> _choosePeriod(PayPeriod current, CivilDate today) async {
    final choice = await pickPayPeriod(context, current, today);
    if (choice == null || !mounted) return;
    try {
      await ref.read(preferencesRepositoryProvider).setWorkPayPeriod(choice.encode());
      if (!mounted) return;
      setState(() => _browsingPeriod = null);
      ref.invalidate(appPreferencesProvider);
    } on Object {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not save the pay period. Try again.')),
        );
      }
    }
  }

  final _filterScroll = ScrollController();
  final _filterKeys = <String, GlobalKey>{};
  Timer? _clockRefresh;

  DateTime _now() => widget.clock?.call() ?? DateTime.now();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scheduleClockRefresh();
  }

  void _scheduleClockRefresh() {
    final now = _now();
    final delay =
        const Duration(minutes: 1) -
        Duration(
          seconds: now.second,
          milliseconds: now.millisecond,
          microseconds: now.microsecond,
        );
    _clockRefresh = Timer(delay, () {
      if (!mounted) return;
      _refreshOverview();
      _scheduleClockRefresh();
    });
  }

  void _refreshOverview() {
    setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      _clockRefresh?.cancel();
      _scheduleClockRefresh();
      _refreshOverview();
    }
  }

  @override
  void dispose() {
    _filterScroll.dispose();
    _clockRefresh?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Widget _buildEmptyPanel({
    required BuildContext context,
    required List<ScheduleItem> savedItems,
    required bool compact,
    required String? activeFilter,
    required List<EventOccurrence> allUpcoming,
    required StudyProfilePreferences studyProfile,
  }) {
    final classSingular = studyClassTermLabel(studyProfile.classTerm);
    final classPlural = studyClassTermPluralLabel(studyProfile.classTerm);
    var title = allUpcoming.isEmpty
        ? widget.emptyTitle
        : 'Nothing in this filter';
    var detail = allUpcoming.isEmpty
        ? widget.emptyDetail
        : 'Choose another filter to see more of your schedule.';
    String? actionLabel;
    ScheduleKind? addKind;
    DeadlineType? deadlineType;

    if (widget.kind == ScheduleKind.work && activeFilter != null) {
      final workEmptyState = switch (activeFilter) {
        'Shifts' => (
          'No upcoming shifts',
          'Your next work shifts will appear here.',
        ),
        'Call-outs' => (
          'No upcoming call-outs',
          'Add a call-out for work on a day off.',
        ),
        'Days Off' => (
          'No days off scheduled',
          'Scheduled rest days and days off will appear here.',
        ),
        'Overtime' => (
          'No overtime entries yet',
          'Record extra hours, Double days or meal allowances on a shift to see them here.',
        ),
        'Leave' => (
          'No leave scheduled',
          'Planned leave dates will appear here.',
        ),
        'Training' => (
          'No training scheduled',
          'Scheduled training sessions will appear here.',
        ),
        _ => null,
      };
      if (workEmptyState != null) {
        title = workEmptyState.$1;
        detail = workEmptyState.$2;
      }
    }

    if (widget.kind == ScheduleKind.classSession) {
      if (activeFilter == classPlural) {
        final hasClasses = savedItems.any(
          (item) => item.kind == ScheduleKind.classSession,
        );
        final plural = classPlural.toLowerCase();
        title = !hasClasses
            ? 'No $plural saved'
            : _showAllClasses
            ? 'No upcoming $plural'
            : 'No $plural this week';
        detail = allUpcoming.any(
          (entry) => entry.item.kind == ScheduleKind.classSession,
        )
            ? 'Choose See all to view later $plural.'
            : 'Add a ${classSingular.toLowerCase()} to your timetable.';
        actionLabel = 'Add ${classSingular.toLowerCase()}';
        addKind = ScheduleKind.classSession;
      } else if (activeFilter == 'Assignments') {
        final assignments = savedItems.where(
          (item) => item.kind == ScheduleKind.deadline &&
              item.deadlineType == DeadlineType.assignment,
        );
        final completed = assignments.isNotEmpty &&
            assignments.every((item) => item.isCompleted);
        title = completed ? 'All assignments completed' : 'No upcoming assignments';
        detail = 'Add an assignment to track its due date.';
        actionLabel = 'Add assignment';
        addKind = ScheduleKind.deadline;
        deadlineType = DeadlineType.assignment;
      } else if (activeFilter == 'Exams') {
        final exams = savedItems.where(
          (item) => item.kind == ScheduleKind.deadline &&
              item.deadlineType == DeadlineType.examination,
        );
        final completed = exams.isNotEmpty && exams.every((item) => item.isCompleted);
        title = completed ? 'All exams completed' : 'No upcoming exams';
        detail = 'Add an exam to your timetable.';
        actionLabel = 'Add exam';
        addKind = ScheduleKind.deadline;
        deadlineType = DeadlineType.examination;
      }
    }

    return _EmptyPanel(
      compact: compact,
      icon: scheduleKindIcon(widget.kind),
      title: title,
      detail: detail,
      actionLabel: actionLabel,
      onAction: addKind == null
          ? null
          : () => Navigator.of(context).push<void>(
              MaterialPageRoute<void>(
                builder: (_) => EventEditorPage(
                  kind: addKind!,
                  initialDeadlineType: deadlineType,
                ),
              ),
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final items = ref.watch(scheduleItemsProvider);
    final preferences = ref.watch(appPreferencesProvider).value;
    final studyProfile =
        preferences?.personalization.study ?? StudyProfilePreferences.defaults;
    final studyClassFilter = studyClassTermPluralLabel(studyProfile.classTerm);
    return items.when(
      loading: () => const _PageLoading(),
      error: (_, _) => _PageError(
        heading: widget.heading,
        onRetry: () => ref.invalidate(scheduleItemsProvider),
      ),
      data: (allItems) {
        final sessionState = ref.watch(workSessionsProvider);
        final adjustmentState = ref.watch(workOvertimeAdjustmentsProvider);
        // The roster stays navigable if one of its independent hour sources
        // fails. An unavailable stream cannot establish zero recorded hours.
        final hoursReady =
            sessionState.asData != null && adjustmentState.asData != null;
        final workSessions = sessionState.asData?.value ?? const [];
        final overtimeAdjustments =
            adjustmentState.asData?.value ?? const <WorkOvertimeAdjustment>[];
        final overtimeByOccurrence = {
          for (final adjustment in overtimeAdjustments)
            '${adjustment.shiftItemId}|${adjustment.occurrenceDate}':
                adjustment,
        };
        WorkOvertimeAdjustment? adjustmentFor(EventOccurrence occurrence) =>
            overtimeByOccurrence['${occurrence.item.id}|${occurrence.date}'];
        int overtimeFor(EventOccurrence occurrence) =>
            adjustmentFor(occurrence)?.minutes ?? 0;
        final completedOccurrenceKeys = {
          for (final item in allItems)
            if (item.isCompleted) '${item.id}|${item.startDate}',
          for (final adjustment in overtimeAdjustments)
            if (adjustment.isCompleted)
              '${adjustment.shiftItemId}|${adjustment.occurrenceDate}',
          for (final session in workSessions)
            if (session.isCompleted && session.scheduleItemId != null)
              '${session.scheduleItemId}|${session.occurrenceDate}',
        };
        final startedSessionOccurrenceKeys = {
          for (final session in workSessions)
            if (!session.isCompleted && session.scheduleItemId != null)
              '${session.scheduleItemId}|${session.occurrenceDate}',
        };
        bool isShift(EventOccurrence occurrence) =>
            occurrence.item.workCategory == WorkCategory.shift ||
            occurrence.item.workCategory == WorkCategory.callOut;

        bool hasOvertime(EventOccurrence occurrence) =>
            occurrence.item.workCategory == WorkCategory.overtime ||
            (isShift(occurrence) &&
                adjustmentFor(occurrence)?.hasOvertimeDetails == true);
        final queries = ref.read(scheduleQueriesProvider);
        String? overtimeHoursLabel(EventOccurrence occurrence) {
          if (_selectedFilter != 'Overtime' ||
              occurrence.item.workCategory != WorkCategory.shift) {
            return null;
          }
          if (overtimeFor(occurrence) == 0) return null;
          String? employerFor(ScheduleItem item) =>
              preferences?.overtimeEmployerFor(
                employer: item.employerName,
                title: item.title,
              ) ??
              item.employerName?.trim();
          final employer = employerFor(occurrence.item);
          final threshold = employer == null
              ? null
              : preferences?.overtimeThresholdForEmployer(employer);
          final overtimeMultiplier = employer == null
              ? 1.5
              : preferences?.overtimeMultiplierForEmployer(employer) ?? 1.5;
          final preview = DailyShiftPreview.forOccurrence(
            item: occurrence.item,
            date: occurrence.date,
            rows: queries.forRange(allItems, occurrence.date, occurrence.date),
            employerFor: employerFor,
            adjustments: overtimeAdjustments,
            sessions: workSessions,
            threshold: threshold,
            now: _now(),
          );
          final dailyShifts = preview.shifts;
          final overtimeSummary = preview.summary;
          final extraMinutes = overtimeSummary.overtimeMinutes;
          final rosteredMinutes = preview.rosteredMinutes;
          final trackedCount = preview.trackedCount;
          final trackedMinutes = preview.trackedMinutes;
          final worked = trackedCount == 0
              ? rosteredMinutes + extraMinutes
              : trackedMinutes;
          final workedLabel = trackedCount > 0 && trackedCount < dailyShifts.length
              ? 'Time tracked'
              : trackedCount == 0
              ? 'Estimated total'
              : 'Actual total';
          final totals =
              'Rostered: ${_hoursLabel(rosteredMinutes)} · '
              'Extra recorded: ${_hoursLabel(extraMinutes)} · '
              '$workedLabel: ${_hoursLabel(worked)}';
          final classification = threshold == null
              ? 'Additional credited: ${_hoursLabel(overtimeSummary.creditedAdditionalMinutes)} · Employer rule not set'
              : 'Additional credited: ${_hoursLabel(overtimeSummary.creditedAdditionalMinutes)} · '
                    'Standard-rate top-up: ${_hoursLabel(overtimeSummary.standardRateTopUpMinutes)} · '
                    '${overtimeRateName(overtimeMultiplier)}: ${_hoursLabel(overtimeSummary.premiumEligibleMinutes)}';
          return [
            totals,
            if (preview.pendingMinutes > 0)
              'Daily preview includes ${_hoursLabel(preview.pendingMinutes)} awaiting confirmation',
            classification,
          ].join('\n');
        }

        final now = _now();
        final today = CivilDate.fromDateTime(now);
        final through = today.addDays(90);
        final weekStart = today.addDays(1 - today.weekday);
        final weekThrough = weekStart.addDays(6);
        final showOvertimeByOccurrence =
            widget.kind == ScheduleKind.work && _selectedFilter == 'Overtime';
        final occurrences = queries
            .forRange(allItems, today, through)
            .where(
              (entry) =>
                  (widget.kinds ?? {widget.kind}).contains(entry.item.kind),
            )
            .toList();
        final seen = <String>{};
        final allUpcoming = occurrences
            .where((entry) {
              if (completedOccurrenceKeys.contains(
                '${entry.item.id}|${entry.date}',
              )) {
                return false;
              }
              if (entry.item.hasNoTime) return true;
              final resolution = queries.resolveOccurrence(entry);
              if (resolution.issues.isNotEmpty ||
                  resolution.intervals.isEmpty) {
                return true;
              }
              return resolution.intervals.any(
                (interval) => interval.end.isAfter(now),
              );
            })
            .where(
              (entry) => seen.add(
                showOvertimeByOccurrence
                    ? '${entry.item.id}|${entry.date}'
                    : entry.item.id,
              ),
            )
            .toList();
        // An overnight split can be between blocks after midnight. Use the
        // already resolved occurrence, not just its original civil date.
        final continuing = {
          for (final entry in allUpcoming)
            if (entry.date.compareTo(today) < 0) (entry.item.id, entry.date),
        };
        final workFilters = const [
          'Shifts',
          'Call-outs',
          'Days Off',
          'Overtime',
          'Leave',
          'Training',
        ];
        final studyFilters = [studyClassFilter, 'Assignments', 'Exams'];
        final filters = widget.kind == ScheduleKind.work
            ? workFilters
            : widget.kind == ScheduleKind.classSession
            ? studyFilters
            : const <String>[];
        final activeFilter =
            _selectedFilter != null && filters.contains(_selectedFilter)
            ? _selectedFilter!
            : filters.isNotEmpty
            ? filters.first
            : null;
        // Roster windows alone omit early starts, breaks and late finishes.
        final activeByKey = <String, EventOccurrence>{};
        void includeActive(EventOccurrence entry) {
          final key = '${entry.item.id}|${entry.date}';
          if (!completedOccurrenceKeys.contains(key)) activeByKey[key] = entry;
        }
        if (widget.kind == ScheduleKind.work) {
          for (final session in workSessions) {
            if (session.isCompleted || session.scheduleItemId == null) continue;
            final day = session.occurrenceDate;
            for (final entry in queries.forRange(
              allItems.where((item) => item.id == session.scheduleItemId).toList(),
              day,
              day,
            )) {
              includeActive(entry);
            }
          }
          for (final duty in queries.currentlyHappeningEntries(allItems, now)) {
            includeActive(duty.occurrence);
          }
        }
        final activeOccurrenceKeys = activeByKey.keys.toSet();
        final visibleActiveDuties = activeByKey.values.where((entry) {
          if (activeFilter == null) return true;
          return switch (activeFilter) {
            'Shifts' => isShift(entry),
            'Training' => entry.item.workCategory == WorkCategory.training,
            'Call-outs' => entry.item.workCategory == WorkCategory.callOut,
            _ => false,
          };
        }).toList();
        final upcoming = allUpcoming.where((entry) {
          if (activeOccurrenceKeys.contains('${entry.item.id}|${entry.date}')) {
            return false;
          }
          if (activeFilter == null) return true;
          if (widget.kind == ScheduleKind.work) {
            return switch (activeFilter) {
              'Shifts' => isShift(entry),
              'Days Off' =>
                entry.item.workCategory == WorkCategory.dayOff ||
                    entry.item.workCategory == WorkCategory.restDay,
              'Overtime' => false,
              'Leave' => entry.item.workCategory == WorkCategory.leave,
              'Training' => entry.item.workCategory == WorkCategory.training,
              'Call-outs' => entry.item.workCategory == WorkCategory.callOut,
              _ => true,
            };
          }
          if (activeFilter == studyClassFilter) {
            return entry.item.kind == ScheduleKind.classSession &&
                (_showAllClasses || entry.date.compareTo(weekThrough) <= 0);
          }
          if (activeFilter == 'Assignments') {
            return entry.item.kind == ScheduleKind.deadline &&
                entry.item.deadlineType == DeadlineType.assignment;
          }
          if (activeFilter == 'Exams') {
            return entry.item.kind == ScheduleKind.deadline &&
                entry.item.deadlineType == DeadlineType.examination;
          }
          return true;
        }).toList();
        final hasUpcomingClasses = widget.kind == ScheduleKind.classSession &&
            activeFilter == studyClassFilter &&
            allUpcoming.any(
              (entry) => entry.item.kind == ScheduleKind.classSession,
            );
        final visibleUpcoming =
            widget.kind == ScheduleKind.work &&
                !_showAllWork &&
                upcoming.length > 3
            ? upcoming.take(3).toList()
            : upcoming;
        final historyItems = allItems
            .where(
              (item) => (widget.kinds ?? {widget.kind}).contains(item.kind),
            )
            .toList();
        final firstHistoryDate = historyItems.isEmpty
            ? null
            : historyItems
                  .map((item) => item.startDate)
                  .reduce(
                    (first, next) => first.compareTo(next) <= 0 ? first : next,
                  );
        final recentPastStart = today.addDays(-30);
        final historyStart = _showAllPastEntries || firstHistoryDate == null
            ? firstHistoryDate ?? today
            : firstHistoryDate.compareTo(recentPastStart) > 0
            ? firstHistoryDate
            : recentPastStart;
        bool matchesHistoryFilter(EventOccurrence occurrence) {
          if (widget.kind == ScheduleKind.work) {
            return switch (activeFilter) {
              'Shifts' => isShift(occurrence),
              'Days Off' =>
                occurrence.item.workCategory == WorkCategory.dayOff ||
                    occurrence.item.workCategory == WorkCategory.restDay,
              'Overtime' => hasOvertime(occurrence),
              'Leave' => occurrence.item.workCategory == WorkCategory.leave,
              'Training' =>
                occurrence.item.workCategory == WorkCategory.training,
              'Call-outs' =>
                occurrence.item.workCategory == WorkCategory.callOut,
              _ => false,
            };
          }
          if (widget.kind == ScheduleKind.classSession) {
            if (activeFilter == studyClassFilter) {
              return occurrence.item.kind == ScheduleKind.classSession;
            }
            if (activeFilter == 'Assignments') {
              return occurrence.item.kind == ScheduleKind.deadline &&
                  occurrence.item.deadlineType == DeadlineType.assignment;
            }
            if (activeFilter == 'Exams') {
              return occurrence.item.kind == ScheduleKind.deadline &&
                  occurrence.item.deadlineType == DeadlineType.examination;
            }
            return false;
          }
          return occurrence.item.kind == ScheduleKind.personal;
        }

        final pastEntries =
            firstHistoryDate == null || historyStart.compareTo(today) > 0
            ? <EventOccurrence>[]
            : queries.forRange(allItems, historyStart, today).where((entry) {
                if (!matchesHistoryFilter(entry)) return false;
                final key = '${entry.item.id}|${entry.date}';
                if (activeOccurrenceKeys.contains(key)) return false;
                if (entry.date.compareTo(today) < 0) {
                  return !continuing.contains((entry.item.id, entry.date));
                }
                if (completedOccurrenceKeys.contains(key)) return true;
                if (entry.item.hasNoTime) {
                  return false;
                }
                final resolved = queries.resolveOccurrence(entry);
                return resolved.issues.isEmpty &&
                    resolved.intervals.isNotEmpty &&
                    resolved.intervals.every((part) => !part.end.isAfter(now));
              }).toList();
        pastEntries.sort((left, right) {
          final dateOrder = right.date.compareTo(left.date);
          if (dateOrder != 0) return dateOrder;
          final leftStart = left.item.intervals.isEmpty
              ? 0
              : left.item.intervals.first.startEpochMinute;
          final rightStart = right.item.intervals.isEmpty
              ? 0
              : right.item.intervals.first.startEpochMinute;
          return rightStart.compareTo(leftStart);
        });
        final visiblePastEntries =
            _showAllPastEntries || pastEntries.length <= 5
            ? pastEntries
            : pastEntries.take(5).toList();
        // Keep older categories reachable even when the recent window is
        // empty. Only expand recurrence history after the user asks for it.
        bool hasOlderHistory() {
          if (firstHistoryDate == null ||
              firstHistoryDate.compareTo(recentPastStart) >= 0) {
            return false;
          }
          final olderAdjustedIds = {
            if (widget.kind == ScheduleKind.work && activeFilter == 'Overtime')
              for (final adjustment in overtimeAdjustments)
                if (adjustment.hasOvertimeDetails &&
                    adjustment.occurrenceDate.compareTo(recentPastStart) < 0)
                  adjustment.shiftItemId,
          };
          return historyItems.any((item) {
            if (item.startDate.compareTo(recentPastStart) >= 0) return false;
            final entry = EventOccurrence(item: item, date: item.startDate);
            return matchesHistoryFilter(entry) ||
                (isShift(entry) && olderAdjustedIds.contains(item.id));
          });
        }

        final hasOlderPastEntries = hasOlderHistory();
        final showEarlierHistory =
            !_showAllPastEntries && pastEntries.isEmpty && hasOlderPastEntries;
        // Keep analysis bounded when opening the full archive. A warning for
        // one week of a series must never carry over to another occurrence.
        final analysis = queries.analyzeRange(
          allItems,
          recentPastStart,
          through,
        );
        (String, CivilDate) occurrenceKey(EventOccurrence entry) =>
            (entry.item.id, entry.date);
        final issues = {
          for (final issue in analysis.timeIssues)
            occurrenceKey(issue.occurrence),
        };
        final conflicts = {
          for (final conflict in analysis.conflicts) ...[
            occurrenceKey(conflict.first),
            occurrenceKey(conflict.second),
          ],
        };
        final use24 = preferenceUses24Hour(preferences, context);
        final localizations = MaterialLocalizations.of(context);
        final compactLayout = MediaQuery.sizeOf(context).height < 500;
        final period = PayPeriod.decode(preferences?.workPayPeriod);
        final currentStart = period.startFor(today);
        final monthStart = _browsingCycle == period.encode()
            ? _browsingPeriod ?? currentStart
            : currentStart;
        final monthEnd = period.endFor(monthStart);
        void movePeriod(bool forward) {
          final start = period.startFor(
            forward ? monthEnd.addDays(1) : monthStart.addDays(-1),
          );
          setState(() {
            _browsingCycle = period.encode();
            _browsingPeriod = start == currentStart ? null : start;
          });
        }
        // A timeline includes carryovers. Work reports attribute
        // each full occurrence to its rostered start, just like Calendar.
        final monthOccurrences = queries
            .forRange(allItems, monthStart, monthEnd)
            .where((entry) =>
                entry.item.kind == ScheduleKind.work &&
                entry.date.compareTo(monthStart) >= 0)
            .toList();
        final unscheduledSessions = workSessions
            .where(
              (session) =>
                  session.scheduleItemId == null &&
                  session.occurrenceDate.compareTo(monthStart) >= 0 &&
                  session.occurrenceDate.compareTo(monthEnd) <= 0 &&
                  (session.category == WorkCategory.shift ||
                      session.category == WorkCategory.callOut),
            )
            .toList(growable: false);
        int compareOccurrencesNewestFirst(
          EventOccurrence left,
          EventOccurrence right,
        ) {
          final dateOrder = right.date.compareTo(left.date);
          if (dateOrder != 0) return dateOrder;
          final leftStart = left.item.intervals.isEmpty
              ? 0
              : left.item.intervals.first.startEpochMinute;
          final rightStart = right.item.intervals.isEmpty
              ? 0
              : right.item.intervals.first.startEpochMinute;
          return rightStart.compareTo(leftStart);
        }

        final rosteredWorkOccurrences =
            monthOccurrences
                .where(
                  (entry) =>
                      entry.item.workCategory == WorkCategory.shift ||
                      entry.item.workCategory == WorkCategory.callOut,
                )
                .toList()
              ..sort(compareOccurrencesNewestFirst);
        final totalRosteredShiftMinutes = rosteredWorkOccurrences.fold<int>(
          0,
          (total, entry) =>
              total + WorkHoursSummary.sumIntervalMinutes(entry.item.intervals),
        );
        final futureRosteredShiftMinutes = rosteredWorkOccurrences
            .where((entry) {
              if (entry.date.compareTo(today) > 0) return true;
              if (entry.date != today) return false;
              final key = '${entry.item.id}|${entry.date}';
              if (completedOccurrenceKeys.contains(key) ||
                  startedSessionOccurrenceKeys.contains(key) ||
                  activeOccurrenceKeys.contains(key) ||
                  overtimeFor(entry) > 0) {
                return false;
              }
              final intervals = queries.resolveOccurrence(entry).intervals;
              return intervals.isNotEmpty &&
                  intervals.every((interval) => interval.start.isAfter(now));
            })
            .fold<int>(
              0,
              (total, entry) =>
                  total +
                  WorkHoursSummary.sumIntervalMinutes(entry.item.intervals),
            );
        final pendingRoster = rosteredWorkOccurrences
            .where((entry) {
              if (entry.date.compareTo(today) > 0) return false;
              final key = '${entry.item.id}|${entry.date}';
              if (completedOccurrenceKeys.contains(key) ||
                  startedSessionOccurrenceKeys.contains(key) ||
                  activeOccurrenceKeys.contains(key)) {
                return false;
              }
              if (entry.date.compareTo(today) < 0) return true;
              final intervals = queries.resolveOccurrence(entry).intervals;
              return intervals.isNotEmpty &&
                  intervals.every((interval) => !interval.end.isAfter(now));
            })
            .toList(growable: false);
        final pastUnconfirmedRosteredShiftMinutes = pendingRoster.fold<int>(
              0,
              (total, entry) =>
                  total +
                  WorkHoursSummary.sumIntervalMinutes(entry.item.intervals),
            );
        int elapsedMinutesFor(EventOccurrence occurrence) => queries
            .resolveOccurrence(occurrence)
            .intervals
            .fold<int>(0, (total, interval) {
              if (!now.isAfter(interval.start)) return total;
              final elapsedEnd = now.isBefore(interval.end)
                  ? now
                  : interval.end;
              return total + elapsedEnd.difference(interval.start).inMinutes;
            });
        final monthItems = monthOccurrences.where((entry) {
          if (entry.item.kind != ScheduleKind.work) return false;
          if (entry.date.compareTo(today) > 0) return false;
          final key = '${entry.item.id}|${entry.date}';
          // Expired standalone overtime belongs in the pending section
          // even when there is no adjustment or session to select it.
          if (entry.item.workCategory == WorkCategory.overtime) {
            final intervals = queries.resolveOccurrence(entry).intervals;
            if (intervals.isNotEmpty &&
                intervals.every((interval) => !interval.end.isAfter(now))) {
              return true;
            }
          }
          return completedOccurrenceKeys.contains(key) ||
              overtimeFor(entry) > 0 ||
              workSessions.any(
                (session) =>
                    session.scheduleItemId == entry.item.id &&
                    session.occurrenceDate == entry.date,
              );
        }).toList();
        var scheduledMinutes = 0;
        var extraMinutesCounted = 0;
        var unscheduledShiftMinutes = 0;
        var callOutWorkMinutes = 0;
        final callOutMinutesByRate = <double, int>{};
        void countCallOut(double rate, int minutes) {
          if (minutes <= 0) return;
          callOutMinutesByRate[rate] = (callOutMinutesByRate[rate] ?? 0) + minutes;
        }
        var doubleDayMinutes = 0;

        var overtimeMinutes = 0;
        var unconfirmedOvertimeMinutes = 0;
        var estimatedShiftMinutes = 0;
        var missingEmployerCount = 0;
        final pendingExtra = <(EventOccurrence, int)>[];
        var creditedAdditionalMinutes = 0;
        var premiumEligibleMinutes = 0;
        var standardRateTopUpMinutes = 0;
        final scheduledTrainingOccurrences =
            monthOccurrences
                .where(
                  (entry) => entry.item.workCategory == WorkCategory.training,
                )
                .toList()
              ..sort(compareOccurrencesNewestFirst);
        var completedTrainingCount = 0;
        var inProgressTrainingCount = 0;
        var completedTrainingMinutes = 0;
        var inProgressTrainingMinutes = 0;
        final dailyShiftMinutes = <String, List<int>>{};
        final dailyEmployerNames = <String, String>{};
        String overtimeEmployerFor(EventOccurrence entry) =>
            preferences?.overtimeEmployerFor(
              employer: entry.item.employerName,
              title: entry.item.title,
            ) ??
            (entry.item.employerName?.trim() ?? '');
        // One occurrence may have many intervals. Code and employer are
        // labels, never evidence that two separate assignments are one.
        final shiftCount = rosteredWorkOccurrences.length + unscheduledSessions.length;
        String reportDate(CivilDate date) =>
            localizations.formatMediumDate(DateTime(date.year, date.month, date.day));

        String dailyEmployerKey(EventOccurrence entry) {
          final employer = overtimeEmployerFor(entry);
          final normalizedEmployer = employer.toLowerCase().replaceAll(
            RegExp(r'\s+'),
            ' ',
          );
          return '${entry.date}|$normalizedEmployer';
        }

        final occurrencesWithLoggedOvertime = {
          for (final entry in monthItems)
            if (entry.item.workCategory == WorkCategory.shift &&
                overtimeFor(entry) > 0)
              '${entry.item.id}|${entry.date}',
        };
        for (final entry in monthItems) {
          final category = entry.item.workCategory;
          if (category == WorkCategory.shift) {
            final employer = overtimeEmployerFor(entry);
            final loggedOvertime = overtimeFor(entry);
            final dailyKey = dailyEmployerKey(entry);
            final statusKey = '${entry.item.id}|${entry.date}';
            final isActive = startedSessionOccurrenceKeys.contains(statusKey);
            if (!isActive && !completedOccurrenceKeys.contains(statusKey)) {
              unconfirmedOvertimeMinutes += loggedOvertime;
              if (loggedOvertime > 0) pendingExtra.add((entry, loggedOvertime));
              continue;
            }
            final intervals =
                occurrencesWithLoggedOvertime.contains(
                  '${entry.item.id}|${entry.date}',
                )
                ? entry.item.intervals
                : entry.item.actualIntervals ?? entry.item.intervals;
            final actualMinutes =
                WorkOccurrenceHoursProjection.actualMinutesForOccurrence(
                  item: entry.item,
                  occurrenceDate: entry.date,
                  sessions: workSessions,
                  now: now,
                );
            final baseMinutes =
                actualMinutes ??
                (isActive
                    ? elapsedMinutesFor(entry)
                    : WorkHoursSummary.sumIntervalMinutes(intervals));
            scheduledMinutes += baseMinutes;
            if (!isActive && actualMinutes == null) {
              estimatedShiftMinutes += baseMinutes + loggedOvertime;
            }
            if (entry.item.employerName?.trim().isNotEmpty != true) {
              missingEmployerCount++;
            }
            if (overtimeByOccurrence[statusKey]?.doubleDay == true) {
              doubleDayMinutes += doubleDayBaseMinutes(
                scheduledMinutes: WorkHoursSummary.sumIntervalMinutes(
                  entry.item.intervals,
                ),
                actualMinutes: baseMinutes,
              );
            }
            if (actualMinutes == null) {
              extraMinutesCounted += loggedOvertime;
            }
            overtimeMinutes += loggedOvertime;
            final dailyMinutes = dailyShiftMinutes.putIfAbsent(
              dailyKey,
              () => [0, 0],
            );
            // A tracked finish can already include this shift's logged extra.
            // Keep actual time in worked totals, but credit the extra only once.
            dailyMinutes[0] += DailyShiftPreview.creditBase(
              roster: WorkHoursSummary.sumIntervalMinutes(entry.item.intervals),
              extra: loggedOvertime,
              worked: baseMinutes,
            );
            dailyMinutes[1] += loggedOvertime;
            dailyEmployerNames[dailyKey] = employer;
          } else if (category == WorkCategory.callOut) {
            final key = '${entry.item.id}|${entry.date}';
            final isActive = startedSessionOccurrenceKeys.contains(key);
            final isCompleted = completedOccurrenceKeys.contains(key);
            if (!isActive && !isCompleted) {
              final extra = overtimeFor(entry);
              if (extra > 0) {
                unconfirmedOvertimeMinutes += extra;
                pendingExtra.add((entry, extra));
              }
              continue;
            }
            final scheduledCallOutMinutes = WorkHoursSummary.sumIntervalMinutes(
              entry.item.intervals,
            );
            final actualCallOutMinutes =
                WorkOccurrenceHoursProjection.actualMinutesForOccurrence(
                  item: entry.item,
                  occurrenceDate: entry.date,
                  sessions: workSessions,
                  now: now,
                );
            final hours = CallOutHours(
              doubleDay: overtimeByOccurrence[key]?.doubleDay == true,
              scheduledMinutes: isActive
                  ? elapsedMinutesFor(entry)
                  : scheduledCallOutMinutes,
              loggedExtraMinutes: overtimeFor(entry),
              actualMinutes: actualCallOutMinutes,
            );
            callOutWorkMinutes += hours.totalMinutes;
            if (!isActive && actualCallOutMinutes == null) {
              estimatedShiftMinutes += hours.totalMinutes;
            }
            if (entry.item.employerName?.trim().isNotEmpty != true) {
              missingEmployerCount++;
            }
            doubleDayMinutes += hours.doubleDayMinutes;
            countCallOut(
              preferences?.callOutMultiplierForEmployer(overtimeEmployerFor(entry)) ??
                  callOutOvertimeMultiplier,
              hours.atCallOutRate,
            );
          } else if (category == WorkCategory.overtime) {
            final occurrenceKey = '${entry.item.id}|${entry.date}';
            final isActive = startedSessionOccurrenceKeys.contains(
              occurrenceKey,
            );
            final isCompleted = completedOccurrenceKeys.contains(occurrenceKey);
            final actualMinutes =
                WorkOccurrenceHoursProjection.actualMinutesForOccurrence(
                  item: entry.item,
                  occurrenceDate: entry.date,
                  sessions: workSessions,
                  now: now,
                );
            final minutes = actualMinutes ??
                (isActive
                    ? 0
                    : WorkHoursSummary.sumIntervalMinutes(entry.item.intervals));
            if (isActive || isCompleted) {
              // This entry has its own occurrence, unlike a shift adjustment
              // which can already be included in the tracked session.
              extraMinutesCounted += minutes;
              overtimeMinutes += minutes;
              final employer = overtimeEmployerFor(entry);
              final dailyKey = dailyEmployerKey(entry);
              final dailyMinutes = dailyShiftMinutes.putIfAbsent(
                dailyKey,
                () => [0, 0],
              );
              dailyMinutes[1] += minutes;
              dailyEmployerNames[dailyKey] = employer;
            } else {
              unconfirmedOvertimeMinutes += minutes;
              if (minutes > 0) pendingExtra.add((entry, minutes));
            }
          } else if (category == WorkCategory.training) {
            final key = '${entry.item.id}|${entry.date}';
            if (startedSessionOccurrenceKeys.contains(key)) {
              inProgressTrainingCount++;
              inProgressTrainingMinutes +=
                  WorkOccurrenceHoursProjection.actualMinutesForOccurrence(
                    item: entry.item,
                    occurrenceDate: entry.date,
                    sessions: workSessions,
                    now: now,
                  ) ??
                  0;
            } else if (completedOccurrenceKeys.contains(key)) {
              completedTrainingCount++;
              completedTrainingMinutes += WorkHoursSummary.sumIntervalMinutes(
                entry.item.actualIntervals ?? entry.item.intervals,
              );
            }
          }
        }
        for (final session in unscheduledSessions) {
          final minutes = session.workedDurationAt(now.toUtc()).inMinutes;
          if (session.category == WorkCategory.callOut) {
            callOutWorkMinutes += minutes;
            final employer = preferences?.overtimeEmployerFor(
              employer: session.employerName,
              title: session.title,
            );
            countCallOut(
              preferences?.callOutMultiplierForEmployer(employer) ??
                  callOutOvertimeMultiplier,
              minutes,
            );
          } else {
            unscheduledShiftMinutes += minutes;
          }
        }
        for (final entry in dailyShiftMinutes.entries) {
          final employer = dailyEmployerNames[entry.key] ?? '';
          final dailySummary = WorkHoursSummary.fromMinutes(
            scheduledMinutes: entry.value[0],
            overtimeMinutes: entry.value[1],
            standardDayMinutes: preferences?.overtimeThresholdForEmployer(
              employer,
            ),
          );
          creditedAdditionalMinutes += dailySummary.creditedAdditionalMinutes;
          premiumEligibleMinutes += dailySummary.premiumEligibleMinutes;
          standardRateTopUpMinutes += dailySummary.standardRateTopUpMinutes;
        }
        final trainingMinutes =
            completedTrainingMinutes + inProgressTrainingMinutes;
        final totalWorkMinutes =
            scheduledMinutes +
            extraMinutesCounted +
            unscheduledShiftMinutes +
            callOutWorkMinutes;
        final monthly = period.cycle == PayCycle.monthly;
        final monthTitle = monthly
            ? localizations.formatMonthYear(monthStart.toDateTime())
            : monthStart.year == monthEnd.year && monthStart.month == monthEnd.month
            ? '${monthStart.day}–${monthEnd.day} ${localizations.formatMonthYear(monthStart.toDateTime())}'
            : '${localizations.formatShortDate(monthStart.toDateTime())} – '
                '${localizations.formatShortDate(monthEnd.toDateTime())}';
        bool isUpcomingShift(EventOccurrence entry) {
          final key = '${entry.item.id}|${entry.date}';
          if (completedOccurrenceKeys.contains(key) ||
              startedSessionOccurrenceKeys.contains(key) ||
              activeOccurrenceKeys.contains(key)) {
            return false;
          }
          return entry.date.compareTo(today) > 0 ||
              (entry.date == today &&
                  queries
                      .resolveOccurrence(entry)
                      .intervals
                      .any((interval) => interval.start.isAfter(now)));
        }

        String shiftStatus(EventOccurrence entry) {
          final key = '${entry.item.id}|${entry.date}';
          if (completedOccurrenceKeys.contains(key)) return 'Completed';
          if (startedSessionOccurrenceKeys.contains(key)) {
            return workSessions.any(
                  (session) =>
                      session.scheduleItemId == entry.item.id &&
                      session.occurrenceDate == entry.date &&
                      session.isPaused,
                )
                ? 'Paused'
                : 'Working';
          }
          if (activeOccurrenceKeys.contains(key)) return 'Scheduled now';
          if (isUpcomingShift(entry)) return 'Scheduled';
          return 'Not marked complete';
        }

        String trainingStatus(EventOccurrence entry) {
          final key = '${entry.item.id}|${entry.date}';
          if (activeOccurrenceKeys.contains(key)) return 'In progress';
          if (completedOccurrenceKeys.contains(key)) return 'Completed';
          if (entry.date.compareTo(today) > 0) return 'Scheduled';
          return 'Not marked complete';
        }

        String doubleDayLabel(int base, {required bool pending}) {
          final equivalent = doubleDayPayMinutes(base);
          final prefix = pending ? 'Estimated double day' : 'Double day';
          return '$prefix: ${_hoursLabel(base)} × 2 = '
              '${_hoursLabel(equivalent)} at regular pay';
        }

        String shiftDoubleDayLabel(EventOccurrence entry) {
          final actual = WorkOccurrenceHoursProjection.actualMinutesForOccurrence(
            item: entry.item,
            occurrenceDate: entry.date,
            sessions: workSessions,
            now: now,
          );
          final base = doubleDayBaseMinutes(
            scheduledMinutes: WorkHoursSummary.sumIntervalMinutes(entry.item.intervals),
            actualMinutes: actual,
          );
          return doubleDayLabel(
            base,
            pending: actual == null &&
                !completedOccurrenceKeys.contains('${entry.item.id}|${entry.date}'),
          );
        }

        String callOutBreakdown(EventOccurrence entry) {
          final key = '${entry.item.id}|${entry.date}';
          final actual = WorkOccurrenceHoursProjection.actualMinutesForOccurrence(
            item: entry.item,
            occurrenceDate: entry.date,
            sessions: workSessions,
            now: now,
          );
          final hours = CallOutHours(
            scheduledMinutes: WorkHoursSummary.sumIntervalMinutes(entry.item.intervals),
            loggedExtraMinutes: overtimeFor(entry),
            actualMinutes: actual,
            doubleDay: overtimeByOccurrence[key]?.doubleDay == true,
          );
          final rate = preferences?.callOutMultiplierForEmployer(overtimeEmployerFor(entry)) ??
              callOutOvertimeMultiplier;
          final pending = actual == null && !completedOccurrenceKeys.contains(key);
          final label = actual != null
              ? 'Tracked'
              : 'Estimated';
          return [
            'Rostered: ${_hoursLabel(hours.scheduledMinutes)}',
            if (overtimeFor(entry) > 0)
              'Extra recorded: ${_hoursLabel(overtimeFor(entry))}',
            if (hours.doubleDayMinutes > 0) ...[
              '$label: ${_hoursLabel(hours.totalMinutes)}',
              doubleDayLabel(hours.doubleDayMinutes, pending: pending),
              if (hours.atCallOutRate > 0)
                '${callOutRateLabel(rate)}: ${_hoursLabel(hours.atCallOutRate)}',
            ] else
              '$label: ${_hoursLabel(hours.totalMinutes)} at ${workRateText(rate)}',
          ].join(' \u00b7 ');
        }

        String? historyHoursLabel(EventOccurrence entry, bool reviewTime) {
          final training = entry.item.workCategory == WorkCategory.training;
          if (!isShift(entry) && !training) return null;
          if (sessionState.asData == null) return null;
          final tracked =
              WorkOccurrenceHoursProjection.actualMinutesForOccurrence(
                item: entry.item,
                occurrenceDate: entry.date,
                sessions: workSessions,
                now: now,
              );
          if (tracked == null && !hoursReady) return null;
          final scheduled = WorkHoursSummary.sumIntervalMinutes(
            entry.item.intervals,
          );
          final extra = overtimeFor(entry);
          final completedCallOut =
              entry.item.workCategory == WorkCategory.callOut &&
              completedOccurrenceKeys.contains(
                '${entry.item.id}|${entry.date}',
              );
          return [
            if (entry.item.workCategory == WorkCategory.callOut &&
                activeFilter != 'Call-outs')
              'Call-out',
            training ? trainingStatus(entry) : shiftStatus(entry),
            if (tracked != null)
              '${_hoursLabel(tracked)} tracked'
            else if (!reviewTime && completedCallOut && extra > 0)
              '${_hoursLabel(callOutRecordedWorkedMinutes(scheduledMinutes: scheduled, loggedExtraMinutes: extra))} estimated'
            else if (!reviewTime && entry.item.intervals.isNotEmpty)
              '${_hoursLabel(scheduled)} rostered',
          ].join(' · ');
        }

        Iterable<Widget> compactScheduleRows(
          List<EventOccurrence> entries, {
          required bool past,
        }) sync* {
          final theme = Theme.of(context);
          final colors = theme.colorScheme;
          final palette = theme.extension<SchedulePalette>();
          final off = activeFilter == 'Days Off';
          final groupMonths =
              widget.kind == ScheduleKind.work &&
              past &&
              entries.isNotEmpty &&
              (entries.first.date.year != entries.last.date.year ||
                  entries.first.date.month != entries.last.date.month);
          for (final (index, entry) in entries.indexed) {
            final item = entry.item;
            final isWork = item.kind == ScheduleKind.work;
            final date = localizations.formatFullDate(entry.date.toDateTime());
            final (icon, tint) = switch (item.kind) {
              ScheduleKind.work => switch (item.workCategory) {
                WorkCategory.restDay || WorkCategory.dayOff =>
                  (Icons.weekend_outlined, colors.primary),
                WorkCategory.training => (Icons.school_outlined, palette?.training),
                WorkCategory.leave => (Icons.event_busy_outlined, palette?.work),
                WorkCategory.callOut => (Icons.more_time, palette?.work),
                _ => (Icons.work_outline, palette?.work),
              },
              ScheduleKind.classSession => (Icons.school_outlined, palette?.school),
              ScheduleKind.deadline => (
                item.deadlineType == DeadlineType.examination
                    ? Icons.quiz_outlined
                    : Icons.assignment_outlined,
                palette?.deadline,
              ),
              ScheduleKind.personal => (
                Icons.event_outlined,
                palette?.personal,
              ),
            };
            if (groupMonths &&
                (index == 0 ||
                    entries[index - 1].date.year != entry.date.year ||
                    entries[index - 1].date.month != entry.date.month)) {
              yield Padding(
                padding: EdgeInsets.only(
                  top: index == 0 ? 0 : StudyShiftSpacing.x5,
                  bottom: StudyShiftSpacing.x2,
                ),
                child: Semantics(
                  header: true,
                  child: Text(
                    localizations.formatMonthYear(entry.date.toDateTime()),
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
              );
            } else if (index > 0 && isWork) {
              yield const SizedBox(height: StudyShiftSpacing.x3);
            } else if (index > 0) {
              yield Divider(
                height: 1,
                indent: 60,
                endIndent: 16,
                color: colors.outlineVariant.withValues(alpha: .70),
              );
            }
            final title = scheduleDisplayTitle(item);
            final code = off ? item.code?.trim() : entryListCode(item, title);
            final normalizedTitle = title.trim().toLowerCase();
            final showTitle = !off ||
                (normalizedTitle != code?.toLowerCase() &&
                    !{'day off', 'days off', 'off'}.contains(normalizedTitle));
            final intervals = [...item.intervals]
              ..sort((a, b) => a.startEpochMinute.compareTo(b.startEpochMinute));
            final reviewTime = !item.hasNoTime &&
                (intervals.isEmpty ||
                    queries.resolveOccurrence(entry).issues.isNotEmpty);
            final callOut = item.workCategory == WorkCategory.callOut;
            final timing = [
              if (!past && callOut && activeFilter != 'Call-outs') 'Call-out',
              if (item.hasNoTime)
                item.kind == ScheduleKind.deadline ? 'Due this day' : 'All day'
              else if (reviewTime)
                'Time needs review'
              else
                intervals
                    .map(
                      (i) => formatInterval(
                        i,
                        use24Hour: use24,
                        relativeToOccurrence: isWork,
                      ),
                    )
                    .join('\n'),
              if (isWork && code != null && code.isNotEmpty && intervals.length <= 1)
                'Code $code',
            ].join(' · ');
            final location = item.location?.trim();
            final employer = item.employerName?.trim();
            // Only suppress an explicit label or generated employer/code title.
            // A short employer name can also occur inside an unrelated word.
            bool titleNamesEmployer(String name) {
              if (!showTitle) return false;
              final label = name.toLowerCase();
              if (normalizedTitle == label) return true;
              final rosterCode = item.code?.trim().toLowerCase();
              if (rosterCode == null || rosterCode.isEmpty) return false;
              final prefix = '$label $rosterCode';
              return normalizedTitle == prefix ||
                  normalizedTitle.startsWith('$prefix - ');
            }

            final details = [
              if (isWork &&
                  employer != null &&
                  employer.isNotEmpty &&
                  !titleNamesEmployer(employer))
                employer,
              if (isWork &&
                  code != null &&
                  code.isNotEmpty &&
                  intervals.length > 1)
                'Code $code',
              if (!isWork && code != null)
                item.kind == ScheduleKind.personal ? code : 'Course code: $code',
              if (!isWork && location != null && location.isNotEmpty) location,
              if (item.kind == ScheduleKind.deadline)
                completedOccurrenceKeys.contains('${item.id}|${entry.date}')
                    ? 'Completed'
                    : past
                    ? 'Not completed'
                    : deadlineCountdownLabel(item, today) ?? 'Not completed',
              if (activeFilter == 'Overtime' && hoursReady) ...[
                if (item.workCategory == WorkCategory.callOut) 'Call-out',
                shiftStatus(entry),
                if (adjustmentFor(entry)?.mealAllowanceReceived == true)
                  'Meal allowance received',
                if (item.workCategory == WorkCategory.callOut)
                  callOutBreakdown(entry)
                else if (adjustmentFor(entry)?.doubleDay == true)
                  shiftDoubleDayLabel(entry),
                ?overtimeHoursLabel(entry),
              ] else if (isWork && past) ...[
                ?historyHoursLabel(entry, reviewTime),
                if (isShift(entry) && overtimeFor(entry) > 0)
                  '${_hoursLabel(overtimeFor(entry))} logged extra',
              ],
            ];
            final conflict = conflicts.contains(occurrenceKey(entry));
            void openDetails() => showScheduleDetails(
              context,
              ref,
              item,
              occurrenceDate: entry.date,
              clock: widget.clock,
            );
            final dateText = Text(
              entry.date.year == today.year ? reportDate(entry.date) : date,
              style:
                  (isWork
                          ? theme.textTheme.labelLarge
                          : theme.textTheme.labelMedium)
                      ?.copyWith(color: colors.onSurfaceVariant),
            );
            final chevron = Icon(
              Icons.chevron_right_rounded,
              size: 20,
              color: colors.onSurfaceVariant,
            );
            final symbol = DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: (tint ?? colors.primary).withValues(alpha: .12),
              ),
              child: Padding(
                padding: const EdgeInsets.all(StudyShiftSpacing.x2),
                child: Icon(icon, size: 20, color: tint ?? colors.primary),
              ),
            );
            // Use the full card width for intervals and status on phones.
            final stack =
                MediaQuery.sizeOf(context).width < (isWork ? 480 : 360) ||
                MediaQuery.textScalerOf(context).scale(14) > 18;
            final content = Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (stack)
                  Row(
                    children: [
                      symbol,
                      const SizedBox(width: StudyShiftSpacing.x2),
                      Expanded(child: dateText),
                      chevron,
                    ],
                  )
                else
                  dateText,
                SizedBox(
                  height: stack ? StudyShiftSpacing.x2 : StudyShiftSpacing.x1,
                ),
                if (showTitle) Text(title, style: theme.textTheme.titleMedium),
                if (showTitle) const SizedBox(height: StudyShiftSpacing.x1),
                Text(
                  timing,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w500,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                if (isWork && details.isNotEmpty)
                  const SizedBox(height: StudyShiftSpacing.x1),
                for (final detail in details) ...[
                  const SizedBox(height: StudyShiftSpacing.x1),
                  Text(
                    detail,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
                if (conflict)
                  Text(
                    'Schedule conflict',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.error,
                    ),
                  ),
              ],
            );
            yield Semantics(
              button: true,
              excludeSemantics: true,
              onTap: openDetails,
              label: [
                date,
                if (!isWork) scheduleItemContextLabel(item),
                if (showTitle) title,
                timing,
                ...details,
                if (conflict) 'Schedule conflict',
              ].join(', '),
              child: Material(
                color: colors.surfaceContainerLow,
                borderRadius: isWork
                    ? BorderRadius.circular(StudyShiftSpacing.cardRadius)
                    : BorderRadius.vertical(
                        top: Radius.circular(index == 0 ? 16 : 0),
                        bottom: Radius.circular(
                          index == entries.length - 1 ? 16 : 0,
                        ),
                      ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: openDetails,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 48),
                    child: Padding(
                      padding: EdgeInsets.all(
                        isWork
                            ? StudyShiftSpacing.cardPadding
                            : StudyShiftSpacing.x3,
                      ),
                      child: stack
                          ? content
                          : Row(
                              children: [
                                symbol,
                                const SizedBox(width: StudyShiftSpacing.x3),
                                Expanded(child: content),
                                chevron,
                              ],
                            ),
                    ),
                  ),
                ),
              ),
            );
          }
        }

        Widget entryReview(
          String label,
          List<(EventOccurrence, int)> rows, {
          bool refreshed = false,
        }) {
          return TextButton(
            onPressed: () async {
              final selected = await showModalBottomSheet<EventOccurrence>(
                context: context,
                isScrollControlled: true,
                showDragHandle: true,
                builder: (sheet) => SafeArea(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: MediaQuery.sizeOf(sheet).height * .72,
                    ),
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: rows.length + 1,
                      itemBuilder: (_, index) {
                        if (index == 0) {
                          return ListTile(
                            title: Text(label),
                            subtitle: Text(
                              refreshed
                                  ? 'All dates · Hours unchanged'
                                  : monthTitle,
                            ),
                            trailing: const CloseButton(),
                          );
                        }
                        final (entry, minutes) = rows[index - 1];
                        return ListTile(
                          title: Text(scheduleDisplayTitle(entry.item)),
                          subtitle: Text([
                            if (refreshed)
                              localizations.formatShortDate(entry.date.toDateTime())
                            else
                              reportDate(entry.date),
                            if (entry.item.workCategory == WorkCategory.callOut)
                              'Call-out',
                            for (final block in entry.item.intervals)
                              formatInterval(
                                block,
                                use24Hour: use24,
                                relativeToOccurrence: true,
                              ),
                            _hoursLabel(minutes),
                          ].join(' · ')),
                          trailing: const Icon(Icons.chevron_right_rounded),
                          onTap: () => Navigator.pop(sheet, entry),
                        );
                      },
                    ),
                  ),
                ),
              );
              if (!context.mounted) return;
              if (refreshed) {
                ref.read(shiftRefreshNoticeProvider.notifier).dismiss();
              }
              if (selected == null) return;
              showScheduleDetails(
                context,
                ref,
                selected.item,
                occurrenceDate: selected.date,
              );
            },
            child: Row(
              children: [
                Icon(
                  refreshed
                      ? Icons.check_circle_outline
                      : Icons.pending_actions_outlined,
                  size: 20,
                ),
                const SizedBox(width: 8),
                Expanded(child: Text(label)),
                const SizedBox(width: 8),
                Text(refreshed ? 'View' : 'Review'),
              ],
            ),
          );
        }

        final refresh = widget.kind == ScheduleKind.work
            ? ref.watch(shiftRefreshNoticeProvider)
            : null;
        final updated = [
          if (refresh != null && refresh.isNotEmpty)
            for (final item in allItems)
              if (refresh.contains(item.id))
                (
                  EventOccurrence(item: item, date: item.startDate),
                  WorkHoursSummary.sumIntervalMinutes(item.intervals),
                ),
        ];

        return ListView(
          padding: const EdgeInsets.fromLTRB(
            StudyShiftSpacing.pageMargin,
            StudyShiftSpacing.x2,
            StudyShiftSpacing.pageMargin,
            112,
          ),
          children: [
            if (widget.heading case final heading?) ...[
              heading,
              const SizedBox(height: StudyShiftSpacing.x2),
            ],
            if (widget.kind == ScheduleKind.work) ...[
              Row(
                children: [
                  IconButton(
                    key: const ValueKey('work-overview-previous-month'),
                    tooltip: monthly ? 'Previous month' : 'Previous pay period',
                    onPressed: () => movePeriod(false),
                    icon: const Icon(Icons.chevron_left_rounded),
                    style: _periodArrowStyle(context),
                  ),
                  Expanded(
                    child: TextButton(
                      key: const ValueKey('work-pay-period'),
                      onPressed: () => _choosePeriod(period, today),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Semantics(
                            liveRegion: true,
                            child: Text(
                              monthTitle,
                              key: const ValueKey('work-overview-month-label'),
                              textAlign: TextAlign.center,
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                          ),
                          Wrap(
                            crossAxisAlignment: WrapCrossAlignment.center,
                            alignment: WrapAlignment.center,
                            children: [
                              Text(
                                payLabels[period.cycle]!,
                                style: Theme.of(context).textTheme.labelMedium
                                    ?.copyWith(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .primary,
                                    ),
                              ),
                              const Icon(Icons.expand_more_rounded, size: 18),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('work-overview-next-month'),
                    tooltip: monthly ? 'Next month' : 'Next pay period',
                    onPressed: () => movePeriod(true),
                    icon: const Icon(Icons.chevron_right_rounded),
                    style: _periodArrowStyle(context),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (!hoursReady) const _WorkHoursRecovery(),
              if (hoursReady) Card(
                key: const ValueKey('work-overview-summary'),
                color: Theme.of(context).colorScheme.surfaceContainer,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(
                    StudyShiftSpacing.cardRadius,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: StudyShiftSpacing.x1,
                  ),
                  child: _WorkMetrics(
                    children: [
                        _WorkSummary(
                          label: 'Hours worked',
                          value: _hoursLabel(totalWorkMinutes),
                          hint: estimatedShiftMinutes > 0
                              ? 'Includes estimates'
                              : null,
                          onTap: () => _showWorkSummarySheet(
                            context,
                            title: 'Hours worked · $monthTitle',
                            reconciliation: HourReconciliationPage(
                              start: monthStart,
                              end: monthEnd,
                              clock: widget.clock,
                            ),
                            rows: [
                              ('Hours worked', _hoursLabel(totalWorkMinutes)),
                              if (estimatedShiftMinutes > 0)
                                (
                                  'Includes estimated time without tracking',
                                  estimatedShiftMinutes == totalWorkMinutes
                                      ? 'All hours'
                                      : _hoursLabel(estimatedShiftMinutes),
                                ),
                              if (missingEmployerCount > 0)
                                ('Shifts without a saved employer',
                                  '$missingEmployerCount'),
                              if (scheduledMinutes > 0 &&
                                  (callOutWorkMinutes > 0 ||
                                      unscheduledShiftMinutes > 0 ||
                                      overtimeMinutes > 0))
                                (
                                  'Shift hours counted',
                                  _hoursLabel(scheduledMinutes),
                                ),
                              if (unscheduledShiftMinutes > 0)
                                (
                                  'Unscheduled shift hours tracked',
                                  _hoursLabel(unscheduledShiftMinutes),
                                ),
                              if (callOutWorkMinutes > 0)
                                (
                                  'Call-out hours worked',
                                  _hoursLabel(callOutWorkMinutes),
                                ),
                              if (extraMinutesCounted > 0)
                                (
                                  'Extra time counted',
                                  _hoursLabel(extraMinutesCounted),
                                ),
                              if (doubleDayMinutes > 0 || callOutMinutesByRate.isNotEmpty)
                                ('Included in hours worked', null),
                              for (final rate in callOutMinutesByRate.entries)
                                (callOutRateLabel(rate.key), _hoursLabel(rate.value)),
                              if (doubleDayMinutes > 0) ...[
                                (
                                  'Double day · 2×',
                                  _hoursLabel(doubleDayMinutes),
                                ),
                                ('Pay equivalent only', null),
                                (
                                  'Double day at regular pay',
                                  _hoursLabel(doubleDayPayMinutes(doubleDayMinutes)),
                                ),
                              ],
                              if (totalRosteredShiftMinutes !=
                                      totalWorkMinutes ||
                                  futureRosteredShiftMinutes > 0 ||
                                  pastUnconfirmedRosteredShiftMinutes > 0 ||
                                  unconfirmedOvertimeMinutes > 0)
                                ('Roster and unconfirmed time', null),
                              if (totalRosteredShiftMinutes !=
                                      totalWorkMinutes ||
                                  futureRosteredShiftMinutes > 0 ||
                                  pastUnconfirmedRosteredShiftMinutes > 0)
                                (
                                  'Rostered total',
                                  _hoursLabel(totalRosteredShiftMinutes),
                                ),
                              if (futureRosteredShiftMinutes > 0)
                                (
                                  'Upcoming rostered hours',
                                  _hoursLabel(futureRosteredShiftMinutes),
                                ),
                              if (pastUnconfirmedRosteredShiftMinutes > 0)
                                (
                                  'Past unconfirmed rostered hours',
                                  _hoursLabel(
                                    pastUnconfirmedRosteredShiftMinutes,
                                  ),
                                ),
                              if (unconfirmedOvertimeMinutes > 0)
                                (
                                  'Unconfirmed extra hours',
                                  _hoursLabel(unconfirmedOvertimeMinutes),
                                ),
                              if (trainingMinutes > 0)
                                ('Separate from work hours', null),
                              if (trainingMinutes > 0)
                                (
                                  'Training hours',
                                  _hoursLabel(trainingMinutes),
                                ),
                            ],
                          ),
                        ),
                        _WorkSummary(
                          label: 'Shifts & call-outs',
                          value: '$shiftCount',
                          onTap: () {
                            final groups = <String, List<EventOccurrence>>{
                              'Current': [],
                              'Upcoming': [],
                              'Past': [],
                            };
                            for (final entry in rosteredWorkOccurrences) {
                              final key = '${entry.item.id}|${entry.date}';
                              final current =
                                  !completedOccurrenceKeys.contains(key) &&
                                  (startedSessionOccurrenceKeys.contains(key) ||
                                      activeOccurrenceKeys.contains(key));
                              groups[current
                                      ? 'Current'
                                      : isUpcomingShift(entry)
                                      ? 'Upcoming'
                                      : 'Past']!
                                  .add(entry);
                            }
                            String rosterDetails(EventOccurrence entry) {
                              final actual = WorkOccurrenceHoursProjection.actualMinutesForOccurrence(
                                item: entry.item,
                                occurrenceDate: entry.date,
                                sessions: workSessions,
                                now: now,
                              );
                              final scheduled = WorkHoursSummary.sumIntervalMinutes(entry.item.intervals);
                              final extra = overtimeFor(entry);
                              return [
                                [
                                  shiftStatus(entry),
                                  if (entry.item.workCategory == WorkCategory.callOut) 'Call-out',
                                  '${_hoursLabel(scheduled)} rostered',
                                ].join(' · '),
                                for (final block in entry.item.intervals)
                                  formatInterval(
                                    block,
                                    use24Hour: use24,
                                    relativeToOccurrence: true,
                                  ),
                                if (actual != null) '${_hoursLabel(actual)} tracked',
                if (actual == null && completedOccurrenceKeys.contains(
                    '${entry.item.id}|${entry.date}'))
                  'Completed without tracking · estimated',
                if (entry.item.employerName?.trim().isNotEmpty != true)
                  'No saved employer',
                                if (extra > 0) '${_hoursLabel(extra)} extra recorded',
                              ].join('\n');
                            }

                            final unrostered = unscheduledSessions.toList()
                              ..sort((a,b) => b.intervals.first.startedAt.compareTo(a.intervals.first.startedAt));
                            _showWorkSummarySheet(
                              context,
                              title: 'Shifts & call-outs · $monthTitle',
                              rows: [
                                ('Shifts & call-outs', '$shiftCount'),
                                if (unrostered.isNotEmpty) ...[
                                  ('Rostered', '${rosteredWorkOccurrences.length}'),
                                  ('Unscheduled', '${unrostered.length}'),
                                ],
                                (
                                  'Upcoming hours',
                                  _hoursLabel(futureRosteredShiftMinutes),
                                ),
                                (
                                  'Past unconfirmed hours',
                                  _hoursLabel(
                                    pastUnconfirmedRosteredShiftMinutes,
                                  ),
                                ),
                                for (final group in groups.entries)
                                  if (group.value.isNotEmpty) ...[
                                    (group.key, null),
                                    for (final entry
                                        in (group.key == 'Upcoming'
                                            ? group.value.reversed
                                            : group.value))
                                      (
                                        '${reportDate(entry.date)} · ${scheduleDisplayTitle(entry.item)}',
                                        rosterDetails(entry),
                                      ),
                                  ],
                                if (unrostered.isNotEmpty) ...[
                                  ('Unscheduled work', null),
                                  for (final session in unrostered)
                                    (
                                      '${reportDate(session.occurrenceDate)} · ${session.title}',
                                      [
                                        session.category == WorkCategory.callOut ? 'Call-out' : 'Shift',
                                        session.isCompleted ? 'Completed' : session.isPaused ? 'Paused' : 'Working',
                                        '${_hoursLabel(session.workedDurationAt(now.toUtc()).inMinutes)} worked',
                                      ].join(' · '),
                                    ),
                                ],
                              ],
                            );
                          },
                        ),
                        _WorkSummary(
                          label: 'Training',
                          value: _hoursLabel(trainingMinutes),
                          onTap: () => _showWorkSummarySheet(
                            context,
                            title: 'Training · $monthTitle',
                            rows: [
                              (
                                'Scheduled sessions',
                                '${scheduledTrainingOccurrences.length} ${scheduledTrainingOccurrences.length == 1 ? 'session' : 'sessions'}',
                              ),
                              (
                                'Completed sessions',
                                '$completedTrainingCount ${completedTrainingCount == 1 ? 'session' : 'sessions'}',
                              ),
                              (
                                'In-progress sessions',
                                '$inProgressTrainingCount ${inProgressTrainingCount == 1 ? 'session' : 'sessions'}',
                              ),
                              (
                                'Completed training hours',
                                _hoursLabel(completedTrainingMinutes),
                              ),
                              (
                                'In-progress training hours',
                                _hoursLabel(inProgressTrainingMinutes),
                              ),
                              for (final entry in scheduledTrainingOccurrences)
                                (
                                  '${localizations.formatMediumDate(DateTime(entry.date.year, entry.date.month, entry.date.day))} · ${entry.item.title}',
                                  '${trainingStatus(entry)} · ${_hoursLabel(WorkHoursSummary.sumIntervalMinutes(entry.item.intervals))}',
                                ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              if (updated.isNotEmpty)
                entryReview(
                  updated.length == 1
                      ? '1 older shift entry updated'
                      : '${updated.length} older shift entries updated',
                  updated,
                  refreshed: true,
                ),
              if (refresh != null && refresh.isEmpty)
                ListTile(
                  title: const Text('Older shift details could not be updated'),
                  subtitle: const Text('Your saved entries are unchanged.'),
                  trailing: TextButton(
                    onPressed: () {
                      ref.read(shiftRefreshNoticeProvider.notifier).dismiss();
                      ref.invalidate(scheduleItemsProvider);
                    },
                    child: const Text('Retry'),
                  ),
                ),
              if (hoursReady && pastUnconfirmedRosteredShiftMinutes > 0)
                entryReview(
                  '${_hoursLabel(pastUnconfirmedRosteredShiftMinutes)} rostered awaiting confirmation',
                  [
                    for (final entry in pendingRoster)
                      (entry, WorkHoursSummary.sumIntervalMinutes(entry.item.intervals)),
                  ],
                ),
              if (hoursReady && unconfirmedOvertimeMinutes > 0)
                entryReview(
                  '${_hoursLabel(unconfirmedOvertimeMinutes)} extra awaiting confirmation',
                  pendingExtra,
                ),
              if (hoursReady &&
                  activeFilter == 'Overtime' &&
                  callOutMinutesByRate.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    [
                      for (final rate in callOutMinutesByRate.entries)
                        '${callOutRateLabel(rate.key)}: ${_hoursLabel(rate.value)}',
                    ].join('\n'),
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ),
              if (hoursReady &&
                  activeFilter == 'Overtime' &&
                  (standardRateTopUpMinutes > 0 ||
                      premiumEligibleMinutes > 0)) ...[
                const SizedBox(height: 8),
                Text(
                  'Additional credited: ${_hoursLabel(creditedAdditionalMinutes)}'
                  ' · Standard-rate top-up: ${_hoursLabel(standardRateTopUpMinutes)}'
                  ' · Premium-eligible: ${_hoursLabel(premiumEligibleMinutes)}',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
              const SizedBox(height: StudyShiftSpacing.x2),
            ],
            if (widget.kind == ScheduleKind.work &&
                widget.afterWorkSummary != null) ...[
              widget.afterWorkSummary!,
              const SizedBox(height: StudyShiftSpacing.x2),
            ],
            if (filters.isNotEmpty) ...[
              Scrollbar(
                controller: _filterScroll,
                thumbVisibility: widget.kind == ScheduleKind.work,
                thickness: widget.kind == ScheduleKind.work ? 3 : 2,
                child: SingleChildScrollView(
                  controller: _filterScroll,
                  padding: const EdgeInsets.only(bottom: 4),
                  key: const ValueKey('schedule-filter-scroll'),
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (var index = 0; index < filters.length; index++) ...[
                        if (index > 0)
                          const SizedBox(width: StudyShiftSpacing.x2),
                        ChoiceChip(
                          key: _filterKeys.putIfAbsent(
                            filters[index],
                            () => GlobalKey(),
                          ),
                          label: Text(filters[index]),
                          shape: const StadiumBorder(),
                          backgroundColor: Theme.of(context)
                              .colorScheme
                              .surfaceContainerLow,
                          labelPadding: EdgeInsets.symmetric(
                            horizontal: widget.kind == ScheduleKind.work ? 3 : 6,
                          ),
                          materialTapTargetSize: MaterialTapTargetSize.padded,
                          selected: activeFilter == filters[index],
                          selectedColor: Theme.of(context).colorScheme.primary,
                          labelStyle: Theme.of(context).textTheme.labelLarge
                              ?.copyWith(
                                color: activeFilter == filters[index]
                                    ? Theme.of(context).colorScheme.onPrimary
                                    : Theme.of(context)
                                          .colorScheme
                                          .onSurfaceVariant,
                              ),
                          onSelected: (_) => setState(() {
                            _selectedFilter = filters[index];
                            _showAllWork = false;
                            _showAllPastEntries = false;
                            WidgetsBinding.instance.addPostFrameCallback((_) {
                              if (!mounted || !_filterScroll.hasClients) return;
                              final chip = _filterKeys[_selectedFilter]
                                  ?.currentContext
                                  ?.findRenderObject();
                              if (chip != null && chip.attached) {
                                _filterScroll.position.ensureVisible(
                                  chip,
                                  alignment: .5,
                                  duration: AppMotion.duration(
                                    context,
                                    AppMotion.change,
                                  ),
                                );
                              }
                            });
                          }),
                          showCheckmark: false,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: StudyShiftSpacing.x2),
            ],
            if (visibleActiveDuties.isNotEmpty) ...[
              Text(
                'Happening now',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 12),
              for (
                var index = 0;
                index < visibleActiveDuties.length;
                index++
              ) ...[
                ScheduleEventTile(
                  item: visibleActiveDuties[index].item,
                  use24Hour: use24,
                  inCallOutList: activeFilter == 'Call-outs',
                  showExtendedWorkDetails: widget.kind != ScheduleKind.work,
                  statusLabel: sessionState.asData == null
                      ? null
                      : shiftStatus(visibleActiveDuties[index]),
                  workHoursLabel: hoursReady
                      ? overtimeHoursLabel(visibleActiveDuties[index])
                      : null,
                  conflict: conflicts.contains(
                    occurrenceKey(visibleActiveDuties[index]),
                  ),
                  reviewTime: issues.contains(
                    occurrenceKey(visibleActiveDuties[index]),
                  ),
                  dateLabel: localizations.formatMediumDate(
                    DateTime(
                      visibleActiveDuties[index].date.year,
                      visibleActiveDuties[index].date.month,
                      visibleActiveDuties[index].date.day,
                    ),
                  ),
                  onTap: () => showScheduleDetails(
                    context,
                    ref,
                    visibleActiveDuties[index].item,
                    occurrenceDate: visibleActiveDuties[index].date,
                  ),
                ),
                if (index < visibleActiveDuties.length - 1)
                  const SizedBox(height: 10),
              ],
              const SizedBox(height: 20),
            ],
            if (widget.kind == ScheduleKind.work &&
                (activeFilter != 'Overtime' || hoursReady) &&
                (upcoming.isNotEmpty ||
                    (activeFilter != null &&
                        activeFilter != 'Shifts' &&
                        visibleActiveDuties.isEmpty &&
                        pastEntries.isEmpty &&
                        !showEarlierHistory))) ...[
              Row(
                children: [
                  Expanded(
                    child: Text(
                      activeFilter == 'Days Off'
                          ? 'Upcoming days off'
                          : activeFilter == 'Overtime'
                          ? 'Overtime records'
                          : activeFilter == 'Leave'
                          ? 'Scheduled leave'
                          : activeFilter == null
                          ? 'Upcoming shifts'
                          : 'Upcoming ${activeFilter.toLowerCase()}',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  if (upcoming.length > 3)
                    TextButton(
                      onPressed: () => setState(() {
                        _showAllWork = !_showAllWork;
                      }),
                      child: Text(_showAllWork ? 'Show less' : 'See all'),
                    ),
                ],
              ),
              const SizedBox(height: 12),
            ],
            if (widget.kind != ScheduleKind.work &&
                (widget.kind != ScheduleKind.personal ||
                    upcoming.isNotEmpty ||
                    (pastEntries.isEmpty && !showEarlierHistory)) &&
                (widget.kind != ScheduleKind.classSession ||
                    upcoming.isNotEmpty ||
                    hasUpcomingClasses)) ...[
              Row(
                children: [
                  Expanded(
                    child: Text(
                      activeFilter == null
                          ? 'Upcoming'
                          : activeFilter == 'Days Off'
                          ? 'Upcoming days off'
                          : activeFilter == 'Overtime'
                          ? 'Overtime records'
                          : activeFilter == 'Leave'
                          ? 'Scheduled leave'
                          : activeFilter == studyClassFilter
                          ? _showAllClasses
                                ? 'Upcoming ${studyClassFilter.toLowerCase()}'
                                : 'This week’s ${studyClassFilter.toLowerCase()}'
                          : 'Upcoming ${activeFilter.toLowerCase()}',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  if (hasUpcomingClasses)
                    TextButton(
                      onPressed: () =>
                          setState(() => _showAllClasses = !_showAllClasses),
                      child: Text(_showAllClasses ? 'This week' : 'See all'),
                    ),
                ],
              ),
              const SizedBox(height: 12),
            ],
            if (upcoming.isEmpty &&
                (activeFilter != 'Overtime' || hoursReady) &&
                visibleActiveDuties.isEmpty &&
                !showEarlierHistory &&
                (pastEntries.isEmpty ||
                    widget.kind == ScheduleKind.classSession))
              _buildEmptyPanel(
                context: context,
                savedItems: historyItems,
                compact: compactLayout || pastEntries.isNotEmpty,
                activeFilter: activeFilter,
                allUpcoming: allUpcoming,
                studyProfile: studyProfile,
              )
            else
              ...compactScheduleRows(visibleUpcoming, past: false),
            if (pastEntries.isNotEmpty || showEarlierHistory) ...[
              if (widget.kind != ScheduleKind.work ||
                  visibleUpcoming.isNotEmpty)
                const SizedBox(height: StudyShiftSpacing.x4),
              OverflowBar(
                alignment: MainAxisAlignment.spaceBetween,
                spacing: StudyShiftSpacing.x2,
                overflowAlignment: OverflowBarAlignment.start,
                children: [
                  Semantics(
                    header: true,
                    child: Text(
                      'Past ${activeFilter?.toLowerCase() ?? 'events'}',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  if (hasOlderPastEntries || pastEntries.length > 5)
                    TextButton(
                      onPressed: () => setState(
                        () => _showAllPastEntries = !_showAllPastEntries,
                      ),
                      child: Text(
                        _showAllPastEntries ? 'Show recent' : 'Show all past',
                      ),
                    ),
                ],
              ),
              const SizedBox(height: StudyShiftSpacing.x2),
              if (showEarlierHistory)
                Text(
                  'No records in the last 30 days.',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ...compactScheduleRows(visiblePastEntries, past: true),
            ],
          ],
        );
      },
    );
  }
}

ButtonStyle _periodArrowStyle(BuildContext context) => IconButton.styleFrom(
  backgroundColor: Theme.of(context).colorScheme.surfaceContainerLow,
  foregroundColor: Theme.of(context).colorScheme.onSurface,
  minimumSize: const Size.square(40),
  tapTargetSize: MaterialTapTargetSize.padded,
);

class _WorkMetrics extends StatelessWidget {
  const _WorkMetrics({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      if (constraints.maxWidth < MediaQuery.textScalerOf(context).scale(288)) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        );
      }
      return Row(
        children: [
          for (final (index, metric) in children.indexed) ...[
            if (index > 0)
              const SizedBox(height: 36, child: VerticalDivider(width: 1)),
            Expanded(child: metric),
          ],
        ],
      );
    },
  );
}

class _WorkSummary extends StatelessWidget {
  const _WorkSummary({
    required this.label,
    required this.value,
    this.hint,
    this.onTap,
  });

  final String? hint;

  final String label;
  final String value;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 54),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Flexible(
                  child: Text(
                    value,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      color: Theme.of(context).colorScheme.primary,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                const Icon(Icons.chevron_right_rounded, size: 16),
              ],
            ),
            Text(
              label,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
                height: 1.25,
                fontWeight: FontWeight.w500,
              ),
            ),
            if (hint != null)
              Text(
                hint!,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

// Keep the compact hours breakdown together, including its rate equivalents.
// The other sheets can contain long histories and continue to build lazily.
Widget _summaryBody({
  required bool hours,
  required List<Widget> children,
}) {
  const padding = EdgeInsets.fromLTRB(20, 4, 20, 24);
  if (hours) {
    return SingleChildScrollView(
      padding: padding,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }
  return ListView(shrinkWrap: true, padding: padding, children: children);
}

Future<void> _showWorkSummarySheet(
  BuildContext context, {
  required String title,
  required List<(String, String?)> rows,
  HourReconciliationPage? reconciliation,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (context) => SafeArea(
    child: ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * .72,
      ),
      child: _summaryBody(
        hours: reconciliation != null,
        children: [
          Row(
            children: [
              Expanded(
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(title, style: Theme.of(context).textTheme.titleLarge),
                    if (reconciliation != null)
                      TextButton.icon(
                        onPressed: () => Navigator.of(context).push<void>(
                          MaterialPageRoute(builder: (_) => reconciliation),
                        ),
                        icon: const Icon(Icons.compare_arrows),
                        label: const Text('Reconcile hours'),
                      ),
                  ],
                ),
              ),
              const CloseButton(),
            ],
          ),
          const SizedBox(height: 12),
          for (final row in rows)
            if (row.$2 == null)
              Padding(
                padding: const EdgeInsets.only(top: 16, bottom: 4),
                child: Semantics(
                  header: true,
                  child: Text(
                    row.$1,
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  ),
                ),
              )
            else ...[
              ListTile(
                key: ValueKey('work-summary-row-${row.$1}'),
                contentPadding: EdgeInsets.zero,
                title: Text(row.$1),
                subtitle:
                    row.$2!.contains(' · ') ||
                        MediaQuery.textScalerOf(context).scale(16) > 20
                    ? Text(row.$2!)
                    : null,
                trailing:
                    row.$2!.contains(' · ') ||
                        MediaQuery.textScalerOf(context).scale(16) > 20
                    ? null
                    : Text(
                        row.$2!,
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
              ),
              const Divider(height: 1),
            ],
          if (reconciliation != null)
            TrackedPeriodHours(
              start: reconciliation.start,
              end: reconciliation.end,
              clock: reconciliation.clock,
            ),
        ],
      ),
    ),
  ),
);

class WorkPage extends ConsumerWidget {
  const WorkPage({super.key, this.clock});
  final DateTime Function()? clock;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final directory =
        ref.watch(appPreferencesProvider).asData?.value.workDirectory ??
        WorkDirectoryPreferences.defaults;
    final sections = directory.enabledSections;
    return Column(
      children: [
        Expanded(
          child: _ScheduleCollectionPage(
            kind: ScheduleKind.work,
            emptyTitle: 'Your work roster starts here',
            emptyDetail: 'Add a shift, training, rest day, leave or day off.',
            clock: clock,
            afterWorkSummary: sections.isEmpty
                ? null
                : Card(
                    child: ListTile(
                      minTileHeight: StudyShiftSpacing.touchTarget,
                      minVerticalPadding: 4,
                      leading: Icon(
                        Icons.folder_open_rounded,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                      title: Text(directory.title),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const WorkCodeLegendPage(),
                        ),
                      ),
                    ),
                  ),
          ),
        ),
      ],
    );
  }
}

class StudyPage extends ConsumerWidget {
  const StudyPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => _ScheduleCollectionPage(
    kind: ScheduleKind.classSession,
    kinds: const {ScheduleKind.classSession, ScheduleKind.deadline},
    emptyTitle: 'Your timetable starts here',
    emptyDetail: 'Add a class, assignment or examination.',
    heading: Card(
      child: ListTile(
        leading: MediaQuery.textScalerOf(context).scale(16) > 20
            ? null
            : const Icon(Icons.school_outlined),
        title: const Text('Academic terms'),
        subtitle: Text(
          ref.watch(academicTermsProvider).asData?.value.isEmpty == true
              ? 'No term set. Terms are optional.'
              : 'Institutions and semester dates',
        ),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => const AcademicTermsPage(),
          ),
        ),
      ),
    ),
  );
}

class PlansPage extends StatelessWidget {
  const PlansPage({super.key});
  @override
  Widget build(BuildContext context) => const _ScheduleCollectionPage(
    kind: ScheduleKind.personal,
    emptyTitle: 'Make room for your plans',
    emptyDetail:
        'Add appointments and the personal events you want to remember.',
  );
}

class _TimeReviewPanel extends StatelessWidget {
  const _TimeReviewPanel({required this.issues, required this.onSelect});
  final List<ScheduleTimeIssue> issues;
  final ValueChanged<EventOccurrence> onSelect;

  @override
  Widget build(BuildContext context) {
    final uniqueOccurrences = <String, EventOccurrence>{};
    for (final issue in issues) {
      final occurrence = issue.occurrence;
      uniqueOccurrences['${occurrence.item.id}-${occurrence.date}'] =
          occurrence;
    }
    final occurrences = uniqueOccurrences.values.toList();
    return Card(
      color: Theme.of(context).colorScheme.tertiaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.schedule_outlined,
                  color: Theme.of(context).colorScheme.onTertiaryContainer,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '${occurrences.length} ${occurrences.length == 1 ? 'event time needs' : 'event times need'} review. Open an event for time-zone and daylight-saving details.',
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: Theme.of(context).colorScheme.onTertiaryContainer,
                    ),
                  ),
                ),
              ],
            ),
            for (final occurrence in occurrences)
              TextButton.icon(
                onPressed: () => onSelect(occurrence),
                icon: const Icon(Icons.open_in_new_rounded),
                label: Text(
                  '${occurrence.item.title} · ${MaterialLocalizations.of(context).formatShortDate(DateTime(occurrence.date.year, occurrence.date.month, occurrence.date.day))}',
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _EmptyPanel extends StatelessWidget {
  const _EmptyPanel({
    required this.icon,
    required this.title,
    required this.detail,
    this.compact = false,
    this.actionLabel,
    this.onAction,
  });
  final IconData icon;
  final String title;
  final String detail;
  final bool compact;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      if (compact ||
          (constraints.maxHeight.isFinite && constraints.maxHeight < 230)) {
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Icon(
                    icon,
                    size: 24,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: Theme.of(context).textTheme.titleSmall
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          detail,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (actionLabel != null && onAction != null)
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: TextButton(
                    onPressed: onAction,
                    child: Text(actionLabel!),
                  ),
                ),
            ],
          ),
        );
      }
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 34, horizontal: 18),
        child: Column(
          children: [
            Icon(icon, size: 36, color: Theme.of(context).colorScheme.primary),
            const SizedBox(height: 12),
            Text(
              title,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            Text(
              detail,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: onAction,
                icon: const Icon(Icons.add_rounded),
                label: Text(actionLabel!),
              ),
            ],
          ],
        ),
      );
    },
  );
}

class _TodayEmptyState extends StatelessWidget {
  const _TodayEmptyState({
    required this.mode,
    required this.onAdd,
    required this.title,
  });

  final ScheduleMode mode;
  final VoidCallback? onAdd;
  final String title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (detail, action) = switch (mode) {
      ScheduleMode.workOnly => (
        'Schedule a shift, call-out, or overtime.',
        'Add work entry',
      ),
      ScheduleMode.schoolOnly => (
        'Add a class to your timetable.',
        'Add class',
      ),
      ScheduleMode.personalPlanner => ('Make a plan for this day.', 'Add plan'),
      ScheduleMode.workAndSchool => (
        'Add a shift, class, assignment or exam.',
        'Add event',
      ),
    };
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.calendar_today_outlined,
              size: 36,
              color: theme.colorScheme.primary,
            ),
            const SizedBox(height: 12),
            Text(
              title,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              detail,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            if (onAdd != null) ...[
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: onAdd,
                icon: const Icon(Icons.add_rounded),
                label: Text(action),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _AvailablePeriodsPanel extends StatelessWidget {
  const _AvailablePeriodsPanel({
    required this.periods,
    required this.showLocalTime,
    required this.use24Hour,
  });

  final List<AvailablePeriod> periods;
  final bool showLocalTime;
  final bool use24Hour;

  @override
  Widget build(BuildContext context) {
    if (periods.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final next = periods.first;
    final start = formatMinute(
      next.start.hour * 60 + next.start.minute,
      use24Hour: use24Hour,
    );
    final end = next.end.hour == 0 && next.end.minute == 0
        ? 'midnight'
        : formatMinute(
            next.end.hour * 60 + next.end.minute,
            use24Hour: use24Hour,
          );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Icon(
            Icons.hourglass_bottom_rounded,
            size: 18,
            color: theme.colorScheme.primary,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text.rich(
              TextSpan(
                style: theme.textTheme.bodyMedium,
                children: [
                  const TextSpan(
                    text: 'Available  ',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  TextSpan(text: '$start–$end'),
                  if (showLocalTime) const TextSpan(text: ' · local time'),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PageLoading extends StatelessWidget {
  const _PageLoading();
  @override
  Widget build(BuildContext context) =>
      const Center(child: CircularProgressIndicator());
}

/// Keep saved shifts available while their supporting records recover.
class _WorkHoursRecovery extends ConsumerWidget {
  const _WorkHoursRecovery();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tracking = ref.watch(workSessionsProvider).hasError;
    final overtime = ref.watch(workOvertimeAdjustmentsProvider).hasError;
    if (!tracking && !overtime) {
      return const LinearProgressIndicator(semanticsLabel: 'Loading hours');
    }
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 16, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Work hours unavailable', style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              tracking && overtime
                  ? 'Could not load tracking or overtime.'
                  : tracking
                  ? 'Could not load tracked time.'
                  : 'Could not load overtime.',
              style: theme.textTheme.bodyMedium,
            ),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton.icon(
                onPressed: () {
                  if (tracking) ref.invalidate(workSessionsProvider);
                  if (overtime) ref.invalidate(workOvertimeAdjustmentsProvider);
                },
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Retry'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PageError extends StatelessWidget {
  const _PageError({required this.onRetry, this.heading});
  final Widget? heading;
  final VoidCallback onRetry;
  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.symmetric(
        horizontal: StudyShiftSpacing.pageMargin,
        vertical: StudyShiftSpacing.x6,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (heading case final title?) ...[
            title,
            const SizedBox(height: StudyShiftSpacing.x6),
          ],
          Icon(
            Icons.event_busy_outlined,
            size: 36,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
          const SizedBox(height: StudyShiftSpacing.x3),
          Semantics(
            liveRegion: true,
            child: Text(
              'Couldn’t load saved events',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          const SizedBox(height: StudyShiftSpacing.x2),
          Text(
            'Your schedule loads from this device. No internet needed.',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: StudyShiftSpacing.x4),
          FilledButton.icon(
            onPressed: onRetry,
            icon: const Icon(Icons.refresh),
            label: const Text('Try again'),
          ),
        ],
      ),
    ),
  );
}

CivilDate _mondayOf(CivilDate date) => date.addDays(1 - date.weekday);

CivilDate _shiftMonth(CivilDate date, int amount) {
  final shifted = DateTime(date.year, date.month + amount, 1);
  return CivilDate(shifted.year, shifted.month, shifted.day);
}
