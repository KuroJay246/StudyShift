import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/data/schedule_backup.dart';
import 'package:shift_study/data/schedule_backup_restore_service.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/data/schedule_repository.dart';
import 'package:shift_study/data/work_occurrence_coworker_repository.dart';
import 'package:shift_study/data/work_code_legend_repository.dart';
import 'package:shift_study/data/work_session_repository.dart';
import 'package:shift_study/domain/roster_association.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/domain/work_code_legend.dart';
import 'package:shift_study/domain/work_occurrence_coworkers.dart';
import 'package:shift_study/domain/work_overtime.dart';
import 'package:shift_study/domain/work_session_projection.dart';

const _date = CivilDate(2031, 4, 9);
const _id = 'roster-ocr-example';
const _key = (_id, _date);
const _name = 'Example worker';
const _employer = 'Sample workshop';
const _role = AssignmentRole(
  role: OperationalRole.equipment,
  title: 'Operator',
);
final _window = EventInterval.sameDay(startMinute: 540, endMinute: 960);
RosterAssociation _evidence({String key = 'worker-a', String name = _name}) =>
    RosterAssociation(
      workerKey: key,
      name: name,
      code: 'WK',
      definitionId: 'def-w',
      sourceDefinitionId: 'def-x',
      reason: 'Shared assignment',
      zone: 'UTC',
      shared: const ['T1', 'T2'],
      confidence: AssociationConfidence.confirmed,
      intervals: [_window],
      role: _role,
    );

ScheduleItem _shift() => ScheduleItem(
  id: _id,
  kind: ScheduleKind.work,
  title: 'Example team',
  startDate: _date,
  employerName: _employer,
  code: 'WX',
  coworkers: const [_name],
  intervals: [_window],
  importProvenance: ScheduleImportProvenance(
    format: 'csv-roster-table',
    uid: 'roster-cell-example',
    sourceName: 'example.csv',
    sourceText: 'Roster cell WX',
    importedAt: DateTime.utc(2031, 4, 9),
  ),
);

void main() {
  late ScheduleDatabase db;
  late ScheduleRepository schedule;
  late WorkOccurrenceCoworkerRepository links;
  setUp(() {
    db = ScheduleDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    schedule = ScheduleRepository(db);
    links = WorkOccurrenceCoworkerRepository(db);
  });
  Future<void> seed({bool enriched = true}) async {
    await schedule.applyRosterImport(
      eventItems: [_shift()],
      reviewedItems: {_id: null},
      coworkerUpdates: const [],
      rosterAssociations: {
        if (enriched) _key: [_evidence()],
      },
      replaceExisting: false,
    );
  }

  test('dated decisions survive reopen, reject stale writes and exclude services from crew', () async {
    final service = RosterAssociation.fromJson({
      ..._evidence().toJson(),
      'confidence': 'probable',
      'rosterVersion': 'revision-one',
    });
    final possible = RosterAssociation.fromJson({
      ...service.toJson(),
      'workerKey': 'worker-b',
      'name': 'Other operator',
      'role': const AssignmentRole(role: OperationalRole.crew).toJson(),
      'confidence': 'probable',
      'rosterVersion': 'revision-one',
    });
    await schedule.applyRosterImport(
      eventItems: [_shift().copyWith(coworkers: const [])],
      reviewedItems: {_id: null},
      coworkerUpdates: const [],
      rosterAssociations: {
        _key: [service, possible],
      },
      replaceExisting: false,
    );
    Future<WorkOccurrenceCoworkers> read() async =>
        (await WorkOccurrenceCoworkerRepository(db).getAll()).single;
    final original = await read();
    expect(original.coworkers, isEmpty);
    await schedule.setCrewDecision(
      occurrence: original,
      link: service,
      decision: CrewDecision.workedTogether,
    );
    final confirmed = await read();
    expect(confirmed.coworkers, isEmpty);
    expect(confirmed.associations.first.decision, CrewDecision.workedTogether);
    await expectLater(
      schedule.setCrewDecision(
        occurrence: original,
        link: possible,
        decision: CrewDecision.workedTogether,
      ),
      throwsFormatException,
    );
    await schedule.setCrewDecision(
      occurrence: confirmed,
      link: possible,
      decision: CrewDecision.workedTogether,
    );
    final sameCrew = await read();
    expect(sameCrew.coworkers, ['Other operator']);
    expect((await schedule.getItems()).single.coworkers, sameCrew.coworkers);
    await schedule.setCrewDecision(
      occurrence: sameCrew,
      link: sameCrew.associations.last,
      decision: CrewDecision.separateCrew,
    );
    expect((await read()).coworkers, isEmpty);
    expect((await schedule.getItems()).single.coworkers, isEmpty);
    expect((await read()).associations.last.rosterVersion, 'revision-one');
  });

  test(
    'roster-only link and replay preserve tracked and reported minutes',
    () async {
      await seed(enriched: false);
      final sessions = WorkSessionRepository(db);
      final shift = (await schedule.getItems()).single;
      final finish = DateTime.utc(2031, 4, 9, 15, 51);
      await sessions.startScheduled(
        shift,
        _date,
        startedAt: DateTime.utc(2031, 4, 9, 9, 8),
      );
      final completed = await sessions.finishScheduledOccurrence(
        shift,
        _date,
        finishedAt: finish,
      );
      Future<void> checkHours() async {
        final item = (await schedule.getItems()).single;
        final records = await sessions.getAll();
        expect(records.single, completed);
        expect(records.single.workedDurationAt(finish).inMinutes, 403);
        expect(WorkHoursSummary.sumIntervalMinutes(item.intervals), 420);
        expect(
          WorkOccurrenceHoursProjection.actualMinutesForOccurrence(
            item: item,
            occurrenceDate: _date,
            sessions: records,
            now: finish,
          ),
          403,
        );
      }

      await checkHours();
      for (var attempt = 0; attempt < 2; attempt++) {
        final current = (await links.getAll()).single;
        await schedule.applyRosterImport(
          eventItems: const [],
          coworkerUpdates: const [],
          reviewedItems: {_id: (await schedule.getItems()).single},
          occurrenceCoworkerUpdates: [current],
          reviewedOccurrenceNames: {_key: current.coworkers},
          reviewedAssociations: {_key: current.associations},
          rosterAssociations: {
            _key: [_evidence()],
          },
          replaceExisting: false,
        );
        expect((await links.getAll()).single.associations, [_evidence()]);
        await checkHours();
      }
    },
  );

  test('legacy lists remain readable and independent worker keys survive a shared name', () async {
    await seed(enriched: false);
    final row = await db.select(db.workOccurrenceCoworkerRows).getSingle();
    expect(jsonDecode(row.coworkersJson), [_name]);
    expect((await links.getAll()).single.associations, isEmpty);
    final original = (await schedule.getItems()).single;
    Future<void> review(
      List<RosterAssociation> seen,
      List<RosterAssociation> next,
    ) async {
      await schedule.applyRosterImport(
        eventItems: const [],
        reviewedItems: {_id: original},
        coworkerUpdates: [original],
        reviewedOccurrenceNames: {
          _key: const [_name],
        },
        rosterAssociations: {_key: next},
        reviewedAssociations: {_key: seen},
        replaceExisting: false,
      );
    }

    final both = [_evidence(), _evidence(key: 'worker-b')];
    await review([], both);
    await expectLater(review([], [_evidence()]), throwsFormatException);
    expect((await links.getAll()).single.associations, both);
    await review(both, [_evidence()]);
    expect((await links.getAll()).single.associations, [_evidence()]);
    await schedule.save(
      original.copyWith(coworkers: const ['Local correction']),
    );
    expect((await links.getAll()).single.associations, [_evidence()]);
    expect((await schedule.getItems()).single.coworkers, ['Local correction']);
  });

  test('malformed associations and wrong occurrence keys never persist a partial import', () async {
    for (final data in [
      {
        _key: [_evidence(), _evidence()],
      },
      {
        _key: [_evidence(name: 'Other worker')],
      },
      {
        (_id, _date.addDays(1)): [_evidence()],
      },
    ]) {
      await expectLater(
        schedule.applyRosterImport(
          eventItems: [_shift()],
          coworkerUpdates: const [],
          rosterAssociations: data,
          replaceExisting: false,
        ),
        throwsFormatException,
      );
      expect(await schedule.getItems(), isEmpty);
      expect(await links.getAll(), isEmpty);
    }
  });

  test('a later edit never relabels a previous employer or code as current evidence', () async {
    await seed();
    final original = (await schedule.getItems()).single;
    await schedule.save(
      original.copyWith(code: 'QY', employerName: 'Other workshop'),
    );
    final record = (await links.getAll()).single;
    expect(record.matchesCurrentScope, isFalse);
    expect(record.originalRosterCode, 'WX');
    expect(record.originalEmployerName, _employer);
    expect(record.associations, [_evidence()]);
    await schedule.save(original);
    expect((await links.getAll()).single.matchesCurrentScope, isTrue);
  });

  test(
    'stale legacy roster links survive backup without moving to another shift',
    () async {
      await seed(enriched: false);
      final original = (await schedule.getItems()).single;
      await schedule.save(
        original.copyWith(code: 'BB', employerName: 'New shop'),
      );
      const service = ScheduleBackupRestoreService();
      const pass = 'fixture-recovery-example';
      final bytes = await service.createBackup(db, passphrase: pass);
      final backup = await const ScheduleBackupCodec().decode(
        bytes,
        passphrase: pass,
      );
      expect(backup.occurrenceCoworkers.single.rosterCode, 'WX');
      expect(backup.occurrenceCoworkers.single.coworkers, [_name]);
      final fresh = ScheduleDatabase.forTesting(NativeDatabase.memory());
      addTearDown(fresh.close);
      for (final replace in [true, false]) {
        await service.restore(fresh, backup, replaceExisting: replace);
        final restored = await WorkOccurrenceCoworkerRepository(fresh).getAll();
        expect(restored.single.employerName, _employer);
        expect(restored.single.historical, isTrue);
        expect(restored.single.matchesCurrentScope, isFalse);
        expect(restored.single.coworkers, [_name]);
        expect((await ScheduleRepository(fresh).getItems()).single.code, 'BB');
      }
      expect((await links.getAll()).single.rosterCode, 'WX');
    },
  );

  test('a moved shift keeps the old date as history and still rejects active mismatches', () async {
    await seed(enriched: false);
    final current = (await schedule.getItems()).single;
    final moved = ScheduleItem(
      id: current.id,
      kind: current.kind,
      title: current.title,
      startDate: _date.addDays(2),
      code: current.code,
      employerName: current.employerName,
      intervals: current.intervals,
    );
    await schedule.save(moved);
    const service = ScheduleBackupRestoreService();
    const pass = 'example-recovery-test';
    final bytes = await service.createBackup(db, passphrase: pass);
    final backup = await const ScheduleBackupCodec().decode(
      bytes,
      passphrase: pass,
    );
    expect(backup.occurrenceCoworkers.single.historical, isTrue);
    expect(backup.occurrenceCoworkers.single.occurrenceDate, _date);
    expect(backup.items.single.startDate, moved.startDate);
    await service.restore(db, backup, replaceExisting: true);
    expect((await links.getAll()).single.historical, isTrue);
    expect(await links.getForOccurrence(_id, moved.startDate), isNull);
    await expectLater(
      links.restoreItems([
        WorkOccurrenceCoworkers(
          shiftItemId: _id,
          occurrenceDate: _date,
          rosterCode: 'WX',
          employerName: _employer,
          coworkers: const ['Other person'],
        ),
      ], replaceExisting: false),
      throwsFormatException,
    );
    expect((await links.getAll()).single.coworkers, [_name]);
  });

  test('dated roles retain history and overlapping replacements require resolution', () async {
    final legend = WorkCodeLegendRepository(db);
    WorkCodeLegend dated(String id, CivilDate date, {AssignmentRole? role}) =>
        WorkCodeLegend(
          id: id,
          employer: _employer,
          code: 'WK',
          assignmentRole: role,
          effectiveStartDate: date,
          effectiveEndDate: date,
          startMinute: 540,
          endMinute: 960,
          flightIds: const ['T1'],
        );
    await legend.save(dated('first', _date, role: _role));
    Future<ScheduleImportResult> apply(WorkCodeLegend next) =>
        schedule.applyRosterImport(
          eventItems: const [],
          coworkerUpdates: const [],
          codeDefinitions: [next],
          replaceExisting: true,
        );
    await apply(dated('later', _date.addDays(1)));
    await expectLater(apply(dated('overlap', _date)), throwsFormatException);
    final saved = await legend.getItems();
    expect(saved.length, 2);
    expect(
      saved.singleWhere((record) => record.id == 'first').assignmentRole,
      _role,
    );
  });

  test('v15 protects linked evidence and role metadata through encrypted replace and merge', () async {
    await seed();
    const codec = ScheduleBackupCodec();
    const pass = 'synthetic-team-passphrase';
    const restore = ScheduleBackupRestoreService();
    final bytes = await codec.encode(
      await schedule.getItems(),
      passphrase: pass,
      occurrenceCoworkers: await links.getAll(),
      workCodeLegends: [
        WorkCodeLegend(
          id: 'def-w',
          employer: _employer,
          code: 'WK',
          assignmentRole: _role,
          effectiveStartDate: _date,
          effectiveEndDate: _date,
          startMinute: 540,
          endMinute: 960,
          flightIds: const ['T1', 'T2'],
        ),
      ],
    );
    expect(jsonDecode(utf8.decode(bytes))['version'], 15);
    expect(utf8.decode(bytes), isNot(contains(_name)));
    final backup = await codec.decode(bytes, passphrase: pass);
    expect(backup.workCodeLegends.single.assignmentRole, _role);
    await db.resetLocalData();
    for (final replace in [true, false]) {
      await restore.restore(db, backup, replaceExisting: replace);
      expect((await links.getAll()).single.associations, [_evidence()]);
    }
    WorkOccurrenceCoworkers entry(List<RosterAssociation> data) =>
        WorkOccurrenceCoworkers(
          shiftItemId: _id,
          occurrenceDate: _date,
          rosterCode: 'WX',
          employerName: _employer,
          coworkers: const [_name],
          associations: data,
        );
    await links.restoreItems([entry([])], replaceExisting: false);
    await expectLater(
      links.restoreItems([
        entry([_evidence(key: 'other-key')]),
      ], replaceExisting: false),
      throwsFormatException,
    );
    expect((await links.getAll()).single.associations, [_evidence()]);
  });
}
