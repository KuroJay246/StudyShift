import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/data/roster_grid_import.dart';
import 'package:shift_study/data/roster_import_processing.dart';

void main() {
  test('PDF roster keeps weekday dates and conflicting definitions across pages', () async {
    List<OcrTextToken> page(int index, List<String> headings, String times) {
      OcrTextToken token(String text, double x, double y) => OcrTextToken(
        text: text,
        left: x,
        right: x + .12,
        top: y,
        bottom: y + .01,
        page: index,
        source: RecognitionSource.pdfText,
      );
      return [
        for (final (i, heading) in headings.indexed) ...[
          token(heading, .20 + .22 * i, .1),
          token('Q7', .20 + .22 * i, .2),
        ],
        token('Sample Worker', .01, .2),
        token('SHIFT LEGEND', .01, .3),
        token('Q7', .01, .4),
        token(times, .20, .4),
      ];
    }

    final result = await inspectPositionedRoster([
      ...page(0, ['2032-11-08', '2032-11-09', '2032-11-10'], '0800-1100'),
      ...page(1, [
        'Thu, Nov 11 2032',
        'Fri 12 Nov 2032',
        'Sun 2032-11-13',
      ], '1200-1600'),
    ]);
    final definitions = result!.legend.definitions;
    expect(definitions.map((d) => d.code), ['Q7', 'Q7']);
    expect(definitions.map((d) => d.id).toSet(), hasLength(2));
    expect(definitions.map((d) => d.timeWindows.single.startMinute), [
      480,
      720,
    ]);
    expect(result.matrix.candidates.map((table) => table.page), [0, 1]);
    final second = result.matrix.candidates.last;
    expect(
      second.columns.map((c) => (c.year, c.month, c.dayNumber, c.weekday)),
      [(2032, 11, 11, 4), (2032, 11, 12, 5), (2032, 11, 13, 7)],
    );
    // The final printed weekday disagrees with the date. Retain it for review.
    const parser = RosterGridImportParser();
    expect(
      () => parser.mapDates(second, DateTime(2032, 11, 11)),
      throwsFormatException,
    );
  });

  test(
    'dense document inspection keeps printed rows and conflicting cells',
    () async {
      OcrTextToken token(
        String text,
        double x,
        double y, {
        bool scan = false,
      }) => OcrTextToken(
        text: text,
        left: x,
        right: x + .03,
        top: y,
        bottom: y + .006,
        source: scan
            ? RecognitionSource.fullPageOcr
            : RecognitionSource.pdfText,
        geometryOrigin: scan
            ? RecognitionGeometryOrigin.ocrElementBounds
            : RecognitionGeometryOrigin.pdfCharacterBounds,
      );
      final printed = [
        for (var i = 0; i < 8; i++) token('${i + 1}', .28 + i * .08, .09),
        for (var j = 0; j < 60; j++) ...[
          token('Example', .02, .14 + .012 * j),
          token('Worker$j', .09, .14 + .012 * j),
          for (var i = 0; i < 8; i++)
            token('R$i', .28 + i * .08, .14 + .012 * j),
        ],
      ];
      expect(
        await inspectPositionedRoster(printed, textOnlyPageCount: 2),
        isNull,
      );
      final mixed = [...printed, token('Z9', .28, .14, scan: true)];
      final inspection = await inspectPositionedRoster(
        mixed,
        selectable: printed,
      );
      final table = inspection!.matrix.candidates.single;
      expect(table.rows.map((row) => row.label), [
        for (var i = 0; i < 60; i++) 'Example Worker$i',
      ]);
      expect(
        table.rows.first.cells.first.observations.map((t) => t.text),
        unorderedEquals(['R0', 'Z9']),
      );
      expect(table.rows.first.cells.first.resolvedReading, isNull);
      expect(inspection.legend.definitions, isEmpty);
    },
  );

  test('multiple dates in event and coworker files do not create staff rows', () async {
    for (final pad in ['', ' ' * 17000]) {
      final events = await inspectCsvRoster(
        'date,title,category,start,end,time_zone,employer,code\n'
        '2026-12-30,Sample work shift,shift,21:00,05:00,America/Barbados,Demo,S1\n'
        '2026-12-31,Sample morning shift,shift,08:00,12:00,America/Barbados,Demo,S2$pad',
      );
      expect(events.matrix.candidates, isEmpty);
      expect(events.headers, contains('title'));
      expect(events.coworkers, isNull);
    }
    final links = await inspectCsvRoster(
      'date,roster_code,coworkers\n2026-12-30,A1,Alex\n2026-12-31,B2,Taylor',
    );
    expect(links.matrix.candidates, isEmpty);
    expect(links.coworkers!.assignments, hasLength(2));
  });

  test('inline and background CSV preserve coworker routing', () async {
    for (final pad in ['', ' ' * 17000]) {
      final result = await inspectCsvRoster(
        'date,roster_code,coworkers\n2026-11-24,A1,Synthetic Sam$pad',
      );
      expect(result.coworkers!.assignments.single.coworkers, ['Synthetic Sam']);
    }
    final event = await inspectCsvRoster(
      'date,code,coworkers,title\n2026-11-24,A1,Synthetic Sam,Work',
    );
    expect(event.coworkers, isNull);
    expect(event.headers, contains('title'));
  });

  test('background workbook inspection retains format errors', () async {
    await expectLater(inspectXlsxRoster(Uint8List(9000)), throwsFormatException);
  });

  test('large supervisor input respects explicit section boundaries', () async {
    final entries = await parseRosterSupervisors(
      '${'Roster notes\n' * 1400}Permanent Supervisors:\n'
      'Synthetic Permanent One\nOther Employees:\nSynthetic Other',
    );
    expect(entries.single.name, 'Synthetic Permanent One');
    final tokens = List.generate(
      520,
      (index) => OcrTextToken(
        text: 'A1',
        left: .1,
        top: index / 600,
        right: .2,
        bottom: (index + 1) / 600,
      ),
    );
    expect(await parsePositionedSupervisors(tokens), isEmpty);
  });
}
