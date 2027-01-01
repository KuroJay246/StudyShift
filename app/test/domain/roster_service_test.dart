import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/domain/roster_association.dart';
import 'package:shift_study/domain/roster_service.dart';
import 'package:shift_study/domain/work_code_legend.dart';

void main() {
  String? label(String details, {String code = 'R9', AssignmentRole? role}) =>
      rosterServiceLabel(
        resolveRosterRole(
          WorkCodeLegend(
            id: 'fixture',
            employer: 'Demo',
            code: code,
            assignmentDetails: details,
            assignmentRole: role,
            startMinute: 480,
            endMinute: 960,
          ),
        ),
      );

  test('different codes with equivalent service headings share a group', () {
    expect(label('LOADER OPERATION, report to depot'), 'Loader operation');
    expect(label('Loader operation assist where needed'), 'Loader operation');
    expect(label('Loader operations', code: 'T3'), 'Loader operation');
    expect(label('Water services & equipment care'), 'Water services');
    expect(label('  LAVATORY   SERVICES '), 'Lavatory services');
    expect(label('Ambulift service'), 'Ambulift services');
    expect(label('Ambulift services', code: 'K2'), 'Ambulift services');
  });

  test('no code, incidental note or untimed duty creates a service', () {
    expect(label(''), isNull);
    expect(label('Team meeting with water services'), isNull);
    expect(label('Water services supervisor'), isNull);
    expect(
      resolveRosterRole(
        const WorkCodeLegend(
          id: 'fixture',
          code: 'R9',
          assignmentDetails: 'Water services',
        ),
      ),
      isNull,
    );
  });

  test('employer role overrides automatic details and groups other trades', () {
    const role = AssignmentRole(
      role: OperationalRole.support,
      title: 'Porter',
      team: 'Guest transport',
    );
    expect(label('Loader operation', role: role), 'Guest transport');
    expect(
      label(
        'Loader operation',
        role: const AssignmentRole(role: OperationalRole.crew),
      ),
      isNull,
    );
    expect(
      label(
        'Water services',
        role: const AssignmentRole(role: OperationalRole.unknown),
      ),
      isNull,
    );
  });
}
