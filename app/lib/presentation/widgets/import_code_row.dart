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
    this.scanDescriptions = const [],
  });

  final String code;
  final bool value;
  final List<String> windows;
  final List<String> details;
  final List<String> scanDescriptions;
  final ValueChanged<bool?>? onChanged;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final detailStyle = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: StudyShiftSpacing.x3),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Divider(height: StudyShiftSpacing.x1),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  titleAlignment: ListTileTitleAlignment.top,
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
            Text(time, style: theme.textTheme.titleMedium),
          if (windows.isNotEmpty && details.isNotEmpty)
            const SizedBox(height: StudyShiftSpacing.x2),
          for (final (index, detail) in details.indexed) ...[
            if (index > 0) const SizedBox(height: StudyShiftSpacing.x1),
            Text(detail, style: detailStyle),
          ],
          if (scanDescriptions.isNotEmpty)
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: const Text('Compare with scan'),
              subtitle: const Text('Check the PDF text before selecting this code.'),
              expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Scan only - excluded from saved details', style: detailStyle),
                for (final scan in scanDescriptions)
                  Padding(
                    padding: const EdgeInsets.only(top: StudyShiftSpacing.x2),
                    child: Text(scan, style: theme.textTheme.bodyLarge),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}
