import 'package:flutter/material.dart';

import '../design/studyshift_spacing.dart';

/// Selection and correction have separate tap targets and semantics. Long
/// time windows and references use the full width below the action row.
class ImportCodeRow extends StatelessWidget {
  const ImportCodeRow({
    super.key,
    required this.code,
    required this.value,
    required this.windows,
    required this.details,
    required this.onChanged,
    required this.onEdit,
  });

  final String code;
  final bool value;
  final List<String> windows;
  final List<String> details;
  final ValueChanged<bool?>? onChanged;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: StudyShiftSpacing.x3),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: value,
                  onChanged: onChanged,
                  title: Text(code, style: theme.textTheme.titleMedium),
                ),
              ),
              IconButton(
                tooltip: 'Review or correct $code',
                icon: const Icon(Icons.edit_outlined),
                onPressed: onEdit,
              ),
            ],
          ),
          for (final time in windows)
            Text(time, style: theme.textTheme.bodyLarge),
          if (details.isNotEmpty)
            Text(
              details.join('\n'),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
        ],
      ),
    );
  }
}
