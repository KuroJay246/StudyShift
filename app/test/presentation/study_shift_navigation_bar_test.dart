import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/presentation/widgets/study_shift_navigation_bar.dart';

void main() {
  testWidgets('all destinations remain visible and individually selectable', (
    tester,
  ) async {
    final semanticsHandle = tester.ensureSemantics();
    final selected = <int>[];
    final labels = ['Today', 'Calendar', 'Work', 'Study', 'More'];

    for (
      var selectedIndex = 0;
      selectedIndex < labels.length;
      selectedIndex++
    ) {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(useMaterial3: true),
          home: Scaffold(
            bottomNavigationBar: StudyShiftNavigationBar(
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
      );
      await tester.pumpAndSettle();

      for (var index = 0; index < labels.length; index++) {
        expect(find.text(labels[index]), findsOneWidget);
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
