import 'package:flutter/material.dart';

import '../../domain/schedule.dart';
import '../../domain/work_details_text.dart';
import '../app_theme.dart';
import '../motion.dart';
import '../schedule_format.dart';
import 'shift_icon.dart';

class ScheduleEventTile extends StatefulWidget {
  const ScheduleEventTile({
    super.key,
    required this.item,
    required this.use24Hour,
    required this.onTap,
    this.conflict = false,
    this.reviewTime = false,
    this.dateLabel,
    this.showEndDayOffset = true,
    this.countdownLabel,
    this.statusLabel,
    this.isNext = false,
    this.workHoursLabel,
    this.staggerIndex = 0,
    this.showExtendedWorkDetails = false,
    this.inCallOutList = false,
  });

  final ScheduleItem item;
  final bool use24Hour;
  final bool conflict;
  final bool reviewTime;
  final String? dateLabel;
  final bool showEndDayOffset;
  final String? countdownLabel;
  final String? statusLabel;
  final bool isNext;
  final String? workHoursLabel;
  final int staggerIndex;
  final bool showExtendedWorkDetails;
  final bool inCallOutList;
  final VoidCallback onTap;

  @override
  State<ScheduleEventTile> createState() => _ScheduleEventTileState();
}

class _ScheduleEventTileState extends State<ScheduleEventTile> {
  bool _pressed = false;
  bool _entered = false;

  @override
  void initState() {
    super.initState();
    if (widget.staggerIndex == 0) {
      _entered = true;
    } else {
      final stagger = widget.staggerIndex < AppMotion.maxStaggerRows
          ? widget.staggerIndex
          : AppMotion.maxStaggerRows;
      Future<void>.delayed(AppMotion.staggerStep * stagger, () {
        if (mounted) setState(() => _entered = true);
      });
    }
  }

  Color _categoryColor(BuildContext context) {
    final palette = Theme.of(context).extension<SchedulePalette>()!;
    if (widget.item.workCategory == WorkCategory.training) {
      return palette.training;
    }
    return switch (widget.item.kind) {
      ScheduleKind.work => palette.work,
      ScheduleKind.classSession => palette.school,
      ScheduleKind.deadline => palette.deadline,
      ScheduleKind.personal => palette.personal,
    };
  }

  Color _categoryInk(BuildContext context) {
    final palette = Theme.of(context).extension<SchedulePalette>()!;
    if (widget.item.workCategory == WorkCategory.training) {
      return palette.onTraining;
    }
    return switch (widget.item.kind) {
      ScheduleKind.work => palette.onWork,
      ScheduleKind.classSession => palette.onSchool,
      ScheduleKind.deadline => palette.onDeadline,
      ScheduleKind.personal => palette.onPersonal,
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final categoryColor = _categoryColor(context);
    final categoryInk = _categoryInk(context);
    final contextLabel = scheduleItemContextLabel(widget.item);
    final statusLabel =
        widget.statusLabel ?? (widget.isNext ? 'Next up' : null);
    final code = widget.item.code?.trim();
    final reportingInstruction = widget.item.kind == ScheduleKind.work
        ? widget.item.reportingInstruction?.trim()
        : null;
    final codeLabel = switch (widget.item.kind) {
      ScheduleKind.work => 'roster code',
      ScheduleKind.classSession || ScheduleKind.deadline => 'course code',
      ScheduleKind.personal => 'code',
    };
    final codeMeaning = widget.item.kind == ScheduleKind.work
        ? widget.item.codeMeaning?.trim()
        : null;
    final displayTitle = widget.item.kind == ScheduleKind.work
        ? displayWorkShiftTitle(
            title: widget.item.title,
            code: widget.item.code,
            employer: widget.item.employerName,
            codeMeaning: widget.item.codeMeaning,
          )
        : widget.item.title;
    final listCode = entryListCode(widget.item, displayTitle);
    final codeDisplay = switch (widget.item.kind) {
      _ when listCode == null => null,
      ScheduleKind.classSession ||
      ScheduleKind.deadline => 'Course code: $listCode',
      _ => listCode,
    };
    final intervals = widget.item.intervals.length > 1
        ? ([...widget.item.intervals]
            ..sort((a, b) => a.startEpochMinute.compareTo(b.startEpochMinute)))
        : widget.item.intervals;
    final compactWork =
        widget.item.kind == ScheduleKind.work &&
        !widget.showExtendedWorkDetails;
    final splitWork =
        compactWork && !widget.reviewTime && widget.item.intervals.length > 1;
    final timeText = widget.item.hasNoTime
        ? widget.item.workCategory != null
              ? '${workCategoryName(widget.item.workCategory!)} · all day'
              : widget.item.deadlineType != null
              ? '${deadlineTypeName(widget.item.deadlineType!)} · due this day'
              : '${scheduleKindName(widget.item.kind)} · all day'
        : widget.reviewTime
        ? 'Time needs review'
        : intervals
              .map(
                (interval) => formatInterval(
                  interval,
                  use24Hour: widget.use24Hour,
                  includeEndDay: widget.showEndDayOffset,
                ),
              )
              .join('\n');
    final semanticsLabel = <String>[
      '${scheduleKindName(widget.item.kind)}: $displayTitle',
      ?statusLabel,
      contextLabel,
      if (code?.isNotEmpty == true) '$codeLabel $code',
      if (codeMeaning?.isNotEmpty == true) 'code assignment $codeMeaning',
      timeText,
      if (widget.workHoursLabel != null) widget.workHoursLabel!,
      if (widget.item.kind == ScheduleKind.deadline)
        widget.item.isCompleted ? 'Completed' : 'Not completed',
      if (widget.countdownLabel != null) widget.countdownLabel!,
      if (widget.item.location?.isNotEmpty == true) widget.item.location!,
      if (reportingInstruction?.isNotEmpty == true)
        'reporting instructions: $reportingInstruction',
      if (widget.conflict) 'Schedule conflict',
      if (widget.dateLabel != null) widget.dateLabel!,
    ].join(', ');
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return AnimatedOpacity(
      opacity: _entered || reduceMotion ? 1 : 0,
      duration: AppMotion.duration(context, AppMotion.entrance),
      curve: Curves.easeOutCubic,
      child: AnimatedSlide(
        offset: _entered || reduceMotion ? Offset.zero : const Offset(0, .04),
        duration: AppMotion.duration(context, AppMotion.entrance),
        curve: Curves.easeOutCubic,
        child: AnimatedScale(
          scale: _pressed && !MediaQuery.disableAnimationsOf(context) ? .97 : 1,
          duration: Duration(milliseconds: _pressed ? 110 : 150),
          curve: Curves.easeOutCubic,
          child: Card(
            color: theme.colorScheme.surfaceContainerLow,
            clipBehavior: Clip.antiAlias,
            child: Semantics(
              button: true,
              label: semanticsLabel,
              child: InkWell(
                onTap: widget.onTap,
                onTapDown: (_) => setState(() => _pressed = true),
                onTapUp: (_) => setState(() => _pressed = false),
                onTapCancel: () => setState(() => _pressed = false),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    border: Border(
                      left: BorderSide(
                        color: categoryColor,
                        width: widget.isNext ? 6 : 4,
                      ),
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Container(
                            width: 36,
                            height: 36,
                            decoration: BoxDecoration(
                              color: categoryColor.withValues(alpha: .10),
                              borderRadius: BorderRadius.circular(11),
                            ),
                            alignment: Alignment.center,
                            child: IconTheme(
                              data: IconThemeData(color: categoryInk),
                              child: ShiftIcon(
                                scheduleKindIconAsset(widget.item.kind),
                                size: 20,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (statusLabel != null) ...[
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: theme.colorScheme.primaryContainer,
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: Text(
                                    statusLabel,
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color:
                                          theme.colorScheme.onPrimaryContainer,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 5),
                              ],
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      displayTitle,
                                      style: theme.textTheme.titleMedium
                                          ?.copyWith(
                                            color: categoryInk,
                                            fontWeight: FontWeight.w600,
                                          ),
                                    ),
                                  ),
                                  if (widget.conflict) ...[
                                    const SizedBox(width: 8),
                                    Icon(
                                      Icons.warning_amber_rounded,
                                      color: theme.colorScheme.error,
                                      semanticLabel: 'Schedule conflict',
                                    ),
                                  ],
                                ],
                              ),
                              if (widget.item.kind ==
                                  ScheduleKind.deadline) ...[
                                const SizedBox(height: 3),
                                Row(
                                  children: [
                                    Icon(
                                      widget.item.isCompleted
                                          ? Icons.check_circle_rounded
                                          : Icons
                                                .radio_button_unchecked_rounded,
                                      size: 16,
                                      color: widget.item.isCompleted
                                          ? theme.colorScheme.primary
                                          : theme.colorScheme.onSurfaceVariant,
                                    ),
                                    const SizedBox(width: 5),
                                    Text(
                                      widget.item.isCompleted
                                          ? 'Completed'
                                          : 'Not completed',
                                      style: theme.textTheme.labelMedium
                                          ?.copyWith(
                                            color: theme
                                                .colorScheme
                                                .onSurfaceVariant,
                                          ),
                                    ),
                                  ],
                                ),
                              ],
                              if (widget.countdownLabel != null) ...[
                                const SizedBox(height: 3),
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Icon(
                                      Icons.hourglass_bottom_rounded,
                                      size: 15,
                                      color: categoryInk,
                                    ),
                                    const SizedBox(width: 5),
                                    Expanded(
                                      child: Text(
                                        widget.countdownLabel!,
                                        style: theme.textTheme.labelMedium
                                            ?.copyWith(
                                              color: categoryInk,
                                              fontWeight: FontWeight.w600,
                                            ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                              if (compactWork) ...[
                                const SizedBox(height: 4),
                                Text(
                                  [
                                    if (widget.item.workCategory ==
                                            WorkCategory.callOut &&
                                        !widget.inCallOutList &&
                                        !RegExp(
                                          r'call[ -]?out',
                                          caseSensitive: false,
                                        ).hasMatch(displayTitle))
                                      'Call-out',
                                    ?listCode,
                                    if (widget.dateLabel != null)
                                      widget.dateLabel!,
                                    if (!splitWork) timeText,
                                  ].join(' · '),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: theme.colorScheme.onSurfaceVariant,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                                if (splitWork)
                                  Text(
                                    timeText,
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: theme.colorScheme.onSurfaceVariant,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                if (widget.workHoursLabel != null) ...[
                                  const SizedBox(height: 3),
                                  Text(
                                    widget.workHoursLabel!,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: theme.colorScheme.onSurfaceVariant,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ] else if (codeDisplay != null) ...[
                                const SizedBox(height: 2),
                                Wrap(
                                  spacing: 7,
                                  runSpacing: 3,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    if (!widget.item.hasNoTime)
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 7,
                                          vertical: 3,
                                        ),
                                        decoration: BoxDecoration(
                                          color: categoryColor.withValues(
                                            alpha: .10,
                                          ),
                                          borderRadius: BorderRadius.circular(
                                            6,
                                          ),
                                        ),
                                        child: Text(
                                          contextLabel,
                                          style: theme.textTheme.labelSmall
                                              ?.copyWith(
                                                color: categoryInk,
                                                fontWeight: FontWeight.w600,
                                              ),
                                        ),
                                      ),
                                    Text(
                                      codeDisplay,
                                      style: theme.textTheme.labelMedium
                                          ?.copyWith(
                                            color: theme
                                                .colorScheme
                                                .onSurfaceVariant,
                                          ),
                                    ),
                                  ],
                                ),
                              ] else if (!widget.item.hasNoTime) ...[
                                const SizedBox(height: 4),
                                Text(
                                  contextLabel,
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: categoryInk,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                              if (!compactWork) ...[
                                const SizedBox(height: 5),
                                Text(
                                  timeText,
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    color: theme.colorScheme.onSurface,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                                if (widget.workHoursLabel != null) ...[
                                  const SizedBox(height: 4),
                                  Text(
                                    widget.workHoursLabel!,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: theme.colorScheme.onSurfaceVariant,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ],
                              if (!compactWork &&
                                  (widget.item.location?.isNotEmpty ??
                                      false)) ...[
                                const SizedBox(height: 3),
                                Text(
                                  widget.item.location!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                              if (widget.showExtendedWorkDetails &&
                                  reportingInstruction?.isNotEmpty == true) ...[
                                const SizedBox(height: 3),
                                Text(
                                  'Report: $reportingInstruction',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                              if (widget.showExtendedWorkDetails &&
                                  codeMeaning?.isNotEmpty == true) ...[
                                const SizedBox(height: 3),
                                Text(
                                  'Code assignment: $codeMeaning',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                              if (!compactWork && widget.dateLabel != null) ...[
                                const SizedBox(height: 4),
                                Text(
                                  widget.dateLabel!,
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(width: 4),
                        Icon(Icons.chevron_right_rounded, color: categoryInk),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
