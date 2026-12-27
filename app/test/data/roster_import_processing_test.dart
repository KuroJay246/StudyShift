import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/data/roster_grid_import.dart';
import 'package:shift_study/data/roster_import_processing.dart';

void main() {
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
