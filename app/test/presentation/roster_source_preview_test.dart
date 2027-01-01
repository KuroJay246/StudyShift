import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/data/roster_grid_import.dart';
import 'package:shift_study/presentation/widgets/roster_source_preview.dart';

void main() {
  testWidgets('review separates the printed date cell from scan evidence', (
    tester,
  ) async {
    const row = RosterGridRow(
      label: 'Synthetic student',
      cells: [
        RosterGridCell(text: '', isAmbiguous: false),
        RosterGridCell(
          text: 'D3 / O3',
          isAmbiguous: true,
          observations: [
            OcrTextToken(
              text: 'D3',
              left: .3,
              right: .36,
              top: .2,
              bottom: .22,
              source: RecognitionSource.pdfText,
            ),
            OcrTextToken(
              text: 'O3',
              left: .3,
              right: .36,
              top: .2,
              bottom: .22,
              source: RecognitionSource.regionOcr,
            ),
          ],
        ),
      ],
    );
    const table = RosterGridCandidate(
      page: 0,
      headerTop: .1,
      columns: [RosterGridColumn(dayNumber: 1), RosterGridColumn(dayNumber: 2)],
      rows: [row],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            children: [
              RosterSourcePreview(
                table: table,
                row: row,
                firstDate: DateTime(2035, 5),
                overrides: const {},
                pdf: null,
                definitions: const [],
              ),
            ],
          ),
        ),
      ),
    );
    await tester.tap(find.text('Preview your row'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Blank'), findsOneWidget);
    expect(find.textContaining('D3 / O3'), findsNothing);
    await tester.tap(find.textContaining('D3'));
    await tester.pumpAndSettle();
    expect(find.text('PDF text'), findsOneWidget);
    expect(find.text('Region scan'), findsOneWidget);
    expect(find.text('O3'), findsOneWidget);
    expect(row.cells.last.resolvedReading, isNull);
  });
}
