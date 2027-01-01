import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/presentation/widgets/import_code_row.dart';

void main() {
  testWidgets('checking alternate scan text leaves the printed choice alone',
      (tester) async {
    var actions = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2)),
          child: SizedBox(
            width: 320,
            child: ListView(children: [
              ImportCodeRow(
                code: 'Q7',
                value: false,
                windows: const ['09:00-13:00'],
                details: const ['Dispatch'],
                scanDescriptions: const ['Dispatch alternate'],
                onChanged: (_) => actions++,
                onEdit: () => actions++,
              ),
            ]),
          ),
        ),
      ),
    ));
    expect(find.text('Dispatch alternate'), findsNothing);
    await tester.tap(find.text('Compare with scan'));
    await tester.pumpAndSettle();
    expect(find.text('Dispatch alternate'), findsOneWidget);
    expect(find.text('Dispatch'), findsOneWidget);
    expect(actions, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('compact roster codes separate selection, editing and times', (
    tester,
  ) async {
    var edits = 0;
    bool? selection;
    const start = '06:00-09:00';
    const end = '17:00-21:00';
    for (final brightness in Brightness.values) {
      selection = null;
      edits = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: brightness),
          home: Scaffold(
            body: MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(1.8)),
              child: SizedBox(
                width: 248,
                child: ImportCodeRow(
                  code: 'Q7',
                  value: false,
                  windows: const [start, end],
                  details: const ['Work references: ZX1020, YK204, QW3601'],
                  onChanged: (value) => selection = value,
                  onEdit: () => edits++,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final edit = find.byTooltip('Review or correct Q7');
      final tile = find.byType(CheckboxListTile);
      expect(tester.getRect(edit).overlaps(tester.getRect(tile)), isFalse);
      expect(tester.getSize(find.text(start)).width, 248);
      expect(
        tester.getBottomLeft(find.text(start)).dy,
        lessThanOrEqualTo(tester.getTopLeft(find.text(end)).dy),
      );
      await tester.tap(edit);
      expect(edits, 1);
      expect(selection, isNull);
      await tester.tap(find.text('Q7'));
      expect(selection, isTrue);
      expect(edits, 1);
      expect(tester.takeException(), isNull);
    }
  });
}
