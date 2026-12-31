import 'dart:convert';

import 'package:crypto/crypto.dart';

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
