import '../domain/schedule.dart';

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
