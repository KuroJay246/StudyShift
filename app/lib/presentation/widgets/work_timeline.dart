import 'package:flutter/material.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../domain/civil_time_resolver.dart';
import '../../domain/schedule.dart';
import '../../domain/tracked_roster.dart';
import '../design/studyshift_spacing.dart';
import '../schedule_format.dart';

/// The two layers share an instant axis, even when local clocks change.
/// Narrow slices keep their true width. Every slice has a text equivalent.
class WorkTimeline extends StatelessWidget {
  const WorkTimeline({
    required this.tracking,
    required this.date,
    required this.zone,
    required this.use24Hour,
    super.key,
  });

  final TrackedRoster tracking;
  final CivilDate date;
  final String zone;
  final bool use24Hour;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final planned = tracking.planned;
    final actual = tracking.actual;
    final start =
        actual.isNotEmpty && actual.first.start.isBefore(planned.first.start)
        ? actual.first.start
        : planned.first.start;
    final end = tracking.asOf.isAfter(planned.last.end)
        ? tracking.asOf
        : planned.last.end;
    final location = CivilTimeResolver.locationFor(zone);
    final offsetChanges =
        location.timeZone(start.millisecondsSinceEpoch).offset !=
        location.timeZone(end.millisecondsSinceEpoch).offset;
    final origin = DateTime.utc(date.year, date.month, date.day);
    String at(DateTime instant, {bool detailed = false}) {
      final local = tz.TZDateTime.from(instant, location);
      final days = DateTime.utc(
        local.year,
        local.month,
        local.day,
      ).difference(origin).inDays;
      var clock = formatMinute(
        local.hour * 60 + local.minute,
        use24Hour: use24Hour,
      );
      // Saved edges must match the exact interval text and spoken range.
      // Keep the running summary on the existing minute clock.
      if ((detailed || !tracking.live) && local.second != 0) {
        final seconds = local.second.toString().padLeft(2, '0');
        final parts = clock.split(' ');
        parts.first = '${parts.first}:$seconds';
        clock = parts.join(' ');
      }
      if (offsetChanges) clock += ' ${local.timeZoneName}';
      if (days != 0) clock += ' ${days > 0 ? "+" : ""}${days}d';
      return clock;
    }

    Widget lane(String label, List<RosterSpan> spans) => Padding(
      padding: const EdgeInsets.only(top: StudyShiftSpacing.x3),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(label, style: text.labelLarge),
          const SizedBox(height: StudyShiftSpacing.x1),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: CustomPaint(
              size: const Size(double.infinity, 12),
              painter: _TimeBars(spans, start, end, colors),
            ),
          ),
        ],
      ),
    );

    final outside = actual.any((s) => s.kind == RosterSpanKind.outside);
    final upcoming = planned.any((s) => s.kind == RosterSpanKind.upcoming);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        lane('Planned', planned),
        lane(
          tracking.paused
              ? 'Actual · Paused'
              : 'Actual · ${tracking.live ? "As of" : "Finished"} ${at(tracking.asOf)}',
          actual,
        ),
        const SizedBox(height: StudyShiftSpacing.x1),
        // Keep each endpoint anchored to its bar even if the date or zone wraps.
        Semantics(
          container: true,
          label: 'Timeline from ${at(start)} to ${at(end)}',
          excludeSemantics: true,
          child: Row(
            textDirection: TextDirection.ltr,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  at(start),
                  textAlign: TextAlign.left,
                  style: text.labelMedium,
                ),
              ),
              const SizedBox(width: StudyShiftSpacing.x2),
              Expanded(
                child: Text(
                  at(end),
                  textAlign: TextAlign.right,
                  style: text.labelMedium,
                ),
              ),
            ],
          ),
        ),
        if (outside || upcoming) ...[
          const SizedBox(height: StudyShiftSpacing.x2),
          Text(
            [
              if (outside) 'Stripes show work outside the roster.',
              if (upcoming) 'Outlines show upcoming time.',
            ].join(' '),
            style: text.bodySmall?.copyWith(color: colors.onSurfaceVariant),
          ),
        ],
        Divider(height: StudyShiftSpacing.x6, color: colors.outlineVariant),
        ExpansionTile(
          shape: const Border(),
          collapsedShape: const Border(),
          tilePadding: EdgeInsets.zero,
          expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
          title: const Text('Time intervals'),
          children: [
            Text(zone, style: text.labelLarge),
            for (final s in [...planned, ...actual])
              Padding(
                padding: const EdgeInsets.symmetric(
                  vertical: StudyShiftSpacing.x1,
                ),
                child: Text(
                  '${_label(s.kind)} · ${at(s.start, detailed: true)} – ${at(s.end, detailed: true)}',
                  style: text.bodyMedium,
                ),
              ),
          ],
        ),
      ],
    );
  }

  String _label(RosterSpanKind kind) => switch (kind) {
    RosterSpanKind.planned => 'Planned',
    RosterSpanKind.gap => 'Roster gap',
    RosterSpanKind.upcoming => 'Upcoming',
    RosterSpanKind.inside => 'Worked within roster',
    RosterSpanKind.outside => 'Worked outside roster',
    RosterSpanKind.pause => 'Paused',
    RosterSpanKind.untracked => 'No time tracked',
  };
}

class _TimeBars extends CustomPainter {
  const _TimeBars(this.spans, this.start, this.end, this.colors);

  final List<RosterSpan> spans;
  final DateTime start, end;
  final ColorScheme colors;

  @override
  void paint(Canvas canvas, Size size) {
    final duration = end.difference(start).inMicroseconds;
    if (duration <= 0) return;
    double x(DateTime t) =>
        size.width * t.difference(start).inMicroseconds / duration;
    final paint = Paint()..color = colors.surfaceContainerHighest;
    canvas.drawRect(Offset.zero & size, paint);
    for (final span in spans) {
      final rect = Rect.fromLTRB(x(span.start), 0, x(span.end), size.height);
      switch (span.kind) {
        case RosterSpanKind.pause:
        case RosterSpanKind.untracked:
        case RosterSpanKind.gap:
          continue;
        case RosterSpanKind.upcoming:
          canvas.drawRect(rect, paint..color = colors.outline);
          if (rect.width > 3) {
            canvas.drawRect(rect.deflate(1.5), paint..color = colors.surface);
          }
        case RosterSpanKind.planned:
          canvas.drawRect(rect, paint..color = colors.onSurfaceVariant);
        case RosterSpanKind.inside:
          canvas.drawRect(rect, paint..color = colors.primary);
        case RosterSpanKind.outside:
          canvas.drawRect(rect, paint..color = colors.primary);
          canvas.save();
          // Leave a thin continuous track around the hatch. Keep the actual
          // start and end positions intact, even for very short segments.
          canvas.clipRect(
            Rect.fromLTRB(rect.left, 1, rect.right, size.height - 1),
          );
          paint
            ..color = colors.onPrimary
            ..strokeWidth = 1.5;
          for (var i = rect.left - size.height; i < rect.right; i += 7) {
            canvas.drawLine(
              Offset(i, size.height),
              Offset(i + size.height, 0),
              paint,
            );
          }
          canvas.restore();
      }
    }
  }

  @override
  bool shouldRepaint(_TimeBars old) =>
      old.spans != spans ||
      old.start != start ||
      old.end != end ||
      old.colors != colors;
}
