import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/domain/planner_personalization.dart';

void main() {
  test('defaults are optional and do not imply an account or role', () {
    const preferences = PlannerPersonalizationPreferences.defaults;

    expect(preferences.work.isConfigured, isFalse);
    expect(preferences.work.usesRosterCodes, RosterCodeUsage.notSure);
    expect(preferences.work.responsibilities, isEmpty);
    expect(preferences.study.isConfigured, isFalse);
    expect(preferences.study.courses, isEmpty);
  });

  test(
    'work and study context round-trip without creating schedule records',
    () {
      final preferences = PlannerPersonalizationPreferences(
        work: WorkProfilePreferences(
          industry: 'Healthcare',
          occupation: 'Nurse',
          jobTitle: 'Registered nurse',
          responsibilities: ['Team supervisor', 'Shift worker'],
        scheduleStyle: WorkScheduleStyle.shiftBased,
          usesRosterCodes: RosterCodeUsage.yes,
        ),
        study: StudyProfilePreferences(
          institution: 'Synthetic college',
          program: 'Nursing diploma',
          courses: ['Anatomy', 'Care practice'],
          courseTerm: StudyCourseTerm.module,
          classTerm: StudyClassTerm.lesson,
        ),
      );

      expect(
        PlannerPersonalizationPreferences.decode(preferences.encode()),
        preferences,
      );
      expect(preferences.work.responsibilities, contains('Team supervisor'));
      expect(preferences.study.courses, ['Anatomy', 'Care practice']);
    },
  );

  test('text is trimmed and invalid profile data safely falls back', () {
    final preferences = PlannerPersonalizationPreferences(
      work: WorkProfilePreferences(
        workplace: '  Synthetic workplace  ',
        jobTitle: '  Team member  ',
      ),
      study: StudyProfilePreferences(institution: '  Synthetic school  '),
    );

    expect(preferences.work.workplace, 'Synthetic workplace');
    expect(preferences.work.jobTitle, 'Team member');
    expect(preferences.study.institution, 'Synthetic school');
    expect(
      PlannerPersonalizationPreferences.tryDecode('{invalid'),
      PlannerPersonalizationPreferences.defaults,
    );
    expect(
      () => WorkProfilePreferences(industry: 'x' * 121),
      throwsArgumentError,
    );
  });
}
