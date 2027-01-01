import 'dart:convert';

import 'schedule.dart';

enum OperationalRole {
  crew('Crew'),
  supervisor('Supervisor'),
  assistant('Assistant supervisor'),
  equipment('Equipment operator'),
  support('Shared support'),
  specialist('Specialist'),
  unknown('Unclassified');

  const OperationalRole(this.label);
  final String label;
}

enum CrewDecision { unreviewed, workedTogether, separateCrew }

enum AssociationConfidence {
  confirmed('Confirmed'),
  probable('Probable'),
  unresolved('Unresolved');

  const AssociationConfidence(this.label);
  final String label;
}

/// Metadata explicitly attached to an employer's definition. Reports-to is
/// a role label, never a person ID or proof that a supervisor was present.
class AssignmentRole {
  const AssignmentRole({
    required this.role,
    this.title = '',
    this.reportsTo = '',
    this.team = '',
    this.referenceType = '',
    this.explicitAssignments = false,
  });
  final OperationalRole role;
  final String title, reportsTo, team, referenceType;
  final bool explicitAssignments;
  void validate() {
    if ([title, reportsTo, team, referenceType].any(
      (v) => v.trim() != v || v.length > 128 || v.contains(RegExp(r'[\r\n]')),
    )) {
      throw const FormatException(
        'Use short, single-line role and team labels.',
      );
    }
  }

  Map<String, dynamic> toJson() => {
    'role': role.name,
    'title': title,
    'reportsTo': reportsTo,
    'team': team,
    'referenceType': referenceType,
    'explicitAssignments': explicitAssignments,
  };
  factory AssignmentRole.fromJson(Map<String, dynamic> json) {
    try {
      return AssignmentRole(
        role: OperationalRole.values.byName(json['role']),
        title: json['title'],
        reportsTo: json['reportsTo'],
        team: json['team'],
        referenceType: json['referenceType'],
        explicitAssignments: json['explicitAssignments'],
      )..validate();
    } catch (_) {
      throw const FormatException('Invalid assignment role.');
    }
  }
  @override
  bool operator ==(Object other) =>
      other is AssignmentRole &&
      other.role == role &&
      other.title == title &&
      other.reportsTo == reportsTo &&
      other.team == team &&
      other.referenceType == referenceType &&
      other.explicitAssignments == explicitAssignments;
  @override
  int get hashCode => Object.hash(
    role,
    title,
    reportsTo,
    team,
    referenceType,
    explicitAssignments,
  );
}

/// Evidence for one source worker, captured at review. This is never a
/// schedule entry, availability assertion, time adjustment or supervisor ID.
class RosterAssociation {
  const RosterAssociation({
    required this.workerKey,
    required this.name,
    required this.code,
    required this.definitionId,
    required this.sourceDefinitionId,
    required this.shared,
    required this.confidence,
    required this.reason,
    required this.intervals,
    required this.role,
    required this.zone,
    this.multiple = false,
    this.dayOffset = 0,
    this.decision = CrewDecision.unreviewed,
    this.rosterVersion = '',
    this.duties = '',
    this.personKey = '',
  });
  final String workerKey,
      name,
      code,
      definitionId,
      sourceDefinitionId,
      reason,
      zone;
  final List<String> shared;
  final AssociationConfidence confidence;
  final List<EventInterval> intervals;
  final AssignmentRole role;
  final bool multiple;
  final int dayOffset;
  final CrewDecision decision;
  final String rosterVersion;
  final String duties;
  final String personKey;
  bool get isService =>
      role.role == OperationalRole.support ||
      role.role == OperationalRole.equipment;
  bool isDirectFor(String ownCode) =>
      !isService &&
      decision != CrewDecision.separateCrew &&
      (decision == CrewDecision.workedTogether ||
          confidence == AssociationConfidence.confirmed ||
          (dayOffset == 0 &&
              code.trim().toUpperCase() == ownCode.trim().toUpperCase()));

  RosterAssociation withDecision(CrewDecision value) =>
      RosterAssociation.fromJson({...toJson(), 'decision': value.name});
  String get description => [
    '${switch (decision) {
      CrewDecision.workedTogether => "Confirmed by you",
      CrewDecision.separateCrew => "Separate crew",
      CrewDecision.unreviewed => isService ? "Rostered availability" : confidence.label,
    }} · $code',
    if (dayOffset != 0) dayOffset < 0 ? 'Previous day' : 'Next day',
    if (duties.isNotEmpty) duties,
    if (shared.isNotEmpty)
      '${role.referenceType.isEmpty ? 'Shared' : role.referenceType} · ${shared.join(', ')}',
    if (role.role != OperationalRole.unknown) role.role.label,
    if (role.title.isNotEmpty && role.title != role.role.label) role.title,
    if (role.team.isNotEmpty) role.team,
    if (role.reportsTo.isNotEmpty) 'Reports to ${role.reportsTo}',
    if (multiple) 'Covers multiple references',
    decision == CrewDecision.unreviewed ? reason : 'Roster evidence · $reason',
  ].join(' · ');
  void validate() {
    role.validate();
    if ([
          workerKey,
          name,
          code,
          zone,
          reason,
        ].any((s) => s.trim().isEmpty || s.length > 256) ||
        code.length > 128 ||
        dayOffset.abs() > 1 ||
        rosterVersion.length > 128 ||
        personKey.length > 128 ||
        [definitionId, sourceDefinitionId].any((s) => s.length > 512) ||
        shared.length > 100 ||
        shared.any((r) => r.trim().isEmpty || r.length > 32) ||
        shared.map((r) => r.trim().toUpperCase()).toSet().length !=
            shared.length ||
        intervals.length > 48 ||
        intervals.any(
          (i) =>
              !i.isValid ||
              i.startDayOffset != 0 ||
              i.endDayOffset > 1 ||
              i.startFoldChoice != null ||
              i.endFoldChoice != null,
        ) ||
        (confidence != AssociationConfidence.unresolved &&
            (shared.isEmpty ||
                definitionId.isEmpty ||
                sourceDefinitionId.isEmpty ||
                intervals.isEmpty))) {
      throw const FormatException('Invalid roster association evidence.');
    }
  }

  Map<String, dynamic> toJson() => {
    'workerKey': workerKey,
    'name': name,
    'code': code,
    'definitionId': definitionId,
    'sourceDefinitionId': sourceDefinitionId,
    'shared': shared,
    'confidence': confidence.name,
    'reason': reason,
    'intervals': [
      for (final i in intervals) [i.startMinute, i.endMinute, i.endDayOffset],
    ],
    'role': role.toJson(),
    'zone': zone,
    'multiple': multiple,
    'dayOffset': dayOffset,
    if (decision != CrewDecision.unreviewed) 'decision': decision.name,
    if (rosterVersion.isNotEmpty) 'rosterVersion': rosterVersion,
    if (duties.isNotEmpty) 'duties': duties,
    if (personKey.isNotEmpty) 'personKey': personKey,
  };
  factory RosterAssociation.fromJson(Map<String, dynamic> json) {
    try {
      return RosterAssociation(
        workerKey: json['workerKey'],
        name: json['name'],
        code: json['code'],
        definitionId: json['definitionId'],
        sourceDefinitionId: json['sourceDefinitionId'],
        shared: List<String>.unmodifiable(json['shared'] as List),
        confidence: AssociationConfidence.values.byName(json['confidence']),
        reason: json['reason'],
        intervals: List.unmodifiable([
          for (final i in json['intervals'] as List)
            EventInterval(
              startDayOffset: 0,
              startMinute: i[0],
              endMinute: i[1],
              endDayOffset: i[2],
            ),
        ]),
        role: AssignmentRole.fromJson(
          Map<String, dynamic>.from(json['role'] as Map),
        ),
        zone: json['zone'],
        multiple: json['multiple'],
        dayOffset: json['dayOffset'] ?? 0,
        decision: CrewDecision.values.byName(json['decision'] ?? 'unreviewed'),
        rosterVersion: json['rosterVersion'] ?? '',
        duties: json['duties'] ?? '',
        personKey: json['personKey'] ?? '',
      )..validate();
    } catch (_) {
      throw const FormatException('Invalid roster association evidence.');
    }
  }
  @override
  bool operator ==(Object other) =>
      other is RosterAssociation &&
      jsonEncode(toJson()) == jsonEncode(other.toJson());
  @override
  int get hashCode => jsonEncode(toJson()).hashCode;
}
