import 'roster_association.dart';
import 'work_code_legend.dart';

/// Resolve only after selecting the employer's dated definition. A code alone
/// carries no service meaning. Inference is never written back to the legend.
AssignmentRole? resolveRosterRole(WorkCodeLegend definition) {
  final configured = definition.assignmentRole;
  if (configured != null) return configured;
  if (definition.timeWindows.isEmpty) return null;
  return serviceFromDuties(definition.assignmentDetails);
}

/// Recognize explicit duty headings, not incidental keywords in crew notes.
/// Additional duties after a delimiter remain in the original definition.
AssignmentRole? serviceFromDuties(String details) {
  final heading = details
      .split(_dutyDelimiter)
      .first
      .trim()
      .toLowerCase()
      .replaceAll(_spaces, ' ');
  return switch (heading) {
    'loader operation' ||
    'loader operations' ||
    'loader operator' => const AssignmentRole(
      role: OperationalRole.equipment,
      title: 'Loader operation',
    ),
    'water service' || 'water services' => const AssignmentRole(
      role: OperationalRole.support,
      title: 'Water services',
    ),
    'lavatory service' || 'lavatory services' => const AssignmentRole(
      role: OperationalRole.support,
      title: 'Lavatory services',
    ),
    'ambulift service' || 'ambulift services' => const AssignmentRole(
      role: OperationalRole.support,
      title: 'Ambulift services',
    ),
    _ => null,
  };
}

// The positioned legend reader can normalize punctuation to whitespace.
final _dutyDelimiter = RegExp(
  r'[,;:&\n]|\s[-–—]\s|\s+assist\s+where\s+needed\b',
  caseSensitive: false,
);
final _spaces = RegExp(r'\s+');

/// A configured shared function groups different job titles. If omitted,
/// the job title or role remains a usable group without inventing a crew.
String? rosterServiceLabel(AssignmentRole? role) {
  if (role == null ||
      (role.role != OperationalRole.equipment &&
          role.role != OperationalRole.support)) {
    return null;
  }
  if (role.team.isNotEmpty) return role.team;
  if (role.title.isNotEmpty) return role.title;
  return role.role.label;
}
