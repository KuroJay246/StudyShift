import 'package:flutter/material.dart';

import '../../domain/schedule.dart';
import '../../domain/work_overtime.dart';
import '../schedule_format.dart';

/// Detailed, informational hours breakdown for one scheduled work date.
class WorkHoursPage extends StatelessWidget {
  const WorkHoursPage({
    required this.shiftTitle,
    required this.date,
    required this.rosteredMinutes,
    required this.extraMinutes,
    required this.totalMinutes,
    required this.trainingMinutes,
    required this.dailySummary,
    this.overtimeMultiplier = 1.5,
    this.pendingMinutes = 0,
    super.key,
  });

  final String shiftTitle;
  final CivilDate date;
  final int rosteredMinutes;
  final int extraMinutes;
  final int? totalMinutes;
  final int trainingMinutes;
  final WorkHoursSummary? dailySummary;
  final double overtimeMultiplier;
  final int pendingMinutes;

  @override
  Widget build(BuildContext context) {
    final dateLabel = MaterialLocalizations.of(context)
        .formatMediumDate(DateTime(date.year, date.month, date.day));
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Work hours')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          Card(
            child: ListTile(
              leading: Icon(Icons.work_outline_rounded, color: colors.primary),
              title: Text(shiftTitle),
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
                  _HoursRow(label: 'Rostered hours', minutes: rosteredMinutes),
                  _HoursRow(
                    label: totalMinutes == null && extraMinutes > 0 ? 'Pending extra' : 'Logged extra',
                    minutes: extraMinutes,
                  ),
                  const Divider(height: 20),
                  if (totalMinutes == null)
                    const Text('Actual hours pending confirmation')
                  else
                    _HoursRow(
                      label: 'Total actual hours worked',
                      minutes: totalMinutes!,
                      emphasized: true,
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 20),
          Text(
            dailySummary == null ? 'Overtime classification' : 'Daily credit preview for this employer',
            style: Theme.of(context).textTheme.titleLarge
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          Card(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: dailySummary == null
                  ? const Padding(
                      padding: EdgeInsets.symmetric(vertical: 10),
                      child: Text(
                        'Add an employer rule to split credited additional hours by the standard threshold.',
                      ),
                    )
                  : Column(
                      children: [
                        _HoursRow(
                          label: 'Regular hours',
                          minutes: dailySummary!.regularMinutes,
                        ),
                        _HoursRow(
                          label: 'Additional hours credited',
                          minutes: dailySummary!.creditedAdditionalMinutes,
                        ),
                        _HoursRow(
                          label: 'Standard-rate top-up',
                          minutes: dailySummary!.standardRateTopUpMinutes,
                        ),
                        _HoursRow(
                          label: overtimeRateHoursLabel(overtimeMultiplier),
                          minutes: dailySummary!.premiumEligibleMinutes,
                        ),
                        const Divider(height: 20),
                        _HoursRow(
                          label: 'Total credited working hours',
                          minutes: dailySummary!.totalCreditedMinutes,
                          emphasized: true,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          pendingMinutes > 0
                              ? 'Daily preview includes ${_formatHours(pendingMinutes)} awaiting confirmation. Additional hours use the 20-minute credit rule.'
                              : 'Additional hours use the 20-minute credit rule.',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: colors.onSurfaceVariant),
                        ),
                      ],
                    ),
            ),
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
              child: ListTile(
                leading: Icon(Icons.school_outlined, color: colors.primary),
                title: const Text('Training hours'),
                trailing: Text(_formatHours(trainingMinutes)),
                subtitle: const Text('Shown separately from shift hours.'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _HoursRow extends StatelessWidget {
  const _HoursRow({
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
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Expanded(child: Text(label, style: style)),
          Text(_formatHours(minutes), style: style),
        ],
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
