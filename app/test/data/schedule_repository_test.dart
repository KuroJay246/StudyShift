import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/data/roster_review_snapshot.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/data/schedule_repository.dart';
import 'package:shift_study/data/work_session_repository.dart';
import 'package:shift_study/data/schedule_import_history_repository.dart';
import 'package:shift_study/data/supervisor_repository.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/domain/supervisor_profile.dart';
import 'package:shift_study/domain/work_occurrence_coworkers.dart';

void main() {
  test('roster replacement cannot erase completed actual work', () async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final repository = ScheduleRepository(database);
    final date = CivilDate(2026, 12, 16);
    await repository.save(
      ScheduleItem(
        id: 'worked-shift',
        kind: ScheduleKind.work,
        title: 'Saved work',
        startDate: date,
        code: 'DA',
        intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 600)],
        isCompleted: true,
        actualIntervals: [
          EventInterval.sameDay(startMinute: 540, endMinute: 660),
        ],
      ),
    );
    final incoming = ScheduleItem(
      id: 'worked-shift',
      kind: ScheduleKind.work,
      title: 'New roster work',
      startDate: date,
      code: 'DA',
      intervals: [EventInterval.sameDay(startMinute: 600, endMinute: 660)],
      importProvenance: ScheduleImportProvenance(
        format: 'csv-roster-table',
        uid: 'roster-cell-worked-shift',
        sourceName: 'synthetic.csv',
        sourceText: 'Roster cell DA',
        importedAt: DateTime.utc(2026, 12, 16),
      ),
    );
    final newShift = ScheduleItem(
      id: 'new-shift-before-conflict',
      kind: ScheduleKind.work,
      title: 'New roster shift',
      startDate: CivilDate(2026, 12, 17),
      code: 'DA',
      intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 600)],
      importProvenance: ScheduleImportProvenance(
        format: 'csv-roster-table',
        uid: 'roster-cell-new-shift',
        sourceName: 'synthetic.csv',
        sourceText: 'Roster cell DA',
        importedAt: DateTime.utc(2026, 12, 16),
      ),
    );
    await expectLater(
      repository.applyRosterImport(
        eventItems: [newShift, incoming],
        coworkerUpdates: const [],
        replaceExisting: true,
      ),
      throwsA(isA<FormatException>()),
    );
    final saved = (await repository.getItems()).single;
    expect(saved.isCompleted, isTrue);
    expect(
      saved.intervals.single,
      EventInterval.sameDay(startMinute: 540, endMinute: 600),
    );
    expect(
      saved.actualIntervals?.single,
      EventInterval.sameDay(startMinute: 540, endMinute: 660),
    );
  });

  test('identical roster reimport retains completed work', () async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final repository = ScheduleRepository(database);
    final date = CivilDate(2026, 12, 16);
    await repository.save(
      ScheduleItem(
        id: 'completed-shift',
        kind: ScheduleKind.work,
        title: 'Completed saved shift',
        startDate: date,
        code: 'DA',
        intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 600)],
        isCompleted: true,
        actualIntervals: [
          EventInterval.sameDay(startMinute: 540, endMinute: 660),
        ],
      ),
    );
    final incoming = ScheduleItem(
      id: 'completed-shift',
      kind: ScheduleKind.work,
      title: 'Roster title',
      startDate: date,
      code: 'DA',
      intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 600)],
      importProvenance: ScheduleImportProvenance(
        format: 'csv-roster-table',
        uid: 'roster-cell-completed-shift',
        sourceName: 'synthetic.csv',
        sourceText: 'Roster cell DA',
        importedAt: DateTime.utc(2026, 12, 16),
      ),
    );
    final result = await repository.applyRosterImport(
      eventItems: [incoming],
      coworkerUpdates: const [],
      replaceExisting: true,
    );
    expect(result.skipped, 1);
    expect(result.replaced, 0);
    final retained = (await repository.getItems()).single;
    expect(retained.title, 'Completed saved shift');
    expect(retained.isCompleted, isTrue);
    expect(
      retained.actualIntervals?.single,
      EventInterval.sameDay(startMinute: 540, endMinute: 660),
    );
  });

  test('roster replacement cannot move a running shift', () async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final repository = ScheduleRepository(database);
    final sessions = WorkSessionRepository(database);
    final date = CivilDate(2026, 12, 16);
    final saved = ScheduleItem(
      id: 'running-shift',
      kind: ScheduleKind.work,
      title: 'Running shift',
      startDate: date,
      code: 'DA',
      timeZoneId: 'America/Barbados',
      intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 600)],
    );
    await repository.save(saved);
    final active = await sessions.startScheduled(
      saved,
      date,
      startedAt: DateTime.utc(2026, 12, 16, 13),
    );
    final incoming = ScheduleItem(
      id: saved.id,
      kind: ScheduleKind.work,
      title: 'Moved roster shift',
      startDate: date,
      code: 'DA',
      timeZoneId: 'America/Barbados',
      intervals: [EventInterval.sameDay(startMinute: 600, endMinute: 660)],
      importProvenance: ScheduleImportProvenance(
        format: 'csv-roster-table',
        uid: 'roster-cell-running-shift',
        sourceName: 'synthetic.csv',
        sourceText: 'Roster cell DA',
        importedAt: DateTime.utc(2026, 12, 16),
      ),
    );
    await expectLater(
      repository.applyRosterImport(
        eventItems: [incoming],
        coworkerUpdates: const [],
        replaceExisting: true,
      ),
      throwsA(isA<FormatException>()),
    );
    expect((await sessions.getForOccurrence(saved.id, date))?.id, active.id);
    expect(
      (await repository.getItems()).single.intervals.single,
      EventInterval.sameDay(startMinute: 540, endMinute: 600),
    );
  });

  test(
    'accepted sourced CSV shift materializes one dated coworker link',
    () async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      final repository = ScheduleRepository(database);
      final shift = ScheduleItem(
        id: 'synthetic-csv-owner',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.shift,
        title: 'Synthetic shift',
        startDate: CivilDate(2026, 12, 16),
        intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 1020)],
        timeZoneId: 'America/Barbados',
        code: 'A1',
        coworkers: const ['Synthetic Coworker'],
        importProvenance: ScheduleImportProvenance(
          format: 'Shift & Study CSV v1',
          uid: 'synthetic-owner-row',
          sourceName: 'synthetic.csv',
          sourceText: 'synthetic source row',
          importedAt: DateTime.utc(2026, 12, 15),
        ),
      );
      for (var pass = 0; pass < 2; pass++) {
        await repository.applyRosterImport(
          eventItems: [shift],
          coworkerUpdates: const [],
          replaceExisting: false,
        );
      }
      expect((await repository.getItems()).single.coworkers, [
        'Synthetic Coworker',
      ]);
      final links = await database
          .select(database.workOccurrenceCoworkerRows)
          .get();
      expect(links, hasLength(1));
      expect(links.single.shiftItemId, shift.id);
      expect(links.single.occurrenceDate, '2026-12-16');
      expect(links.single.rosterCode, 'A1');
      expect(links.single.coworkersJson, '["Synthetic Coworker"]');
      final gridShift = ScheduleItem(
        id: 'roster-ocr-synthetic-cell',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.shift,
        title: 'Synthetic grid shift',
        startDate: CivilDate(2026, 12, 17),
        intervals: [EventInterval.sameDay(startMinute: 600, endMinute: 1080)],
        timeZoneId: 'America/Barbados',
        code: 'PM',
        coworkers: const ['Synthetic Grid Coworker'],
        importProvenance: ScheduleImportProvenance(
          format: 'pdf-ocr',
          uid: 'roster-cell-synthetic-cell',
          sourceName: 'synthetic-grid.pdf',
          sourceText: 'Roster cell PM',
          importedAt: DateTime.utc(2026, 12, 15),
        ),
      );
      final genericOcr = ScheduleItem(
        id: 'synthetic-free-text',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.shift,
        title: 'Synthetic free text',
        startDate: CivilDate(2026, 12, 18),
        intervals: [EventInterval.sameDay(startMinute: 600, endMinute: 1080)],
        timeZoneId: 'America/Barbados',
        code: 'PM',
        coworkers: const ['Unverified Name'],
        importProvenance: ScheduleImportProvenance(
          format: 'pdf-ocr',
          uid: 'free-text',
          sourceName: 'synthetic.pdf',
          sourceText: 'Unstructured text',
          importedAt: DateTime.utc(2026, 12, 15),
        ),
      );
      final correctedCell = ScheduleItem(
        id: 'roster-correction-synthetic-cell',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.shift,
        title: 'Corrected roster shift',
        startDate: CivilDate(2026, 12, 19),
        intervals: [EventInterval.sameDay(startMinute: 360, endMinute: 840)],
        timeZoneId: 'America/Barbados',
        code: 'Z9',
        coworkers: const ['Confirmed Cell Coworker'],
        importProvenance: ScheduleImportProvenance(
          format: 'csv-roster-table',
          uid: 'roster-correction-synthetic-cell',
          sourceName: 'synthetic-correction.csv',
          sourceText: 'Roster cell Z9 corrected to Z9',
          importedAt: DateTime.utc(2026, 12, 15),
        ),
      );
      await repository.applyRosterImport(
        eventItems: [gridShift, genericOcr, correctedCell],
        coworkerUpdates: const [],
        replaceExisting: false,
      );
      final afterGrid = await database
          .select(database.workOccurrenceCoworkerRows)
          .get();
      expect(afterGrid, hasLength(3));
      expect(
        afterGrid
            .singleWhere((row) => row.shiftItemId == gridShift.id)
            .coworkersJson,
        '["Synthetic Grid Coworker"]',
      );
      expect(
        afterGrid
            .singleWhere((row) => row.shiftItemId == correctedCell.id)
            .coworkersJson,
        '["Confirmed Cell Coworker"]',
      );
      expect(afterGrid.any((row) => row.shiftItemId == genericOcr.id), isFalse);
    },
  );
  test(
    'roster import preserves distinct supervisors with the same name',
    () async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      final repository = ScheduleRepository(database);
      final supervisors = [
        const SupervisorProfile(
          id: 'synthetic-roster-supervisor-row-1',
          name: 'Alex Lee',
          type: SupervisorType.permanent,
        ),
        const SupervisorProfile(
          id: 'synthetic-roster-supervisor-row-2',
          name: 'Alex Lee',
          type: SupervisorType.acting,
        ),
      ];

      await repository.applyRosterImport(
        eventItems: const [],
        coworkerUpdates: const [],
        supervisorProfiles: supervisors,
        replaceExisting: false,
      );
      await repository.applyRosterImport(
        eventItems: const [],
        coworkerUpdates: const [],
        supervisorProfiles: supervisors,
        replaceExisting: false,
      );

      final saved = await SupervisorRepository(database).getItems();
      expect(saved, hasLength(2));
      expect(saved.map((profile) => profile.name), everyElement('Alex Lee'));
      expect(
        saved.map((profile) => profile.type),
        containsAll([SupervisorType.permanent, SupervisorType.acting]),
      );
      expect(saved.map((profile) => profile.id).toSet(), {
        'synthetic-roster-supervisor-row-1',
        'synthetic-roster-supervisor-row-2',
      });
    },
  );

  test(
    'roster import saves coworkers to one recurring occurrence only',
    () async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      final repository = ScheduleRepository(database);
      final recurring = ScheduleItem(
        id: 'synthetic-recurring-roster-shift',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.shift,
        title: 'Synthetic recurring shift',
        startDate: CivilDate(2026, 11, 23),
        intervals: [EventInterval.sameDay(startMinute: 600, endMinute: 1020)],
        timeZoneId: 'America/Barbados',
        code: 'A1',
        employerName: 'Synthetic employer',
        recurrence: WeeklyRecurrence(
          weekdays: {DateTime.monday},
          until: CivilDate(2026, 12, 31),
        ),
      );
      await repository.save(recurring);

      await repository.applyRosterImport(
        eventItems: const [],
        coworkerUpdates: const [],
        occurrenceCoworkerUpdates: [
          WorkOccurrenceCoworkers(
            shiftItemId: recurring.id,
            occurrenceDate: CivilDate(2026, 11, 30),
            rosterCode: 'A1',
            employerName: 'Synthetic employer',
            coworkers: const ['Synthetic Coworker'],
          ),
        ],
        replaceExisting: false,
      );

      final saved = await repository.getItems();
      expect(saved, hasLength(1));
      expect(saved.single.coworkers, isEmpty);
      final rows = await database
          .select(database.workOccurrenceCoworkerRows)
          .get();
      expect(rows, hasLength(1));
      expect(rows.single.occurrenceDate, '2026-11-30');
      expect(rows.single.coworkersJson, '["Synthetic Coworker"]');
    },
  );

  test('roster reimport backfills a legacy shift coworker link without duplicating it', () async {
    final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final repository = ScheduleRepository(database);
    final legacyShift = ScheduleItem(
      id: 'synthetic-legacy-roster-shift',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.shift,
      title: 'Synthetic saved PM shift',
      startDate: CivilDate(2026, 12, 2),
      intervals: [EventInterval.overnight(startMinute: 960, endMinute: 60)],
      timeZoneId: 'America/Barbados',
      code: 'PM',
      employerName: 'Synthetic employer',
    );
    await repository.save(legacyShift);

    final rosterCell = WorkOccurrenceCoworkers(
      shiftItemId: legacyShift.id,
      occurrenceDate: legacyShift.startDate,
      rosterCode: 'PM',
      employerName: 'Synthetic employer',
      coworkers: const ['Jordan Sample', 'Riley Taylor', 'jordan sample'],
    );

    for (var import = 0; import < 2; import++) {
      await repository.applyRosterImport(
        eventItems: const [],
        coworkerUpdates: const [],
        occurrenceCoworkerUpdates: [rosterCell],
        replaceExisting: false,
      );
    }

    final savedItems = await repository.getItems();
    expect(savedItems, hasLength(1));
    expect(savedItems.single.id, legacyShift.id);
    expect(savedItems.single.title, legacyShift.title);
    expect(savedItems.single.intervals, legacyShift.intervals);
    expect(savedItems.single.coworkers, isEmpty);

    final savedLinks = await database
        .select(database.workOccurrenceCoworkerRows)
        .get();
    expect(savedLinks, hasLength(1));
    expect(savedLinks.single.shiftItemId, legacyShift.id);
    expect(savedLinks.single.occurrenceDate, '2026-12-02');
    expect(savedLinks.single.rosterCode, 'PM');
    expect(savedLinks.single.coworkersJson, '["Jordan Sample","Riley Taylor"]');
  });

  test(
    'import provenance persists and matching event replacement is explicit',
    () async {
      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      final repository = ScheduleRepository(database);
      final existing = ScheduleItem(
        id: 'ics-stable-event',
        kind: ScheduleKind.personal,
        title: 'Existing calendar entry',
        startDate: CivilDate(2026, 11, 6),
        intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 600)],
      );
      await repository.save(existing);

      final imported = ScheduleItem(
        id: existing.id,
        kind: ScheduleKind.personal,
        title: 'Reviewed calendar entry',
        startDate: CivilDate(2026, 11, 7),
        intervals: const [],
        allDay: true,
        importProvenance: ScheduleImportProvenance(
          format: 'iCalendar 2.0',
          uid: 'event@example.test',
          sourceName: 'reviewed.ics',
          sourceText:
              'BEGIN:VEVENT\\r\\nUID:event@example.test\\r\\nEND:VEVENT',
          importedAt: DateTime.utc(2026, 11, 6),
        ),
      );

      final skipped = await repository.importItems([
        imported,
      ], replaceExisting: false);
      expect(skipped.skipped, 1);
      expect(
        (await repository.getItems()).single.title,
        'Existing calendar entry',
      );

      final replaced = await repository.importItems([
        imported,
      ], replaceExisting: true);
      expect(replaced.replaced, 1);
      final saved = (await repository.getItems()).single;
      expect(saved.title, 'Reviewed calendar entry');
      expect(saved.allDay, isTrue);
      expect(saved.importProvenance!.uid, 'event@example.test');
      expect(saved.importProvenance!.sourceName, 'reviewed.ics');
      expect(
        saved.importProvenance!.sourceText,
        imported.importProvenance!.sourceText,
      );

      await expectLater(
        repository.importItems([existing], replaceExisting: true),
        throwsA(isA<FormatException>()),
      );
    },
  );

  late ScheduleDatabase db;
  late ScheduleRepository repository;

  setUp(() {
    db = ScheduleDatabase.forTesting(NativeDatabase.memory());
    repository = ScheduleRepository(db);
  });

  tearDown(() async => db.close());

  group('roster plan revision', () {
    const date = CivilDate(2032, 2, 24);
    const receipt = 'abababababababababababababababab';
    ScheduleItem planned({
      String? employer = 'Workshop',
      int start = 480,
      String code = 'SD',
      String staff = 'staff01',
      String id = 'roster-ocr-plan',
    }) {
      final plan = ScheduleItem(
        id: id,
        kind: ScheduleKind.work,
        title: 'Service desk',
        startDate: date,
        code: code,
        codeMeaning: code == 'SD' ? 'Reception' : 'Dispatch',
        timeZoneId: 'UTC',
        intervals: [
          EventInterval.sameDay(startMinute: start, endMinute: start + 240),
        ],
        employerName: employer,
      );
      return plan.copyWith(
        importProvenance: ScheduleImportProvenance(
          format: 'csv-roster-table',
          uid: employer == null
              ? 'roster-cell-legacy'
              : rosterPlanUid(plan, staff),
          sourceName: 'schedule.csv',
          sourceText: 'Roster cell $code',
          importedAt: DateTime.utc(2032, 2, 1),
        ),
      );
    }

    test('changed code cannot bypass review by replacement or insertion', () async {
      final saved = planned();
      await repository.save(saved);
      for (final id in [saved.id, 'roster-ocr-other']) {
        await expectLater(
          repository.applyRosterImport(
            draftId: receipt,
            reviewedItems: {id: id == saved.id ? saved : null},
            eventItems: [planned(code: 'ZZ', id: id, start: 600)],
            coworkerUpdates: const [],
            replaceExisting: true,
          ),
          throwsFormatException,
        );
        expect((await repository.getItems()).single.code, 'SD');
        expect(await repository.wasImportDraftCommitted(receipt), isFalse);
      }
    });

    Future<ScheduleImportResult> recode(
      ScheduleItem saved, {
      List<ScheduleItem> extra = const [],
    }) => repository.applyRosterImport(
      draftId: receipt,
      reviewedItems: {saved.id: saved, for (final item in extra) item.id: null},
      eventItems: [...extra, planned(code: 'ZZ', start: 600)],
      confirmedCodeChangeIds: {saved.id},
      coworkerUpdates: const [],
      replaceExisting: false,
    );

    test('confirmed code change retains the original ID, note and reminder', () async {
      final saved = planned().copyWith(
        notes: 'Personal note',
        reminderMinutesBefore: 15,
      );
      await repository.save(saved);
      final result = await recode(saved, extra: [
        planned(id: 'other-job', employer: 'Clinic'),
        planned(id: 'other-person', staff: 'staff001'),
      ]);
      expect(result.replaced, 1);
      expect(result.inserted, 2);
      final items = await repository.getItems();
      final revised = items.singleWhere((item) => item.id == saved.id);
      expect(revised.code, 'ZZ');
      expect(revised.codeMeaning, 'Dispatch');
      expect(revised.intervals.single.startMinute, 600);
      expect(revised.notes, saved.notes);
      expect(revised.reminderMinutesBefore, 15);
      expect(items.where((item) => item.code == 'SD'), hasLength(2));
      expect(await repository.wasImportDraftCommitted(receipt), isTrue);
      await expectLater(recode(saved), throwsFormatException);
    });

    test('confirmed code change rejects competing shifts in draft and after review', () async {
      final saved = planned();
      final other = planned(id: 'other-task', start: 900);
      await repository.save(saved);
      await expectLater(recode(saved, extra: [other]), throwsFormatException);
      expect((await repository.getItems()).single.code, 'SD');
      await repository.save(other);
      await expectLater(recode(saved), throwsFormatException);
      expect((await repository.getItems()).every((item) => item.code == 'SD'), isTrue);
      expect(await repository.wasImportDraftCommitted(receipt), isFalse);
    });

    test('confirmed code change cannot repurpose an active session', () async {
      final saved = planned();
      await repository.save(saved);
      final sessions = WorkSessionRepository(db);
      final session = await sessions.startScheduled(
        saved,
        date,
        startedAt: DateTime.utc(2032, 2, 24, 8),
      );
      await expectLater(recode(saved), throwsFormatException);
      expect((await sessions.getAll()).single.id, session.id);
      expect((await repository.getItems()).single.code, 'SD');
      expect(await repository.wasImportDraftCommitted(receipt), isFalse);
    });

    test('confirmed code change rejects stale edits and linked coworkers', () async {
      final saved = planned();
      final edited = saved.copyWith(notes: 'Keep changes');
      await repository.save(edited);
      await expectLater(recode(saved), throwsFormatException);
      await db.into(db.workOccurrenceCoworkerRows).insert(
        WorkOccurrenceCoworkerRowsCompanion.insert(
          shiftItemId: saved.id,
          occurrenceDate: date.toString(),
          rosterCode: 'SD',
          coworkersJson: '["Synthetic helper"]',
        ),
      );
      await expectLater(recode(edited), throwsFormatException);
      expect((await repository.getItems()).single.notes, edited.notes);
      expect((await repository.getItems()).single.code, 'SD');
      expect(await repository.wasImportDraftCommitted(receipt), isFalse);
    });

    ScheduleItem off({
      String id = 'roster-ocr-plan',
      String staff = 'staff01',
    }) {
      final item = ScheduleItem(
        id: id,
        kind: ScheduleKind.work,
        title: 'Day off',
        startDate: date,
        code: 'X',
        codeMeaning: 'Day off',
        workCategory: WorkCategory.dayOff,
        intervals: const [],
        employerName: 'Workshop',
      );
      return item.copyWith(
        importProvenance: ScheduleImportProvenance(
          format: 'csv-roster-table',
          uid: rosterPlanUid(item, staff),
          sourceName: 'revised.csv',
          sourceText: 'Roster cell X',
          importedAt: DateTime.utc(2032, 2, 2),
        ),
      );
    }

    test(
      'day off requires explicit confirmation despite blanket replacement',
      () async {
        final saved = planned();
        await repository.save(saved);
        await expectLater(
          repository.applyRosterImport(
            draftId: receipt,
            reviewedItems: {saved.id: saved},
            eventItems: [off()],
            coworkerUpdates: const [],
            replaceExisting: true,
          ),
          throwsFormatException,
        );
        expect((await repository.getItems()).single.isDayOff, isFalse);
        expect(await repository.wasImportDraftCommitted(receipt), isFalse);
      },
    );

    test('day off cannot be inserted beside an identified shift', () async {
      await repository.save(planned());
      await expectLater(
        repository.applyRosterImport(
          draftId: receipt,
          eventItems: [off(id: 'roster-ocr-other')],
          coworkerUpdates: const [],
          replaceExisting: false,
        ),
        throwsFormatException,
      );
      expect((await repository.getItems()).single.isDayOff, isFalse);
      expect(await repository.wasImportDraftCommitted(receipt), isFalse);
    });

    Future<ScheduleImportResult> convert(
      ScheduleItem saved, {
      List<ScheduleItem> extra = const [],
    }) => repository.applyRosterImport(
      draftId: receipt,
      reviewedItems: {saved.id: saved, for (final item in extra) item.id: null},
      eventItems: [...extra, off()],
      confirmedDayOffIds: {saved.id},
      coworkerUpdates: const [],
      replaceExisting: false,
    );

    test('confirmed day off preserves identity and notes but retires the shift reminder', () async {
      final saved = planned().copyWith(
        notes: 'Personal note',
        reminderMinutesBefore: 15,
      );
      await repository.save(saved);
      await repository.save(planned(id: 'another', staff: 'staff001'));
      expect((await convert(saved)).replaced, 1);
      final items = await repository.getItems();
      expect(items, hasLength(2));
      final changed = items.singleWhere((item) => item.id == saved.id);
      expect(changed.isDayOff, isTrue);
      expect(changed.intervals, isEmpty);
      expect(changed.reminderMinutesBefore, isNull);
      expect(changed.notes, saved.notes);
      expect(changed.importProvenance!.uid, off().importProvenance!.uid);
      expect(
        items.singleWhere((item) => item.id == 'another').isDayOff,
        isFalse,
      );
      expect(await repository.wasImportDraftCommitted(receipt), isTrue);
      await expectLater(convert(saved), throwsFormatException);
      await expectLater(
        repository.applyRosterImport(
          eventItems: [saved],
          reviewedItems: {saved.id: changed},
          coworkerUpdates: const [],
          replaceExisting: true,
        ),
        throwsFormatException,
      );
      expect(
        (await repository.getItems())
            .singleWhere((item) => item.id == saved.id)
            .isDayOff,
        isTrue,
      );
    });

    test('confirmed day off rejects a second shift arriving after review or in batch', () async {
      final saved = planned();
      final second = planned(id: 'late', start: 900);
      await repository.save(saved);
      await expectLater(convert(saved, extra: [second]), throwsFormatException);
      expect((await repository.getItems()).single.id, saved.id);
      await repository.save(second);
      await expectLater(convert(saved), throwsFormatException);
      expect(
        (await repository.getItems()).where((item) => item.isDayOff),
        isEmpty,
      );
      expect(await repository.wasImportDraftCommitted(receipt), isFalse);
    });

    test('confirmed day off rejects active work and rolls back an independent insertion', () async {
      final saved = planned();
      await repository.save(saved);
      final sessions = WorkSessionRepository(db);
      final session = await sessions.startScheduled(
        saved,
        date,
        startedAt: DateTime.utc(2032, 2, 24, 8),
      );
      await expectLater(
        convert(
          saved,
          extra: [planned(id: 'other', staff: 'staff02')],
        ),
        throwsFormatException,
      );
      expect((await repository.getItems()).single.isDayOff, isFalse);
      expect((await sessions.getAll()).single.id, session.id);
      expect(await repository.wasImportDraftCommitted(receipt), isFalse);
    });

    test(
      'confirmed day off rejects old approval after a manual change',
      () async {
        final saved = planned();
        await repository.save(saved.copyWith(notes: 'Keep me'));
        await expectLater(convert(saved), throwsFormatException);
        expect((await repository.getItems()).single.notes, 'Keep me');
        expect(await repository.wasImportDraftCommitted(receipt), isFalse);
      },
    );

    test('confirmed day off never clears completion, actual work, or attached links', () async {
      for (final saved in [
        planned().copyWith(isCompleted: true),
        planned().copyWith(
          isCompleted: true,
          actualIntervals: [
            EventInterval.sameDay(startMinute: 480, endMinute: 780),
          ],
        ),
        planned().copyWith(coworkers: ['Demo lead']),
      ]) {
        await repository.save(saved);
        await expectLater(convert(saved), throwsFormatException);
        expect((await repository.getItems()).single.isDayOff, isFalse);
        expect(await repository.wasImportDraftCommitted(receipt), isFalse);
      }
    });

    test('matching item ID cannot move or erase an employer', () async {
      final saved = planned();
      await repository.save(saved);
      for (final employer in ['Clinic', null]) {
        await expectLater(
          repository.applyRosterImport(
            draftId: receipt,
            reviewedItems: {saved.id: saved},
            eventItems: [planned(employer: employer, start: 540)],
            coworkerUpdates: const [],
            replaceExisting: true,
          ),
          throwsFormatException,
        );
        expect(await repository.wasImportDraftCommitted(receipt), isFalse);
        expect((await repository.getItems()).single.employerName, 'Workshop');
      }
    });

    test(
      'explicit replacement cannot substitute a different employee',
      () async {
        final saved = planned();
        await repository.save(saved);
        await expectLater(
          repository.applyRosterImport(
            draftId: receipt,
            reviewedItems: {saved.id: saved},
            eventItems: [planned(staff: 'staff02', start: 540)],
            coworkerUpdates: const [],
            replaceExisting: true,
          ),
          throwsFormatException,
        );
        expect(await repository.wasImportDraftCommitted(receipt), isFalse);
        expect(
          (await repository.getItems()).single.intervals.single.startMinute,
          480,
        );
      },
    );

    Future<ScheduleImportResult> revise(
      ScheduleItem saved, {
      String? session,
    }) => repository.applyRosterImport(
      draftId: receipt,
      reviewedItems: {saved.id: saved},
      eventItems: [planned(start: 540)],
      coworkerUpdates: const [],
      replaceExisting: false,
      automaticPlanIds: {if (session == null) saved.id},
      confirmedTrackedPlanIds: {if (session != null) saved.id},
      reviewedSessionIds: {saved.id: ?session},
    );

    test('elapsed plans cannot be automatically revised after their end', () {
      final original = planned();
      final revision = planned(start: 540);
      expect(canReviseRosterPlan(original, revision,
          now: DateTime.utc(2032, 2, 24, 11, 59)), isTrue);
      expect(canReviseRosterPlan(original, revision,
          now: DateTime.utc(2032, 2, 24, 12)), isFalse);
      expect(canReviseRosterPlan(revision, original,
          now: DateTime.utc(2032, 2, 24, 12)), isFalse);
    });

    test('automatic plan change retains manual fields and identity', () async {
      final saved = planned().copyWith(
        notes: 'Visitor badge',
        reminderMinutesBefore: 15,
      );
      await repository.save(saved);
      expect((await revise(saved)).replaced, 1);
      final revised = (await repository.getItems()).single;
      expect(revised.id, saved.id);
      expect(revised.notes, 'Visitor badge');
      expect(revised.reminderMinutesBefore, 15);
      expect(revised.intervals.single.startMinute, 540);
      expect(await repository.wasImportDraftCommitted(receipt), isTrue);
    });

    test(
      'manual schedule edits and missing reviews stop automatic changes',
      () async {
        final original = planned();
        await repository.save(original);
        await expectLater(
          repository.applyRosterImport(
            draftId: receipt,
            eventItems: [planned(start: 540)],
            coworkerUpdates: const [],
            replaceExisting: true,
            automaticPlanIds: {original.id},
          ),
          throwsFormatException,
        );
        final edited = original.copyWith(
          intervals: [EventInterval.sameDay(startMinute: 420, endMinute: 660)],
        );
        await repository.save(edited);
        await expectLater(revise(original), throwsFormatException);
        await expectLater(revise(edited), throwsFormatException);
        expect(
          (await repository.getItems()).single.intervals.single.startMinute,
          420,
        );
        expect(await repository.wasImportDraftCommitted(receipt), isFalse);
      },
    );

    test('retained finish correction blocks a plan revision', () async {
      final saved = planned();
      await repository.save(saved);
      await db
          .into(db.workFinishTimeCorrectionRows)
          .insert(
            WorkFinishTimeCorrectionRowsCompanion.insert(
              id: 'correction',
              shiftItemId: saved.id,
              occurrenceDate: date.toString(),
              previousCompletedAt: '2032-02-24T12:03:00Z',
              correctedCompletedAt: '2032-02-24T12:00:00Z',
              correctedAt: '2032-02-24T13:00:00Z',
            ),
          );
      await expectLater(revise(saved), throwsFormatException);
      expect(await repository.wasImportDraftCommitted(receipt), isFalse);
      expect(
        (await repository.getItems()).single.intervals.single.startMinute,
        480,
      );
    });

    test('new overtime evidence blocks both replacement paths', () async {
      final saved = planned();
      await repository.save(saved);
      await db
          .into(db.workOvertimeRows)
          .insert(
            WorkOvertimeRowsCompanion.insert(
              shiftItemId: saved.id,
              occurrenceDate: date.toString(),
              minutes: 30,
            ),
          );
      await expectLater(revise(saved), throwsFormatException);
      await expectLater(
        repository.applyRosterImport(
          reviewedItems: {saved.id: saved},
          eventItems: [planned(start: 540)],
          coworkerUpdates: const [],
          replaceExisting: true,
        ),
        throwsFormatException,
      );
      expect((await db.select(db.workOvertimeRows).getSingle()).minutes, 30);
      expect(
        (await repository.getItems()).single.intervals.single.startMinute,
        480,
      );
      expect(await repository.wasImportDraftCommitted(receipt), isFalse);
    });

    test('new dated link blocks automatic plan changes', () async {
      final saved = planned();
      await repository.save(saved);
      await db
          .into(db.workOccurrenceCoworkerRows)
          .insert(
            WorkOccurrenceCoworkerRowsCompanion.insert(
              shiftItemId: saved.id,
              occurrenceDate: date.toString(),
              rosterCode: 'SD',
              coworkersJson: '["Desk lead"]',
            ),
          );
      await expectLater(revise(saved), throwsFormatException);
      expect(await repository.wasImportDraftCommitted(receipt), isFalse);
      expect(
        (await repository.getItems()).single.intervals.single.startMinute,
        480,
      );
    });

    test(
      'active work requires the exact reviewed session and retains facts',
      () async {
        final saved = planned();
        await repository.save(saved);
        final sessions = WorkSessionRepository(db);
        final session = await sessions.startScheduled(
          saved,
          date,
          startedAt: DateTime.utc(2032, 2, 24, 8),
        );
        final before = await db.select(db.workSessionRows).getSingle();
        await expectLater(revise(saved), throwsFormatException);
        await expectLater(
          revise(saved, session: 'old-session'),
          throwsFormatException,
        );
        expect(await repository.wasImportDraftCommitted(receipt), isFalse);
        expect((await revise(saved, session: session.id)).replaced, 1);
        expect(await db.select(db.workSessionRows).getSingle(), before);
        expect(
          (await repository.getItems()).single.intervals.single.startMinute,
          540,
        );
      },
    );
  });

  test(
    'bulk interval lookup returns each event intervals in stable order',
    () async {
      await db.saveItem(
        ScheduleRowsCompanion.insert(
          id: 'bulk-a',
          kind: ScheduleKind.work.index,
          title: 'Synthetic shift A',
          startDate: '2026-11-13',
        ),
        [
          IntervalRowsCompanion.insert(
            itemId: 'bulk-a',
            startDayOffset: 0,
            startMinute: 780,
            endDayOffset: 0,
            endMinute: 960,
          ),
          IntervalRowsCompanion.insert(
            itemId: 'bulk-a',
            startDayOffset: 0,
            startMinute: 360,
            endDayOffset: 0,
            endMinute: 540,
          ),
        ],
      );
      await db.saveItem(
        ScheduleRowsCompanion.insert(
          id: 'bulk-b',
          kind: ScheduleKind.classSession.index,
          title: 'Synthetic class B',
          startDate: '2026-11-14',
        ),
        [
          IntervalRowsCompanion.insert(
            itemId: 'bulk-b',
            startDayOffset: 0,
            startMinute: 600,
            endDayOffset: 0,
            endMinute: 660,
          ),
        ],
      );

      final intervals = await db.getIntervalsForItems(['bulk-b', 'bulk-a']);

      expect(intervals.keys, containsAll(['bulk-a', 'bulk-b']));
      expect(intervals['bulk-a']!.map((interval) => interval.startMinute), [
        360,
        780,
      ]);
      expect(intervals['bulk-b']!.single.startMinute, 600);
      expect(await db.getIntervalsForItems([]), isEmpty);
    },
  );

  test(
    'shift wrap-up stores actual intervals while preserving roster times',
    () async {
      final planned = ScheduleItem(
        id: 'synthetic-overtime-wrap-up',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.overtime,
        title: 'Synthetic overtime duty',
        startDate: CivilDate(2026, 11, 13),
        intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 1020)],
        isCompleted: true,
        actualIntervals: [
          EventInterval.sameDay(startMinute: 540, endMinute: 1140),
        ],
      );
      await repository.save(planned);

      final restored = (await repository.getItems()).single;
      expect(restored.intervals.single.endMinute, 1020);
      expect(restored.actualIntervals?.single.endMinute, 1140);
      expect(restored.isCompleted, isTrue);
    },
  );

  test('reminder choice persists across repository reload', () async {
    final item = ScheduleItem(
      id: 'qa-reminder',
      kind: ScheduleKind.classSession,
      title: 'QA reminder class',
      startDate: CivilDate(2026, 11, 9),
      timeZoneId: 'America/Barbados',
      intervals: [EventInterval.sameDay(startMinute: 600, endMinute: 660)],
      reminderMinutesBefore: 15,
    );

    await repository.save(item);

    expect((await repository.getItems()).single.reminderMinutesBefore, 15);
  });

  test('failed import rolls back both event and history writes', () async {
    final item = ScheduleItem(
      id: 'synthetic-invalid-term-import',
      kind: ScheduleKind.classSession,
      title: 'Synthetic class outside missing term',
      startDate: CivilDate(2026, 11, 9),
      intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 600)],
      academicTermId: 'missing-term',
      importProvenance: ScheduleImportProvenance(
        format: 'CSV',
        uid: 'synthetic-row-1',
        sourceName: 'synthetic.csv',
        sourceText: 'synthetic test input',
        importedAt: DateTime.utc(2026, 11, 1),
      ),
    );
    final history = ScheduleImportHistoryDraft(
      sourceType: ScheduleImportSourceType.csv,
      parserVersion: '1',
      proposedCount: 1,
      rejectedCount: 0,
      skippedCount: 0,
      warningsCount: 0,
      importedAt: DateTime.utc(2026, 11, 1),
    );

    await expectLater(
      repository.importItems(
        [item],
        replaceExisting: false,
        historyDraft: history,
      ),
      throwsA(isA<FormatException>()),
    );
    expect(await repository.getItems(), isEmpty);
    expect(await ScheduleImportHistoryRepository(db).getEntries(), isEmpty);
  });

  test('overtime category and timed interval persist locally', () async {
    final item = ScheduleItem(
      id: 'overtime-duty',
      kind: ScheduleKind.work,
      title: 'Synthetic overtime cover',
      startDate: CivilDate(2026, 11, 9),
      timeZoneId: 'America/Barbados',
      intervals: [EventInterval.sameDay(startMinute: 1080, endMinute: 1260)],
      workCategory: WorkCategory.overtime,
      code: 'OT',
    );

    await repository.save(item);

    final saved = (await repository.getItems()).single;
    expect(saved.workCategory, WorkCategory.overtime);
    expect(saved.intervals, item.intervals);
    expect(saved.code, 'OT');
  });

  test(
    'create, edit and delete preserve complete split/recurrence data',
    () async {
      final original = ScheduleItem(
        id: 'course-1',
        kind: ScheduleKind.classSession,
        title: 'COMP 1010',
        startDate: CivilDate(2026, 11, 2),
        intervals: [
          EventInterval.sameDay(startMinute: 10 * 60, endMinute: 11 * 60),
        ],
        location: 'Lecture Room A',
        recurrence: WeeklyRecurrence(
          weekdays: {DateTime.monday, DateTime.wednesday},
          until: CivilDate(2026, 12, 10),
          exceptionDates: {CivilDate(2026, 11, 4)},
        ),
      );
      await repository.save(original);
      expect((await repository.getItems()).single, isA<ScheduleItem>());
      final saved = (await repository.getItems()).single;
      expect(saved.title, 'COMP 1010');
      expect(saved.recurrence!.weekdays, {DateTime.monday, DateTime.wednesday});
      expect(saved.recurrence!.until, CivilDate(2026, 12, 10));
      expect(saved.recurrence!.exceptionDates, {CivilDate(2026, 11, 4)});

      await repository.save(
        ScheduleItem(
          id: original.id,
          kind: original.kind,
          title: 'COMP 1010 tutorial',
          startDate: original.startDate,
          intervals: [
            EventInterval.sameDay(startMinute: 12 * 60, endMinute: 13 * 60),
          ],
          location: 'Lab 2',
        ),
      );
      final updated = (await repository.getItems()).single;
      expect(updated.title, 'COMP 1010 tutorial');
      expect(updated.intervals.single.startMinute, 12 * 60);
      expect(updated.recurrence, isNull);

      await repository.delete(original.id);
      expect(await repository.getItems(), isEmpty);
    },
  );

  test('work shift with separate intervals round trips unchanged', () async {
    final shift = ScheduleItem(
      id: 'shift-1',
      kind: ScheduleKind.work,
      title: 'Split duty',
      startDate: CivilDate(2026, 11, 2),
      intervals: [
        EventInterval.sameDay(startMinute: 7 * 60, endMinute: 11 * 60),
        EventInterval.sameDay(startMinute: 15 * 60, endMinute: 19 * 60),
      ],
      code: 'RMP',
      codeMeaning: 'Synthetic ramp duty',
      coworkers: const [
        'Synthetic teammate A',
        'Synthetic teammate A',
        'Synthetic teammate B',
      ],
      notes: 'Synthetic example',
      reportingInstruction: 'Synthetic reporting point: north gate',
    );
    await repository.save(shift);
    final result = (await repository.getItems()).single;
    expect(result.intervals, shift.intervals);
    expect(result.code, 'RMP');
    expect(result.codeMeaning, 'Synthetic ramp duty');
    expect(result.coworkers, [
      'Synthetic teammate A',
      'Synthetic teammate A',
      'Synthetic teammate B',
    ]);
    expect(result.notes, 'Synthetic example');
    expect(
      result.reportingInstruction,
      'Synthetic reporting point: north gate',
    );
    await repository.save(
      result.copyWith(coworkers: const ['Synthetic teammate C']),
    );
    expect((await repository.getItems()).single.coworkers, [
      'Synthetic teammate C',
    ]);
  });

  test(
    'work contacts persist locally and survive ordinary event edits',
    () async {
      final item = ScheduleItem(
        id: 'contacted-shift',
        kind: ScheduleKind.work,
        title: 'Synthetic covered shift',
        startDate: CivilDate(2026, 11, 14),
        intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 1020)],
        employerName: 'Synthetic Airport Services',
        departmentName: 'Synthetic ramp operations',
        jobRole: 'Ramp agent',
        supervisorName: 'Synthetic supervisor',
        supervisorPhone: '+1 246 555 0100',
        contactName: 'Synthetic operations desk',
        contactPhone: '+1 246 555 0101',
      );
      await repository.save(item);

      final loaded = (await repository.getItems()).single;
      expect(loaded.supervisorName, 'Synthetic supervisor');
      expect(loaded.employerName, 'Synthetic Airport Services');
      expect(loaded.departmentName, 'Synthetic ramp operations');
      expect(loaded.jobRole, 'Ramp agent');
      expect(loaded.supervisorPhone, '+1 246 555 0100');
      expect(loaded.contactName, 'Synthetic operations desk');
      expect(loaded.contactPhone, '+1 246 555 0101');

      await repository.save(loaded.copyWith(title: 'Edited synthetic shift'));
      final edited = (await repository.getItems()).single;
      expect(edited.title, 'Edited synthetic shift');
      expect(edited.supervisorName, 'Synthetic supervisor');
      expect(edited.employerName, 'Synthetic Airport Services');
      expect(edited.departmentName, 'Synthetic ramp operations');
      expect(edited.jobRole, 'Ramp agent');
      expect(edited.supervisorPhone, '+1 246 555 0100');
      expect(edited.contactName, 'Synthetic operations desk');
      expect(edited.contactPhone, '+1 246 555 0101');
    },
  );

  test(
    'training and leave categories persist with the right time model',
    () async {
      final training = ScheduleItem(
        id: 'training-category',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.training,
        title: 'Safety training',
        startDate: CivilDate(2026, 11, 3),
        timeZoneId: 'America/Barbados',
        intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 720)],
      );
      final leave = ScheduleItem(
        id: 'leave-category',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.leave,
        title: 'Annual leave',
        startDate: CivilDate(2026, 11, 4),
        timeZoneId: 'America/Barbados',
        intervals: const [],
      );
      await repository.save(training);
      await repository.save(leave);

      final restored = {
        for (final item in await repository.getItems()) item.id: item,
      };
      expect(restored[training.id]!.workCategory, WorkCategory.training);
      expect(restored[training.id]!.hasNoTime, isFalse);
      expect(restored[training.id]!.intervals, training.intervals);
      expect(restored[leave.id]!.workCategory, WorkCategory.leave);
      expect(restored[leave.id]!.hasNoTime, isTrue);
      expect(restored[leave.id]!.intervals, isEmpty);
    },
  );

  test(
    'call-out is a timed work category appended after legacy values',
    () async {
      expect(WorkCategory.shift.index, 0);
      expect(WorkCategory.training.index, 1);
      expect(WorkCategory.restDay.index, 2);
      expect(WorkCategory.leave.index, 3);
      expect(WorkCategory.dayOff.index, 4);
      expect(WorkCategory.overtime.index, 5);

      final database = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      final item = ScheduleItem(
        id: 'synthetic-call-out',
        kind: ScheduleKind.work,
        workCategory: WorkCategory.callOut,
        title: 'Call-out shift',
        startDate: CivilDate(2026, 12, 5),
        timeZoneId: 'America/Barbados',
        intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 780)],
        employerName: 'Synthetic workplace',
      );

      await ScheduleRepository(database).save(item);

      final restored = (await ScheduleRepository(database).getItems()).single;
      expect(WorkCategory.callOut.index, 6);
      expect(WorkCategory.callOut.isAllDay, isFalse);
      expect(restored.workCategory, WorkCategory.callOut);
      expect(restored.intervals, item.intervals);
      expect(restored.employerName, item.employerName);
      expect(restored.supportsCompletionTracking, isTrue);
    },
  );

  test(
    'assignments and examinations persist with their intended time models',
    () async {
      final assignment = ScheduleItem(
        id: 'school-assignment',
        kind: ScheduleKind.deadline,
        deadlineType: DeadlineType.assignment,
        title: 'Synthetic chemistry assignment',
        startDate: CivilDate(2026, 11, 13),
        timeZoneId: 'America/Barbados',
        intervals: const [],
        code: 'CHEM1100',
        isCompleted: true,
      );
      final examination = ScheduleItem(
        id: 'school-exam',
        kind: ScheduleKind.deadline,
        deadlineType: DeadlineType.examination,
        title: 'Synthetic chemistry exam',
        startDate: CivilDate(2026, 11, 20),
        timeZoneId: 'America/Barbados',
        intervals: [EventInterval.sameDay(startMinute: 600, endMinute: 720)],
        code: 'CHEM1100',
      );
      await repository.save(assignment);
      await repository.save(examination);

      final restored = {
        for (final item in await repository.getItems()) item.id: item,
      };
      expect(restored[assignment.id]!.deadlineType, DeadlineType.assignment);
      expect(restored[assignment.id]!.hasNoTime, isTrue);
      expect(restored[assignment.id]!.isCompleted, isTrue);
      expect(restored[assignment.id]!.intervals, isEmpty);
      expect(restored[examination.id]!.deadlineType, DeadlineType.examination);
      expect(restored[examination.id]!.hasNoTime, isFalse);
      expect(restored[examination.id]!.intervals, examination.intervals);
      expect(restored[examination.id]!.code, 'CHEM1100');
      expect(restored[examination.id]!.isCompleted, isFalse);
    },
  );

  test(
    'file-backed SQLite data survives closing and reopening the database',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'shift-study-reopen-',
      );
      addTearDown(() async {
        if (await directory.exists()) await directory.delete(recursive: true);
      });
      final file = File(
        '${directory.path}${Platform.pathSeparator}schedule.sqlite',
      );
      final firstDatabase = ScheduleDatabase.forTesting(NativeDatabase(file));
      final item = ScheduleItem(
        id: 'reopen-shift',
        kind: ScheduleKind.work,
        title: 'Synthetic overnight split shift',
        startDate: CivilDate(2026, 11, 2),
        timeZoneId: 'America/Barbados',
        intervals: [
          EventInterval.sameDay(startMinute: 8 * 60, endMinute: 12 * 60),
          EventInterval(
            startDayOffset: 0,
            startMinute: 22 * 60,
            endDayOffset: 1,
            endMinute: 1 * 60,
            startFoldChoice: CivilTimeFoldChoice.earlier,
          ),
        ],
        notes: 'Synthetic persistence check',
      );
      try {
        await ScheduleRepository(firstDatabase).save(item);
      } finally {
        await firstDatabase.close();
      }

      final reopenedDatabase = ScheduleDatabase.forTesting(
        NativeDatabase(file),
      );
      try {
        final restored = (await ScheduleRepository(
          reopenedDatabase,
        ).getItems()).single;
        expect(restored.id, item.id);
        expect(restored.title, item.title);
        expect(restored.startDate, item.startDate);
        expect(restored.timeZoneId, item.timeZoneId);
        expect(restored.intervals, item.intervals);
        expect(restored.notes, item.notes);
      } finally {
        await reopenedDatabase.close();
      }
    },
  );

  test(
    'an explicitly selected IANA time zone survives edits and reloads',
    () async {
      final item = ScheduleItem(
        id: 'barbados-class',
        kind: ScheduleKind.classSession,
        title: 'Synthetic lecture',
        startDate: CivilDate(2026, 11, 2),
        timeZoneId: 'America/Barbados',
        intervals: [
          EventInterval(
            startDayOffset: 0,
            startMinute: 90,
            endDayOffset: 0,
            endMinute: 150,
            startFoldChoice: CivilTimeFoldChoice.later,
          ),
        ],
      );

      await repository.save(item);
      final edited = item.copyWith(title: 'Synthetic edited lecture');
      await repository.save(edited);

      final restored = (await repository.getItems()).single;
      expect(restored.title, 'Synthetic edited lecture');
      expect(restored.timeZoneId, 'America/Barbados');
      expect(
        restored.intervals.single.startFoldChoice,
        CivilTimeFoldChoice.later,
      );
    },
  );

  test(
    'coworker updates are atomic and change no other schedule fields',
    () async {
      final first = ScheduleItem(
        id: 'roster-shift-a',
        kind: ScheduleKind.work,
        title: 'Synthetic A shift',
        startDate: CivilDate(2026, 11, 24),
        timeZoneId: 'America/Barbados',
        intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 1020)],
        code: 'A1',
        employerName: 'Synthetic employer',
        notes: 'Keep this note',
        coworkers: const ['Synthetic original'],
      );
      final second = ScheduleItem(
        id: 'roster-shift-b',
        kind: ScheduleKind.work,
        title: 'Synthetic B shift',
        startDate: CivilDate(2026, 11, 25),
        timeZoneId: first.timeZoneId,
        intervals: first.intervals,
        code: 'AC',
        employerName: first.employerName,
        notes: first.notes,
        coworkers: first.coworkers,
      );
      await repository.save(first);
      await repository.save(second);

      await repository.updateCoworkersAtomically([
        first.copyWith(
          coworkers: const ['Synthetic original', 'Synthetic Lee'],
        ),
        second.copyWith(coworkers: const ['Synthetic Sam']),
      ]);

      final saved = await repository.getItems();
      expect(saved.map((item) => item.title), [
        'Synthetic A shift',
        'Synthetic B shift',
      ]);
      expect(saved.first.coworkers, ['Synthetic original', 'Synthetic Lee']);
      expect(saved.first.notes, 'Keep this note');
      expect(saved.last.coworkers, ['Synthetic Sam']);
    },
  );

  test('stale coworker batch does not partially update saved shifts', () async {
    final first = ScheduleItem(
      id: 'stale-roster-shift-a',
      kind: ScheduleKind.work,
      title: 'Synthetic A shift',
      startDate: CivilDate(2026, 11, 24),
      intervals: [EventInterval.sameDay(startMinute: 540, endMinute: 1020)],
      code: 'A1',
      coworkers: const ['Before'],
    );
    final second = ScheduleItem(
      id: 'stale-roster-shift-b',
      kind: ScheduleKind.work,
      title: first.title,
      startDate: CivilDate(2026, 11, 25),
      intervals: first.intervals,
      code: 'AC',
      coworkers: first.coworkers,
    );
    await repository.save(first);
    await repository.save(second);
    await repository.save(second.copyWith(code: 'UPDATED'));

    await expectLater(
      repository.updateCoworkersAtomically([
        first.copyWith(coworkers: const ['After']),
        second.copyWith(coworkers: const ['After']),
      ]),
      throwsA(isA<FormatException>()),
    );

    final saved = await repository.getItems();
    expect(saved.first.coworkers, ['Before']);
    expect(saved.last.coworkers, ['Before']);
    expect(saved.last.code, 'UPDATED');
  });

  test(
    'roster apply commits new entries and coworker updates together',
    () async {
      final existing = ScheduleItem(
        id: 'roster-existing-shift',
        kind: ScheduleKind.work,
        title: 'Owner entered ramp duty',
        startDate: CivilDate(2026, 11, 24),
        timeZoneId: 'America/Barbados',
        intervals: [EventInterval.sameDay(startMinute: 360, endMinute: 540)],
        code: 'A1',
        employerName: 'Synthetic employer',
        notes: 'Keep current details',
      );
      final dayOff = ScheduleItem(
        id: 'roster-day-off',
        kind: ScheduleKind.work,
        title: 'Day off',
        startDate: CivilDate(2026, 11, 25),
        intervals: const [],
        workCategory: WorkCategory.dayOff,
        importProvenance: ScheduleImportProvenance(
          format: 'pdf-ocr',
          uid: 'roster-cell-day-off',
          sourceName: 'synthetic-roster.pdf',
          sourceText: 'Roster cell OFF',
          importedAt: DateTime.utc(2026, 11, 23),
        ),
      );
      await repository.save(existing);

      final result = await repository.applyRosterImport(
        eventItems: [dayOff],
        coworkerUpdates: [
          existing.copyWith(coworkers: const ['Synthetic Coworker']),
        ],
        replaceExisting: false,
        historyDraft: ScheduleImportHistoryDraft(
          sourceType: ScheduleImportSourceType.pdfOcr,
          parserVersion: '1',
          proposedCount: 2,
          rejectedCount: 0,
          skippedCount: 0,
          warningsCount: 0,
          importedAt: DateTime.utc(2026, 11, 23),
        ),
      );

      final saved = await repository.getItems();
      expect(result.inserted, 1);
      expect(saved, hasLength(2));
      final updated = saved.singleWhere((item) => item.id == existing.id);
      expect(updated.title, existing.title);
      expect(updated.intervals, existing.intervals);
      expect(updated.notes, existing.notes);
      expect(updated.coworkers, ['Synthetic Coworker']);
      final history = await ScheduleImportHistoryRepository(db).getEntries();
      expect(history.single.acceptedCount, 2);
    },
  );

  test(
    'stale roster match rolls back new entries and coworker updates',
    () async {
      final existing = ScheduleItem(
        id: 'roster-stale-existing-shift',
        kind: ScheduleKind.work,
        title: 'Owner entered ramp duty',
        startDate: CivilDate(2026, 11, 24),
        intervals: [EventInterval.sameDay(startMinute: 360, endMinute: 540)],
        code: 'A1',
        coworkers: const ['Before'],
      );
      final imported = ScheduleItem(
        id: 'roster-stale-day-off',
        kind: ScheduleKind.work,
        title: 'Day off',
        startDate: CivilDate(2026, 11, 25),
        intervals: const [],
        workCategory: WorkCategory.dayOff,
        importProvenance: ScheduleImportProvenance(
          format: 'pdf-ocr',
          uid: 'roster-cell-stale-day-off',
          sourceName: 'synthetic-roster.pdf',
          sourceText: 'Roster cell OFF',
          importedAt: DateTime.utc(2026, 11, 23),
        ),
      );
      await repository.save(existing);
      await repository.save(existing.copyWith(code: 'UPDATED'));

      await expectLater(
        repository.applyRosterImport(
          eventItems: [imported],
          coworkerUpdates: [
            existing.copyWith(coworkers: const ['After']),
          ],
          replaceExisting: false,
        ),
        throwsA(isA<FormatException>()),
      );

      final saved = await repository.getItems();
      expect(saved, hasLength(1));
      expect(saved.single.coworkers, ['Before']);
      expect(saved.single.code, 'UPDATED');
    },
  );
}
