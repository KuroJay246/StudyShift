import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/domain/work_directory_preferences.dart';

void main() {
  test('defaults retain the current work directory sections', () {
    final preferences = WorkDirectoryPreferences.defaults;

    expect(
      preferences.sections.map((section) => section.id).toList(),
      WorkDirectorySectionId.values,
    );
    expect(preferences.enabledSections, hasLength(3));
    expect(preferences.title, 'Work directory');
  });

  test('renaming and hiding one section preserves the other choices', () {
    final updated = WorkDirectoryPreferences.defaults.update(
      WorkDirectorySectionId.supervisors,
      label: 'Team leads',
      enabled: false,
    );

    expect(updated.section(WorkDirectorySectionId.supervisors).label, 'Team leads');
    expect(updated.section(WorkDirectorySectionId.supervisors).enabled, isFalse);
    expect(updated.section(WorkDirectorySectionId.codes).enabled, isTrue);
    expect(updated.section(WorkDirectorySectionId.coworkers).enabled, isTrue);
  });

  test('validated JSON round trips and corrupt data uses safe defaults', () {
    final updated = WorkDirectoryPreferences.defaults.update(
      WorkDirectorySectionId.coworkers,
      label: 'My team',
      enabled: false,
    );

    expect(WorkDirectoryPreferences.decode(updated.encode()), updated);
    expect(WorkDirectoryPreferences.tryDecode('{bad json}'),
        WorkDirectoryPreferences.defaults);
  });
}
