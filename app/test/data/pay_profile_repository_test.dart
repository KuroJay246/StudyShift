import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/data/hour_evidence_repository.dart';
import 'package:shift_study/data/pay_profile_repository.dart';
import 'package:shift_study/data/schedule_backup.dart';
import 'package:shift_study/data/schedule_backup_restore_service.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/data/schedule_repository.dart';
import 'package:shift_study/domain/hour_evidence.dart';
import 'package:shift_study/domain/pay_profile.dart';
import 'package:shift_study/domain/schedule.dart';

const _date = CivilDate(2032, 4, 7);
final _at = DateTime.utc(2032, 4, 7, 8);
const _service = ScheduleBackupRestoreService();
const _codec = ScheduleBackupCodec();
const _passphrase = 'synthetic-profiles-backup';

PayProfile _draft({
  String employer = 'Workshop A',
  String hourly = '17.203',
  int revision = 1,
  CivilDate effective = _date,
}) => PayProfile(
  id: 'profile-a',
  revision: revision,
  state: ProfileState.draft,
  employer: employer,
  contract: 'Weekday',
  currency: 'EUR',
  zone: 'UTC',
  effective: effective,
  createdAt: _at,
  evidence: const {PayRule.hourly: RuleConfidence.reported},
  hourly: hourly,
);

ScheduleItem _shift({String title = 'Example work'}) => ScheduleItem(
  id: 'work-a',
  kind: ScheduleKind.work,
  title: title,
  employerName: 'Workshop A',
  startDate: _date,
  intervals: [EventInterval.sameDay(startMinute: 510, endMinute: 720)],
);

PayAssignment _pin({
  int profileRevision = 2,
  int revision = 1,
  String employer = 'Workshop A',
}) => PayAssignment(
  link: occurrenceLink('work-a', _date),
  date: _date,
  employer: employer,
  profileId: 'profile-a',
  profileRevision: profileRevision,
  revision: revision,
);

void main() {
  late ScheduleDatabase db;
  late PayProfileRepository repo;
  late File file;
  ScheduleDatabase open() => ScheduleDatabase.forTesting(NativeDatabase(file));
  setUp(() async {
    final temp = await Directory.systemTemp.createTemp('synthetic-profiles-');
    file = File('${temp.path}/example.sqlite');
    db = open();
    repo = PayProfileRepository(db, clock: () => _at);
    await ScheduleRepository(db).save(_shift());
  });
  tearDown(() async {
    await db.close();
    await file.parent.delete(recursive: true);
  });

  Future<void> activate() async {
    final draft = _draft();
    await repo.save(draft);
    await repo.save(draft.transition(ProfileState.active, _at));
  }

  test('v34 upgrade, reopen and reset preserve the intended records', () async {
    final evidence = HourDocument(
      id: 'document-a',
      revision: 1,
      employer: 'Workshop A',
      start: _date,
      end: _date,
      source: EvidenceSource.personal,
      status: EvidenceStatus.recorded,
      lines: [
        HourLine(
          id: 'line-a',
          category: HourCategory.regular,
          unit: HourUnit.worked,
          quantity: HourQuantity.decimal('3.50'),
        ),
      ],
    );
    await HourEvidenceRepository(db).save(evidence);
    await db.setPreference('only-local', 'unchanged');
    await db.customStatement('DROP TABLE pay_assignment_rows');
    await db.customStatement('DROP TABLE pay_profile_rows');
    await db.customStatement('PRAGMA user_version = 34');
    await db.close();
    db = open();
    repo = PayProfileRepository(db, clock: () => _at);
    expect(await repo.profiles(), isEmpty);
    expect(await repo.assignments(), isEmpty);
    await activate();
    await repo.assign(_pin());
    await db.close();
    db = open();
    repo = PayProfileRepository(db, clock: () => _at);
    expect((await repo.profiles()).length, 2);
    expect((await repo.assignments()).single.toJson(), _pin().toJson());
    expect(
      (await HourEvidenceRepository(db).getAll()).single.toJson(),
      evidence.toJson(),
    );
    expect((await db.getPreferences())['only-local'], 'unchanged');
    expect(
      ScheduleBackupCodec.eventContentsMatch(
        (await ScheduleRepository(db).getItems()).single,
        _shift(),
      ),
      isTrue,
    );
    expect(await db.customSelect('PRAGMA foreign_key_check').get(), isEmpty);
    final backup = await _codec.decode(
      await _service.createBackup(db, passphrase: _passphrase),
      passphrase: _passphrase,
    );
    expect(backup.hourDocuments.single.toJson(), evidence.toJson());
    expect(backup.preferences, isEmpty);
    await db.resetLocalData();
    expect(await repo.profiles(), isEmpty);
    expect(await repo.assignments(), isEmpty);
  });

  test('reject mismatched scope, forked edits, draft pins and retroactive activation', () async {
    final draft = _draft();
    await repo.save(draft);
    await repo.save(draft);
    await expectLater(repo.save(_draft(hourly: '19')), throwsFormatException);
    await expectLater(
      repo.save(_draft(employer: 'Workshop B', revision: 2)),
      throwsFormatException,
    );
    await expectLater(
      repo.assign(_pin(profileRevision: 1)),
      throwsFormatException,
    );
    expect(
      () => draft.transition(
        ProfileState.active,
        _at.add(const Duration(days: 1)),
      ),
      throwsFormatException,
    );
    final tomorrow = PayProfileRepository(
      db,
      clock: () => _at.add(const Duration(days: 1)),
    );
    await expectLater(
      tomorrow.save(draft.transition(ProfileState.active, _at)),
      throwsFormatException,
    );
    await repo.save(draft.transition(ProfileState.active, _at));
    await expectLater(
      repo.assign(_pin(employer: 'Workshop B')),
      throwsFormatException,
    );
    await repo.assign(_pin());
    await repo.assign(_pin());
    await repo.assign(_pin(revision: 2));
    await expectLater(repo.assign(_pin(revision: 4)), throwsFormatException);
    expect((await repo.assignments()).map((a) => a.revision), [1, 2]);
    expect((await repo.profiles()).length, 2);
  });

  test(
    'pin scope survives a revision and never rebinds on conflicting merge',
    () async {
      await activate();
      await repo.assign(_pin());
      final next = _draft(
        revision: 3,
        effective: _date.addDays(1),
        hourly: '23',
      );
      await repo.save(next);
      await repo.save(next.transition(ProfileState.active, _at));
      await expectLater(
        repo.assign(_pin(revision: 2, profileRevision: 4)),
        throwsFormatException,
      );
      final backup = ScheduleBackup(
        createdAt: _at,
        items: [_shift()],
        payProfiles: await repo.profiles(),
        payAssignments: await repo.assignments(),
      );
      await db.resetLocalData();
      await ScheduleRepository(db).save(_shift(title: 'Other work'));
      await expectLater(
        _service.restore(db, backup, replaceExisting: false),
        throwsFormatException,
      );
      expect(await repo.profiles(), isEmpty);
      expect(await repo.assignments(), isEmpty);
      await _service.restore(db, backup, replaceExisting: true);
      expect((await repo.assignments()).single.profileRevision, 2);
      expect((await repo.profiles()).last.revision, 4);
      await ScheduleRepository(db).delete('work-a');
      await expectLater(repo.assign(_pin(revision: 2)), throwsFormatException);
      expect((await repo.assignments()).single.revision, 1);
    },
  );

  test('encrypted restore preserves outside tracking only where opted in', () async {
    await activate();
    final legacy = {
      ..._pin().toJson(),
      'kind': AssignmentKind.ordinary.name,
      'breakKind': BreakKind.net.name,
    };
    expect(legacy, isNot(contains('trackOutside')));
    final optedIn = {...legacy, 'revision': 2, 'trackOutside': true};
    await repo.assign(PayAssignment.fromJson(legacy));
    await repo.assign(PayAssignment.fromJson(optedIn));

    final bytes = await _service.createBackup(db, passphrase: _passphrase);
    expect(utf8.decode(bytes), isNot(contains('trackOutside')));
    final backup = await _codec.decode(bytes, passphrase: _passphrase);
    await db.resetLocalData();
    await _service.restore(db, backup, replaceExisting: true);

    final restored = await repo.assignments();
    expect(restored.map((a) => a.trackOutside), [false, true]);
    expect(restored.map((a) => a.toJson()), [legacy, optedIn]);
  });

  test('encrypted v14, archive, merge twice, legacy restore and failed merge are safe', () async {
    await activate();
    await repo.assign(_pin());
    final active = (await repo.profiles()).last;
    await repo.save(active.transition(ProfileState.archived, _at));
    final bytes = await _service.createBackup(db, passphrase: _passphrase);
    expect(jsonDecode(utf8.decode(bytes))['version'], 14);
    expect(utf8.decode(bytes), isNot(contains('Workshop A')));
    final backup = await _codec.decode(bytes, passphrase: _passphrase);
    final expected = (await repo.profiles()).map((p) => p.toJson()).toList();
    await db.resetLocalData();
    for (final replace in [true, false, false]) {
      await _service.restore(db, backup, replaceExisting: replace);
      expect((await repo.profiles()).map((p) => p.toJson()), expected);
      expect((await repo.assignments()).single.toJson(), _pin().toJson());
    }
    final old = await _codec.decode(
      await _codec.encode([], passphrase: _passphrase),
      passphrase: _passphrase,
    );
    await _service.restore(db, old, replaceExisting: true);
    expect((await repo.profiles()).map((p) => p.toJson()), expected);
    expect((await repo.assignments()).single.toJson(), _pin().toJson());
    await db.resetLocalData();
    await repo.save(_draft(hourly: '21.007'));
    await expectLater(
      _service.restore(db, backup, replaceExisting: false),
      throwsFormatException,
    );
    expect(await ScheduleRepository(db).getItems(), isEmpty);
    expect((await repo.profiles()).single.hourly, '21.007');
    expect(await repo.assignments(), isEmpty);
  });
}
