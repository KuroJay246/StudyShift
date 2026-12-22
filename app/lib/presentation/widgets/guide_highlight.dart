import 'package:flutter/material.dart';

/// Only descendants of the screen opened by the guide get a cue.
class GuideScope extends InheritedWidget {
  const GuideScope({super.key, required this.active, required super.child});

  final bool active;

  @override
  bool updateShouldNotify(GuideScope oldWidget) => active != oldWidget.active;
}

/// Keep the live control's bounds, focus order and tap handler intact.
class GuideHighlight extends StatefulWidget {
  const GuideHighlight({
    super.key,
    required this.hint,
    this.inset = EdgeInsets.zero,
    required this.child,
  });

  final EdgeInsets inset;
  final String hint;
  final Widget child;

  @override
  State<GuideHighlight> createState() => _GuideHighlightState();
}

class _GuideHighlightState extends State<GuideHighlight> {
  bool _active = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final active =
        context.dependOnInheritedWidgetOfExactType<GuideScope>()?.active ==
        true;
    if (active && !_active) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_active || ModalRoute.of(context)?.isCurrent != true) {
          return;
        }
        final scrollable = Scrollable.maybeOf(context, axis: Axis.vertical);
        final box = context.findRenderObject();
        if (scrollable != null && box != null && box.attached) {
          scrollable.position.ensureVisible(
            box,
            alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
          );
        }
      });
    }
    _active = active;
  }

  @override
  Widget build(BuildContext context) {
    if (!_active) return widget.child;
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      hint: widget.hint,
      child: DecoratedBox(
        key: const ValueKey('guide-highlight'),
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: colors.primary, width: 2),
        ),
        child: Padding(padding: widget.inset, child: widget.child),
      ),
    );
  }
}
