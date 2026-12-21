import '../domain/schedule.dart';

class ScheduleImportNotice {
  const ScheduleImportNotice(this.message, {this.uid});

  final String message;
  final String? uid;
}

class ScheduleImportProposal {
  const ScheduleImportProposal({
    required this.item,
    required this.sourceText,
    this.studyShiftSeriesId,
    this.studyShiftExpandedThrough,
  });

  final ScheduleItem item;
  final String sourceText;

  /// Source identity and expansion horizon used only for conservative
  /// reconstruction of a StudyShift ICS file that expanded a weekly series.
  final String? studyShiftSeriesId;
  final CivilDate? studyShiftExpandedThrough;
}

class ScheduleImportPreview {
  const ScheduleImportPreview({
    required this.proposals,
    required this.notices,
    this.coworkerLinks = const [],
  });

  final List<ScheduleImportProposal> proposals;
  final List<ScheduleImportNotice> notices;
  final List<ScheduleImportCoworkerLink> coworkerLinks;
}

/// Coworker names inferred from other staff rows that share the selected
/// employee's civil date and exact roster code. These are links, never events.
class ScheduleImportCoworkerLink {
  const ScheduleImportCoworkerLink({
    required this.date,
    required this.rosterCode,
    required this.coworkerNames,
    this.interval,
  });

  final CivilDate date;
  final String rosterCode;
  final List<String> coworkerNames;
  /// A single roster-row time window, used to disambiguate repeated codes.
  /// Null means the source row did not provide a usable time window.
  final EventInterval? interval;
}
