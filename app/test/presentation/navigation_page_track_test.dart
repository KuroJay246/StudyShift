import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/presentation/widgets/navigation_page_track.dart';

class _BuildProbe extends StatefulWidget {
  const _BuildProbe(this.onBuild, {super.key});

  final VoidCallback onBuild;

  @override
  State<_BuildProbe> createState() => _BuildProbeState();
}

class _BuildProbeState extends State<_BuildProbe> {
  @override
  Widget build(BuildContext context) {
    widget.onBuild();
    return const SizedBox.expand();
  }
}

void main() {
  testWidgets(
    'only the visible tab accepts keyboard focus and hidden state survives',
    (tester) async {
      final position = ValueNotifier<double>(0);
      final focus = FocusNode();
      addTearDown(position.dispose);
      addTearDown(focus.dispose);
      Widget page(int selected) => MaterialApp(
        home: NavigationPageTrack(
          pagePosition: position,
          pageWidth: 400,
          selectedIndex: selected,
          pages: [
            const Text('Today'),
            Material(child: TextField(focusNode: focus)),
          ],
        ),
      );
      await tester.pumpWidget(page(0));
      expect(focus.canRequestFocus, isFalse);
      expect(find.byType(TextField), findsNothing);
      position.value = 1;
      await tester.pumpWidget(page(1));
      await tester.enterText(find.byType(TextField), 'draft');
      position.value = 0;
      await tester.pumpWidget(page(0));
      await tester.pump();
      expect(focus.hasFocus, isFalse);
      position.value = 1;
      await tester.pumpWidget(page(1));
      expect(find.text('draft'), findsOneWidget);
    },
  );

  testWidgets('drag position updates transforms without rebuilding pages', (
    tester,
  ) async {
    final position = ValueNotifier<double>(0);
    addTearDown(position.dispose);
    var firstPageBuilds = 0;
    var secondPageBuilds = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 400,
          height: 300,
          child: NavigationPageTrack(
            pagePosition: position,
            pageWidth: 400,
            selectedIndex: 0,
            pages: [
              _BuildProbe(() => firstPageBuilds++, key: const Key('today')),
              _BuildProbe(() => secondPageBuilds++, key: const Key('week')),
            ],
          ),
        ),
      ),
    );

    final initialFirstPageBuilds = firstPageBuilds;
    final initialSecondPageBuilds = secondPageBuilds;
    position.value = 0.25;
    await tester.pump();

    expect(firstPageBuilds, initialFirstPageBuilds);
    expect(secondPageBuilds, initialSecondPageBuilds);
    expect(
      tester
          .widget<Transform>(
            find.byKey(const Key('navigation-page-transform-1')),
          )
          .transform
          .getTranslation()
          .x,
      300,
    );
  });
}
