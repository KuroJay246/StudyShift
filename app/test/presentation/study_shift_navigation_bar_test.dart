import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/presentation/widgets/study_shift_navigation_bar.dart';

void main() {
  testWidgets('compact tabs keep readable labels and stable tap targets', (
    tester,
  ) async {
    const labels = ['Today', 'Calendar', 'Work', 'Study', 'More'];
    final tapped = <int>[];

    Future<void> show(double width, double scale, int selected) async {
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(scale)),
            child: Center(
              child: SizedBox(
                width: width,
                child: StudyShiftNavigationBar(
                  selectedIndex: selected,
                  onDestinationSelected: tapped.add,
                  destinations: [
                    for (final label in labels)
                      NavigationDestination(
                        label: label,
                        icon: const Icon(Icons.circle_outlined),
                        selectedIcon: const Icon(Icons.circle),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    // At this width the whole set fits, but Calendar needs extra room.
    await show(380, 1, 1);
    for (final label in labels) {
      final text = tester.renderObject<RenderParagraph>(find.text(label));
      expect(text.didExceedMaxLines, isFalse, reason: label);
    }
    for (final scale in [1.3, 2.0, 3.0]) {
      List<Rect>? previous;
      for (final selected in [0, 1, 4]) {
        await show(320, scale, selected);
        final bar = tester.getRect(find.byType(StudyShiftNavigationBar));
        expect(bar.height, scale == 3.0 ? greaterThan(80) : equals(80));
        final label = find.text(labels[selected]);
        expect(
          tester.renderObject<RenderParagraph>(label).didExceedMaxLines,
          isFalse,
        );
        expect(tester.getRect(label).left, greaterThanOrEqualTo(bar.left));
        expect(tester.getRect(label).right, lessThanOrEqualTo(bar.right));
        final bounds = <Rect>[];
        for (var index = 0; index < labels.length; index++) {
          final target = find.byKey(Key('schedule-tab-$index'));
          final rect = tester.getRect(target);
          bounds.add(rect);
          expect(rect.width, greaterThanOrEqualTo(48));
          expect(rect.height, greaterThanOrEqualTo(48));
          expect(tester.getSemantics(target).label, startsWith(labels[index]));
          expect(find.byTooltip(labels[index]), findsOneWidget);
        }
        if (previous != null) expect(bounds, previous);
        previous = bounds;
        expect(tester.takeException(), isNull);
      }
    }
    await tester.tap(find.byKey(const Key('schedule-tab-1')));
    expect(tapped, [1]);
  });

  testWidgets('all destinations remain visible and individually selectable', (
    tester,
  ) async {
    final semanticsHandle = tester.ensureSemantics();
    final selected = <int>[];
    final labels = ['Today', 'Calendar', 'Work', 'Study', 'More'];
    const tint = Color(0x33276AAC);

    for (
      var selectedIndex = 0;
      selectedIndex < labels.length;
      selectedIndex++
    ) {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            useMaterial3: true,
            navigationBarTheme: const NavigationBarThemeData(
              indicatorColor: tint,
            ),
          ),
          home: Scaffold(
            bottomNavigationBar: MediaQuery(
              data: MediaQueryData(disableAnimations: selectedIndex == 1),
              child: StudyShiftNavigationBar(
                selectedIndex: selectedIndex,
                onDestinationSelected: selected.add,
                destinations: [
                  for (final label in labels)
                    NavigationDestination(
                      icon: const Icon(Icons.circle_outlined),
                      selectedIcon: const Icon(Icons.circle),
                      label: label,
                    ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      for (var index = 0; index < labels.length; index++) {
        expect(find.text(labels[index]), findsOneWidget);
        final indicator = tester.widget<AnimatedContainer>(
          find.descendant(
            of: find.byKey(Key('schedule-tab-$index')),
            matching: find.byType(AnimatedContainer),
          ),
        );
        final color = (indicator.decoration! as ShapeDecoration).color!;
        expect(
          indicator.constraints!.maxWidth,
          index == selectedIndex ? 64 : 32,
        );
        expect(
          color,
          index == selectedIndex ? tint : tint.withValues(alpha: 0),
        );
        expect(indicator.duration == Duration.zero, selectedIndex == 1);
        final semantics = tester.getSemantics(
          find.byKey(Key('schedule-tab-$index')),
        );
        expect(
          semantics.label,
          '${labels[index]}, Tab ${index + 1} of ${labels.length}',
        );
        expect(
          semantics.flagsCollection.toStrings().contains('isSelected'),
          index == selectedIndex,
        );
      }
    }

    await tester.tap(find.text('More'));
    expect(selected, [4]);
    semanticsHandle.dispose();
  });
}
