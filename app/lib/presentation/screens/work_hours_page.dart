import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../application/dependencies.dart';
import '../../application/hour_facts.dart';
import '../../application/pay_estimate.dart';
import '../../domain/hour_evidence.dart';
import '../../domain/pay_profile.dart';
import '../../domain/schedule.dart';
import '../../domain/work_overtime.dart';
import '../design/studyshift_spacing.dart';
import '../schedule_format.dart';
import '../widgets/work_timeline.dart';
import 'pay_profiles_page.dart';

// A shift can cross a boundary while details stay open, with no database write.
final workMinuteClock = Provider.autoDispose<DateTime>((ref) {
  final now = DateTime.now();
  var timer = Timer(
    Duration(milliseconds: 60000 - now.second * 1000 - now.millisecond),
    ref.invalidateSelf,
  );
  final listener = AppLifecycleListener(onResume: ref.invalidateSelf);
  ref.onCancel(() => timer.cancel());
  ref.onResume(() {
    // Provider callbacks cannot invalidate synchronously during a route change.
    timer.cancel();
    timer = Timer(Duration.zero, ref.invalidateSelf);
  });
  ref.onDispose(() => timer.cancel());
  ref.onDispose(listener.dispose);
  return now;
});

/// Shift detail and its drill-down share the same occurrence, clock and pin.
typedef ShiftEstimateView = ({
  List<HourFact> facts,
  HourFact fact,
  PayEstimate? estimate,
});

ShiftEstimateView? watchShiftEstimate(
  WidgetRef ref,
  String id,
  CivilDate date,
  DateTime now,
) {
  final facts = _watchFacts(ref, date, date, now);
  final link = occurrenceLink(id, date);
  final fact = facts.where((f) => f.link == link).firstOrNull;
  if (fact == null || fact.tracking == null) return null;
  final book = ref.watch(payBookProvider).asData?.value;
  final estimate = book == null
      ? null
      : projectPay(facts, book.profiles, book.pins)
            .where((e) => e.fact.link == link && e.assignment.trackOutside)
            .firstOrNull;
  return (fact: fact, facts: facts, estimate: estimate);
}

List<HourFact> _watchFacts(
  WidgetRef ref,
  CivilDate start,
  CivilDate end,
  DateTime now,
) {
  final items = ref.watch(scheduleItemsProvider).asData?.value;
  final sessions = ref.watch(workSessionsProvider).asData?.value;
  final adjustments = ref.watch(workOvertimeAdjustmentsProvider).asData?.value;
  final prefs = ref.watch(appPreferencesProvider).asData?.value;
  if (items == null ||
      sessions == null ||
      adjustments == null ||
      prefs == null) {
    return const [];
  }
  return buildHourFacts(
    items: items,
    sessions: sessions,
    adjustments: adjustments,
    preferences: prefs,
    start: start,
    end: end,
    now: now,
  );
}

/// Only explicitly linked shifts have a separate pay estimate. The Work
/// metrics above remain the recorded totals for all shifts.
class TrackedPeriodHours extends ConsumerWidget {
  const TrackedPeriodHours({
    super.key,
    required this.start,
    required this.end,
    this.clock,
  });
  final CivilDate start, end;
  final DateTime Function()? clock;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final book = ref.watch(payBookProvider).asData?.value;
    if (book == null ||
        !book.pins.any(
          (a) =>
              a.trackOutside &&
              a.date.compareTo(start) >= 0 &&
              a.date.compareTo(end) <= 0,
        )) {
      return const SizedBox.shrink();
    }
    final tick = ref.watch(workMinuteClock);
    final facts = _watchFacts(ref, start, end, clock?.call() ?? tick);
    final rows = projectPay(
      facts,
      book.profiles,
      book.pins,
    ).where((row) => row.assignment.trackOutside);
    return Column(
      children: [
        for (final row in rows)
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: Text('${row.fact.title} · ${row.fact.date}'),
            subtitle: Text(
              [
                row.fact.pending ? 'Live estimate' : 'Shift estimate',
                if (row.worked case final worked?)
                  '${_formatHours(worked)} worked',
                if (row.base case final base?)
                  '${_formatHours(base)} payable base',
              ].join(' · '),
            ),
            children: [_TrackedCredit(row)],
          ),
      ],
    );
  }
}

class TrackedHoursCaption extends StatelessWidget {
  const TrackedHoursCaption(this.view, {super.key});
  final ShiftEstimateView view;
  @override
  Widget build(BuildContext context) {
    final tracking = view.fact.tracking!;
    final row = view.estimate;
    if (tracking.outside == 0 && row == null) return const SizedBox.shrink();
    final estimateLabel = view.fact.pending ? 'Live estimate' : 'Estimate';
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: Text(
          [
            '${_formatHours(tracking.outside)} worked outside roster',
            if (row?.base case final base?)
              '$estimateLabel · ${_formatHours(base)} payable base',
          ].join('\n'),
          style: Theme.of(context).textTheme.bodyMedium,
        ),
      ),
    );
  }
}

class _TrackedCredit extends StatelessWidget {
  const _TrackedCredit(this.row);
  final PayEstimate row;
  @override
  Widget build(BuildContext context) {
    final p = row.profile;
    final theme = Theme.of(context);
    final noteStyle = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              row.fact.pending
                  ? 'Live estimate'
                  : 'Pay estimate for this shift',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: StudyShiftSpacing.x1),
            Text('${p.contract} · Revision ${p.revision}', style: noteStyle),
            if (row.fact.pending)
              const Text('Work so far only. Not submitted or approved.'),
            if (row.creditedOutside case final credit?)
              WorkHoursRow(label: 'Additional hours credited', minutes: credit),
            if (row.ordinaryTopUp case final topUp?) ...[
              WorkHoursRow(label: 'Standard-rate top-up', minutes: topUp),
              if (topUp > 0)
                Text(
                  'Regular payable hours already include this top-up.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              WorkHoursRow(
                label: 'Overtime from extra',
                minutes: row.overtimeOutside!,
              ),
            ],
            if (row.classified) ...[
              const Divider(),
              for (final e in row.minutes.entries)
                WorkHoursRow(label: '${e.key.label} payable', minutes: e.value),
              const Divider(height: 20),
              WorkHoursRow(
                label: 'Total payable base',
                minutes: row.base!,
                emphasized: true,
              ),
              if (row.additionalAmount case final extra?)
                Text('Extra pay estimate · ${p.currency} $extra'),
              if (row.amount case final total?)
                Text(
                  'Gross estimate · ${p.currency} $total',
                  style: theme.textTheme.titleMedium,
                ),
            ],
            if (p.creditScope == CreditScope.perBlock ||
                p.creditScope == CreditScope.combined) ...[
              const SizedBox(height: StudyShiftSpacing.x2),
              Text(
                '${p.confidence(PayRule.rounding).label} · ${p.creditScope.label}. A remainder of ${p.remainderMinutes} min or more earns another hour in this estimate.',
                style: noteStyle,
              ),
            ],
            if (row.fact.extraMinutes > 0)
              const Text(
                'Logged extra is kept separately and is not added again.',
              ),
            for (final issue in row.issues)
              Padding(
                padding: const EdgeInsets.only(top: StudyShiftSpacing.x2),
                child: Text(issue),
              ),
          ],
        ),
      ),
    );
  }
}

/// Detailed, informational hours breakdown for one scheduled work date.
class WorkHoursPage extends StatelessWidget {
  const WorkHoursPage({
    this.trackedItemId,
    this.clock,
    required this.shiftTitle,
    required this.date,
    required this.rosteredMinutes,
    required this.extraMinutes,
    required this.totalMinutes,
    this.estimatedMinutes,
    required this.trainingMinutes,
    required this.dailySummary,
    this.overtimeMultiplier = 1.5,
    this.pendingMinutes = 0,
    this.doubleDay = false,
    super.key,
  });

  final String? trackedItemId;
  final DateTime Function()? clock;
  final String shiftTitle;
  final CivilDate date;
  final int rosteredMinutes;
  final int extraMinutes;
  final int? totalMinutes;
  final int? estimatedMinutes;
  final int trainingMinutes;
  final WorkHoursSummary? dailySummary;
  final double overtimeMultiplier;
  final int pendingMinutes;
  final bool doubleDay;

  @override
  Widget build(BuildContext context) {
    if (trackedItemId == null) return _body(context, null);
    return Consumer(
      builder: (context, ref, _) {
        final tick = ref.watch(workMinuteClock);
        final now = clock?.call() ?? tick;
        return _body(
          context,
          watchShiftEstimate(ref, trackedItemId!, date, now),
          use24Hour: preferenceUses24Hour(
            ref.watch(appPreferencesProvider).asData?.value,
            context,
          ),
        );
      },
    );
  }

  Widget _body(
    BuildContext context,
    ShiftEstimateView? view, {
    bool use24Hour = false,
  }) {
    final tracking = view?.fact.tracking;
    final estimate = view?.estimate;
    final actual = tracking?.worked ?? totalMinutes;
    final logged = view?.fact.extraMinutes ?? extraMinutes;
    final outside = tracking?.outside ?? 0;
    final trackedOnly =
        outside > 0 && logged == 0 && dailySummary != null && estimate == null;
    final dateLabel = MaterialLocalizations.of(context)
        .formatMediumDate(DateTime(date.year, date.month, date.day));
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Work hours')),
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          16,
          12,
          16,
          24 + MediaQuery.paddingOf(context).bottom,
        ),
        children: [
          Card(
            child: ListTile(
              leading: Icon(Icons.work_outline_rounded, color: colors.primary),
              title: Semantics(header: true, child: Text(shiftTitle)),
              subtitle: Text(dateLabel),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            'Hours breakdown',
            style: Theme.of(context).textTheme.titleLarge
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          Card(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Column(
                children: [
                  WorkHoursRow(
                    label: 'Rostered hours',
                    minutes: view?.fact.scheduledMinutes ?? rosteredMinutes,
                  ),
                  WorkHoursRow(
                    label:
                        actual == null && estimatedMinutes == null && logged > 0
                        ? 'Pending extra'
                        : 'Logged extra',
                    minutes: logged,
                  ),
                  if (tracking != null) ...[
                    WorkHoursRow(
                      label: 'Worked within roster',
                      minutes: tracking.inside,
                    ),
                    WorkHoursRow(
                      label: 'Worked outside roster',
                      minutes: tracking.outside,
                    ),
                    if (view!.fact.pending)
                      WorkHoursRow(
                        label: 'Remaining scheduled',
                        minutes: tracking.remaining,
                      ),
                  ],
                  const Divider(height: 20),
                  if (actual != null)
                    WorkHoursRow(
                      label: 'Total actual hours worked',
                      minutes: actual,
                      emphasized: true,
                    )
                  else if (estimatedMinutes != null) ...[
                    WorkHoursRow(
                      label: 'Estimated hours worked',
                      minutes: estimatedMinutes!,
                      emphasized: true,
                    ),
                    Text(
                      logged > 0
                          ? 'No time tracked. Estimate uses the roster and logged extra.'
                          : 'No time tracked. Estimate uses the roster.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ] else
                    const Text('Actual hours pending confirmation'),
                  if (doubleDay)
                    DoubleDayEquivalent(
                      baseMinutes: doubleDayBaseMinutes(
                        scheduledMinutes: view?.fact.scheduledMinutes ?? rosteredMinutes,
                        actualMinutes: actual,
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 20),
          if (estimate != null)
            _TrackedCredit(estimate)
          else ...[
            Text(
              dailySummary == null
                  ? 'Overtime classification'
                  : 'Daily credit preview for this employer',
              style: Theme.of(context).textTheme.titleLarge
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            Card(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                child: dailySummary == null
                    ? const Padding(
                        padding: EdgeInsets.symmetric(vertical: 10),
                        child: Text(
                          'Add an employer rule to split credited additional hours by the standard threshold.',
                        ),
                      )
                    : Column(
                        children: [
                          WorkHoursRow(
                            label: doubleDay ? 'Base hours' : 'Regular hours',
                            minutes: dailySummary!.regularMinutes,
                          ),
                          WorkHoursRow(
                            label: trackedOnly
                                ? 'Credit from logged extra'
                                : 'Additional hours credited',
                            minutes: dailySummary!.creditedAdditionalMinutes,
                          ),
                          WorkHoursRow(
                            label: 'Standard-rate top-up',
                            minutes: dailySummary!.standardRateTopUpMinutes,
                          ),
                          WorkHoursRow(
                            label: overtimeRateHoursLabel(overtimeMultiplier),
                            minutes: dailySummary!.premiumEligibleMinutes,
                          ),
                          const Divider(height: 20),
                          WorkHoursRow(
                            label: 'Total credited working hours',
                            minutes: dailySummary!.totalCreditedMinutes,
                            emphasized: true,
                          ),
                          const SizedBox(height: 8),
                          if (dailySummary!.standardRateTopUpMinutes > 0)
                            Text(
                              'Regular hours already include the standard-rate top-up.',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          if (pendingMinutes > 0 ||
                              trackedOnly ||
                              dailySummary!.overtimeMinutes > 0)
                            Text(
                              [
                                if (pendingMinutes > 0)
                                  'Daily preview includes ${_formatHours(pendingMinutes)} awaiting confirmation.',
                                if (trackedOnly)
                                  'Tracked time already includes ${_formatHours(outside)} outside the roster. No extra was logged for this shift.',
                                if (dailySummary!.overtimeMinutes > 0) 'For logged extra only, a remainder of 20 minutes or more rounds up to the next hour.',
                              ].join(' '),
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(color: colors.onSurfaceVariant),
                            ),
                        ],
                      ),
              ),
            ),
          ],
          if (tracking != null && view != null && view.fact.zone != null) ...[
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (!trackedOnly && (tracking.outside > 0 || logged > 0))
                      Text(
                        'Logged extra is entered manually. Tracked time already includes work outside the roster.',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    WorkTimeline(
                      tracking: tracking,
                      date: date,
                      zone: view.fact.zone!,
                      use24Hour: use24Hour,
                    ),
                  ],
                ),
              ),
            ),
          ],
          if (view != null)
            PayEstimatePanel(
              facts: view.facts,
              visible: [view.fact],
              offerSetup: true,
            ),
          if (trainingMinutes > 0) ...[
            const SizedBox(height: 20),
            Text(
              'Training (separate)',
              style: Theme.of(context).textTheme.titleLarge
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(StudyShiftSpacing.cardPadding),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    WorkHoursRow(
                      label: 'Training hours',
                      minutes: trainingMinutes,
                    ),
                    const Text('Shown separately from shift hours.'),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Only the eligible shift portion is doubled. The extra-time rate and
/// physical duration are independent of this comparison.
class DoubleDayEquivalent extends StatelessWidget {
  const DoubleDayEquivalent({required this.baseMinutes, super.key});

  final int baseMinutes;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(height: 16),
        WorkHoursRow(
          label: 'Double day · ${_formatHours(baseMinutes)} × 2',
          minutes: doubleDayPayMinutes(baseMinutes),
          emphasized: true,
        ),
        Text(
          'Normal-pay equivalent, excluding extra time',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }
}

class WorkHoursRow extends StatelessWidget {
  const WorkHoursRow({
    super.key,
    required this.label,
    required this.minutes,
    this.emphasized = false,
  });

  final String label;
  final int minutes;
  final bool emphasized;

  @override
  Widget build(BuildContext context) {
    final style = emphasized
        ? Theme.of(context).textTheme.titleMedium
              ?.copyWith(fontWeight: FontWeight.w700)
        : null;
    final caption = Text(
      label,
      style: style ?? Theme.of(context).textTheme.bodyMedium,
    );
    final value = Text(
      _formatHours(minutes),
      style: style ?? Theme.of(context).textTheme.labelLarge,
    );
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: StudyShiftSpacing.x2),
        child: LayoutBuilder(
          builder: (context, constraints) {
            if (constraints.maxWidth <
                MediaQuery.textScalerOf(context).scale(240)) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  caption,
                  const SizedBox(height: StudyShiftSpacing.x1),
                  value,
                ],
              );
            }
            return Row(
              children: [
                Expanded(child: caption),
                const SizedBox(width: StudyShiftSpacing.x2),
                value,
              ],
            );
          },
        ),
      ),
    );
  }
}

String _formatHours(int minutes) {
  final hours = minutes ~/ 60;
  final remainingMinutes = minutes % 60;
  if (remainingMinutes == 0) return '${hours}h';
  if (hours == 0) return '${remainingMinutes}m';
  return '${hours}h ${remainingMinutes}m';
}
