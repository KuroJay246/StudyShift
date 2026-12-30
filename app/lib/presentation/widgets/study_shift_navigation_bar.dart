import 'dart:math' as math;
import 'dart:ui' show SemanticsRole;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show OverflowBoxFit;

import '../motion.dart';

const _indicatorHeight = 32.0;
const _labelGap = 4.0;

TextStyle _labelStyle(BuildContext context, bool selected) {
  final theme = Theme.of(context);
  final states = <WidgetState>{if (selected) WidgetState.selected};
  return NavigationBarTheme.of(context).labelTextStyle?.resolve(states) ??
      theme.textTheme.labelMedium?.copyWith(
        color: selected
            ? theme.colorScheme.primary
            : theme.colorScheme.onSurfaceVariant,
        fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
      ) ??
      const TextStyle(fontSize: 12);
}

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

    return Material(
      color: barTheme.backgroundColor ?? colors.surface,
      shape: Border(top: BorderSide(color: colors.outlineVariant)),
      elevation: barTheme.elevation ?? 3,
      shadowColor: barTheme.shadowColor ?? Colors.transparent,
      surfaceTintColor: barTheme.surfaceTintColor ?? Colors.transparent,
      child: SafeArea(child: LayoutBuilder(builder: _buildTabs)),
    );
  }

  Widget _buildTabs(BuildContext context, BoxConstraints constraints) {
    // Measure both weights so changing the selection never moves a target.
    final painter = TextPainter(
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      locale: Localizations.maybeLocaleOf(context),
      maxLines: 1,
    );
    final widths = List.filled(destinations.length, kMinInteractiveDimension);
    var labelHeight = 0.0;
    final bold = MediaQuery.boldTextOf(context);
    for (final selected in [false, true]) {
      final style = DefaultTextStyle.of(context).style
          .merge(_labelStyle(context, selected));
      for (var i = 0; i < destinations.length; i++) {
        painter.text = TextSpan(
          text: destinations[i].label,
          style: bold ? style.copyWith(fontWeight: FontWeight.bold) : style,
        );
        painter.layout();
        labelHeight = math.max(labelHeight, painter.height.ceilToDouble());
        widths[i] = math.max(widths[i], painter.width.ceilToDouble() + 4);
      }
    }
    painter.dispose();
    final equal = constraints.maxWidth / destinations.length;
    final extra =
        constraints.maxWidth - widths.fold<double>(0, (a, b) => a + b);
    final selectedOnly = extra < 0;
    final redistribute = !selectedOnly && widths.any((width) => width > equal);
    final barTheme = NavigationBarTheme.of(context);
    final tabs = Row(
      children: [
        for (var index = 0; index < destinations.length; index++)
          SizedBox(
            width: redistribute ? widths[index] + extra / widths.length : equal,
            child: _StudyShiftNavigationDestination(
              index: index,
              count: destinations.length,
              destination: destinations[index],
              selected: index == selectedIndex,
              selectedLabelWidth: selectedOnly
                  ? constraints.maxWidth - 4
                  : null,
              theme: barTheme,
              onTap: () => onDestinationSelected(index),
            ),
          ),
      ],
    );
    // Keep six logical pixels of breathing room above and below large labels.
    return SizedBox(
      height: math.max(
        barTheme.height ?? 80.0,
        _indicatorHeight + _labelGap + labelHeight + 12,
      ),
      child: tabs,
    );
  }
}

class _StudyShiftNavigationDestination extends StatelessWidget {
  const _StudyShiftNavigationDestination({
    required this.index,
    required this.count,
    required this.destination,
    required this.selected,
    required this.selectedLabelWidth,
    required this.theme,
    required this.onTap,
  });

  final int index;
  final int count;
  final NavigationDestination destination;
  final bool selected;
  final double? selectedLabelWidth;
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
    final label = Text(
      destination.label,
      style: _labelStyle(context, selected),
      maxLines: 1,
      textAlign: TextAlign.center,
    );
    final icon = selected
        ? destination.selectedIcon ?? destination.icon
        : destination.icon;
    final tint = theme.indicatorColor ?? colors.secondaryContainer;
    final shape = theme.indicatorShape ?? const StadiumBorder();

    return Semantics(
      key: ValueKey('schedule-tab-$index'),
      role: SemanticsRole.tab,
      label: '${destination.label}, Tab ${index + 1} of $count',
      selected: selected,
      inMutuallyExclusiveGroup: true,
      onTap: onTap,
      excludeSemantics: true,
      child: Tooltip(
        message: destination.tooltip ?? destination.label,
        excludeFromSemantics: true,
        child: InkWell(
          excludeFromSemantics: true,
          onTap: onTap,
          customBorder: shape,
          overlayColor: theme.overlayColor,
          child: SizedBox.expand(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  AnimatedContainer(
                    duration: AppMotion.duration(
                      context,
                      const Duration(milliseconds: 150),
                    ),
                    curve: Curves.easeOutCubic,
                    width: selected ? 64 : _indicatorHeight,
                    height: _indicatorHeight,
                    alignment: Alignment.center,
                    decoration: ShapeDecoration(
                      shape: shape,
                      color: selected ? tint : tint.withValues(alpha: 0),
                    ),
                    child: IconTheme(data: iconTheme, child: icon),
                  ),
                  const SizedBox(height: _labelGap),
                  if (selectedLabelWidth case final width?)
                    // Let the selected caption borrow the empty caption row.
                    // Bias edge labels inward and preserve icon positions.
                    OverflowBox(
                      maxWidth: width,
                      fit: OverflowBoxFit.deferToChild,
                      alignment: AlignmentDirectional(
                        count == 1 ? 0 : 2 * index / (count - 1) - 1,
                        0,
                      ),
                      child: Visibility.maintain(
                        visible: selected,
                        child: label,
                      ),
                    )
                  else
                    label,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
