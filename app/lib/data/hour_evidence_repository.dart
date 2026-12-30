import 'dart:convert';

import 'package:drift/drift.dart' show Variable;

import '../domain/hour_evidence.dart';
import 'schedule_database.dart';

class StatementOverlapException extends FormatException {
  const StatementOverlapException()
    : super(
        'Another statement covers these dates. Confirm the overlap to save both.',
      );
}

class DuplicateStatementException extends FormatException {
  const DuplicateStatementException()
    : super('This statement is already saved.');
}

/// Independent transcriptions and their immutable revisions. No schedule
/// mutation, pay projection or automatic linking happens in this repository.
class HourEvidenceRepository {
  const HourEvidenceRepository(this._db);

  final ScheduleDatabase _db;
  static const _conflict = FormatException(
    'These hour records conflict with saved revisions. Nothing was restored.',
  );

  Future<List<HourDocument>> getAll({bool includeHistory = false}) async {
    final rows = await _db.customSelect('''
      SELECT document_id, revision, payload FROM hour_document_rows AS r
      ${includeHistory ? '' : '''
        WHERE NOT EXISTS (
          SELECT 1 FROM hour_document_rows AS newer
          WHERE newer.document_id = r.document_id AND newer.revision > r.revision
        )
      '''}
      ORDER BY document_id, revision
    ''').get();
    final documents = <HourDocument>[];
    for (final row in rows) {
      try {
        final doc = HourDocument.fromJson(
          jsonDecode(row.read<String>('payload')) as Map<String, dynamic>,
        );
        doc.validate();
        if (doc.id != row.read<String>('document_id') ||
            doc.revision != row.read<int>('revision')) {
          throw const FormatException();
        }
        documents.add(doc);
      } on Object {
        throw const FormatException('A saved hour record could not be read.');
      }
    }
    return documents;
  }

  Future<void> _insert(HourDocument doc) => _db.customStatement(
    'INSERT INTO hour_document_rows (document_id, revision, payload) VALUES (?, ?, ?)',
    [doc.id, doc.revision, jsonEncode(doc.toJson())],
  );

  Future<void> save(HourDocument doc, {bool allowOverlap = false}) =>
      _db.transaction(() async {
        doc.validate();
        final current = await getAll();
        HourDocument? previous;
        for (final other in current) {
          if (other.id == doc.id) previous = other;
        }
        if (previous != null && doc.revision <= previous.revision) {
          final stored = await _db
              .customSelect(
                'SELECT payload FROM hour_document_rows WHERE document_id = ? AND revision = ?',
                variables: [
                  Variable.withString(doc.id),
                  Variable.withInt(doc.revision),
                ],
              )
              .getSingleOrNull();
          if (stored?.read<String>('payload') == jsonEncode(doc.toJson())) {
            return;
          }
        }
        if (doc.revision != (previous?.revision ?? 0) + 1 ||
            (previous != null && previous.isStatement != doc.isStatement)) {
          throw StateError('This record has changed. Reopen it before saving.');
        }
        if (doc.isStatement) {
          var needsConfirmation = false;
          final key = doc.duplicateKey;
          for (final other in current) {
            if (other.id == doc.id ||
                !other.isStatement ||
                other.employer.trim() != doc.employer.trim()) {
              continue;
            }
            if (key == other.duplicateKey) {
              throw const DuplicateStatementException();
            }
            if (!allowOverlap &&
                _overlap(doc, other) &&
                (previous == null || !_sameScope(doc, previous))) {
              needsConfirmation = true;
            }
          }
          if (needsConfirmation) throw const StatementOverlapException();
        }
        await _insert(doc);
      });

  Future<void> remove(String id, int revision) => _db.transaction(() async {
    final row = await _db
        .customSelect(
          'SELECT MAX(revision) AS latest FROM hour_document_rows WHERE document_id = ?',
          variables: [Variable.withString(id)],
        )
        .getSingle();
    if (row.readNullable<int>('latest') != revision) {
      throw StateError('This record has changed. Reopen it before deleting.');
    }
    await _db.customStatement(
      'DELETE FROM hour_document_rows WHERE document_id = ?',
      [id],
    );
  });

  static bool _sameScope(HourDocument a, HourDocument b) =>
      a.employer.trim() == b.employer.trim() &&
      a.start == b.start &&
      a.end == b.end;

  static bool _overlap(HourDocument a, HourDocument b) =>
      a.start.compareTo(b.end) <= 0 && b.start.compareTo(a.end) <= 0;

  /// A backup must contain a complete, unbranched chain for each document.
  /// Only active statement revisions participate in duplicate detection.
  static Map<String, HourDocument> validateHistory(List<HourDocument> history) {
    final active = <String, HourDocument>{};
    final ordered = [...history]
      ..sort((a, b) => a.revision.compareTo(b.revision));
    for (final doc in ordered) {
      doc.validate();
      final previous = active[doc.id];
      if (doc.revision != (previous?.revision ?? 0) + 1 ||
          (previous != null && previous.isStatement != doc.isStatement)) {
        throw const FormatException(
          'Hour record history is incomplete or inconsistent.',
        );
      }
      active[doc.id] = doc;
    }
    final keys = <(String, String)>{};
    for (final doc in active.values.where((d) => d.isStatement)) {
      if (!keys.add((doc.employer.trim(), doc.duplicateKey))) throw _conflict;
    }
    return active;
  }

  Future<void> restoreItems(
    List<HourDocument> history, {
    required bool replaceExisting,
  }) async {
    // Backups created before evidence support have no authority to erase it.
    if (history.isEmpty) return;
    final incoming = validateHistory(history);
    await _db.transaction(() async {
      if (replaceExisting) {
        await _db.customStatement('DELETE FROM hour_document_rows');
        for (final doc in history) {
          await _insert(doc);
        }
        return;
      }
      final local = await getAll(includeHistory: true);
      final saved = validateHistory(local);
      final byRevision = {for (final d in local) (d.id, d.revision): d};
      final additions = <HourDocument>[];
      for (final doc in history) {
        final existing = byRevision[(doc.id, doc.revision)];
        if (existing == null) {
          additions.add(doc);
        } else if (jsonEncode(existing.toJson()) != jsonEncode(doc.toJson())) {
          throw _conflict;
        }
      }
      final merged = validateHistory([...local, ...additions]);
      // Existing intentional overlaps can round-trip. Never create a new
      // overlap by combining separate histories during a merge.
      for (final doc in incoming.values.where((d) => d.isStatement)) {
        if (saved[doc.id] case final old?) {
          if (doc.revision <= old.revision || _sameScope(doc, old)) continue;
        }
        for (final other in saved.values) {
          if (!other.isStatement || other.id == doc.id) continue;
          final active = merged[other.id]!;
          if (doc.employer.trim() != active.employer.trim() ||
              !_overlap(doc, active)) {
            continue;
          }
          final counterpart = incoming[other.id];
          if (counterpart == null || !_sameScope(counterpart, active)) {
            throw _conflict;
          }
        }
      }
      for (final doc in additions) {
        await _insert(doc);
      }
    });
  }
}
