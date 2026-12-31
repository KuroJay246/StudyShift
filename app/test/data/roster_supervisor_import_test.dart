import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/data/roster_grid_import.dart';
import 'package:shift_study/data/roster_supervisor_import.dart';
import 'package:shift_study/domain/supervisor_profile.dart';

void main() {
  const parser = RosterSupervisorImportParser();

  test('reads only names inside positioned supervisor sections', () {
    final tokens = _tokens([
      (0.08, 0.10, 'PERMANENT'),
      (0.22, 0.10, 'SUPERVISORS'),
      (0.08, 0.15, 'Taylor'),
      (0.18, 0.15, 'Lead'),
      (0.08, 0.20, 'Jordan'),
      (0.18, 0.20, 'Manager'),
      (0.08, 0.30, 'ACTING'),
      (0.15, 0.30, 'SUPERVISORS'),
      (0.08, 0.35, 'Morgan'),
      (0.18, 0.35, 'Lead'),
      (0.08, 0.40, 'Casey'),
      (0.18, 0.40, 'Manager'),
      (0.08, 0.50, 'SHIFT'),
      (0.17, 0.50, 'LEGEND'),
      (0.08, 0.55, 'Early'),
      (0.15, 0.55, 'duty'),
      (0.08, 0.60, '06:00-14:00'),
      (0.08, 0.70, '24'),
      (0.14, 0.70, 'Nov'),
      (0.08, 0.75, 'A1'),
    ]);

    expect(parser.parse(tokens).map((entry) => (entry.name, entry.type)), [
      ('Taylor Lead', SupervisorType.permanent),
      ('Jordan Manager', SupervisorType.permanent),
      ('Morgan Lead', SupervisorType.acting),
      ('Casey Manager', SupervisorType.acting),
    ]);
  });

  test('keeps side-by-side supervisor sections in their own columns', () {
    final tokens = _tokens([
      (0.08, 0.10, 'PERMANENT'),
      (0.18, 0.10, 'SUPERVISORS'),
      (0.60, 0.10, 'ACTING'),
      (0.66, 0.10, 'SUPERVISORS'),
      (0.08, 0.16, 'Taylor'),
      (0.16, 0.16, 'Lead'),
      (0.60, 0.16, 'Morgan'),
      (0.68, 0.16, 'Lead'),
      (0.08, 0.22, 'Jordan'),
      (0.16, 0.22, 'Manager'),
      (0.60, 0.22, 'Casey'),
      (0.68, 0.22, 'Manager'),
    ]);

    expect(parser.parse(tokens).map((entry) => (entry.name, entry.type)), [
      ('Taylor Lead', SupervisorType.permanent),
      ('Jordan Manager', SupervisorType.permanent),
      ('Morgan Lead', SupervisorType.acting),
      ('Casey Manager', SupervisorType.acting),
    ]);
  });

  test('preserves repeated name components from the source', () {
    final tokens = _tokens([
      (0.08, 0.10, 'PERMANENT'),
      (0.18, 0.10, 'SUPERVISORS'),
      (0.08, 0.16, 'Jordan Holder Holder'),
    ]);

    expect(parser.parse(tokens).single.name, 'Jordan Holder Holder');
  });

  test('counts separate positioned namesakes but not repeated OCR tokens', () {
    final tokens = _tokens([
      (0.08, 0.10, 'PERMANENT'),
      (0.18, 0.10, 'SUPERVISORS'),
      (0.08, 0.16, 'Taylor Lane'),
      (0.08, 0.16, 'Taylor Lane'),
      (0.08, 0.22, 'Taylor Lane'),
    ]);

    final entry = parser.parse(tokens).single;
    expect(entry.name, 'Taylor Lane');
    expect(entry.observationCount, 2);
  });

  test('retains a same-name role conflict for review', () {
    final tokens = _tokens([
      (0.08, 0.10, 'PERMANENT'),
      (0.18, 0.10, 'SUPERVISORS'),
      (0.08, 0.16, 'Jordan Holder'),
      (0.08, 0.30, 'ACTING'),
      (0.15, 0.30, 'SUPERVISORS'),
      (0.08, 0.36, 'Jordan Holder'),
    ]);

    expect(parser.parse(tokens).map((entry) => (entry.name, entry.type)), [
      ('Jordan Holder', SupervisorType.permanent),
      ('Jordan Holder', SupervisorType.acting),
    ]);
  });
}

List<OcrTextToken> _tokens(List<(double x, double y, String text)> entries) => [
  for (final (x, y, text) in entries)
    OcrTextToken(
      text: text,
      left: x,
      top: y,
      right: x + (text.length * .008),
      bottom: y + .012,
    ),
];
