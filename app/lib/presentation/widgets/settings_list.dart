import 'package:flutter/material.dart';

import '../design/studyshift_spacing.dart';

/// A page-surface settings list with shared spacing, alignment and dividers.
/// Cards are reserved for summaries, warnings and previews.
class SettingsList extends StatelessWidget {
  const SettingsList({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).scaffoldBackgroundColor,
    child: ListView.separated(
      padding: const EdgeInsets.fromLTRB(
        StudyShiftSpacing.pageMargin,
        StudyShiftSpacing.x2,
        StudyShiftSpacing.pageMargin,
        StudyShiftSpacing.x8,
      ),
      itemCount: children.length,
      itemBuilder: (context, index) => children[index],
      separatorBuilder: (context, index) {
        // Keep the header and standalone actions clear of group separators.
        if (children[index] is! SettingsSection ||
            children[index + 1] is! SettingsSection) {
          return const SizedBox.shrink();
        }
        return Divider(
          height: 1,
          thickness: 1,
          color: Theme.of(context).colorScheme.outlineVariant,
        );
      },
    ),
  );
}

class SettingsSection extends StatelessWidget {
  const SettingsSection({
    super.key,
    required this.title,
    required this.children,
    this.dividers = true,
  });

  final bool dividers;
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: StudyShiftSpacing.x4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.only(
              start: StudyShiftSpacing.x1,
              top: StudyShiftSpacing.x2,
              bottom: StudyShiftSpacing.x1,
            ),
            child: Semantics(
              header: true,
              child: Text(
                title,
                style: theme.textTheme.titleSmall?.copyWith(
                  color: theme.colorScheme.primary,
                ),
              ),
            ),
          ),
          for (var index = 0; index < children.length; index++) ...[
            if (dividers && index > 0)
              Divider(
                height: 1,
                indent: 56,
                color: theme.colorScheme.outlineVariant,
              ),
            children[index],
          ],
        ],
      ),
    );
  }
}

class _SettingsIcon extends StatelessWidget {
  const _SettingsIcon(this.icon);

  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: accent.withValues(alpha: .12),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Icon(icon, size: 20, color: accent),
      ),
    );
  }
}

class SettingsNavigationRow extends StatelessWidget {
  const SettingsNavigationRow({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      minTileHeight: 56,
      contentPadding: const EdgeInsets.symmetric(
        horizontal: StudyShiftSpacing.x1,
      ),
      leading: _SettingsIcon(icon),
      title: Text(title),
      subtitle: subtitle == null ? null : Text(subtitle!),
      trailing: Icon(
        Icons.chevron_right_rounded,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
      onTap: onTap,
    );
  }
}

class SettingsValueRow extends StatelessWidget {
  const SettingsValueRow({
    super.key,
    required this.icon,
    required this.title,
    required this.value,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ListTile(
      minTileHeight: 64,
      contentPadding: const EdgeInsets.symmetric(
        horizontal: StudyShiftSpacing.x1,
      ),
      leading: _SettingsIcon(icon),
      title: Text(title),
      subtitle: Text(value),
      trailing: Icon(
        Icons.chevron_right_rounded,
        color: colors.onSurfaceVariant,
      ),
      onTap: onTap,
    );
  }
}

class SettingsActionRow extends StatelessWidget {
  const SettingsActionRow({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      enabled: onTap != null,
      minTileHeight: 56,
      contentPadding: const EdgeInsets.symmetric(
        horizontal: StudyShiftSpacing.x1,
      ),
      leading: _SettingsIcon(icon),
      title: Text(title),
      subtitle: subtitle == null ? null : Text(subtitle!),
      onTap: onTap,
    );
  }
}

/// Shared fallback while stored choices are unavailable. Never substitute
/// editable defaults for a failed preference read.
class SettingsReadStatus extends StatelessWidget {
  const SettingsReadStatus({
    super.key,
    required this.loading,
    required this.onRetry,
  });

  static Widget page({
    required String title,
    required bool loading,
    required VoidCallback onRetry,
  }) => Scaffold(
    appBar: AppBar(title: Text(title)),
    body: SafeArea(
      child: SingleChildScrollView(
        child: SettingsReadStatus(loading: loading, onRetry: onRetry),
      ),
    ),
  );

  final bool loading;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(StudyShiftSpacing.pageMargin),
    child: loading
        ? const LinearProgressIndicator(semanticsLabel: 'Loading settings')
        : Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Could not load saved settings.',
                style: Theme.of(context).textTheme.titleMedium,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              TextButton.icon(
                onPressed: onRetry,
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Retry'),
              ),
            ],
          ),
  );
}
