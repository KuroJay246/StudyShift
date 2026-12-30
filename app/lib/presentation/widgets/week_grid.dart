import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart' show DragStartBehavior;

import '../../domain/schedule.dart';
import '../app_theme.dart';
import '../schedule_format.dart';
import 'schedule_event_tile.dart';
import 'shift_icon.dart';

typedef _TimedWeekBlock = ({
  EventOccurrence occurrence,
  int start,
  int end,
  bool carryIn,
  bool carryOut,
});
typedef _TimedWeekLane = ({_TimedWeekBlock block, int lane, int laneCount});

const double _minimumWeekOverlapLaneWidth = 72;

double weekDayColumnWidth(double viewportWidth) => viewportWidth < 700
    ? ((viewportWidth - 48) / 2).clamp(156.0, 260.0).toDouble()
    : ((viewportWidth - 48) / 7).clamp(96.0, 132.0).toDouble();

double weekGridHourHeight(double viewportHeight) =>
    viewportHeight < 500 ? 44.0 : 52.0;

double weekGridInitialScrollOffset({
  required int? firstScheduledMinute,
  double hourHeight = 52,
}) {
  // Keep an empty week useful from morning through evening. If there is a
  // scheduled event, show some context before its first interval.
  final minute = firstScheduledMinute ?? 7 * 60;
  return (minute / 60 * hourHeight - hourHeight).clamp(0, double.infinity);
}

class CalendarDateMarkers extends StatelessWidget {
  const CalendarDateMarkers({
    super.key,
    required this.events,
    required this.conflict,
    this.onPrimary = false,
  });

  final List<EventOccurrence> events;
  final bool conflict;
  final bool onPrimary;

  @override
  Widget build(BuildContext context) {
    final palette = Theme.of(context).extension<SchedulePalette>()!;
    final scheme = Theme.of(context).colorScheme;
    final marks = <(IconData, Color)>{
      if (conflict) (Icons.warning_rounded, scheme.error),
      for (final event in events)
        if (event.item.isDayOff)
          (Icons.remove_circle_outline_rounded, scheme.onSurfaceVariant)
        else if (event.item.workCategory == WorkCategory.training)
          (Icons.change_history_rounded, palette.training)
        else
          switch (event.item.kind) {
            ScheduleKind.work => (Icons.circle, palette.work),
            ScheduleKind.classSession => (Icons.square, palette.school),
            ScheduleKind.deadline => (Icons.diamond, palette.deadline),
            ScheduleKind.personal => (Icons.circle_outlined, palette.personal),
          },
    };
    return SizedBox(
      height: 10,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (icon, color) in marks.take(3))
              Icon(
                icon,
                size: icon == Icons.circle || icon == Icons.square ? 7 : 10,
                color: onPrimary ? scheme.onPrimary : color,
              ),
          ],
        ),
      ),
    );
  }
}

class WeekGrid extends StatefulWidget {
  const WeekGrid({
    super.key,
    required this.weekStart,
    required this.focusDate,
    required this.occurrences,
    required this.conflictedIds,
    this.conflictedOccurrences,
    required this.use24Hour,
    required this.onSelect,
    this.onFocusDateChanged,
  });
  final CivilDate weekStart;
  final CivilDate focusDate;
  final List<EventOccurrence> occurrences;
  final Set<String> conflictedIds;
  final Set<(String, CivilDate)>? conflictedOccurrences;

  bool hasConflict(EventOccurrence event) =>
      conflictedOccurrences?.contains((event.item.id, event.date)) ??
      conflictedIds.contains(event.item.id);
  final bool use24Hour;
  final ValueChanged<EventOccurrence> onSelect;
  final ValueChanged<CivilDate>? onFocusDateChanged;

  @override
  State<WeekGrid> createState() => _WeekGridState();
}

class _WeekGridState extends State<WeekGrid> {
  final _headerScrollController = ScrollController();
  final _gridScrollController = ScrollController();
  final _timeScrollController = ScrollController();
  bool _syncingScroll = false;
  (int, double, double)? _stripLayout;

  // Keep the chosen date visible after resizing or changing week, while
  // leaving manual scrolling alone when only event data refreshes.
  void _positionDateStrip(int index, double width, double viewport) {
    final layout = (index, width, viewport);
    if (_stripLayout == layout) return;
    _stripLayout = layout;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          _stripLayout != layout ||
          !_headerScrollController.hasClients) {
        return;
      }
      final position = _headerScrollController.position;
      if (width == 0) return;
      final slots = (viewport / width).round();
      final first = (index - slots ~/ 2).clamp(0, 7 - slots);
      position.jumpTo(math.min(first * width, position.maxScrollExtent));
    });
  }

  List<EventOccurrence> _eventsForDay(CivilDate day) {
    final events = widget.occurrences.where((occurrence) {
      if (occurrence.item.hasNoTime) return occurrence.date == day;
      return occurrence.item.intervals.any((interval) {
        final start = occurrence.date.addDays(interval.startDayOffset);
        final end = occurrence.date.addDays(interval.endDayOffset);
        return day.compareTo(start) >= 0 &&
            (day.compareTo(end) < 0 || (day == end && interval.endMinute > 0));
      });
    }).toList();
    int startMinute(EventOccurrence occurrence) {
      if (occurrence.item.hasNoTime) return -1;
      for (final interval in occurrence.item.intervals) {
        final start = occurrence.date.addDays(interval.startDayOffset);
        final end = occurrence.date.addDays(interval.endDayOffset);
        if (day.compareTo(start) >= 0 &&
            (day.compareTo(end) < 0 ||
                (day == end && interval.endMinute > 0))) {
          return day == start ? interval.startMinute : 0;
        }
      }
      return 1440;
    }

    events.sort(
      (first, second) => startMinute(first).compareTo(startMinute(second)),
    );
    return events;
  }

  List<_TimedWeekBlock> _timedBlocksForDay(CivilDate day) {
    final blocks = <_TimedWeekBlock>[];
    for (final occurrence in widget.occurrences.where(
      (entry) => entry.date.compareTo(day) <= 0,
    )) {
      if (occurrence.item.hasNoTime) continue;
      for (final interval in occurrence.item.intervals) {
        final startDate = occurrence.date.addDays(interval.startDayOffset);
        final endDate = occurrence.date.addDays(interval.endDayOffset);
        if (day.compareTo(startDate) < 0 || day.compareTo(endDate) > 0) {
          continue;
        }
        final start = day == startDate ? interval.startMinute : 0;
        final end = day == endDate ? interval.endMinute : 1440;
        if (end > start) {
          blocks.add((
            occurrence: occurrence,
            start: start,
            end: end,
            carryIn: day != startDate,
            carryOut: day != endDate &&
                (interval.endMinute != 0 || day.addDays(1) != endDate),
          ));
        }
      }
    }
    blocks.sort((a, b) {
      final byStart = a.start.compareTo(b.start);
      if (byStart != 0) return byStart;
      final byEnd = b.end.compareTo(a.end);
      if (byEnd != 0) return byEnd;
      return a.occurrence.item.title.compareTo(b.occurrence.item.title);
    });
    return blocks;
  }

  int _maximumOverlapLanes(CivilDate day) {
    final activeEnds = <int>[];
    var maximum = 0;
    for (final block in _timedBlocksForDay(day)) {
      activeEnds.removeWhere((end) => end <= block.start);
      activeEnds.add(block.end);
      if (activeEnds.length > maximum) maximum = activeEnds.length;
    }
    return maximum;
  }

  void _showDayAgenda(BuildContext context, CivilDate day) {
    final onFocusDateChanged = widget.onFocusDateChanged;
    if (onFocusDateChanged != null) {
      onFocusDateChanged(day);
      return;
    }
    final events = _eventsForDay(day);
    final title = MaterialLocalizations.of(context)
        .formatFullDate(DateTime(day.year, day.month, day.day));
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(sheetContext).height * .68,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: Theme.of(sheetContext).textTheme.titleLarge),
                const SizedBox(height: 8),
                Expanded(
                  child: events.isEmpty
                      ? Center(
                          child: Text(
                            'No events on this day',
                            style: Theme.of(sheetContext).textTheme.bodyMedium,
                          ),
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          itemCount: events.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 8),
                          itemBuilder: (context, index) {
                            final occurrence = events[index];
                            return ScheduleEventTile(
                              item: occurrence.item,
                              use24Hour: widget.use24Hour,
                              conflict: widget.hasConflict(occurrence),
                              onTap: () {
                                Navigator.of(sheetContext).pop();
                                widget.onSelect(occurrence);
                              },
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    _scheduleInitialPosition();
    _headerScrollController.addListener(_syncHeaderToGrid);
    _gridScrollController.addListener(_syncGridToHeader);
  }

  @override
  void didUpdateWidget(covariant WeekGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusDate != widget.focusDate ||
        oldWidget.occurrences != widget.occurrences) {
      _scheduleInitialPosition();
    }
  }

  void _scheduleInitialPosition() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_headerScrollController.hasClients &&
          _gridScrollController.hasClients) {
        const labelWidth = 48.0;
        final viewport = _gridScrollController.position.viewportDimension;
        final days = [for (var i = 0; i < 7; i++) widget.weekStart.addDays(i)];
        final columnWidth = _weekColumnWidth(viewport + labelWidth, days);
        final focusIndex =
            DateTime.utc(
                  widget.focusDate.year,
                  widget.focusDate.month,
                  widget.focusDate.day,
                )
                .difference(
                  DateTime.utc(
                    widget.weekStart.year,
                    widget.weekStart.month,
                    widget.weekStart.day,
                  ),
                )
                .inDays
                .clamp(0, 6);
        final horizontalOffset =
            (focusIndex * columnWidth - (viewport - columnWidth) / 2)
                .clamp(
                  _gridScrollController.position.minScrollExtent,
                  _gridScrollController.position.maxScrollExtent,
                )
                .toDouble();
        _syncingScroll = true;
        _headerScrollController.jumpTo(
          horizontalOffset
              .clamp(
                _headerScrollController.position.minScrollExtent,
                _headerScrollController.position.maxScrollExtent,
              )
              .toDouble(),
        );
        _gridScrollController.jumpTo(horizontalOffset);
        _syncingScroll = false;
      }
      if (!_timeScrollController.hasClients) return;
      final focusDayStarts = <int>[];
      for (final event in widget.occurrences) {
        if (event.item.hasNoTime) continue;
        for (final interval in event.item.intervals) {
          final startDate = event.date.addDays(interval.startDayOffset);
          final endDate = event.date.addDays(interval.endDayOffset);
          if (widget.focusDate.compareTo(startDate) >= 0 &&
              (widget.focusDate.compareTo(endDate) < 0 ||
                  (widget.focusDate == endDate && interval.endMinute > 0))) {
            focusDayStarts.add(
              widget.focusDate == startDate ? interval.startMinute : 0,
            );
          }
        }
      }
      final firstStart = focusDayStarts.isEmpty
          ? null
          : focusDayStarts.reduce((a, b) => a < b ? a : b);
      final hourHeight = weekGridHourHeight(MediaQuery.sizeOf(context).height);
      final position = _timeScrollController.position;
      final offset = weekGridInitialScrollOffset(
        firstScheduledMinute: firstStart,
        hourHeight: hourHeight,
      ).clamp(position.minScrollExtent, position.maxScrollExtent);
      _timeScrollController.jumpTo(offset.toDouble());
    });
  }

  @override
  void dispose() {
    _headerScrollController
      ..removeListener(_syncHeaderToGrid)
      ..dispose();
    _gridScrollController
      ..removeListener(_syncGridToHeader)
      ..dispose();
    _timeScrollController.dispose();
    super.dispose();
  }

  void _syncHeaderToGrid() =>
      _syncScroll(from: _headerScrollController, to: _gridScrollController);

  void _syncGridToHeader() =>
      _syncScroll(from: _gridScrollController, to: _headerScrollController);

  void _syncScroll({
    required ScrollController from,
    required ScrollController to,
  }) {
    if (_syncingScroll || !from.hasClients || !to.hasClients) return;
    final offset = from.offset.clamp(
      to.position.minScrollExtent,
      to.position.maxScrollExtent,
    );
    if ((to.offset - offset).abs() < 0.5) return;
    _syncingScroll = true;
    to.jumpTo(offset);
    _syncingScroll = false;
  }

  double _weekColumnWidth(double viewportWidth, List<CivilDate> days) {
    final baseWidth = weekDayColumnWidth(viewportWidth);
    final maximumLanes = days
        .map(_maximumOverlapLanes)
        .fold<int>(1, (current, value) => value > current ? value : current);
    return math
        .max(baseWidth, maximumLanes * _minimumWeekOverlapLaneWidth)
        .toDouble();
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final labelWidth = MediaQuery.textScalerOf(context)
        .scale(48)
        .clamp(48.0, 104.0);
    final hourHeight = weekGridHourHeight(size.height);
    // Android scales small text more than display sizes. Size the strip
    // from its actual label and numeral roles, not a scaled container alone.
    final scaler = MediaQuery.textScalerOf(context);
    final dayDiameter = math.max(28.0, scaler.scale(14) * 2.2);
    final dayHeaderHeight = math.max(
      scaler.scale(72),
      scaler.scale(12) * (16 / 12) + dayDiameter + 20,
    );
    final days = [for (var i = 0; i < 7; i++) widget.weekStart.addDays(i)];
    final byDay = {for (final day in days) day: _eventsForDay(day)};
    final today = CivilDate.fromDateTime(DateTime.now());
    return LayoutBuilder(
      builder: (context, constraints) {
        final selectedDayView = widget.onFocusDateChanged != null;
        final minDayWidth = math.max(
          kMinInteractiveDimension,
          scaler.scale(12) * 3 + 6,
        );
        // Fit whole dates on screen. The swipeable strip exposes the rest.
        final slots = (constraints.maxWidth ~/ minDayWidth).clamp(1, 7);
        final columnWidth = selectedDayView
            ? constraints.maxWidth / slots
            : _weekColumnWidth(constraints.maxWidth, days);
        if (selectedDayView) {
          _positionDateStrip(
            days.indexOf(widget.focusDate),
            columnWidth,
            constraints.maxWidth,
          );
        } else {
          _stripLayout = null;
        }
        final selectedDayWidth = constraints.maxWidth - labelWidth;
        final selectedDayTimelineWidth = math
            .max(
              selectedDayWidth,
              _maximumOverlapLanes(widget.focusDate) *
                  _minimumWeekOverlapLaneWidth,
            )
            .toDouble();
        final selectedDayEvents = _eventsForDay(widget.focusDate);
        final selectedDayAllDayEvents = selectedDayEvents
            .where((event) => event.item.hasNoTime)
            .toList(growable: false);
        final minimumHeight = dayHeaderHeight + 180;
        final paneHeight = math.max(minimumHeight, constraints.maxHeight);
        final header = Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              key: const Key('week-day-header'),
              height: dayHeaderHeight,
              child: Row(
                children: [
                  if (!selectedDayView) SizedBox(width: labelWidth),
                  Expanded(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      dragStartBehavior: DragStartBehavior.down,
                      controller: _headerScrollController,
                      key: const Key('week-day-header-scroll'),
                      child: SizedBox(
                        width: columnWidth * 7,
                        child: Row(
                          children: [
                            for (final day in days)
                              SizedBox(
                                width: columnWidth,
                                child: Semantics(
                                  key: ValueKey(
                                    'week-day-${day.year}-${day.month}-${day.day}',
                                  ),
                                  container: true,
                                  label: MaterialLocalizations.of(context)
                                      .formatFullDate(
                                        DateTime(day.year, day.month, day.day),
                                      ),
                                  selected: day == widget.focusDate,
                                  button: true,
                                  hint: [
                                    if (day == today) 'Today',
                                    if (byDay[day]!.isNotEmpty)
                                      '${byDay[day]!.length} events',
                                    if (byDay[day]!.any(widget.hasConflict))
                                      'Schedule conflict',
                                  ].join(', '),
                                  onTap: () => _showDayAgenda(context, day),
                                  child: ExcludeSemantics(
                                    child: Column(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        Material(
                                          color: Colors.transparent,
                                          child: InkWell(
                                            borderRadius: BorderRadius.circular(
                                              14,
                                            ),
                                            onTap: () =>
                                                _showDayAgenda(context, day),
                                            child: Padding(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                  horizontal: 2,
                                                    vertical: 2,
                                                  ),
                                              child: Column(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  _dayLabel(
                                                    context,
                                                    day,
                                                    today,
                                                  ),
                                                  const SizedBox(height: 2),
                                                  Container(
                                                    width: dayDiameter,
                                                    height: dayDiameter,
                                                    alignment: Alignment.center,
                                                    decoration: BoxDecoration(
                                                      color:
                                                          day ==
                                                              widget.focusDate
                                                          ? Theme.of(context)
                                                                .colorScheme
                                                                .primary
                                                          : null,
                                                      shape: BoxShape.circle,
                                                      border:
                                                          day == today &&
                                                              day !=
                                                                  widget
                                                                      .focusDate
                                                          ? Border.all(
                                                              color:
                                                                  Theme.of(
                                                                        context,
                                                                      )
                                                                      .colorScheme
                                                                      .primary,
                                                            )
                                                          : null,
                                                    ),
                                                    child: Text(
                                                      '${day.day}',
                                                      style: Theme.of(context)
                                                          .textTheme
                                                          .titleSmall
                                                          ?.copyWith(
                                                            fontWeight:
                                                                FontWeight.w700,
                                                            color:
                                                                day ==
                                                                    widget
                                                                        .focusDate
                                                                ? Theme.of(
                                                                        context,
                                                                      )
                                                                      .colorScheme
                                                                      .onPrimary
                                                                : null,
                                                          ),
                                                    ),
                                                  ),
                                                  CalendarDateMarkers(
                                                    events: byDay[day]!,
                                                    conflict: byDay[day]!.any(
                                                      widget.hasConflict,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (selectedDayView)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '${MaterialLocalizations.of(context).formatFullDate(DateTime(widget.focusDate.year, widget.focusDate.month, widget.focusDate.day))} · ${selectedDayEvents.length} ${selectedDayEvents.length == 1 ? 'event' : 'events'}',
                    key: const Key('week-selected-day-summary'),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
              ),
            if (selectedDayView && selectedDayAllDayEvents.isNotEmpty)
              Padding(
                key: const Key('week-selected-day-all-day'),
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'All day',
                        style: Theme.of(context).textTheme.labelMedium,
                      ),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          for (final occurrence in selectedDayAllDayEvents)
                            ConstrainedBox(
                              constraints: BoxConstraints(
                                maxWidth: constraints.maxWidth - 32,
                              ),
                              child: Semantics(
                                button: true,
                                label:
                                    '${scheduleKindName(occurrence.item.kind)}: '
                                    '${occurrence.item.title}, '
                                    '${MaterialLocalizations.of(context).formatFullDate(DateTime(widget.focusDate.year, widget.focusDate.month, widget.focusDate.day))}, all day',
                                child: Material(
                                  color: Theme.of(context)
                                      .colorScheme
                                      .secondaryContainer,
                                  borderRadius: BorderRadius.circular(10),
                                  child: InkWell(
                                    key: ValueKey(
                                      'week-all-day-${occurrence.item.id}',
                                    ),
                                    onTap: () => widget.onSelect(occurrence),
                                    borderRadius: BorderRadius.circular(10),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 6,
                                      ),
                                      child: Text(
                                        occurrence.item.title,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: Theme.of(context)
                                            .textTheme
                                            .labelLarge,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
        final grid = Column(
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: paneHeight - 96),
              child: SingleChildScrollView(primary: false, child: header),
            ),
            Expanded(
              child: SingleChildScrollView(
                controller: _timeScrollController,
                key: const Key('week-grid-time-scroll'),
                child: SizedBox(
                  width: double.infinity,
                  height: hourHeight * 24,
                  child: Row(
                    children: [
                      SizedBox(
                        width: labelWidth,
                        child: Stack(
                          children: [
                            for (var hour = 0; hour < 24; hour++)
                              Positioned(
                                top: hour * hourHeight,
                                left: 0,
                                right: 0,
                                child: Text(
                                  _hourLabel(hour),
                                  style: Theme.of(context).textTheme.labelSmall,
                                  textAlign: TextAlign.right,
                                  maxLines: 1,
                                  softWrap: false,
                                ),
                              ),
                          ],
                        ),
                      ),
                      Expanded(
                        child: selectedDayView
                            ? SizedBox(
                                key: const Key('week-selected-day-timeline'),
                                width: selectedDayWidth,
                                height: hourHeight * 24,
                                child: SingleChildScrollView(
                                  scrollDirection: Axis.horizontal,
                                  physics:
                                      selectedDayTimelineWidth <=
                                          selectedDayWidth
                                      ? const NeverScrollableScrollPhysics()
                                      : null,
                                  child: SizedBox(
                                    width: selectedDayTimelineWidth,
                                    height: hourHeight * 24,
                                    child: Stack(
                                      children: [
                                        for (var hour = 0; hour <= 24; hour++)
                                          Positioned(
                                            top: hour * hourHeight - .5,
                                            left: 0,
                                            right: 0,
                                            child: Divider(
                                              height: 1,
                                              color: Theme.of(context)
                                                  .colorScheme
                                                  .outlineVariant,
                                            ),
                                          ),
                                        ..._dayBlocks(
                                          context,
                                          widget.focusDate,
                                          0,
                                          selectedDayTimelineWidth,
                                          hourHeight,
                                          allowExpandedTitle: true,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              )
                            : SingleChildScrollView(
                                scrollDirection: Axis.horizontal,
                                dragStartBehavior: DragStartBehavior.down,
                                controller: _gridScrollController,
                                key: const Key('week-grid-horizontal-scroll'),
                                child: SizedBox(
                                  width: columnWidth * 7,
                                  height: hourHeight * 24,
                                  child: Stack(
                                    children: [
                                      for (var hour = 0; hour <= 24; hour++)
                                        Positioned(
                                          top: hour * hourHeight - .5,
                                          left: 0,
                                          right: 0,
                                          child: Divider(
                                            height: 1,
                                            color: Theme.of(context)
                                                .colorScheme
                                                .outlineVariant,
                                          ),
                                        ),
                                      for (
                                        var dayIndex = 0;
                                        dayIndex < days.length;
                                        dayIndex++
                                      )
                                        ..._dayBlocks(
                                          context,
                                          days[dayIndex],
                                          dayIndex,
                                          columnWidth,
                                          hourHeight,
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
        // In short landscape windows the day header alone can exceed the pane.

        if (constraints.maxHeight >= minimumHeight) return grid;
        return SingleChildScrollView(
          child: SizedBox(height: minimumHeight, child: grid),
        );
      },
    );
  }

  Widget _dayLabel(BuildContext context, CivilDate day, CivilDate today) {
    final weekday = [
      'Mon',
      'Tue',
      'Wed',
      'Thu',
      'Fri',
      'Sat',
      'Sun',
    ][day.weekday - 1];
    return Text(
      weekday,
      maxLines: 1,
      softWrap: false,
      overflow: TextOverflow.ellipsis,
      style: Theme.of(context).textTheme.labelSmall?.copyWith(
        color: day == today ? Theme.of(context).colorScheme.primary : null,
        fontWeight: day == today ? FontWeight.w700 : null,
      ),
    );
  }

  List<Widget> _dayBlocks(
    BuildContext context,
    CivilDate day,
    int dayIndex,
    double columnWidth,
    double hourHeight, {
    bool allowExpandedTitle = false,
  }) {
    final blocks = _timedBlocksForDay(day);
    final groups = <List<_TimedWeekBlock>>[];
    for (final block in blocks) {
      if (groups.isNotEmpty &&
          block.start <
              groups.last.map((entry) => entry.end).reduce(math.max)) {
        groups.last.add(block);
      } else {
        groups.add([block]);
      }
    }
    return [
      for (final group in groups)
        for (final laneBlock in _assignOverlapLanes(group))
          _singleEventBlock(
            context,
            day,
            dayIndex,
            columnWidth,
            hourHeight,
            laneBlock.block,
            lane: laneBlock.lane,
            laneCount: laneBlock.laneCount,
            allowExpandedTitle: allowExpandedTitle,
          ),
    ];
  }

  List<_TimedWeekLane> _assignOverlapLanes(List<_TimedWeekBlock> group) {
    final laneEndMinutes = <int>[];
    final assignments = <({_TimedWeekBlock block, int lane})>[];
    for (final block in group) {
      var lane = laneEndMinutes.indexWhere((end) => end <= block.start);
      if (lane == -1) {
        lane = laneEndMinutes.length;
        laneEndMinutes.add(block.end);
      } else {
        laneEndMinutes[lane] = block.end;
      }
      assignments.add((block: block, lane: lane));
    }
    final laneCount = laneEndMinutes.length;
    return [
      for (final assignment in assignments)
        (block: assignment.block, lane: assignment.lane, laneCount: laneCount),
    ];
  }

  Widget _singleEventBlock(
    BuildContext context,
    CivilDate day,
    int dayIndex,
    double columnWidth,
    double hourHeight,
    _TimedWeekBlock block, {
    required int lane,
    required int laneCount,
    required bool allowExpandedTitle,
  }) {
    final occurrence = block.occurrence;
    final laneWidth = columnWidth / laneCount;
    final width = laneWidth - 6;
    final left = dayIndex * columnWidth + 3 + lane * laneWidth;
    final top = block.start / 60 * hourHeight;
    final height = ((block.end - block.start) / 60 * hourHeight).clamp(
      25.0,
      double.infinity,
    );
    final palette = Theme.of(context).extension<SchedulePalette>()!;
    final training = occurrence.item.workCategory == WorkCategory.training;
    final categoryColor = training
        ? palette.training
        : switch (occurrence.item.kind) {
            ScheduleKind.work => palette.work,
            ScheduleKind.classSession => palette.school,
            ScheduleKind.deadline => palette.deadline,
            _ => palette.personal,
          };
    final color = categoryColor.withValues(
      alpha: Theme.of(context).brightness == Brightness.dark ? .24 : .10,
    );
    final ink = training
        ? palette.onTraining
        : switch (occurrence.item.kind) {
            ScheduleKind.work => palette.onWork,
            ScheduleKind.classSession => palette.onSchool,
            ScheduleKind.deadline => palette.onDeadline,
            _ => palette.onPersonal,
          };
    final dateLabel = MaterialLocalizations.of(context)
        .formatFullDate(DateTime(day.year, day.month, day.day));
    final startLabel = formatMinute(block.start, use24Hour: widget.use24Hour);
    final endLabel = formatMinute(
      block.end % 1440,
      use24Hour: widget.use24Hour,
    );
    final overlapLabel = laneCount > 1
        ? ', overlap lane ${lane + 1} of $laneCount'
        : '';
    final continuation = [
      if (block.carryIn) 'From previous day',
      if (block.carryOut) 'Continues tomorrow',
    ].join(' · ');
    final isConflicted = widget.hasConflict(occurrence);
    final conflictLabel = isConflicted ? ', schedule conflict' : '';
    // A short overlap lane can fit its normal title and time at the default
    // font size but overflow once Android enlarges text. Its semantics label
    // still exposes the complete title and interval in compact mode.
    final compactHeight =
        height < (continuation.isEmpty ? 72 : 90) *
            MediaQuery.textScalerOf(context).scale(1);
    return Positioned(
      left: left,
      top: top + 2,
      width: width,
      height: height - 4,
      child: Semantics(
        key: ValueKey('week-event-${occurrence.item.id}-$day-${block.start}'),
        button: true,
        excludeSemantics: true,
        label:
            '${scheduleKindName(occurrence.item.kind)}: ${occurrence.item.title}, '
            '$dateLabel, $startLabel – $endLabel$overlapLabel$conflictLabel'
            '${continuation.isEmpty ? '' : ', $continuation'}',
        child: Material(
          color: color,
          shape: RoundedRectangleBorder(
            side: laneCount > 1
                ? BorderSide(color: ink.withValues(alpha: .55))
                : BorderSide.none,
            borderRadius: BorderRadius.circular(10),
          ),
          child: InkWell(
            onTap: () => widget.onSelect(occurrence),
            borderRadius: BorderRadius.circular(10),
            // Dense views use a shorter hour height and overlap lanes reduce
            // the available width. Keep short blocks to one compact title;
            // the full interval remains available in its semantics label and
            // selected details screen.
            child: compactHeight || width < 72
                ? width < 72
                      ? Tooltip(
                          message:
                              '${scheduleKindName(occurrence.item.kind)}: '
                              '${occurrence.item.title}, $startLabel – '
                              '$endLabel${isConflicted ? ', schedule conflict' : ''}',
                          child: Stack(
                            alignment: Alignment.topCenter,
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(top: 4),
                                child: ShiftIcon(
                                  scheduleKindIconAsset(occurrence.item.kind),
                                  size: height < 40 ? 14 : 18,
                                ),
                              ),
                              if (isConflicted)
                                Positioned(
                                  right: 1,
                                  top: 1,
                                  child: Icon(
                                    Icons.warning_amber_rounded,
                                    size: 12,
                                    color: Theme.of(context).colorScheme.error,
                                  ),
                                ),
                            ],
                          ),
                        )
                      : Stack(
                          children: [
                            Padding(
                              padding: EdgeInsets.fromLTRB(
                                4,
                                2,
                                isConflicted ? 17 : 4,
                                2,
                              ),
                              child: Align(
                                alignment: Alignment.topLeft,
                                child: Text(
                                  block.carryIn
                                      ? '↳ ${occurrence.item.title}'
                                      : block.carryOut
                                      ? '→ ${occurrence.item.title}'
                                      : occurrence.item.title,
                                  maxLines: 1,
                                  softWrap: false,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.labelSmall
                                      ?.copyWith(
                                        color: ink,
                                        fontWeight: FontWeight.w700,
                                      ),
                                ),
                              ),
                            ),
                            if (isConflicted)
                              Positioned(
                                right: 1,
                                top: 1,
                                child: Icon(
                                  Icons.warning_amber_rounded,
                                  size: 12,
                                  color: Theme.of(context).colorScheme.error,
                                ),
                              ),
                          ],
                        )
                : Padding(
                    padding: const EdgeInsets.all(6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Flexible(
                          child: Text(
                            occurrence.item.title,
                            maxLines: width < 104
                                ? 2
                                : allowExpandedTitle && height >= 192
                                ? null
                                : 3,
                            softWrap: true,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.labelMedium
                                ?.copyWith(
                                  color: ink,
                                  fontWeight: FontWeight.w700,
                                ),
                          ),
                        ),
                        if (continuation.isNotEmpty)
                          Text(
                            continuation,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.labelSmall
                                ?.copyWith(color: ink),
                          ),
                        if (height > 72)
                          Text(
                            width < 104 || columnWidth <= 124
                                ? '${_compactTime(block.start)}–${_compactTime(block.end % 1440)}'
                                : '$startLabel – $endLabel',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.labelSmall
                                ?.copyWith(color: ink),
                          ),
                        if (isConflicted)
                          Icon(
                            Icons.warning_amber_rounded,
                            size: 14,
                            color: Theme.of(context).colorScheme.error,
                          ),
                      ],
                    ),
                  ),
          ),
        ),
      ),
    );
  }

  String _hourLabel(int hour) => widget.use24Hour
      ? formatMinute(hour * 60, use24Hour: true)
      : '${hour % 12 == 0 ? 12 : hour % 12} ${hour < 12 ? 'AM' : 'PM'}';

  String _compactTime(int minute) {
    final normalized = minute % 1440;
    final hour = normalized ~/ 60;
    final minutes = normalized % 60;
    if (widget.use24Hour) {
      final shortHour = hour.toString().padLeft(2, '0');
      return minutes == 0
          ? shortHour
          : '$shortHour:${minutes.toString().padLeft(2, '0')}';
    }
    final shortHour = hour % 12 == 0 ? 12 : hour % 12;
    final suffix = hour < 12 ? 'a' : 'p';
    return minutes == 0
        ? '$shortHour$suffix'
        : '$shortHour:${minutes.toString().padLeft(2, '0')}$suffix';
  }
}
