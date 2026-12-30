import 'package:flutter/material.dart';

import '../../domain/schedule.dart';
import '../../domain/work_details_text.dart';
import '../app_theme.dart';
import '../design/studyshift_spacing.dart';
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
    this.zoneLabel,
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
  final String? zoneLabel;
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
    final intervalText = widget.item.hasNoTime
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
    final timeText = widget.zoneLabel == null || widget.reviewTime
        ? intervalText
        : '$intervalText · ${widget.zoneLabel}';
    final workSummary = compactWork
        ? [
            if (widget.item.workCategory == WorkCategory.callOut &&
                !widget.inCallOutList &&
                !RegExp(
                  r'call[ -]?out',
                  caseSensitive: false,
                ).hasMatch(displayTitle))
              'Call-out',
            ?listCode,
            ?widget.dateLabel,
            if (!splitWork) timeText,
          ].join(' · ')
        : null;
    const figures = [FontFeature.tabularFigures()];
    final timeStyle = theme.textTheme.titleSmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
      fontFeatures: figures,
    );
    final numericCaption = theme.textTheme.labelMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
      fontFeatures: figures,
    );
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
          scale: _pressed && !reduceMotion ? .985 : 1,
          duration: AppMotion.duration(
            context,
            Duration(milliseconds: _pressed ? 110 : 150),
          ),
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
                // The card already describes the occurrence. Keep InkWell's
                // focus and tap actions without announcing every line again.
                child: ExcludeSemantics(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      border: BorderDirectional(
                        start: BorderSide(
                          color: categoryColor,
                          width: widget.isNext ? 6 : 4,
                        ),
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsetsDirectional.fromSTEB(
                        StudyShiftSpacing.x3,
                        StudyShiftSpacing.x4,
                        StudyShiftSpacing.x3,
                        StudyShiftSpacing.x4,
                      ),
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          // Leave ten em for the title after the category,
                          // chevron and optional warning plus their gaps.
                          final sides =
                              24 + 8 + 4 + 20 + (widget.conflict ? 8 + 24 : 0);
                          final size =
                              theme.textTheme.titleMedium?.fontSize ?? 16;
                          final stacked =
                              constraints.maxWidth - sides <
                              10 * MediaQuery.textScalerOf(context).scale(size);
                          final inlineType = !stacked && !widget.item.hasNoTime;
                          final content = Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      displayTitle,
                                      style: theme.textTheme.titleMedium
                                          ?.copyWith(
                                            color: theme.colorScheme.onSurface,
                                          ),
                                    ),
                                  ),
                                  if (widget.conflict && !stacked) ...[
                                    const SizedBox(width: 8),
                                    Icon(
                                      Icons.warning_amber_rounded,
                                      color: theme.colorScheme.error,
                                    ),
                                  ],
                                ],
                              ),
                              const SizedBox(height: StudyShiftSpacing.x1),
                              if (workSummary != null && workSummary.isNotEmpty)
                                Text(workSummary, style: timeStyle),
                              if (!compactWork || splitWork)
                                Text(timeText, style: timeStyle),
                              if (widget.conflict && stacked) ...[
                                const SizedBox(height: StudyShiftSpacing.x1),
                                Row(
                                  children: [
                                    Icon(
                                      Icons.warning_amber_rounded,
                                      size: 20,
                                      color: theme.colorScheme.error,
                                    ),
                                    const SizedBox(width: StudyShiftSpacing.x1),
                                    Flexible(
                                      child: Text(
                                        'Schedule conflict',
                                        style: theme.textTheme.labelMedium
                                            ?.copyWith(
                                              color: theme.colorScheme.error,
                                            ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                              if (statusLabel != null ||
                                  widget.countdownLabel != null) ...[
                                const SizedBox(height: StudyShiftSpacing.x1),
                                Wrap(
                                  spacing: StudyShiftSpacing.x2,
                                  runSpacing: StudyShiftSpacing.x1,
                                  children: [
                                    if (statusLabel != null)
                                      Text(
                                        statusLabel,
                                        style: theme.textTheme.labelMedium
                                            ?.copyWith(
                                              color: theme.colorScheme.primary,
                                              fontWeight: FontWeight.w600,
                                            ),
                                      ),
                                    if (widget.countdownLabel != null)
                                      Text(
                                        widget.countdownLabel!,
                                        style: numericCaption,
                                      ),
                                  ],
                                ),
                              ],
                              if (widget.item.kind ==
                                  ScheduleKind.deadline) ...[
                                const SizedBox(height: StudyShiftSpacing.x1),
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
                                    const SizedBox(width: StudyShiftSpacing.x1),
                                    Flexible(
                                      child: Text(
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
                                    ),
                                  ],
                                ),
                              ],
                              if (!compactWork &&
                                  (codeDisplay != null || inlineType)) ...[
                                const SizedBox(height: StudyShiftSpacing.x1),
                                Wrap(
                                  spacing: StudyShiftSpacing.x2,
                                  runSpacing: StudyShiftSpacing.x1,
                                  children: [
                                    if (inlineType)
                                      Text(
                                        contextLabel,
                                        style: theme.textTheme.labelMedium
                                            ?.copyWith(color: categoryInk),
                                      ),
                                    if (codeDisplay != null)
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
                              ],
                              if (widget.workHoursLabel != null) ...[
                                const SizedBox(height: StudyShiftSpacing.x1),
                                Text(
                                  widget.workHoursLabel!,
                                  style: numericCaption?.copyWith(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                              if (!compactWork &&
                                  (widget.item.location?.isNotEmpty ??
                                      false)) ...[
                                const SizedBox(height: StudyShiftSpacing.x1),
                                Text(
                                  widget.item.location!,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                              if (widget.showExtendedWorkDetails &&
                                  reportingInstruction?.isNotEmpty == true) ...[
                                const SizedBox(height: StudyShiftSpacing.x1),
                                Text(
                                  'Report: $reportingInstruction',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                              if (widget.showExtendedWorkDetails &&
                                  codeMeaning?.isNotEmpty == true) ...[
                                const SizedBox(height: StudyShiftSpacing.x1),
                                Text(
                                  'Code assignment: $codeMeaning',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                              if (!compactWork && widget.dateLabel != null) ...[
                                const SizedBox(height: StudyShiftSpacing.x1),
                                Text(widget.dateLabel!, style: numericCaption),
                              ],
                            ],
                          );
                          final row = Row(
                            crossAxisAlignment: stacked
                                ? CrossAxisAlignment.center
                                : CrossAxisAlignment.start,
                            children: [
                              IconTheme(
                                data: IconThemeData(color: categoryInk),
                                child: ShiftIcon(
                                  scheduleKindIconAsset(widget.item.kind),
                                ),
                              ),
                              const SizedBox(width: StudyShiftSpacing.x2),
                              Expanded(
                                child: stacked
                                    ? Text(
                                        contextLabel,
                                        style: theme.textTheme.labelMedium
                                            ?.copyWith(color: categoryInk),
                                      )
                                    : content,
                              ),
                              const SizedBox(width: StudyShiftSpacing.x1),
                              Icon(
                                Icons.chevron_right_rounded,
                                color: theme.colorScheme.onSurfaceVariant,
                                size: 20,
                              ),
                            ],
                          );
                          if (!stacked) return row;
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              row,
                              const SizedBox(height: StudyShiftSpacing.x2),
                              content,
                            ],
                          );
                        },
                      ),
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
