import 'dart:convert';

enum WorkScheduleStyle { shiftBased, regularHours, flexibleHours, general }

enum RosterCodeUsage { yes, no, notSure }

enum StudyCourseTerm { course, subject, module }

enum StudyClassTerm { classSession, lesson, lecture }

String? _optionalText(String? value, String field, {int maxLength = 120}) {
  final cleaned = value?.trim();
  if (cleaned != null && cleaned.length > maxLength) {
    throw ArgumentError.value(
      value,
      field,
      'Must be $maxLength characters or fewer.',
    );
  }
  return cleaned == null || cleaned.isEmpty ? null : cleaned;
}

List<String> _cleanList(
  Iterable<String> values,
  String field, {
  int maxItems = 20,
  int maxLength = 80,
}) {
  final result = <String>[];
  for (final value in values) {
    final cleaned = value.trim();
    if (cleaned.isEmpty) continue;
    if (cleaned.length > maxLength) {
      throw ArgumentError.value(
        value,
        field,
        'Each value must be $maxLength characters or fewer.',
      );
    }
    if (!result.contains(cleaned)) result.add(cleaned);
  }
  if (result.length > maxItems) {
    throw ArgumentError.value(
      values,
      field,
      'Must contain at most $maxItems values.',
    );
  }
  return List.unmodifiable(result);
}

T _enumValue<T extends Enum>(List<T> values, Object? value, String field) {
  for (final option in values) {
    if (option.name == value) return option;
  }
  throw FormatException('Invalid $field value.');
}

class WorkProfilePreferences {
  factory WorkProfilePreferences({
    String? workplace,
    String? industry,
    String? occupation,
    String? jobTitle,
    Iterable<String> responsibilities = const [],
    WorkScheduleStyle scheduleStyle = WorkScheduleStyle.general,
    RosterCodeUsage usesRosterCodes = RosterCodeUsage.notSure,
  }) => WorkProfilePreferences._(
    workplace: _optionalText(workplace, 'workplace'),
    industry: _optionalText(industry, 'industry'),
    occupation: _optionalText(occupation, 'occupation'),
    jobTitle: _optionalText(jobTitle, 'jobTitle'),
    responsibilities: _cleanList(responsibilities, 'responsibilities'),
    scheduleStyle: scheduleStyle,
    usesRosterCodes: usesRosterCodes,
  );

  const WorkProfilePreferences._({
    this.workplace,
    this.industry,
    this.occupation,
    this.jobTitle,
    this.responsibilities = const [],
    this.scheduleStyle = WorkScheduleStyle.general,
    this.usesRosterCodes = RosterCodeUsage.notSure,
  });

  static const defaults = WorkProfilePreferences._();

  final String? workplace;
  final String? industry;
  final String? occupation;
  final String? jobTitle;
  final List<String> responsibilities;
  final WorkScheduleStyle scheduleStyle;
  final RosterCodeUsage usesRosterCodes;

  bool get isConfigured =>
      workplace != null ||
      industry != null ||
      occupation != null ||
      jobTitle != null ||
      responsibilities.isNotEmpty ||
      scheduleStyle != WorkScheduleStyle.general ||
      usesRosterCodes != RosterCodeUsage.notSure;

  Map<String, Object?> toJson() => {
    'workplace': workplace,
    'industry': industry,
    'occupation': occupation,
    'jobTitle': jobTitle,
    'responsibilities': responsibilities,
    'scheduleStyle': scheduleStyle.name,
    'usesRosterCodes': usesRosterCodes.name,
  };

  factory WorkProfilePreferences.fromJson(Object? json) {
    if (json is! Map<String, dynamic>) {
      throw const FormatException('Work personalization is invalid.');
    }
    final responsibilities = json['responsibilities'] ?? const <Object?>[];
    if (responsibilities is! List ||
        responsibilities.any((value) => value is! String)) {
      throw const FormatException('Work responsibilities are invalid.');
    }
    return WorkProfilePreferences(
      workplace: _nullableString(json['workplace'], 'workplace'),
      industry: _nullableString(json['industry'], 'industry'),
      occupation: _nullableString(json['occupation'], 'occupation'),
      jobTitle: _nullableString(json['jobTitle'], 'job title'),
      responsibilities: responsibilities.cast<String>(),
      scheduleStyle: _enumValue(
        WorkScheduleStyle.values,
        json['scheduleStyle'] ?? WorkScheduleStyle.general.name,
        'schedule style',
      ),
      usesRosterCodes: _enumValue(
        RosterCodeUsage.values,
        json['usesRosterCodes'] ?? RosterCodeUsage.notSure.name,
        'roster-code preference',
      ),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is WorkProfilePreferences &&
      other.workplace == workplace &&
      other.industry == industry &&
      other.occupation == occupation &&
      other.jobTitle == jobTitle &&
      _sameList(other.responsibilities, responsibilities) &&
      other.scheduleStyle == scheduleStyle &&
      other.usesRosterCodes == usesRosterCodes;

  @override
  int get hashCode => Object.hash(
    workplace,
    industry,
    occupation,
    jobTitle,
    Object.hashAll(responsibilities),
    scheduleStyle,
    usesRosterCodes,
  );
}

class StudyProfilePreferences {
  factory StudyProfilePreferences({
    String? institution,
    String? program,
    Iterable<String> courses = const [],
    StudyCourseTerm courseTerm = StudyCourseTerm.course,
    StudyClassTerm classTerm = StudyClassTerm.classSession,
  }) => StudyProfilePreferences._(
    institution: _optionalText(institution, 'institution'),
    program: _optionalText(program, 'program'),
    courses: _cleanList(courses, 'courses', maxItems: 40),
    courseTerm: courseTerm,
    classTerm: classTerm,
  );

  const StudyProfilePreferences._({
    this.institution,
    this.program,
    this.courses = const [],
    this.courseTerm = StudyCourseTerm.course,
    this.classTerm = StudyClassTerm.classSession,
  });

  static const defaults = StudyProfilePreferences._();

  final String? institution;
  final String? program;
  final List<String> courses;
  final StudyCourseTerm courseTerm;
  final StudyClassTerm classTerm;

  bool get isConfigured =>
      institution != null || program != null || courses.isNotEmpty;

  Map<String, Object?> toJson() => {
    'institution': institution,
    'program': program,
    'courses': courses,
    'courseTerm': courseTerm.name,
    'classTerm': classTerm.name,
  };

  factory StudyProfilePreferences.fromJson(Object? json) {
    if (json is! Map<String, dynamic>) {
      throw const FormatException('Study personalization is invalid.');
    }
    final courses = json['courses'] ?? const <Object?>[];
    if (courses is! List || courses.any((value) => value is! String)) {
      throw const FormatException('Study courses are invalid.');
    }
    return StudyProfilePreferences(
      institution: _nullableString(json['institution'], 'institution'),
      program: _nullableString(json['program'], 'program'),
      courses: courses.cast<String>(),
      courseTerm: _enumValue(
        StudyCourseTerm.values,
        json['courseTerm'] ?? StudyCourseTerm.course.name,
        'course term',
      ),
      classTerm: _enumValue(
        StudyClassTerm.values,
        json['classTerm'] ?? StudyClassTerm.classSession.name,
        'class term',
      ),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is StudyProfilePreferences &&
      other.institution == institution &&
      other.program == program &&
      _sameList(other.courses, courses) &&
      other.courseTerm == courseTerm &&
      other.classTerm == classTerm;

  @override
  int get hashCode => Object.hash(
    institution,
    program,
    Object.hashAll(courses),
    courseTerm,
    classTerm,
  );
}

class PlannerPersonalizationPreferences {
  const PlannerPersonalizationPreferences({
    this.work = WorkProfilePreferences.defaults,
    this.study = StudyProfilePreferences.defaults,
  });

  static const defaults = PlannerPersonalizationPreferences();

  final WorkProfilePreferences work;
  final StudyProfilePreferences study;

  String encode() => jsonEncode({
    'version': 1,
    'work': work.toJson(),
    'study': study.toJson(),
  });

  static PlannerPersonalizationPreferences decode(String source) {
    final json = jsonDecode(source);
    if (json is! Map<String, dynamic> || json['version'] != 1) {
      throw const FormatException('Planner personalization is unsupported.');
    }
    return PlannerPersonalizationPreferences(
      work: json.containsKey('work')
          ? WorkProfilePreferences.fromJson(json['work'])
          : WorkProfilePreferences.defaults,
      study: json.containsKey('study')
          ? StudyProfilePreferences.fromJson(json['study'])
          : StudyProfilePreferences.defaults,
    );
  }

  static PlannerPersonalizationPreferences tryDecode(String? source) {
    if (source == null || source.isEmpty) return defaults;
    try {
      return decode(source);
    } on Object {
      return defaults;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is PlannerPersonalizationPreferences &&
      other.work == work &&
      other.study == study;

  @override
  int get hashCode => Object.hash(work, study);
}

String? _nullableString(Object? value, String field) {
  if (value == null || value is String) return value as String?;
  throw FormatException('Planner $field is invalid.');
}

bool _sameList(List<String> left, List<String> right) {
  if (left.length != right.length) return false;
  for (var index = 0; index < left.length; index++) {
    if (left[index] != right[index]) return false;
  }
  return true;
}
