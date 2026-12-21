import '../domain/planner_personalization.dart';

String studyCourseTermLabel(StudyCourseTerm term) => switch (term) {
  StudyCourseTerm.course => 'Course',
  StudyCourseTerm.subject => 'Subject',
  StudyCourseTerm.module => 'Module',
};

String studyClassTermLabel(StudyClassTerm term) => switch (term) {
  StudyClassTerm.classSession => 'Class',
  StudyClassTerm.lesson => 'Lesson',
  StudyClassTerm.lecture => 'Lecture',
};

String studyClassTermPluralLabel(StudyClassTerm term) => switch (term) {
  StudyClassTerm.classSession => 'Classes',
  StudyClassTerm.lesson => 'Lessons',
  StudyClassTerm.lecture => 'Lectures',
};

String studyClassTitleLabel(StudyClassTerm term) => switch (term) {
  StudyClassTerm.classSession => 'Class name',
  StudyClassTerm.lesson => 'Lesson title',
  StudyClassTerm.lecture => 'Lecture title',
};

String studyClassTitleError(StudyClassTerm term) => switch (term) {
  StudyClassTerm.classSession => 'Enter a class name.',
  StudyClassTerm.lesson => 'Enter a lesson title.',
  StudyClassTerm.lecture => 'Enter a lecture title.',
};
