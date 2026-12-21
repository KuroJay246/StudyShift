import 'package:flutter/material.dart';

import '../../platform/widget_pin_requester.dart';

Future<void> showAddWidgetDialog(BuildContext context) async {
  final family = await showDialog<WidgetFamily>(
    context: context,
    builder: (dialogContext) {
      var selected = WidgetFamily.nextEvent;
      return StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          scrollable: true,
          icon: const Icon(Icons.widgets_rounded),
          title: const Text('Add a StudyShift widget'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Choose what you want to see on your Home screen.'),
              const SizedBox(height: 12),
              RadioGroup<WidgetFamily>(
                groupValue: selected,
                onChanged: (value) {
                  if (value != null) setState(() => selected = value);
                },
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Keep the in-app setup focused on the two schedule
                    // widgets in the approved design. Legacy providers stay
                    // registered so existing launcher instances keep working.
                    for (final option in const [
                      (
                        WidgetFamily.nextEvent,
                        'Next event',
                        '2 × 2 · next item',
                      ),
                      (
                        WidgetFamily.today,
                        'Today’s schedule',
                        '4 × 2 · events scheduled today',
                      ),
                    ])
                      RadioListTile<WidgetFamily>(
                        contentPadding: EdgeInsets.zero,
                        value: option.$1,
                        title: Text(option.$2),
                        subtitle: Text(option.$3),
                      ),
                  ],
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, selected),
              child: const Text('Continue'),
            ),
          ],
        ),
      );
    },
  );
  if (family == null || !context.mounted) return;
  var accepted = false;
  try {
    accepted = await WidgetPinRequester().requestPin(family);
  } catch (_) {
    // The launcher may not support direct pin requests.
  }
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(
        accepted
            ? 'Finish adding the widget in your launcher.'
            : 'Open Home screen → Widgets → StudyShift to add it.',
      ),
    ),
  );
}
