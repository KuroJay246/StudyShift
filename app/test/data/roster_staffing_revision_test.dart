import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/data/roster_grid_selection_resolver.dart';
import 'package:shift_study/data/roster_staffing_revision.dart';
import 'package:shift_study/domain/schedule.dart';

void main() {
  RosterGridSelectionCell cell(int day, String code, {bool review = false}) =>
      RosterGridSelectionCell(
        date: DateTime.utc(2035, 4, day),
        rawCode: code,
        needsReview: review,
      );
  RosterStaffingSnapshot roster(
    Map<String, List<RosterGridSelectionCell>> rows, {
    String employer = 'shop',
    String department = 'packing',
  }) => RosterStaffingSnapshot(
    employer: employer,
    department: department,
    rows: rows,
    isStaffed: (_, code) => switch (code) {
      'D' || 'N' || 'S' => true,
      'OFF' || 'LEAVE' => false,
      _ => null,
    },
  );

  test('five revised cells affect one person and three staffed groups', () {
    final shared = {
      for (var i = 0; i < 7; i++)
        'key-$i': [
          cell(1, 'D'),
          cell(1, 'D'),
          cell(2, 'N'),
          if (i < 4) cell(4, 'S'),
        ],
    };
    final revised = roster({
      ...shared,
      'changed': [for (var i = 1; i <= 5; i++) cell(i, 'LEAVE')],
    });
    final diff = compareRosterStaffing(
      previous: roster({
        ...shared,
        'changed': [
          cell(1, 'D'),
          cell(2, 'N'),
          cell(3, 'OFF'),
          cell(4, 'S'),
          cell(5, 'OFF'),
        ],
      }),
      revised: revised,
    );
    expect(diff.unresolved, isEmpty);
    expect(diff.changes, hasLength(5));
    expect(diff.changes.keys.map((key) => key.personId).toSet(), {'changed'});
    expect(diff.counts, {
      (date: const CivilDate(2035, 4, 1), code: 'D'): (before: 8, after: 7),
      (date: const CivilDate(2035, 4, 2), code: 'N'): (before: 8, after: 7),
      (date: const CivilDate(2035, 4, 4), code: 'S'): (before: 5, after: 4),
    });
    expect(
      compareRosterStaffing(previous: revised, revised: revised).changes,
      isEmpty,
    );
  });

  test(
    'missing, conflicting, unreviewed and unknown cells never imply departures',
    () {
      final diff = compareRosterStaffing(
        previous: roster({
          'k': [for (var i = 1; i <= 5; i++) cell(i, 'D')],
        }),
        revised: roster({
          'k': [
            cell(1, 'D'),
            cell(1, 'N'),
            cell(1, 'D'),
            cell(2, 'OFF', review: true),
            cell(3, ''),
            cell(4, '?'),
          ],
        }),
      );
      expect(diff.unresolved, hasLength(5));
      expect(diff.changes, isEmpty);
      expect(diff.counts, isEmpty);
    },
  );

  test('reject mismatched scope and unresolved identity', () {
    for (final other in [
      roster({}, employer: 'other'),
      roster({}, department: 'other'),
      roster({
        '': [cell(1, 'D')],
      }),
    ]) {
      expect(
        () => compareRosterStaffing(previous: roster({}), revised: other),
        throwsFormatException,
      );
    }
  });
}
