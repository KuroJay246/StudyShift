import 'supervisor_profile.dart';

/// A name and category explicitly listed under a supervisor section heading.
class ParsedSupervisorRosterEntry {
  const ParsedSupervisorRosterEntry({
    required this.name,
    required this.type,
    this.observationCount = 1,
  });

  /// Source rows sharing this label and role. This is not a count of people.
  final int observationCount;

  final String name;
  final SupervisorType type;

  /// Keep one display label without treating matching names as one identity.
  static List<ParsedSupervisorRosterEntry> groupObservations(
    Iterable<ParsedSupervisorRosterEntry> observations,
  ) {
    final groups = <(String, SupervisorType), ParsedSupervisorRosterEntry>{};
    for (final entry in observations) {
      final key = (entry.name.toLowerCase(), entry.type);
      final previous = groups[key];
      groups[key] = previous == null
          ? entry
          : ParsedSupervisorRosterEntry(
              name: previous.name,
              type: entry.type,
              observationCount:
                  previous.observationCount + entry.observationCount,
            );
    }
    return List.unmodifiable(groups.values);
  }
}

/// Parses text that has explicit Permanent Supervisors / Acting Supervisors
/// section headings. Text outside those sections is ignored; this parser does
/// not infer a person's role from their name or position in an unlabelled list.
class SupervisorRosterParser {
  const SupervisorRosterParser();

  List<ParsedSupervisorRosterEntry> parse(String source) {
    final result = <ParsedSupervisorRosterEntry>[];
    SupervisorType? activeType;

    for (final rawLine in source.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;

      final heading = _sectionType(line);
      if (heading != null) {
        activeType = heading;
        continue;
      }
      if (_endsSection(line)) {
        activeType = null;
        continue;
      }
      if (activeType == null) continue;

      final name = _nameFromLine(line);
      if (name.isEmpty || _isColumnHeader(name)) continue;
      result.add(ParsedSupervisorRosterEntry(name: name, type: activeType));
    }

    return ParsedSupervisorRosterEntry.groupObservations(result);
  }

  SupervisorType? _sectionType(String line) {
    final heading = line
        .replaceFirst(RegExp(r'^[#\[\s]+'), '')
        .replaceFirst(RegExp(r'[\]:\s]+$'), '')
        .toLowerCase()
        .replaceAll(RegExp(r'\s+'), ' ');
    if (RegExp(r'^permanent supervisors?$').hasMatch(heading)) {
      return SupervisorType.permanent;
    }
    if (RegExp(r'^acting supervisors?$').hasMatch(heading)) {
      return SupervisorType.acting;
    }
    return null;
  }

  bool _endsSection(String line) {
    final unwrapped = line.replaceFirst(RegExp(r'^[#\[\s]+'), '');
    if (line.startsWith('#') || line.startsWith('[') || line.endsWith(':')) {
      return true;
    }
    final heading = unwrapped.toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
    return const {
      'employees',
      'employee list',
      'staff',
      'staff list',
      'employee roster',
      'staff roster',
      'team members',
      'workers',
      'roster',
      'shift roster',
      'work schedule',
      'shift legend',
      'shift legends',
      'shift codes',
      'code definitions',
      'codes',
      'flight assignments',
      'assignments',
      'other personnel',
    }.contains(heading);
  }

  String _nameFromLine(String line) {
    final words = line
        .replaceFirst(RegExp(r'^(?:[-*•▪]|\d+[.)])\s*'), '')
        .trim()
        .split(RegExp(r'\s+'))
        .where((word) => word.isNotEmpty)
        .toList();
    // This parser receives plain text without token geometry. Preserve every
    // name component; a repeated surname may be legitimate, and there is no
    // reliable evidence here that it is an OCR duplicate.
    return words.join(' ');
  }

  bool _isColumnHeader(String name) => const {
    'name',
    'supervisor',
    'supervisors',
    'supervisor name',
    'supervisor names',
  }.contains(name.toLowerCase());
}
