import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/data/csv_schedule_import.dart';
import 'package:shift_study/data/roster_grid_import.dart';
import 'package:shift_study/domain/schedule.dart';

void main() {
  const parser = CsvScheduleImportParser();

  test('CSV preview row limit includes the final unterminated line', () {
    final source = [
      'employee',
      ...List.filled(CsvScheduleImportParser.maxRows, 'Synthetic A'),
    ].join('\n');
    expect(parser.inspectHeaders(source), ['employee']);
    for (final end in ['', '\r\n']) {
      final overLimit = '$source\nSynthetic B$end';
      expect(() => parser.inspectHeaders(overLimit), throwsFormatException);
      expect(
        () => parser.inspectEmployees(overLimit, employeeColumn: 'employee'),
        throwsFormatException,
      );
    }
  });

  test('detects date-across-columns roster tables without event fields', () {
    final detection = parser.detectRosterGrid(
      'Employee,Nov 23 2026,Nov 24 2026,Nov 25 2026\n'
      'Synthetic owner,AV,OFF,VC\n'
      'Synthetic coworker,AV,A1,OFF\n',
    );

    expect(detection.candidates, hasLength(1));
    final grid = detection.candidates.single;
    expect(grid.columns.map((column) => column.dayNumber), [23, 24, 25]);
    expect(grid.columns.every((column) => column.month == 11), isTrue);
    expect(grid.columns.every((column) => column.year == 2026), isTrue);
    expect(grid.rows.map((row) => row.label), [
      'Synthetic owner',
      'Synthetic coworker',
    ]);
  });

  test('detects a structured two-date employee roster', () {
    final detection = parser.detectRosterGrid(
      'Employee,Dec 18 2026,Dec 19 2026\n'
      'Synthetic owner,Z9,OFF\n'
      'Synthetic coworker,Z9,OFF\n',
    );

    expect(detection.candidates, hasLength(1));
    expect(
      detection.candidates.single.columns.map((column) => column.dayNumber),
      [18, 19],
    );
    expect(detection.candidates.single.rows, hasLength(2));
    expect(
      detection.candidates.single.rows.map(
        (row) => row.cells.first.isAmbiguous,
      ),
      [false, false],
    );
    expect(
      const RosterGridImportParser().coworkersForCell(
        detection.candidates.single,
        selectedRow: 0,
        columnIndex: 0,
        code: 'Z9',
        date: const CivilDate(2026, 12, 18),
      ),
      ['Synthetic coworker'],
    );
  });

  test('parses clear timetable tables adjacent to a roster grid', () async {
    const source = '''Employee,Nov 23 2026,Nov 24 2026,Nov 25 2026
Synthetic owner,AA,,

date,title,category,start,end,time_zone,location
2026-11-24,Synthetic class,class,09:00,10:00,America/Barbados,Synthetic campus
''';
    final matrix = parser.detectRosterGrid(source);
    expect(
      matrix.sourceMatrix.map((row) => row.join('|')),
      contains('date|title|category|start|end|time_zone|location'),
    );
    final preview = await parser.parseSupplementalTimetableTables(
      matrix.sourceMatrix,
      sourceName: 'synthetic-mixed.csv',
    );

    expect(preview.notices.map((notice) => notice.message), isEmpty);
    expect(preview.proposals, hasLength(1));
    expect(preview.proposals.single.item.title, 'Synthetic class');
    expect(preview.proposals.single.item.kind, ScheduleKind.classSession);
  });

  test(
    'does not classify event-row CSV as a date-across-columns roster',
    () async {
      const source =
          'date,title,category,start,end,time_zone,employer,code,coworkers\n'
          '2026-11-24,Synthetic CSV shift,shift,09:00,17:00,'
          'America/Barbados,Synthetic employer,A1,Synthetic Lee\n';
      final detection = parser.detectRosterGrid(source);

      expect(detection.candidates, isEmpty);
      expect(
        (await parser.parse(
          source,
          sourceName: 'synthetic-events.csv',
        )).proposals,
        hasLength(1),
      );
    },
  );

  test('employee rows require explicit self selection and filter other staff', () async {
    const source =
        'date,title,category,start,end,time_zone,employee\n'
        '2026-11-24,Shift A,shift,09:00,17:00,America/Barbados,Synthetic Owner\n'
        '2026-11-24,Shift B,shift,10:00,18:00,America/Barbados,Synthetic Coworker\n';

    expect(
      () => parser.parse(source, sourceName: 'synthetic.csv'),
      throwsA(
        isA<FormatException>().having(
          (error) => error.message,
          'message',
          contains('Choose an employee'),
        ),
      ),
    );
    final preview = await parser.parse(
      source,
      sourceName: 'synthetic.csv',
      selectedEmployeeName: 'Synthetic Owner',
    );
    expect(preview.proposals, hasLength(1));
    expect(preview.proposals.single.item.title, 'Shift A');
  });

  test('employee ID keeps duplicate-name CSV staff rows separate', () async {
    const source =
        'date,title,category,start,end,time_zone,employee,employee_identity,code\n'
        '2026-11-24,Owner shift,shift,09:00,17:00,America/Barbados,Alex Lee,STAFF-1,A1\n'
        '2026-11-24,Same-name coworker,shift,09:00,17:00,America/Barbados,Alex Lee,STAFF-2,A1\n';
    final choices = parser.inspectEmployees(
      source,
      employeeColumn: 'employee',
      identityColumn: 'employee_identity',
    );

    expect(choices, hasLength(2));
    expect(choices.map((choice) => choice.name), ['Alex Lee', 'Alex Lee']);
    expect(choices.map((choice) => choice.identityValue), [
      'STAFF-1',
      'STAFF-2',
    ]);
    expect(choices.map((choice) => choice.sourceRows), [
      ['Row 2'],
      ['Row 3'],
    ]);

    final preview = await parser.parse(
      source,
      sourceName: 'synthetic-duplicate-names.csv',
      selectedEmployeeName: 'Alex Lee',
      selectedEmployeeIdentity: 'STAFF-1',
    );
    expect(preview.proposals.map((row) => row.item.title), ['Owner shift']);
    expect(preview.coworkerLinks, hasLength(1));
    expect(preview.coworkerLinks.single.coworkerNames, ['Alex Lee']);
  });

  test('same-name CSV rows without a unique context are refused', () async {
    const source =
        'date,title,category,start,end,time_zone,employee,employee_identity\n'
        '2026-11-24,First Alex shift,shift,09:00,17:00,America/Barbados,Alex Lee,STAFF-1\n'
        '2026-11-25,Second Alex shift,shift,09:00,17:00,America/Barbados,Alex Lee,STAFF-2\n';
    await expectLater(
      parser.parse(
        source,
        sourceName: 'synthetic-duplicate-names-no-id.csv',
        selectedEmployeeName: 'Alex Lee',
      ),
      throwsA(
        isA<FormatException>().having(
          (error) => error.message,
          'message',
          contains('unique staff ID or context'),
        ),
      ),
    );
  });

  test('one employee CSV can retain both work and study rows', () async {
    final preview = await parser.parse(
      'date,title,category,start,end,time_zone,employee\n'
      '2026-11-24,Shift A,shift,09:00,17:00,America/Barbados,Synthetic Owner\n'
      '2026-11-25,Biology exam,examination,13:00,15:00,America/Barbados,Synthetic Owner\n'
      '2026-11-25,Other staff shift,shift,12:00,20:00,America/Barbados,Synthetic Coworker\n',
      sourceName: 'synthetic-mixed.csv',
      selectedEmployeeName: 'Synthetic Owner',
    );

    expect(preview.proposals, hasLength(2));
    expect(preview.proposals.map((row) => row.item.title), [
      'Shift A',
      'Biology exam',
    ]);
  });

  test(
    'employee-row roster derives only same-date same-code coworkers',
    () async {
      final preview = await parser.parse(
        'date,title,category,start,end,time_zone,code,employee\n'
        '2026-11-24,Owner A1,shift,09:00,17:00,America/Barbados,A1,Synthetic Owner\n'
        '2026-11-24,Same-code coworker,shift,09:00,17:00,America/Barbados,A1,Synthetic Coworker\n'
        '2026-11-24,Other-code staff,shift,09:00,17:00,America/Barbados,PM,Synthetic Other Code\n'
        '2026-11-25,Other-day staff,shift,09:00,17:00,America/Barbados,A1,Synthetic Other Day\n'
        '2026-11-24,Classmate,class,09:00,10:00,America/Barbados,A1,Synthetic Classmate\n',
        sourceName: 'synthetic-staff-rows.csv',
        selectedEmployeeName: 'Synthetic Owner',
      );

      expect(preview.proposals.map((row) => row.item.title), ['Owner A1']);
      expect(preview.coworkerLinks, hasLength(1));
      expect(preview.coworkerLinks.single.date, const CivilDate(2026, 11, 24));
      expect(preview.coworkerLinks.single.rosterCode, 'A1');
      expect(preview.coworkerLinks.single.coworkerNames, [
        'Synthetic Coworker',
      ]);
    },
  );

  test(
    'employee-row coworker links retain shift times for repeated codes',
    () async {
      final preview = await parser.parse(
        'date,title,category,start,end,time_zone,code,employee\n'
        '2026-11-24,Owner morning,shift,06:00,09:00,America/Barbados,A1,Synthetic Owner\n'
        '2026-11-24,Owner afternoon,shift,12:00,16:00,America/Barbados,A1,Synthetic Owner\n'
        '2026-11-24,Coworker morning,shift,06:00,09:00,America/Barbados,A1,Synthetic Coworker\n'
        '2026-11-24,Coworker afternoon,shift,12:00,16:00,America/Barbados,A1,Synthetic Other Coworker\n',
        sourceName: 'synthetic-repeated-code.csv',
        selectedEmployeeName: 'Synthetic Owner',
      );

      expect(preview.coworkerLinks, hasLength(2));
      expect(preview.coworkerLinks.map((link) => link.interval?.startMinute), [
        6 * 60,
        12 * 60,
      ]);
      expect(preview.coworkerLinks.map((link) => link.coworkerNames), [
        ['Synthetic Coworker'],
        ['Synthetic Other Coworker'],
      ]);
    },
  );

  test(
    'employee-row links retain unknown time for review when repeated',
    () async {
      final preview = await parser.parse(
        'date,title,category,start,end,time_zone,code,employee\n'
        '2026-11-24,Owner morning,shift,06:00,09:00,America/Barbados,A1,Synthetic Owner\n'
        '2026-11-24,Owner afternoon,shift,12:00,16:00,America/Barbados,A1,Synthetic Owner\n'
        '2026-11-24,Coworker unknown,shift,,,America/Barbados,A1,Synthetic Coworker\n',
        sourceName: 'synthetic-repeated-code-unknown-time.csv',
        selectedEmployeeName: 'Synthetic Owner',
      );

      expect(preview.coworkerLinks, hasLength(1));
      expect(preview.coworkerLinks.single.interval, isNull);
    },
  );

  test('groups coworker roster rows by date and code without duplicates', () {
    final preview = parser.parseCoworkerRoster(
      'date,code,coworkers\n'
      '2026-11-24,A1,"Synthetic Sam;Synthetic Lee"\n'
      '2026-11-24,a1,Synthetic Sam\n',
    );

    expect(preview.assignments, hasLength(1));
    expect(preview.assignments.single.date, const CivilDate(2026, 11, 24));
    expect(preview.assignments.single.code, 'A1');
    expect(preview.assignments.single.coworkers, [
      'Synthetic Sam',
      'Synthetic Lee',
    ]);
    expect(preview.assignments.single.sourceRows, [2, 3]);
    expect(preview.assignments.single.sameRosterCodeVerified, isFalse);
    expect(preview.assignments.single.coworkers, [
      'Synthetic Sam',
      'Synthetic Lee',
    ]);
    expect(preview.notices, hasLength(1));
  });

  test(
    'filters a coworker list by each person’s roster code when supplied',
    () {
      final preview = parser.parseCoworkerRoster(
        'date,code,coworkers,coworker_codes\n'
        '2026-11-24,A1,"Synthetic Sam;Synthetic Lee","A1;B1"\n',
      );

      expect(preview.assignments, hasLength(1));
      expect(preview.assignments.single.coworkers, ['Synthetic Sam']);
      expect(preview.assignments.single.sameRosterCodeVerified, isTrue);
      expect(preview.notices.single, contains('1 coworker'));
    },
  );

  test('rejects an ambiguous name-to-code coworker pairing', () {
    final preview = parser.parseCoworkerRoster(
      'date,code,coworkers,coworker_codes\n'
      '2026-11-24,A1,"Synthetic Sam;Synthetic Lee",A1\n',
    );

    expect(preview.assignments, isEmpty);
    expect(preview.notices.single, contains('same number of names and codes'));
  });

  test(
    'reads quoted CSV fields and keeps overnight work on the next day',
    () async {
      final preview = await parser.parse(
        'date,title,category,start,end,time_zone,employer,department,job_role,code,code_meaning,coworkers,coworker_codes,location,notes,reporting_instruction,supervisor_name,supervisor_phone,contact_name,contact_phone\r\n'
        '2026-11-07,"Ramp, east",shift,21:00,05:00,America/Barbados,Synthetic Air,Synthetic ramp operations,Ramp agent,R1,"Synthetic ramp duty","Synthetic teammate A; Synthetic teammate B",R1;R1,Airport,"Use stand ""B""","Synthetic report at gate 2",Synthetic supervisor,+1 246 555 0100,Synthetic ops desk,+1 246 555 0101\r\n',
        sourceName: 'roster.csv',
        importedAt: DateTime.utc(2026, 11, 6),
      );

      expect(
        preview.notices,
        isEmpty,
        reason: preview.notices.map((notice) => notice.message).join('; '),
      );
      final item = preview.proposals.single.item;
      expect(item.kind, ScheduleKind.work);
      expect(item.workCategory, WorkCategory.shift);
      expect(item.title, 'Ramp, east');
      expect(item.startDate, const CivilDate(2026, 11, 7));
      expect(item.intervals.single.startMinute, 21 * 60);
      expect(item.intervals.single.endDayOffset, 1);
      expect(item.intervals.single.endMinute, 5 * 60);
      expect(item.timeZoneId, 'America/Barbados');
      expect(item.employerName, 'Synthetic Air');
      expect(item.departmentName, 'Synthetic ramp operations');
      expect(item.jobRole, 'Ramp agent');
      expect(item.location, 'Airport');
      expect(item.notes, 'Use stand "B"');
      expect(item.reportingInstruction, 'Synthetic report at gate 2');
      expect(item.codeMeaning, 'Synthetic ramp duty');
      expect(item.coworkers, ['Synthetic teammate A', 'Synthetic teammate B']);
      expect(item.supervisorName, 'Synthetic supervisor');
      expect(item.supervisorPhone, '+1 246 555 0100');
      expect(item.contactName, 'Synthetic ops desk');
      expect(item.contactPhone, '+1 246 555 0101');
      expect(item.importProvenance!.format, 'Shift & Study CSV v1');
      expect(item.importProvenance!.sourceName, 'roster.csv');
      expect(item.importProvenance!.sourceText, contains('"Ramp, east"'));
      expect(item.importProvenance!.importedAt, DateTime.utc(2026, 11, 6));
    },
  );

  test(
    'maps all-day work and school deadlines without invented times',
    () async {
      final preview = await parser.parse(
        'date,title,category\n'
        '2026-11-08,Rest day,rest_day\n'
        '2026-11-09,Essay due,assignment\n',
        sourceName: 'term.csv',
      );

      expect(
        preview.notices,
        isEmpty,
        reason: preview.notices.map((notice) => notice.message).join('; '),
      );
      expect(preview.proposals[0].item.workCategory, WorkCategory.restDay);
      expect(preview.proposals[0].item.intervals, isEmpty);
      expect(preview.proposals[1].item.kind, ScheduleKind.deadline);
      expect(preview.proposals[1].item.deadlineType, DeadlineType.assignment);
      expect(preview.proposals[1].item.hasNoTime, isTrue);
    },
  );

  test('does not import overtime as a standalone timed work duty', () async {
    final preview = await parser.parse(
      'date,title,category,start,end,time_zone,code\n'
      '2026-11-09,Overtime cover,overtime,18:00,21:30,America/Barbados,OT\n',
      sourceName: 'overtime.csv',
    );

    expect(preview.proposals, isEmpty);
    expect(preview.notices, hasLength(1));
    expect(preview.notices.single.message, contains('existing shift'));
    expect(preview.notices.single.message, contains('additional hours'));
  });

  test('event rows keep only coworkers whose paired code matches the shift', () async {
    final preview = await parser.parse(
      'date,title,category,start,end,time_zone,code,coworkers,coworker_codes\n'
      '2026-11-25,Afternoon shift,shift,12:00,20:00,America/Barbados,AV,"Synthetic Same Code;Synthetic Other Code","AV;PM"\n',
      sourceName: 'mixed-roster.csv',
    );

    expect(preview.proposals, hasLength(1));
    expect(preview.proposals.single.item.coworkers, ['Synthetic Same Code']);
    expect(preview.notices, hasLength(1));
    expect(preview.notices.single.message, contains('1 coworker'));
  });

  test(
    'event rows do not attach coworkers when their codes are unverified',
    () async {
      final preview = await parser.parse(
        'date,title,category,start,end,time_zone,code,coworkers\n'
        '2026-11-25,Afternoon shift,shift,12:00,20:00,America/Barbados,AV,Synthetic Coworker\n',
        sourceName: 'unverified-coworkers.csv',
      );

      expect(preview.proposals, hasLength(1));
      expect(preview.proposals.single.item.coworkers, isEmpty);
      expect(preview.notices, hasLength(1));
      expect(preview.notices.single.message, contains('not attached'));
    },
  );

  test('reports bad rows and clock-change ambiguity for review', () async {
    final preview = await parser.parse(
      'date,title,category,start,end,time_zone\n'
      '2026-11-01,Repeated clock,class,01:30,02:30,America/Halifax\n'
      '2026-11-02,Missing end,class,09:00,,America/Halifax\n'
      '2026-11-03,Unknown code,airport duty,09:00,17:00,America/Halifax\n',
      sourceName: 'classes.csv',
    );

    expect(preview.proposals, isEmpty);
    expect(preview.notices, hasLength(3));
    expect(preview.notices[0].message, contains('repeated clock hour'));
    expect(preview.notices[0].uid, 'Row 2');
    expect(preview.notices[1].message, contains('both start and end'));
    expect(preview.notices[2].message, contains('not supported'));
  });

  test(
    'rejects unsupported columns, malformed quoting and oversized files',
    () async {
      await expectLater(
        parser.parse('date,title,category,roster_code\n', sourceName: 'x.csv'),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('Unsupported CSV columns'),
          ),
        ),
      );
      await expectLater(
        parser.parse(
          'date,title,category\n2026-11-07,"open,shift\n',
          sourceName: 'x.csv',
        ),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('not closed'),
          ),
        ),
      );
      await expectLater(
        parser.parse(
          List.filled(CsvScheduleImportParser.maxBytes + 1, 'x').join(),
          sourceName: 'x.csv',
        ),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('too large'),
          ),
        ),
      );
    },
  );

  test('skips an exact duplicate row in the same file', () async {
    const row = '2026-11-07,Mathematics,class,09:00,10:00,America/Barbados';
    final preview = await parser.parse(
      'date,title,category,start,end,time_zone\n$row\n$row\n',
      sourceName: 'classes.csv',
    );

    expect(preview.proposals, hasLength(1));
    expect(preview.notices.single.message, contains('duplicates another row'));
  });

  test('repeated imports keep the same event identity', () async {
    const source =
        'date,title,category,start,end,time_zone\n'
        '2026-11-10,Chemistry,class,09:00,10:00,America/Barbados\n';
    final first = await parser.parse(source, sourceName: 'classes.csv');
    final repeated = await parser.parse(
      source,
      sourceName: 'classes.csv',
      importedAt: DateTime.utc(2026, 11, 7),
    );

    expect(repeated.proposals.single.item.id, first.proposals.single.item.id);
    expect(
      repeated.proposals.single.item.importProvenance!.uid,
      first.proposals.single.item.importProvenance!.uid,
    );
  });

  test('source_id keeps identity when a roster row changes', () async {
    const header = 'source_id,date,title,category,start,end,time_zone\n';
    final original = await parser.parse(
      '${header}WORK-001,2026-11-10,Sample work shift,shift,09:00,17:00,America/Barbados\n',
      sourceName: 'roster.csv',
    );
    final revised = await parser.parse(
      '${header}WORK-001,2026-11-11,Sample work shift revised,shift,10:00,18:00,America/Barbados\n',
      sourceName: 'roster.csv',
    );

    expect(revised.notices, isEmpty);
    expect(revised.proposals.single.item.id, original.proposals.single.item.id);
    expect(
      revised.proposals.single.item.importProvenance!.uid,
      original.proposals.single.item.importProvenance!.uid,
    );
    expect(revised.proposals.single.item.startDate, CivilDate(2026, 11, 11));
    expect(revised.proposals.single.item.intervals.single.startMinute, 600);
  });

  test(
    'duplicate source IDs with different contents are rejected clearly',
    () async {
      final preview = await parser.parse(
        'source_id,date,title,category,start,end,time_zone\n'
        'same-id,2026-11-10,First,shift,09:00,17:00,America/Barbados\n'
        'same-id,2026-11-11,Changed,shift,10:00,18:00,America/Barbados\n',
        sourceName: 'roster.csv',
      );

      expect(preview.proposals, isEmpty);
      expect(preview.notices, hasLength(1));
      expect(
        preview.notices.single.message,
        contains('different event details'),
      );
    },
  );

  test('combines same-source shift rows into a split event', () async {
    final preview = await parser.parse(
      'source_id,date,title,category,start,end,time_zone,location\n'
      'Example Employer-SPLIT-7,2026-11-10,Ramp shift,shift,09:00,12:00,America/Barbados,Airport\n'
      'Example Employer-SPLIT-7,2026-11-10,Ramp shift,shift,14:00,18:00,America/Barbados,Airport\n',
      sourceName: 'roster.csv',
    );

    expect(preview.notices, isEmpty);
    expect(preview.proposals, hasLength(1));
    final item = preview.proposals.single.item;
    expect(item.intervals, hasLength(2));
    expect(item.intervals[0].startMinute, 9 * 60);
    expect(item.intervals[0].endMinute, 12 * 60);
    expect(item.intervals[1].startMinute, 14 * 60);
    expect(item.intervals[1].endMinute, 18 * 60);
    expect(item.importProvenance!.sourceText, contains('09:00,12:00'));
    expect(item.importProvenance!.sourceText, contains('14:00,18:00'));
  });

  test('skips an entire split shift when its intervals overlap', () async {
    final preview = await parser.parse(
      'source_id,date,title,category,start,end,time_zone\n'
      'Example Employer-SPLIT-8,2026-11-10,Ramp shift,shift,09:00,13:00,America/Barbados\n'
      'Example Employer-SPLIT-8,2026-11-10,Ramp shift,shift,12:30,18:00,America/Barbados\n',
      sourceName: 'roster.csv',
    );

    expect(preview.proposals, isEmpty);
    expect(preview.notices, hasLength(1));
    expect(preview.notices.single.message, contains('cannot overlap'));
  });
}
