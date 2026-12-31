import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/data/hour_evidence_repository.dart';
import 'package:shift_study/data/schedule_backup.dart';
import 'package:shift_study/data/schedule_backup_restore_service.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/data/schedule_repository.dart';
import 'package:shift_study/domain/hour_evidence.dart';
import 'package:shift_study/domain/schedule.dart';
import 'package:shift_study/domain/work_session.dart';

const date = CivilDate(2030, 1, 8);
const passphrase = 'synthetic-evidence-backup';
const codec = ScheduleBackupCodec();
const restoreService = ScheduleBackupRestoreService();

HourDocument document(
  String id, {
  int revision = 1,
  bool statement = false,
  String employer = 'Employer A',
  String amount = '4.25',
  String? standaloneId,
}) => HourDocument(
  id: id,
  revision: revision,
  employer: employer,
  start: date,
  end: date.addDays(6),
  source: statement ? EvidenceSource.statement : EvidenceSource.personal,
  status: EvidenceStatus.recorded,
  provider: statement ? 'Example provider' : '',
  reference: 'Example reference',
  note: 'Example note',
  issued: statement ? date.addDays(7) : null,
  partial: statement,
  lines: [
    HourLine(
      id: 'line-$id',
      category: HourCategory.regular,
      unit: HourUnit.worked,
      quantity: HourQuantity.decimal(amount),
      date: date,
      link: standaloneId == null
          ? occurrenceLink('example-shift', date)
          : sessionLink(standaloneId),
      label: 'Example label',
      rate: '1.5',
      note: 'Example line',
      review: HourReview(
        status: ReviewStatus.reviewed,
        snapshot: 'synthetic-snapshot',
        note: 'Reviewed locally',
        date: date,
      ),
    ),
  ],
);

List<Object> contents(List<HourDocument> history) => [
  for (final entry in history) entry.toJson(),
];

void main() {
  late ScheduleDatabase db;
  late HourEvidenceRepository repo;
  late File file;
  setUp(() async {
    final temp = await Directory.systemTemp.createTemp('hour-test-');
    file = File('${temp.path}/example.sqlite');
    db = ScheduleDatabase.forTesting(NativeDatabase(file));
    repo = HourEvidenceRepository(db);
  });
  tearDown(() async {
    await db.close();
    await file.parent.delete(recursive: true);
  });

  test(
    'M1/M2: restart retains revisions, removal needs current revision',
    () async {
      final first = document('manual');
      final next = document('manual', revision: 2, amount: '5');
      await Future.wait([repo.save(first), repo.save(first)]);
      await repo.save(next);
      await repo.save(next);
      await expectLater(
        repo.save(document('manual', amount: '3')),
        throwsStateError,
      );
      await expectLater(
        repo.save(document('manual', revision: 4)),
        throwsStateError,
      );
      await db.close();
      db = ScheduleDatabase.forTesting(NativeDatabase(file));
      final saved = HourEvidenceRepository(db);
      expect(contents(await saved.getAll()), contents([next]));
      expect(
        contents(await saved.getAll(includeHistory: true)),
        contents([first, next]),
      );
      await expectLater(saved.remove('manual', 1), throwsStateError);
      await saved.remove('manual', 2);
      expect(await saved.getAll(includeHistory: true), isEmpty);
    },
  );

  test(
    'M2: duplicate statement, overlapping period and manual identity differ',
    () async {
      await repo.save(document('manual-a'));
      await repo.save(document('manual-b'));
      await repo.save(document('one', statement: true));
      await repo.save(
        document('other', statement: true, employer: 'Employer B'),
      );
      await expectLater(
        repo.save(document('duplicate', statement: true), allowOverlap: true),
        throwsA(isA<DuplicateStatementException>()),
      );
      final overlap = document('overlap', statement: true, amount: '3');
      await expectLater(
        repo.save(overlap),
        throwsA(isA<StatementOverlapException>()),
      );
      await repo.save(overlap, allowOverlap: true);
      expect(await repo.getAll(), hasLength(5));
      final deliberate = await repo.getAll(includeHistory: true);
      final backup = ScheduleBackup(
        createdAt: DateTime.utc(2030, 1, 9),
        items: const [],
        hourDocuments: deliberate,
      );
      await db.resetLocalData();
      await restoreService.restore(db, backup, replaceExisting: false);
      await restoreService.restore(db, backup, replaceExisting: false);
      expect(contents(await repo.getAll()), contents(deliberate));
      final conflicting = ScheduleBackup(
        createdAt: DateTime.utc(2030, 1, 9),
        items: const [],
        hourDocuments: [document('unexpected', statement: true, amount: '8')],
      );
      await expectLater(
        restoreService.restore(db, conflicting, replaceExisting: false),
        throwsFormatException,
      );
      expect(contents(await repo.getAll()), contents(deliberate));
    },
  );

  test(
    'D1: encrypted history, links, merge, legacy replace and reset',
    () async {
      final first = document('manual');
      final next = document('manual', revision: 2, amount: '7.50');
      final statement = document('statement', statement: true);
      final history = [first, next, statement];
      for (final entry in history) {
        await repo.save(entry);
      }
      final bytes = await restoreService.createBackup(
        db,
        passphrase: passphrase,
      );
      await db.resetLocalData();
      expect(jsonDecode(utf8.decode(bytes))['version'], 13);
      final backup = await codec.decode(bytes, passphrase: passphrase);
      expect(contents(backup.hourDocuments), contents(history));
      expect(backup.preferences, isEmpty);
      await db.setPreference('synthetic', 'unchanged');
      for (final replace in [false, false, true]) {
        await restoreService.restore(db, backup, replaceExisting: replace);
        expect(
          contents(await repo.getAll(includeHistory: true)),
          contents(history),
        );
      }
      final legacy = await codec.decode(
        await codec.encode([], passphrase: passphrase),
        passphrase: passphrase,
      );
      await restoreService.restore(db, legacy, replaceExisting: true);
      expect(
        contents(await repo.getAll(includeHistory: true)),
        contents(history),
      );
      expect((await db.getPreferences())['synthetic'], 'unchanged');
      await db.resetLocalData();
      expect(await repo.getAll(includeHistory: true), isEmpty);
    },
  );

  test('merge rejects evidence linked to a different local shift with the same identity', () async {
    final schedule = ScheduleRepository(db);
    ScheduleItem shift(int start) => ScheduleItem(
      id: 'example-shift',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.shift,
      employerName: 'Employer A',
      title: 'Workshop',
      startDate: date,
      intervals: [
        EventInterval.sameDay(startMinute: start, endMinute: start + 120),
      ],
    );
    final local = shift(480);
    final changed = shift(720);
    final evidence = document('statement', statement: true);
    final backup = ScheduleBackup(
      createdAt: DateTime.utc(2030, 1, 9),
      items: [changed],
      hourDocuments: [evidence],
    );
    await schedule.save(local);
    await expectLater(
      restoreService.restore(db, backup, replaceExisting: false),
      throwsFormatException,
    );
    expect(
      (await schedule.getItems()).single.intervals.single.startMinute,
      480,
    );
    expect(await repo.getAll(), isEmpty);

    // Explicit replacement and an exact replay retain the original link.
    await restoreService.restore(db, backup, replaceExisting: true);
    await restoreService.restore(db, backup, replaceExisting: false);
    expect(
      (await schedule.getItems()).single.intervals.single.startMinute,
      720,
    );
    expect(contents(await repo.getAll()), contents([evidence]));
  });

  test('merge keeps a dangling manual link from silently rebinding', () async {
    final manual = document('manual');
    await repo.save(manual);
    final item = ScheduleItem(
      id: 'example-shift',
      kind: ScheduleKind.work,
      workCategory: WorkCategory.shift,
      employerName: 'Employer A',
      title: 'Workshop',
      startDate: date,
      intervals: [EventInterval.sameDay(startMinute: 480, endMinute: 600)],
    );
    ScheduleBackup incoming(ScheduleItem source) =>
        ScheduleBackup(createdAt: DateTime.utc(2030, 1, 9), items: [source]);
    await expectLater(
      restoreService.restore(db, incoming(item), replaceExisting: false),
      throwsFormatException,
    );
    final schedule = ScheduleRepository(db);
    expect(await schedule.getItems(), isEmpty);
    await restoreService.restore(
      db,
      incoming(item.copyWith(employerName: 'Employer B')),
      replaceExisting: false,
    );
    expect((await schedule.getItems()).single.employerName, 'Employer B');
    expect(contents(await repo.getAll()), contents([manual]));
  });

  test('standalone evidence cannot claim a missing session on merge', () async {
    final session = WorkSession(
      id: 'separate',
      title: 'Workshop',
      employerName: 'Employer A',
      occurrenceDate: date,
      category: WorkCategory.shift,
      intervals: [WorkSessionInterval(startedAt: DateTime.utc(2030, 1, 8, 10))],
    );
    final manual = document('manual', standaloneId: session.id);
    ScheduleBackup incoming({required bool withSession}) => ScheduleBackup(
      createdAt: DateTime.utc(2030, 1, 8),
      items: const [],
      workSessions: [if (withSession) session],
      hourDocuments: [manual],
    );
    await restoreService.restore(
      db,
      incoming(withSession: true),
      replaceExisting: false,
    );
    await repo.remove(manual.id, 1);
    await expectLater(
      restoreService.restore(
        db,
        incoming(withSession: false),
        replaceExisting: false,
      ),
      throwsFormatException,
    );
    expect(await repo.getAll(), isEmpty);
    await restoreService.restore(
      db,
      incoming(withSession: true),
      replaceExisting: false,
    );
    expect(contents(await repo.getAll()), contents([manual]));
  });

  test(
    'D2: divergent evidence rolls back schedule changes and preserves history',
    () async {
      final original = document('saved');
      await repo.save(original);
      final backup = ScheduleBackup(
        createdAt: DateTime.utc(2030, 1, 15),
        items: [
          ScheduleItem(
            id: 'new',
            kind: ScheduleKind.personal,
            title: 'Example',
            startDate: date,
            intervals: const [],
            allDay: true,
          ),
        ],
        hourDocuments: [document('saved', amount: '6')],
      );
      await expectLater(
        restoreService.restore(db, backup, replaceExisting: false),
        throwsFormatException,
      );
      expect(await ScheduleRepository(db).getItems(), isEmpty);
      expect(contents(await repo.getAll()), contents([original]));
      await db.customStatement('''
      CREATE TRIGGER fail_hour_write BEFORE INSERT ON hour_document_rows
      BEGIN SELECT RAISE(ABORT, 'synthetic interruption'); END
    ''');
      await expectLater(
        restoreService.restore(db, backup, replaceExisting: true),
        throwsA(
          predicate(
            (error) => error.toString().contains('synthetic interruption'),
          ),
        ),
      );
      expect(await ScheduleRepository(db).getItems(), isEmpty);
      expect(contents(await repo.getAll()), contents([original]));
      await expectLater(
        codec.encode(
          [],
          passphrase: passphrase,
          hourDocuments: [document('bad', revision: 2)],
        ),
        throwsFormatException,
      );
    },
  );
}
