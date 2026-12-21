import 'package:flutter/material.dart';

import '../../platform/clock_alarm_bridge.dart';

/// A user-triggered handoff to a compatible Android Clock app.
class ClockAlarmAction extends StatelessWidget {
  const ClockAlarmAction({
    super.key,
    required this.eventStart,
    required this.label,
    this.compact = false,
    this.vertical = false,
  });

  final DateTime eventStart;
  final String label;
  final bool compact;
  final bool vertical;

  Future<void> _open(BuildContext context) async {
    try {
      final opened = await const ClockAlarmBridge().openAlarm(
        eventStart: eventStart,
        label: label,
      );
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            opened
                ? 'Review and confirm the alarm in your Clock app.'
                : 'No clock app can create an alarm.',
          ),
        ),
      );
    } on Object {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open a clock app.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!canOfferClockAlarm(eventStart)) return const SizedBox.shrink();
    final actionLabel = compact ? 'Set alarm' : 'Set alarm in Clock';
    final button = vertical
        ? OutlinedButton(
        onPressed: () => _open(context),
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.alarm_add_outlined, size: 20),
                const SizedBox(height: 4),
                Text(
                  actionLabel,
                  maxLines: 2,
                  style: Theme.of(context).textTheme.labelSmall,
                ),
              ],
            ),
          )
        : OutlinedButton.icon(
        onPressed: () => _open(context),
            icon: const Icon(Icons.alarm_add_outlined),
            label: Text(
              actionLabel,
              maxLines: compact ? 1 : null,
              overflow: compact ? TextOverflow.ellipsis : null,
            ),
          );
    final action = Tooltip(message: 'Set alarm in Clock', child: button);
    return compact ? action : SizedBox(width: double.infinity, child: action);
  }
}
