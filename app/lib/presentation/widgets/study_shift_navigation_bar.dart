import 'dart:ui' show SemanticsRole;

import 'package:flutter/material.dart';

/// StudyShift's fixed destination bar.
///
/// Flutter's NavigationBar preserves all five tab semantics on Review 62109,
/// but the corresponding icons and labels intermittently disappear after a
/// destination change. This keeps each destination as an independent, static
/// Material tap target while retaining the app's existing theme tokens.
class StudyShiftNavigationBar extends StatelessWidget {
  const StudyShiftNavigationBar({
    super.key,
    required this.selectedIndex,
    required this.onDestinationSelected,
    required this.destinations,
  });

  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;
  final List<NavigationDestination> destinations;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final barTheme = NavigationBarTheme.of(context);
    final colors = theme.colorScheme;
    final height = barTheme.height ?? 80;

    return Material(
      color: barTheme.backgroundColor ?? colors.surface,
      elevation: barTheme.elevation ?? 3,
      shadowColor: barTheme.shadowColor ?? Colors.transparent,
      surfaceTintColor: barTheme.surfaceTintColor ?? Colors.transparent,
      child: SafeArea(
        child: SizedBox(
          height: height,
          child: Row(
            children: [
              for (var index = 0; index < destinations.length; index++)
                Expanded(
                  child: _StudyShiftNavigationDestination(
                    index: index,
                    count: destinations.length,
                    destination: destinations[index],
                    selected: index == selectedIndex,
                    theme: barTheme,
                    onTap: () => onDestinationSelected(index),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StudyShiftNavigationDestination extends StatelessWidget {
  const _StudyShiftNavigationDestination({
    required this.index,
    required this.count,
    required this.destination,
    required this.selected,
    required this.theme,
    required this.onTap,
  });

  final int index;
  final int count;
  final NavigationDestination destination;
  final bool selected;
  final NavigationBarThemeData theme;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final states = <WidgetState>{if (selected) WidgetState.selected};
    final colors = Theme.of(context).colorScheme;
    final iconTheme =
        theme.iconTheme?.resolve(states) ??
        IconThemeData(
          color: selected ? colors.primary : colors.onSurfaceVariant,
          size: 24,
        );
    final labelStyle =
        theme.labelTextStyle?.resolve(states) ??
        Theme.of(context).textTheme.labelMedium?.copyWith(
          color: selected ? colors.primary : colors.onSurfaceVariant,
          fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
        );
    final icon = selected
        ? destination.selectedIcon ?? destination.icon
        : destination.icon;

    return Semantics(
      key: ValueKey('schedule-tab-$index'),
      role: SemanticsRole.tab,
      label: '${destination.label}, Tab ${index + 1} of $count',
      selected: selected,
      inMutuallyExclusiveGroup: true,
      onTap: onTap,
      excludeSemantics: true,
      child: InkWell(
        excludeFromSemantics: true,
        onTap: onTap,
        customBorder: theme.indicatorShape ?? const StadiumBorder(),
        overlayColor: theme.overlayColor,
        child: SizedBox.expand(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconTheme(data: iconTheme, child: icon),
                const SizedBox(height: 4),
                DefaultTextStyle(
                  style: labelStyle ?? const TextStyle(fontSize: 12),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  child: Text(destination.label, textAlign: TextAlign.center),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
