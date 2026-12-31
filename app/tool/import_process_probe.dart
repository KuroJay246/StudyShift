// Run only through tool/test-import-process.py. Never point at application data.
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/data/schedule_database.dart';
import 'package:shift_study/data/schedule_import_history_repository.dart';
import 'package:shift_study/data/schedule_repository.dart';
import 'package:shift_study/domain/schedule.dart';

const token = '0123456789abcdef0123456789abcdef';

class InterruptedImport extends ScheduleRepository {
  const InterruptedImport(super.database, this.marker);
  final File marker;

  @override
  Future<void> save(ScheduleItem item) async {
    await super.save(item);
    if (item.id == 'incoming') {
      expect(await wasImportDraftCommitted(token), isTrue);
      expect((await getItems()).length, 2);
      marker.writeAsStringSync('inside', flush: true);
      exit(79);
    }
  }
}

void main() {
  test('file-backed roster import process boundary', () async {
    final root = Directory(Platform.environment['STUDYSHIFT_IMPORT_PROBE']!);
    final stage = Platform.environment['STUDYSHIFT_IMPORT_STAGE']!;
    expect(root.parent.absolute.path, Directory.systemTemp.absolute.path);
    expect(root.uri.pathSegments.where((s) => s.startsWith('ss79-probe-')), isNotEmpty);
    final marker = File('${root.path}/stage');
    final file = File('${root.path}/synthetic.sqlite');
    if (stage == 'inside') expect(file.existsSync(), isFalse);
    final db = ScheduleDatabase.forTesting(NativeDatabase(file));
    final repo = ScheduleRepository(db);
    final history = ScheduleImportHistoryRepository(db);
    ScheduleItem item(String id) => ScheduleItem(
      id: id, kind: ScheduleKind.work, title: 'Synthetic duty',
      startDate: CivilDate(2034, 3, id == 'original' ? 1 : 2),
      intervals: [EventInterval.sameDay(startMinute: 480, endMinute: 600)],
      importProvenance: ScheduleImportProvenance(
        format: 'csv-roster-table', uid: 'roster-cell-$id',
        sourceName: 'synthetic.csv', sourceText: 'Roster cell T7',
        importedAt: DateTime.utc(2034, 2),
      ),
    );
    Future<ScheduleImportResult> save(ScheduleRepository target) =>
        target.applyRosterImport(
          draftId: token, eventItems: [item('incoming')],
          reviewedItems: const {'incoming': null}, coworkerUpdates: const [],
          replaceExisting: false,
          historyDraft: ScheduleImportHistoryDraft(
            sourceType: ScheduleImportSourceType.csv, parserVersion: '1',
            proposedCount: 1, rejectedCount: 0, skippedCount: 0,
            warningsCount: 0, importedAt: DateTime.utc(2034, 2),
          ),
        );
    if (stage == 'inside') {
      await repo.save(item('original'));
      await save(InterruptedImport(db, marker));
      fail('Expected process termination in the transaction');
    }
    if (stage == 'committed') {
      expect((await repo.getItems()).single.id, 'original');
      expect(await history.getEntries(), isEmpty);
      expect(await repo.wasImportDraftCommitted(token), isFalse);
      expect((await save(repo)).inserted, 1);
      marker.writeAsStringSync('committed', flush: true);
      exit(79);
    }
    expect(stage, 'reopen');
    expect(await repo.wasImportDraftCommitted(token), isTrue);
    await expectLater(save(repo), throwsFormatException);
    expect((await history.getEntries()).single.acceptedCount, 1);
    expect((await repo.getItems()).map((i) => i.id), unorderedEquals(['original', 'incoming']));
    await db.close();
    marker.writeAsStringSync('reopen', flush: true);
  });
}
