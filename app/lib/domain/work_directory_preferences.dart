import 'dart:convert';

enum WorkDirectorySectionId { codes, supervisors, coworkers }

class WorkDirectorySectionPreference {
  const WorkDirectorySectionPreference({
    required this.id,
    required this.label,
    required this.enabled,
  });

  final WorkDirectorySectionId id;
  final String label;
  final bool enabled;

  WorkDirectorySectionPreference copyWith({String? label, bool? enabled}) =>
      WorkDirectorySectionPreference(
        id: id,
        label: label ?? this.label,
        enabled: enabled ?? this.enabled,
      );

  Map<String, Object> toJson() => {
    'id': id.name,
    'label': label,
    'enabled': enabled,
  };

  @override
  bool operator ==(Object other) =>
      other is WorkDirectorySectionPreference &&
      other.id == id &&
      other.label == label &&
      other.enabled == enabled;

  @override
  int get hashCode => Object.hash(id, label, enabled);
}

class WorkDirectoryPreferences {
  const WorkDirectoryPreferences._(this.sections);

  static const WorkDirectoryPreferences defaults = WorkDirectoryPreferences._([
    WorkDirectorySectionPreference(
      id: WorkDirectorySectionId.codes,
      label: 'Codes',
      enabled: true,
    ),
    WorkDirectorySectionPreference(
      id: WorkDirectorySectionId.supervisors,
      label: 'Supervisors',
      enabled: true,
    ),
    WorkDirectorySectionPreference(
      id: WorkDirectorySectionId.coworkers,
      label: 'Coworkers',
      enabled: true,
    ),
  ]);

  final List<WorkDirectorySectionPreference> sections;

  String get title => 'Work directory';

  List<WorkDirectorySectionPreference> get enabledSections =>
      List.unmodifiable(sections.where((section) => section.enabled));

  WorkDirectorySectionPreference section(WorkDirectorySectionId id) =>
      sections.firstWhere((section) => section.id == id);

  WorkDirectoryPreferences update(
    WorkDirectorySectionId id, {
    String? label,
    bool? enabled,
  }) {
    final updatedLabel = label?.trim();
    if (updatedLabel != null &&
        (updatedLabel.isEmpty || updatedLabel.length > 40)) {
      throw const FormatException(
        'Enter a section label from 1 to 40 characters.',
      );
    }
    return WorkDirectoryPreferences._(
      List.unmodifiable([
        for (final section in sections)
          if (section.id == id)
            section.copyWith(label: updatedLabel, enabled: enabled)
          else
            section,
      ]),
    );
  }

  String encode() => jsonEncode({
    'version': 1,
    'sections': sections.map((section) => section.toJson()).toList(),
  });

  static WorkDirectoryPreferences decode(String source) {
    final decoded = jsonDecode(source);
    if (decoded is! Map<String, dynamic> ||
        decoded['version'] != 1 ||
        decoded['sections'] is! List) {
      throw const FormatException('Work directory settings are unsupported.');
    }
    final rawSections = decoded['sections'] as List;
    final parsed = <WorkDirectorySectionId, WorkDirectorySectionPreference>{};
    for (final raw in rawSections) {
      if (raw is! Map<String, dynamic>) {
        throw const FormatException('Work directory settings are invalid.');
      }
      final idName = raw['id'];
      final id = WorkDirectorySectionId.values
          .where((value) => value.name == idName)
          .firstOrNull;
      final label = raw['label'];
      final enabled = raw['enabled'];
      if (id == null ||
          parsed.containsKey(id) ||
          label is! String ||
          label.trim().isEmpty ||
          label.trim().length > 40 ||
          enabled is! bool) {
        throw const FormatException('Work directory settings are invalid.');
      }
      parsed[id] = WorkDirectorySectionPreference(
        id: id,
        label: label.trim(),
        enabled: enabled,
      );
    }
    if (parsed.length != WorkDirectorySectionId.values.length) {
      throw const FormatException('Work directory sections are incomplete.');
    }
    return WorkDirectoryPreferences._(
      List.unmodifiable([
        for (final id in WorkDirectorySectionId.values) parsed[id]!,
      ]),
    );
  }

  static WorkDirectoryPreferences tryDecode(String? source) {
    if (source == null || source.isEmpty) return defaults;
    try {
      return decode(source);
    } on Object {
      return defaults;
    }
  }

  @override
  bool operator ==(Object other) {
    if (other is! WorkDirectoryPreferences ||
        other.sections.length != sections.length) {
      return false;
    }
    for (var index = 0; index < sections.length; index++) {
      if (other.sections[index] != sections[index]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hashAll(sections);
}
