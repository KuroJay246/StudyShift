import 'dart:convert';

import 'package:drift/drift.dart' show Variable;

import '../domain/hour_evidence.dart';
import '../domain/pay_profile.dart';
import '../domain/schedule.dart';
import '../domain/schedule_engine.dart';
import 'schedule_database.dart';
import 'schedule_repository.dart';
import 'work_session_repository.dart';

/// Append-only opt-in rules and explicit links. No writes to working time,
/// overtime adjustments, statements or application preferences.
class PayProfileRepository {
  const PayProfileRepository(this._db, {this.clock = DateTime.now});
  final ScheduleDatabase _db;
  final DateTime Function() clock;

  static const _conflict = FormatException(
    'Pay profile revisions conflict or are incomplete. Nothing was changed.',
  );

  Future<List<PayProfile>> profiles({String? id}) async {
    final rows = await _db
        .customSelect(
          'SELECT * FROM pay_profile_rows '
          '${id == null ? '' : 'WHERE profile_id = ? '}ORDER BY profile_id, revision',
          variables: [if (id != null) Variable.withString(id)],
        )
        .get();
    return rows
        .map((row) {
          final profile = PayProfile.fromJson(
            jsonDecode(row.read<String>('payload')) as Map<String, dynamic>,
          );
          profile.validate();
          if (profile.id != row.read<String>('profile_id') ||
              profile.revision != row.read<int>('revision')) {
            throw _conflict;
          }
          return profile;
        })
        .toList(growable: false);
  }

  Future<List<PayAssignment>> assignments({String? link}) async {
    final rows = await _db
        .customSelect(
          'SELECT * FROM pay_assignment_rows '
          '${link == null ? '' : 'WHERE link = ? '}ORDER BY link, revision',
          variables: [if (link != null) Variable.withString(link)],
        )
        .get();
    return rows
        .map((row) {
          final assignment = PayAssignment.fromJson(
            jsonDecode(row.read<String>('payload')) as Map<String, dynamic>,
          );
          assignment.validate();
          if (assignment.link != row.read<String>('link') ||
              assignment.revision != row.read<int>('revision') ||
              assignment.profileId != row.read<String>('profile_id') ||
              assignment.profileRevision != row.read<int>('profile_revision')) {
            throw _conflict;
          }
          return assignment;
        })
        .toList(growable: false);
  }

  Future<void> _insertProfile(PayProfile p) => _db.customStatement(
    'INSERT INTO pay_profile_rows (profile_id,revision,payload) VALUES (?,?,?)',
    [p.id, p.revision, jsonEncode(p.toJson())],
  );

  Future<void> _insertAssignment(PayAssignment a) => _db.customStatement(
    'INSERT INTO pay_assignment_rows (link,revision,profile_id,profile_revision,payload) VALUES (?,?,?,?,?)',
    [
      a.link,
      a.revision,
      a.profileId,
      a.profileRevision,
      jsonEncode(a.toJson()),
    ],
  );

  Future<void> save(PayProfile profile) => _db.transaction(() async {
    final history = await profiles(id: profile.id);
    if (history.isNotEmpty && _same(history.last.toJson(), profile.toJson())) {
      return;
    }
    validateHistory([...history, profile], const []);
    // Recheck inside the write transaction in case the confirmation dialog
    // remained open across midnight in the contract's time zone.
    if (profile.state != ProfileState.draft &&
        profile.localDate(profile.createdAt) !=
            profile.localDate(clock().toUtc())) {
      throw const FormatException(
        'The work date changed. Reopen this profile before confirming.',
      );
    }
    await _insertProfile(profile);
  });

  Future<void> assign(PayAssignment assignment) => _db.transaction(() async {
    final pins = await assignments(link: assignment.link);
    if (pins.isNotEmpty && _same(pins.last.toJson(), assignment.toJson())) {
      return;
    }
    final history = await profiles(id: assignment.profileId);
    validateHistory(history, [...pins, assignment]);
    if (pins.isEmpty &&
        effectivePayProfile(
              history,
              assignment.profileId,
              assignment.date,
            )?.revision !=
            assignment.profileRevision) {
      throw const FormatException(
        'Select the active profile for this work date.',
      );
    }
    if (!await _hasSource(assignment)) {
      throw const FormatException(
        'The source work has changed. Reopen it before saving.',
      );
    }
    await _insertAssignment(assignment);
  });

  Future<bool> _hasSource(PayAssignment a) async {
    if (a.link.startsWith('session:')) {
      final session = await WorkSessionRepository(_db)
          .getById(a.link.substring('session:'.length));
      return session != null &&
          session.scheduleItemId == null &&
          session.employerName?.trim() == a.employer &&
          session.occurrenceDate == a.date;
    }
    final matching = (await ScheduleRepository(_db).getItems()).where(
      (item) =>
          item.kind == ScheduleKind.work &&
          item.workCategory?.isAllDay == false &&
          item.employerName?.trim() == a.employer &&
          occurrenceLink(item.id, a.date) == a.link,
    );
    return const ScheduleEngine().expand(matching, a.date, a.date).isNotEmpty;
  }

  static bool _same(Object a, Object b) => jsonEncode(a) == jsonEncode(b);

  /// A pin may predate a later activation or archive. Preserve its exact
  /// reference on restore instead of resolving against today's revision.
  static void validateHistory(
    List<PayProfile> profiles,
    List<PayAssignment> assignments,
  ) {
    final latest = <String, PayProfile>{};
    final active = <String, PayProfile>{};
    final versions = <(String, int), PayProfile>{};
    final ordered = [...profiles]
      ..sort((a, b) => a.revision.compareTo(b.revision));
    for (final p in ordered) {
      p.validate();
      final prior = latest[p.id];
      final lastActive = active[p.id];
      if (p.revision != (prior?.revision ?? 0) + 1 ||
          (prior != null &&
              (prior.state == ProfileState.archived ||
                  prior.employer != p.employer ||
                  prior.contract != p.contract ||
                  prior.zone != p.zone ||
                  p.createdAt.isBefore(prior.createdAt)))) {
        throw _conflict;
      }
      if (p.state != ProfileState.draft) {
        if (prior == null ||
            !_same(
              prior.transition(p.state, p.createdAt).toJson(),
              p.toJson(),
            )) {
          throw _conflict;
        }
        if (p.state == ProfileState.active) {
          if (lastActive != null &&
              p.effective.compareTo(lastActive.effective) <= 0) {
            throw _conflict;
          }
          active[p.id] = p;
        }
      }
      latest[p.id] = p;
      versions[(p.id, p.revision)] = p;
    }
    final pins = <String, PayAssignment>{};
    final sorted = [...assignments]
      ..sort((a, b) => a.revision.compareTo(b.revision));
    for (final a in sorted) {
      a.validate();
      final prior = pins[a.link];
      final profile = versions[(a.profileId, a.profileRevision)];
      if (profile == null ||
          profile.state != ProfileState.active ||
          profile.employer != a.employer ||
          a.date.compareTo(profile.effective) < 0 ||
          a.revision != (prior?.revision ?? 0) + 1 ||
          (prior != null &&
              (prior.date != a.date ||
                  prior.profileId != a.profileId ||
                  prior.profileRevision != a.profileRevision))) {
        throw _conflict;
      }
      pins[a.link] = a;
    }
  }

  Future<void> restoreItems(
    List<PayProfile> profilesIn,
    List<PayAssignment> assignmentsIn, {
    required bool replaceExisting,
  }) async {
    if (profilesIn.isEmpty && assignmentsIn.isEmpty) return;
    validateHistory(profilesIn, assignmentsIn);
    await _db.transaction(() async {
      if (replaceExisting) {
        await _db.customStatement('DELETE FROM pay_assignment_rows');
        await _db.customStatement('DELETE FROM pay_profile_rows');
      }
      final stored = {for (final p in await profiles()) (p.id, p.revision): p};
      final pins = {
        for (final a in await assignments()) (a.link, a.revision): a,
      };
      for (final p in profilesIn) {
        final existing = stored[(p.id, p.revision)];
        if (existing == null) {
          await _insertProfile(p);
        } else if (!_same(p.toJson(), existing.toJson())) {
          throw _conflict;
        }
      }
      for (final a in assignmentsIn) {
        final existing = pins[(a.link, a.revision)];
        if (existing == null) {
          await _insertAssignment(a);
        } else if (!_same(a.toJson(), existing.toJson())) {
          throw _conflict;
        }
      }
    });
  }
}
