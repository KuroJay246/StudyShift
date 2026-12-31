import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../domain/civil_time_resolver.dart';
import '../domain/roster_association.dart';
import '../domain/schedule.dart';
import '../domain/work_code_legend.dart';

/// Shared by persisted Smart Import drafts and transactional stale checks.
Map<String, Object?> encodeReviewedItem(ScheduleItem item) => {
  'id': item.id,
  'kind': item.kind.name,
  'title': item.title,
  'startDate': item.startDate.toString(),
  'intervals': item.intervals.map(encodeReviewedInterval).toList(),
  'timeZoneId': item.timeZoneId,
  'code': item.code,
  'codeMeaning': item.codeMeaning,
  'coworkers': item.coworkers,
  'employerName': item.employerName,
  'departmentName': item.departmentName,
  'jobRole': item.jobRole,
  'location': item.location,
  'notes': item.notes,
  'reportingInstruction': item.reportingInstruction,
  'supervisorName': item.supervisorName,
  'supervisorPhone': item.supervisorPhone,
  'contactName': item.contactName,
  'contactPhone': item.contactPhone,
  'academicTermId': item.academicTermId,
  'recurrence': item.recurrence == null
      ? null
      : {
          'weekdays': item.recurrence!.weekdays.toList(),
          'until': item.recurrence!.until?.toString(),
          'exceptions': item.recurrence!.exceptionDates
              .map((date) => date.toString())
              .toList(),
        },
  'workCategory': item.workCategory?.name,
  'deadlineType': item.deadlineType?.name,
  'allDay': item.allDay,
  'isCompleted': item.isCompleted,
  'actualIntervals': item.actualIntervals?.map(encodeReviewedInterval).toList(),
  'importProvenance': item.importProvenance == null
      ? null
      : {
          'format': item.importProvenance!.format,
          'uid': item.importProvenance!.uid,
          'sourceName': item.importProvenance!.sourceName,
          'sourceText': item.importProvenance!.sourceText,
          'importedAt': item.importProvenance!.importedAt.toIso8601String(),
        },
  'reminderMinutesBefore': item.reminderMinutesBefore,
};

Map<String, Object?> encodeReviewedInterval(EventInterval interval) => {
  'startDayOffset': interval.startDayOffset,
  'startMinute': interval.startMinute,
  'endDayOffset': interval.endDayOffset,
  'endMinute': interval.endMinute,
  'startFoldChoice': interval.startFoldChoice?.name,
  'endFoldChoice': interval.endFoldChoice?.name,
};

Map<String, Object?> encodeReviewedLegend(WorkCodeLegend legend) => {
  'id': legend.id,
  'employer': legend.employer,
  'code': legend.code,
  'assignmentDetails': legend.assignmentDetails,
  'flightIds': legend.flightIds,
  if (legend.assignmentRole != null)
    'assignmentRole': legend.assignmentRole!.toJson(),
  'windows': [
    for (final window in legend.timeWindows)
      {
        'start': window.startMinute,
        'end': window.endMinute,
        'endDayOffset': window.endDayOffset,
      },
  ],
  'effectiveStart': legend.effectiveStartDate?.toString(),
  'effectiveEnd': legend.effectiveEndDate?.toString(),
};


/// Only the dated codes actually consulted by a proposal and its linked crew.
/// Includes absence, so a newly occupied scope also requires fresh review.
String reviewedDirectoryDigest(
  ScheduleItem item,
  CivilDate date,
  Iterable<RosterAssociation> links,
  Iterable<WorkCodeLegend> directory,
) {
  String code(String? value) =>
      (value ?? '').replaceAll(RegExp(r'\s+'), '').toUpperCase();
  final employer = item.employerName?.trim().toLowerCase() ?? '';
  final scopes = <(String, CivilDate)>{
    (code(item.code), date),
    for (final link in links) (code(link.code), date.addDays(link.dayOffset)),
  };
  final matches = directory.where((entry) =>
      entry.employer.trim().toLowerCase() == employer &&
      scopes.any((scope) =>
          scope.$1 == code(entry.code) && entry.appliesOn(scope.$2))).toList()
    ..sort((a, b) => a.id.compareTo(b.id));
  return sha256.convert(utf8.encode(jsonEncode(
    matches.map(encodeReviewedLegend).toList(),
  ))).toString();
}

// Source file coordinates are evidence, never a persistent staff identity.
// Staff IDs are opaque strings. Preserve punctuation, case and leading zeros.
String _planHash(List<Object?> fields) =>
    sha256.convert(utf8.encode(jsonEncode(fields))).toString();

String _rosterScope(String? employer) =>
    (employer ?? '').trim().toLowerCase();

String _planStamp(ScheduleItem item) => _planHash([
  _rosterScope(item.employerName),
  item.startDate.toString(),
  item.code,
  item.codeMeaning,
  item.timeZoneId,
  item.workCategory?.name,
  item.intervals.map(encodeReviewedInterval).toList(),
]);

String rosterPlanUid(ScheduleItem item, String staffId) {
  final scope = _rosterScope(item.employerName);
  if (scope.isEmpty || staffId.trim().isEmpty) {
    throw ArgumentError('Roster identity requires employer and staff ID.');
  }
  final person = _planHash([scope, staffId.trim()]);
  return 'roster-cell-v2-$person-${_planStamp(item)}';
}

final _planIdentity = RegExp(r'^roster-cell-v2-([0-9a-f]{64})-([0-9a-f]{64})$');

String? _planPerson(ScheduleItem item) =>
    _planIdentity.firstMatch(item.importProvenance?.uid ?? '')?.group(1);

bool rosterStaffConflict(ScheduleItem saved, ScheduleItem incoming) {
  final left = _planPerson(saved);
  final right = _planPerson(incoming);
  return left != null && right != null && left != right;
}

/// Narrow timing-only revision. Keep manual edits, independent assignments,
/// actuals and sourced coworker links out of implicit revisions.
bool canReviseRosterPlan(
  ScheduleItem saved,
  ScheduleItem incoming, {
  DateTime? now,
}) {
  final instant = now ?? DateTime.now().toUtc();
  final person = _planPerson(saved);
  if (person == null || person != _planPerson(incoming)) return false;
  for (final item in [saved, incoming]) {
    if (item.kind != ScheduleKind.work ||
        item.workCategory != WorkCategory.shift ||
        item.isCompleted ||
        item.actualIntervals != null ||
        item.recurrence != null ||
        item.coworkers.isNotEmpty ||
        item.intervals.isEmpty ||
        _rosterScope(item.employerName).isEmpty ||
        (item.code ?? '').trim().isEmpty ||
        !item.importProvenance!.uid.endsWith('-${_planStamp(item)}')) {
      return false;
    }
    final end = item.intervals.last;
    final zone = item.timeZoneId;
    if (zone == null) return false;
    final finish = CivilTimeResolver().resolve(
      item.startDate.addDays(end.endDayOffset),
      end.endMinute,
      zone,
    ).select(null);
    if (finish == null || !finish.isAfter(instant)) return false;
  }
  return saved.id == incoming.id &&
      saved.startDate == incoming.startDate &&
      _rosterScope(saved.employerName) == _rosterScope(incoming.employerName) &&
      saved.code == incoming.code &&
      saved.codeMeaning == incoming.codeMeaning &&
      saved.timeZoneId == incoming.timeZoneId &&
      saved.importProvenance!.uid != incoming.importProvenance!.uid;
}
