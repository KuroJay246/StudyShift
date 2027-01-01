import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/data/csv_schedule_import.dart';
import 'package:shift_study/data/roster_legend_import.dart';
import 'package:shift_study/data/xlsx_schedule_import.dart';
import 'package:shift_study/domain/supervisor_profile.dart';
import 'package:shift_study/domain/supervisor_roster_parser.dart';

void main() {
  const parser = XlsxScheduleImportParser();

  test(
    'worksheet preflight also protects all employee and header previews',
    () {
      for (final bytes in [
        Uint8List.fromList(_workbook(hiddenRow: true)),
        Uint8List.fromList(_workbook(formula: true)),
      ]) {
        expect(() => parser.inspectHeaders(bytes), throwsFormatException);
        expect(
          () => parser.inspectEmployeeNames(bytes, employeeColumn: 'title'),
          throwsFormatException,
        );
        expect(
          () => parser.inspectEmployees(bytes, employeeColumn: 'title'),
          throwsFormatException,
        );
      }
    },
  );

  test('worksheet preflight rejects ambiguous sheet names before decoding', () {
    final bytes = Uint8List.fromList(
      _workbookWithSheets({
        'Roster': [
          ['employee'],
          ['Synthetic One'],
        ],
        'ROSTER': [
          ['employee'],
          ['Synthetic Two'],
        ],
      }),
    );
    expect(() => parser.inspectHeaders(bytes), throwsFormatException);
  });

  test('worksheet preflight retains literal IDs across worksheets', () {
    final bytes = Uint8List.fromList(
      _workbookWithSheets({
        'East': [
          ['employee', 'id'],
          ['Synthetic A', '000123'],
        ],
        'West': [
          ['employee', 'id'],
          ['Synthetic A', '123'],
        ],
      }),
    );
    final choices = parser.inspectEmployees(
      bytes,
      employeeColumn: 'employee',
      identityColumn: 'id',
    );
    expect(choices.map((choice) => choice.identityValue), ['000123', '123']);
  });

  test('detects a date-across-columns roster matrix in XLSX', () {
    final detection = parser.detectRosterGrid(
      Uint8List.fromList(
        _workbook(
          matrixRows: [
            ['Employee', 'Nov 23 2026', 'Nov 24 2026', 'Nov 25 2026'],
            ['Synthetic owner', 'AV', 'OFF', 'VC'],
            ['Synthetic coworker', 'AV', 'A1', 'OFF'],
          ],
        ),
      ),
    );

    expect(detection.candidates, hasLength(1));
    expect(detection.candidates.single.rows.map((row) => row.label), [
      'Synthetic owner',
      'Synthetic coworker',
    ]);
  });

  test('finds a timetable sheet alongside a roster worksheet', () async {
    final detection = parser.detectRosterGrid(
      Uint8List.fromList(
        _workbookWithSheets({
          'Roster': [
            ['Employee', 'Nov 23 2026', 'Nov 24 2026', 'Nov 25 2026'],
            ['Synthetic owner', 'AA', '', ''],
          ],
          'Classes': [
            ['date', 'title', 'category', 'start', 'end', 'time_zone'],
            [
              '2026-11-24',
              'Synthetic class',
              'class',
              '09:00',
              '10:00',
              'America/Barbados',
            ],
          ],
        }),
      ),
    );
    final preview = await const CsvScheduleImportParser()
        .parseSupplementalTimetableTables(
          detection.sourceMatrix,
          sourceName: 'synthetic-mixed.xlsx',
        );

    expect(detection.candidates, hasLength(1));
    expect(preview.proposals, hasLength(1));
    expect(preview.proposals.single.item.title, 'Synthetic class');
  });

  test('aggregates roster metadata from other visible worksheets', () {
    final detection = parser.detectRosterGrid(
      Uint8List.fromList(
        _workbookWithSheets({
          'Roster': [
            ['Employee', 'Nov 23 2026', 'Nov 24 2026', 'Nov 25 2026'],
            ['Synthetic owner', 'A1', 'OFF', 'VC'],
            ['Synthetic coworker', 'A1', 'VC', 'A1'],
          ],
          'Roster continuation': [
            ['Employee', 'Nov 26 2026', 'Nov 27 2026', 'Nov 28 2026'],
            ['Synthetic owner', 'PM', 'OFF', 'VC'],
            ['Synthetic coworker', 'PM', 'VC', 'A1'],
          ],
          'Shift Codes': [
            ['SHIFT LEGEND'],
            [
              'A1',
              '6:00 AM-9:00 AM / 12:00 PM-4:00 PM',
              'Split shift',
              'B6361',
            ],
          ],
          'Supervisors': [
            ['Unclassified roster staff'],
            ['Permanent Supervisors'],
            ['Synthetic Permanent Supervisor'],
            ['Acting Supervisors'],
            ['Synthetic Acting Supervisor'],
          ],
        }),
      ),
    );

    expect(detection.candidates, hasLength(2));
    expect(detection.candidates.map((candidate) => candidate.page), [0, 1]);
    expect(
      detection.sourceMatrix.expand((row) => row),
      contains('SHIFT LEGEND'),
    );
    expect(detection.sourceText, contains('Synthetic Acting Supervisor'));
    expect(
      const RosterLegendImportParser()
          .detect(detection.sourceTokens)
          .definitions
          .map((definition) => definition.code),
      contains('A1'),
    );
    expect(
      const SupervisorRosterParser()
          .parse(detection.sourceText)
          .map((entry) => (entry.name, entry.type)),
      [
        ('Synthetic Permanent Supervisor', SupervisorType.permanent),
        ('Synthetic Acting Supervisor', SupervisorType.acting),
      ],
    );
  });

  test('uses labeled supervisor worksheet names as section headings', () {
    final detection = parser.detectRosterGrid(
      Uint8List.fromList(
        _workbookWithSheets({
          'Roster': [
            ['Employee', 'Nov 23 2026', 'Nov 24 2026', 'Nov 25 2026'],
            ['Synthetic owner', 'A1', 'OFF', 'VC'],
            ['Synthetic coworker', 'A1', 'VC', 'A1'],
          ],
          'Permanent Supervisors': [
            ['Synthetic Permanent Supervisor'],
          ],
          'Acting Supervisors': [
            ['Synthetic Acting Supervisor'],
          ],
        }),
      ),
    );

    expect(
      const SupervisorRosterParser()
          .parse(detection.sourceText)
          .map((entry) => (entry.name, entry.type)),
      [
        ('Synthetic Permanent Supervisor', SupervisorType.permanent),
        ('Synthetic Acting Supervisor', SupervisorType.acting),
      ],
    );
  });

  test('parses documented inline-string schedule rows for review', () async {
    final preview = await parser.parse(
      Uint8List.fromList(_workbook()),
      sourceName: 'synthetic.xlsx',
      importedAt: DateTime.utc(2026, 11, 6),
    );

    expect(preview.proposals, hasLength(1));
    final item = preview.proposals.single.item;
    expect(item.title, 'Synthetic ramp shift');
    expect(item.startDate.toString(), '2026-11-07');
    expect(item.intervals.single.startMinute, 22 * 60);
    expect(item.intervals.single.endDayOffset, 1);
    expect(item.intervals.single.endMinute, 6 * 60);
    expect(item.intervals, hasLength(1));
    expect(
      preview.proposals.single.sourceText,
      contains('Synthetic ramp shift'),
    );
  });

  test(
    'event rows keep only coworkers whose paired code matches the shift',
    () async {
      final preview = await parser.parse(
        Uint8List.fromList(
          _workbook(
            headers: [
              'date',
              'title',
              'category',
              'start',
              'end',
              'time_zone',
              'code',
              'coworkers',
              'coworker_codes',
            ],
            values: [
              '2026-11-25',
              'Afternoon shift',
              'shift',
              '12:00',
              '20:00',
              'America/Barbados',
              'AV',
              'Synthetic Same Code;Synthetic Other Code',
              'AV;PM',
            ],
          ),
        ),
        sourceName: 'mixed-roster.xlsx',
      );

      expect(preview.proposals, hasLength(1));
      expect(preview.proposals.single.item.coworkers, ['Synthetic Same Code']);
      expect(preview.notices, hasLength(1));
      expect(preview.notices.single.message, contains('1 coworker'));
    },
  );

  test('event rows do not attach unverified coworker names', () async {
    final preview = await parser.parse(
      Uint8List.fromList(
        _workbook(
          headers: [
            'date',
            'title',
            'category',
            'start',
            'end',
            'time_zone',
            'code',
            'coworkers',
          ],
          values: [
            '2026-11-25',
            'Afternoon shift',
            'shift',
            '12:00',
            '20:00',
            'America/Barbados',
            'AV',
            'Synthetic coworker',
          ],
        ),
      ),
      sourceName: 'unverified-coworkers.xlsx',
    );

    expect(preview.proposals, hasLength(1));
    expect(preview.proposals.single.item.coworkers, isEmpty);
    expect(preview.notices, hasLength(1));
    expect(preview.notices.single.message, contains('codes are missing'));
  });

  test('parses coworker-only roster columns without event fields', () async {
    final preview = parser.parseCoworkerRoster(
      Uint8List.fromList(
        _workbook(
          headers: ['date', 'roster_code', 'coworkers'],
          values: ['2026-11-24', 'A1', 'Synthetic Sam;Synthetic Lee'],
        ),
      ),
    );

    expect(preview.assignments, hasLength(1));
    expect(preview.assignments.single.date.toString(), '2026-11-24');
    expect(preview.assignments.single.code, 'A1');
    expect(preview.assignments.single.coworkers, [
      'Synthetic Sam',
      'Synthetic Lee',
    ]);
  });

  test('keeps only coworkers with the selected shift code', () async {
    final preview = parser.parseCoworkerRoster(
      Uint8List.fromList(
        _workbook(
          headers: ['date', 'roster_code', 'coworkers', 'coworker_codes'],
          values: [
            '2026-11-24',
            'A1',
            'Synthetic Same Code;Synthetic Other Code',
            'A1;VC',
          ],
        ),
      ),
    );

    expect(preview.assignments, hasLength(1));
    expect(preview.assignments.single.coworkers, ['Synthetic Same Code']);
    expect(preview.assignments.single.sameRosterCodeVerified, isTrue);
    expect(preview.notices.join(' '), contains('1 coworker'));
  });

  test('coworker roster workbook rejects formulas before parsing names', () {
    expect(
      () => parser.parseCoworkerRoster(
        Uint8List.fromList(
          _workbook(
            headers: ['date', 'code', 'coworkers'],
            values: ['2026-11-24', 'A1', 'Synthetic coworker'],
            formula: true,
          ),
        ),
      ),
      throwsA(
        isA<FormatException>().having(
          (error) => error.message,
          'message',
          contains('formulas'),
        ),
      ),
    );
  });

  test('inspects and maps alternate Excel headings locally', () async {
    final bytes = Uint8List.fromList(
      _workbook(
        headers: [
          'Work day',
          'Duty name',
          'Duty type',
          'Clock in',
          'Clock out',
          'Zone',
        ],
      ),
    );
    expect(parser.inspectHeaders(bytes), [
      'Work day',
      'Duty name',
      'Duty type',
      'Clock in',
      'Clock out',
      'Zone',
    ]);
    final preview = await parser.parse(
      bytes,
      sourceName: 'synthetic-alternate.xlsx',
      headerMapping: {
        'Work day': 'date',
        'Duty name': 'title',
        'Duty type': 'category',
        'Clock in': 'start',
        'Clock out': 'end',
        'Zone': 'time_zone',
      },
      importedAt: DateTime.utc(2026, 11, 6),
    );
    expect(preview.proposals, hasLength(1));
    expect(preview.proposals.single.item.title, 'Synthetic ramp shift');
    expect(preview.proposals.single.item.intervals.single.endDayOffset, 1);
  });

  test(
    'employee identity filters XLSX staff rows and keeps mixed study rows',
    () async {
      final bytes = Uint8List.fromList(
        _workbook(
          matrixRows: [
            [
              'date',
              'title',
              'category',
              'start',
              'end',
              'time_zone',
              'employee',
            ],
            [
              '2026-11-24',
              'Synthetic shift',
              'shift',
              '09:00',
              '17:00',
              'America/Barbados',
              'Synthetic Owner',
            ],
            [
              '2026-11-25',
              'Synthetic exam',
              'examination',
              '13:00',
              '15:00',
              'America/Barbados',
              'Synthetic Owner',
            ],
            [
              '2026-11-24',
              'Other staff shift',
              'shift',
              '10:00',
              '18:00',
              'America/Barbados',
              'Synthetic Coworker',
            ],
          ],
        ),
      );
      expect(parser.inspectEmployeeNames(bytes, employeeColumn: 'employee'), [
        'Synthetic Coworker',
        'Synthetic Owner',
      ]);
      await expectLater(
        parser.parse(bytes, sourceName: 'synthetic-mixed.xlsx'),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'message',
            contains('Choose an employee'),
          ),
        ),
      );
      final preview = await parser.parse(
        bytes,
        sourceName: 'synthetic-mixed.xlsx',
        selectedEmployeeName: 'Synthetic Owner',
      );
      expect(preview.proposals.map((row) => row.item.title), [
        'Synthetic shift',
        'Synthetic exam',
      ]);
    },
  );

  test('employee ID keeps duplicate-name XLSX staff rows separate', () async {
    final bytes = Uint8List.fromList(
      _workbook(
        matrixRows: [
          [
            'date',
            'title',
            'category',
            'start',
            'end',
            'time_zone',
            'employee',
            'employee_identity',
            'code',
          ],
          [
            '2026-11-24',
            'Owner shift',
            'shift',
            '09:00',
            '17:00',
            'America/Barbados',
            'Alex Lee',
            'STAFF-1',
            'A1',
          ],
          [
            '2026-11-24',
            'Same-name coworker',
            'shift',
            '09:00',
            '17:00',
            'America/Barbados',
            'Alex Lee',
            'STAFF-2',
            'A1',
          ],
        ],
      ),
    );
    final choices = parser.inspectEmployees(
      bytes,
      employeeColumn: 'employee',
      identityColumn: 'employee_identity',
    );

    expect(choices, hasLength(2));
    expect(choices.map((choice) => choice.identityValue), [
      'STAFF-1',
      'STAFF-2',
    ]);
    expect(choices.map((choice) => choice.sourceRows), [
      ['Roster · row 2'],
      ['Roster · row 3'],
    ]);

    final preview = await parser.parse(
      bytes,
      sourceName: 'synthetic-duplicate-names.xlsx',
      selectedEmployeeName: 'Alex Lee',
      selectedEmployeeIdentity: 'STAFF-1',
    );
    expect(preview.proposals.map((row) => row.item.title), ['Owner shift']);
    expect(preview.coworkerLinks, hasLength(1));
    expect(preview.coworkerLinks.single.coworkerNames, ['Alex Lee']);
  });

  test(
    'employee-row XLSX derives same-code coworkers without their events',
    () async {
      final bytes = Uint8List.fromList(
        _workbook(
          matrixRows: [
            [
              'date',
              'title',
              'category',
              'start',
              'end',
              'time_zone',
              'code',
              'employee',
            ],
            [
              '2026-11-24',
              'Owner A1',
              'shift',
              '09:00',
              '17:00',
              'America/Barbados',
              'A1',
              'Synthetic Owner',
            ],
            [
              '2026-11-24',
              'Coworker A1',
              'shift',
              '09:00',
              '17:00',
              'America/Barbados',
              'A1',
              'Synthetic Coworker',
            ],
            [
              '2026-11-24',
              'Other code PM',
              'shift',
              '12:00',
              '20:00',
              'America/Barbados',
              'PM',
              'Synthetic Other Code',
            ],
          ],
        ),
      );
      final preview = await parser.parse(
        bytes,
        sourceName: 'synthetic-staff-rows.xlsx',
        selectedEmployeeName: 'Synthetic Owner',
      );

      expect(preview.proposals.map((row) => row.item.title), ['Owner A1']);
      expect(preview.coworkerLinks, hasLength(1));
      expect(preview.coworkerLinks.single.coworkerNames, [
        'Synthetic Coworker',
      ]);
    },
  );

  test(
    'rejects formulas instead of accepting cached spreadsheet values',
    () async {
      await expectLater(
        parser.parse(
          Uint8List.fromList(_workbook(formula: true)),
          sourceName: 'formula.xlsx',
        ),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'message',
            contains('formulas'),
          ),
        ),
      );
    },
  );

  test('rejects hidden worksheet rows before decoding', () async {
    await expectLater(
      parser.parse(
        Uint8List.fromList(_workbook(hiddenRow: true)),
        sourceName: 'hidden.xlsx',
      ),
      throwsA(
        isA<FormatException>().having(
          (error) => error.message,
          'message',
          contains('Unhide'),
        ),
      ),
    );
  });

  test('rejects a non-XLSX ZIP without expanding arbitrary entries', () async {
    final archive = Archive()
      ..addFile(ArchiveFile('payload.txt', 4, utf8.encode('test')));
    final bytes = Uint8List.fromList(ZipEncoder().encode(archive)!);
    await expectLater(
      parser.parse(bytes, sourceName: 'not-a-workbook.xlsx'),
      throwsA(isA<FormatException>()),
    );
  });

  test(
    'rejects a deflate stream that exceeds its declared output size',
    () async {
      final archive = Archive()
        ..addFile(ArchiveFile('payload.txt', 10000, utf8.encode('A' * 10000)));
      final bytes = Uint8List.fromList(ZipEncoder().encode(archive)!);
      final data = ByteData.sublistView(bytes);
      var eocd = -1;
      for (var offset = bytes.length - 22; offset >= 0; offset--) {
        if (data.getUint32(offset, Endian.little) == 0x06054b50) {
          eocd = offset;
          break;
        }
      }
      final central = data.getUint32(eocd + 16, Endian.little);
      final local = data.getUint32(central + 42, Endian.little);
      data.setUint32(central + 24, 1, Endian.little);
      data.setUint32(local + 22, 1, Endian.little);

      await expectLater(
        parser.parse(bytes, sourceName: 'oversized-entry.xlsx'),
        throwsA(isA<FormatException>()),
      );
    },
  );
}

List<int> _workbook({
  bool formula = false,
  bool hiddenRow = false,
  List<String>? headers,
  List<String>? values,
  List<List<String>>? matrixRows,
}) {
  final archive = Archive();
  void add(String name, String contents) {
    final bytes = utf8.encode(contents);
    archive.addFile(ArchiveFile(name, bytes.length, bytes));
  }

  add(
    'xl/workbook.xml',
    '''<?xml version="1.0" encoding="UTF-8"?>
<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="Roster" sheetId="1" r:id="rId1"/></sheets></workbook>''',
  );
  add(
    'xl/_rels/workbook.xml.rels',
    '''<?xml version="1.0" encoding="UTF-8"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/></Relationships>''',
  );
  final rowsToEncode =
      matrixRows ??
      [
        headers ?? ['date', 'title', 'category', 'start', 'end', 'time_zone'],
        values ??
            [
              '2026-11-07',
              'Synthetic ramp shift',
              'shift',
              '22:00',
              '06:00',
              'America/Barbados',
            ],
      ];
  final rows = <String>[];
  for (var rowIndex = 0; rowIndex < rowsToEncode.length; rowIndex++) {
    final cells = <String>[];
    for (
      var columnIndex = 0;
      columnIndex < rowsToEncode[rowIndex].length;
      columnIndex++
    ) {
      final reference =
          '${String.fromCharCode(65 + columnIndex)}${rowIndex + 1}';
      final value = rowsToEncode[rowIndex][columnIndex];
      final formulaNode = formula && rowIndex == 1 && columnIndex == 1
          ? '<f>"Synthetic ramp shift"</f><v>Synthetic ramp shift</v>'
          : '<is><t>$value</t></is>';
      cells.add('<c r="$reference" t="inlineStr">$formulaNode</c>');
    }
    final hidden = rowIndex == 1 && hiddenRow ? ' hidden="1"' : '';
    rows.add('<row r="${rowIndex + 1}"$hidden>${cells.join()}</row>');
  }
  add(
    'xl/worksheets/sheet1.xml',
    '''<?xml version="1.0" encoding="UTF-8"?>
<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>${rows.join()}</sheetData></worksheet>''',
  );
  return ZipEncoder().encode(archive)!;
}

List<int> _workbookWithSheets(Map<String, List<List<String>>> worksheets) {
  final archive = Archive();
  void add(String name, String contents) {
    final bytes = utf8.encode(contents);
    archive.addFile(ArchiveFile(name, bytes.length, bytes));
  }

  final sheetEntries = worksheets.entries.toList(growable: false);
  final sheetNodes = <String>[];
  final relationshipNodes = <String>[];
  for (var index = 0; index < sheetEntries.length; index++) {
    final name = sheetEntries[index].key;
    final id = index + 1;
    sheetNodes.add('<sheet name="$name" sheetId="$id" r:id="rId$id"/>');
    relationshipNodes.add(
      '<Relationship Id="rId$id" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet$id.xml"/>',
    );
  }
  add(
    'xl/workbook.xml',
    '''<?xml version="1.0" encoding="UTF-8"?>
<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets>${sheetNodes.join()}</sheets></workbook>''',
  );
  add(
    'xl/_rels/workbook.xml.rels',
    '''<?xml version="1.0" encoding="UTF-8"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">${relationshipNodes.join()}</Relationships>''',
  );
  for (var sheetIndex = 0; sheetIndex < sheetEntries.length; sheetIndex++) {
    final rows = <String>[];
    final matrix = sheetEntries[sheetIndex].value;
    for (var rowIndex = 0; rowIndex < matrix.length; rowIndex++) {
      final cells = <String>[];
      for (
        var columnIndex = 0;
        columnIndex < matrix[rowIndex].length;
        columnIndex++
      ) {
        final reference =
            '${String.fromCharCode(65 + columnIndex)}${rowIndex + 1}';
        final value = matrix[rowIndex][columnIndex];
        cells.add('<c r="$reference" t="inlineStr"><is><t>$value</t></is></c>');
      }
      rows.add('<row r="${rowIndex + 1}">${cells.join()}</row>');
    }
    final id = sheetIndex + 1;
    add(
      'xl/worksheets/sheet$id.xml',
      '''<?xml version="1.0" encoding="UTF-8"?>
<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>${rows.join()}</sheetData></worksheet>''',
    );
  }
  return ZipEncoder().encode(archive)!;
}
