import 'package:flutter/material.dart';

import '../../domain/pay_period.dart';
import '../../domain/schedule.dart';

const payLabels = {
  PayCycle.monthly: 'Monthly',
  PayCycle.twiceMonthly: 'Twice a month',
  PayCycle.weekly: 'Weekly',
  PayCycle.biweekly: 'Every two weeks',
};

Future<PayPeriod?> pickPayPeriod(
  BuildContext context,
  PayPeriod current,
  CivilDate today,
) async {
  final cycle = await showModalBottomSheet<PayCycle>(
    context: context,
    showDragHandle: true,
    useSafeArea: true,
    builder: (sheet) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              'Pay period',
              style: Theme.of(sheet).textTheme.titleLarge,
            ),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Text(
              'Changes Work totals only. Overnight shifts count on the day they start.',
            ),
          ),
          for (final item in payLabels.entries)
            ListTile(
              selected: current.cycle == item.key,
              title: Text(item.value),
              subtitle: Text(switch (item.key) {
                PayCycle.monthly => 'First to last day of the month',
                PayCycle.twiceMonthly => '1–15 and 16 to the end of the month',
                PayCycle.weekly => '7 days from a start date you choose',
                PayCycle.biweekly => '14 days from a start date you choose',
              }),
              trailing: current.cycle == item.key
                  ? const Icon(Icons.check_rounded)
                  : null,
              onTap: () => Navigator.pop(sheet, item.key),
            ),
        ],
      ),
    ),
  );
  if (cycle == null || !context.mounted) return null;
  if (cycle == PayCycle.weekly || cycle == PayCycle.biweekly) {
    final date = await showDatePicker(
      context: context,
      helpText: 'Choose the first day of a pay period',
      firstDate: DateTime(1),
      lastDate: DateTime(9999, 12, 31),
      initialDate: (current.anchor ?? today).toDateTime(),
      currentDate: today.toDateTime(),
    );
    if (date == null) return null;
    return PayPeriod(cycle, CivilDate.fromDateTime(date));
  }
  return PayPeriod(cycle);
}
