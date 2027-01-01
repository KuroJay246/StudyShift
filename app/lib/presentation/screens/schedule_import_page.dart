import 'dart:async';
import 'dart:convert';
import 'dart:math' show Random;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../widgets/guide_highlight.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';

import '../../application/dependencies.dart';
import '../../data/csv_schedule_import.dart';
import '../../data/ics_schedule_import.dart';
import '../../data/ocr_schedule_import.dart';
import '../../data/roster_grid_import.dart';
import '../../data/roster_review_snapshot.dart';
import '../../data/roster_grid_selection_resolver.dart';
import '../../data/roster_legend_import.dart';
import '../../data/roster_import_processing.dart';
import '../../data/xlsx_schedule_import.dart';
import '../../data/schedule_import_models.dart';
import '../../data/schedule_import_history_repository.dart';
import '../../data/schedule_import_draft_store.dart';
import '../../domain/civil_time_resolver.dart';
import '../../domain/schedule.dart';
import '../../domain/supervisor_profile.dart';
import '../../domain/supervisor_roster_parser.dart';
import '../../domain/work_occurrence_coworkers.dart';
import '../../domain/roster_association.dart';
import '../../domain/work_code_legend.dart';
import '../../domain/work_details_text.dart';
import '../../platform/schedule_import_file_bridge.dart';
import '../../platform/local_pdf_text_extractor.dart';
import '../design/studyshift_spacing.dart';
import '../schedule_format.dart';
import '../widgets/import_code_row.dart';
import '../widgets/roster_source_preview.dart';
import 'schedule_import_history_page.dart';
import 'work_code_legend_page.dart';

enum _ImportCategory {
  personal,
  shift,
  overtime,
  callOut,
  training,
  classSession,
  examination,
  assignment,
  restDay,
  leave,
  dayOff,
}

const _createNewSupervisorChoice = '__create_new_supervisor__';

class _RosterSupervisorCandidate {
  const _RosterSupervisorCandidate({
    required this.key,
    required this.name,
    required this.rowIndex,
    required this.duplicateName,
  });

  final String key;
  final String name;
  final int rowIndex;
  final bool duplicateName;
}

class _RosterCellReview {
  const _RosterCellReview({
    required this.date,
    required this.rawCode,
    this.columnIndex,
    this.candidateIndex,
    this.rowIndex,
    this.correctedCode,
    this.excluded = false,
    this.offerDayOff = false,
    this.clockConflict = false,
    this.visualReviewRequired = false,
    this.visualReviewConfirmed = false,
    this.alternatives = const [],
  });

  final DateTime? date;
  final String rawCode;
  final int? columnIndex;
  final int? candidateIndex;
  final int? rowIndex;
  final String? correctedCode;
  final bool excluded;
  final bool offerDayOff;
  final bool clockConflict;
  final bool visualReviewRequired;
  final bool visualReviewConfirmed;
  final List<RosterReadingAlternative> alternatives;

  // A combined display label is not a code the user can confirm.
  bool get canConfirmColour =>
      visualReviewRequired &&
      !visualReviewConfirmed &&
      (correctedCode?.trim().isNotEmpty ??
          (alternatives.length <= 1 && rawCode.trim().isNotEmpty));

  bool get isResolved => canResolveRosterCellReview(
    correctedCode: correctedCode,
    excluded: excluded,
    requiresVisualReview: visualReviewRequired,
    visualReviewConfirmed: visualReviewConfirmed,
  );

  _RosterCellReview copyWith({
    String? correctedCode,
    bool? excluded,
    bool? visualReviewConfirmed,
  }) => _RosterCellReview(
    date: date,
    rawCode: rawCode,
    columnIndex: columnIndex,
    candidateIndex: candidateIndex,
    rowIndex: rowIndex,
    correctedCode: correctedCode ?? this.correctedCode,
    excluded: excluded ?? this.excluded,
    clockConflict: clockConflict,
    offerDayOff: offerDayOff,
    visualReviewRequired: visualReviewRequired,
    visualReviewConfirmed: visualReviewConfirmed ?? this.visualReviewConfirmed,
    alternatives: alternatives,
  );

  Map<String, Object?> toJson() => {
    'date': date?.toIso8601String(),
    'rawCode': rawCode,
    'columnIndex': columnIndex,
    'candidateIndex': candidateIndex,
    'rowIndex': rowIndex,
    'correctedCode': correctedCode,
    'excluded': excluded,
    if (clockConflict) 'clockConflict': true,
    if (offerDayOff) 'offerDayOff': true,
    'visualReviewRequired': visualReviewRequired,
    'visualReviewConfirmed': visualReviewConfirmed,
    'alternatives': alternatives
        .map((alternative) => alternative.toJson())
        .toList(),
  };

  static _RosterCellReview? fromJson(Object? value) {
    if (value is! Map) return null;
    final dateValue = value['date'];
    return _RosterCellReview(
      date: dateValue is String ? DateTime.tryParse(dateValue) : null,
      rawCode: value['rawCode'] is String ? value['rawCode'] as String : '',
      columnIndex: value['columnIndex'] is int
          ? value['columnIndex'] as int
          : null,
      candidateIndex: value['candidateIndex'] is int
          ? value['candidateIndex'] as int
          : null,
      rowIndex: value['rowIndex'] is int ? value['rowIndex'] as int : null,
      correctedCode: value['correctedCode'] is String
          ? value['correctedCode'] as String
          : null,
      excluded: value['excluded'] == true,
      clockConflict: value['clockConflict'] == true,
      offerDayOff: value['offerDayOff'] == true,
      visualReviewRequired: value['visualReviewRequired'] == true,
      visualReviewConfirmed: value['visualReviewConfirmed'] == true,
      alternatives: value['alternatives'] is List
          ? [
              for (final alternative in value['alternatives'] as List)
                ?RosterReadingAlternative.fromJson(alternative),
            ]
          : const [],
    );
  }
}

class _RosterCellCorrectionDialog extends StatefulWidget {
  const _RosterCellCorrectionDialog({
    required this.dateLabel,
    required this.review,
  });

  final String dateLabel;
  final _RosterCellReview review;

  @override
  State<_RosterCellCorrectionDialog> createState() =>
      _RosterCellCorrectionDialogState();
}

class _RosterFillHint extends StatelessWidget {
  const _RosterFillHint({required this.page, required this.fills});

  final int? page;
  final Set<int> fills;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          page == null ? 'Colour detected' : 'Page $page · Colour detected',
          style: theme.textTheme.bodySmall,
        ),
        for (final fill in fills)
          Semantics(
            image: true,
            label: 'Detected cell colour #${(fill & 0xffffff).toRadixString(16).padLeft(6, '0').toUpperCase()}',
            child: Container(
              width: 20,
              height: 20,
              decoration: BoxDecoration(
                color: Color(fill),
                border: Border.all(color: theme.colorScheme.outline),
                borderRadius: BorderRadius.circular(4),
              ),
            ),
          ),
      ],
    );
  }
}

class _RosterCellVisualConfirmationDialog extends StatelessWidget {
  const _RosterCellVisualConfirmationDialog({
    required this.review,
    required this.dateLabel,
    required this.fillHint,
  });

  final _RosterCellReview review;
  final String dateLabel;
  final Widget? fillHint;

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('Check this cell colour'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (fillHint != null) ...[fillHint!, const SizedBox(height: 12)],
        Text('$dateLabel · ${review.correctedCode ?? review.rawCode}'),
        const SizedBox(height: 8),
        const Text(
          'Check the original roster and its legend. Keep this code only if '
          'the colour leaves the shift unchanged. Otherwise, go back to '
          'correct the code or skip this shift.',
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(false),
        child: const Text('Cancel'),
      ),
      FilledButton(
        key: const ValueKey('confirm-roster-cell-visual-meaning'),
        onPressed: () => Navigator.of(context).pop(true),
        child: const Text('Keep this code'),
      ),
    ],
  );
}

class _RosterCellCorrectionDialogState
    extends State<_RosterCellCorrectionDialog> {
  late final TextEditingController _codeController = TextEditingController(
    // Competing OCR readings are evidence, never one combined code.
    text: widget.review.alternatives.length > 1
        ? ''
        : widget.review.rawCode.trim(),
  );

  String get _enteredCode => _codeController.text;

  @override
  void dispose() {
    _codeController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final review = widget.review;
    return AlertDialog(
      title: Text('Shift code for ${widget.dateLabel}'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              review.rawCode.trim().isEmpty
                  ? 'Enter the code shown on your roster.'
                  : review.alternatives.length > 1
                  ? 'Choose the code on your roster or type it below.'
                  : review.alternatives.length == 1
                  ? 'Check the code against your roster or select the suggestion.'
                  : 'Enter the code for this date. Select it under Shift codes to keep it in Work Directory.',
            ),
            if (review.alternatives.isNotEmpty) ...[
              const SizedBox(height: 12),
              const Text('Possible readings'),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final alternative in review.alternatives)
                    ChoiceChip(
                      key: ValueKey(
                        'roster-reading-${alternative.text.toUpperCase()}',
                      ),
                      label: Text(alternative.text),
                      selected:
                          _enteredCode.trim().toUpperCase() ==
                          alternative.text.trim().toUpperCase(),
                      onSelected: (selected) {
                        if (!selected) return;
                        _codeController.value = TextEditingValue(
                          text: alternative.text,
                          selection: TextSelection.collapsed(
                            offset: alternative.text.length,
                          ),
                        );
                        setState(() {});
                      },
                    ),
                ],
              ),
            ],
            const SizedBox(height: 12),
            TextFormField(
              key: const ValueKey('roster-cell-correction-code'),
              controller: _codeController,
              onChanged: (_) => setState(() {}),
              autofocus: review.rawCode.trim().isEmpty,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(
                labelText: 'Shift code',
                hintText: 'Code from your roster',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('confirm-roster-cell-correction'),
          onPressed: _enteredCode.trim().isEmpty
              ? null
              : () => Navigator.of(context).pop(_enteredCode),
          child: const Text('Continue'),
        ),
      ],
    );
  }
}

class _RosterNameCorrectionDialog extends StatefulWidget {
  const _RosterNameCorrectionDialog({
    required this.initialName,
    required this.readings,
    required this.unavailable,
    required this.initialId,
    required this.alternatives,
  });

  final String initialName;
  final List<String> readings;
  final Set<String> unavailable;
  final String? initialId;
  final List<String> alternatives;

  @override
  State<_RosterNameCorrectionDialog> createState() =>
      _RosterNameCorrectionDialogState();
}

class _RosterNameCorrectionDialogState
    extends State<_RosterNameCorrectionDialog> {
  late final TextEditingController _nameController = TextEditingController(
    text: widget.initialName,
  );

  late String? _selectedId = widget.initialId;

  String get _enteredName => _nameController.text;

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.readings.isEmpty ? 'Correct roster name' : 'Review employee'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.alternatives.isNotEmpty) ...[
            const Text('Possible readings'),
            const SizedBox(height: StudyShiftSpacing.x1),
            Wrap(
              spacing: StudyShiftSpacing.x1,
              runSpacing: StudyShiftSpacing.x1,
              children: [
                for (var index = 0; index < widget.alternatives.length; index++)
                  ActionChip(
                    key: ValueKey('roster-name-alternative-$index'),
                    label: Text(widget.alternatives[index]),
                    onPressed: () {
                      final value = widget.alternatives[index];
                      _nameController.value = TextEditingValue(
                        text: value,
                        selection: TextSelection.collapsed(
                          offset: value.length,
                        ),
                      );
                      setState(() {});
                    },
                  ),
              ],
            ),
            const SizedBox(height: StudyShiftSpacing.x2),
          ],
          TextFormField(
            key: const ValueKey('roster-staff-name-correction'),
            controller: _nameController,
            onChanged: (_) => setState(() {}),
            autofocus: widget.initialName.trim().isEmpty,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(
              labelText: 'Name as shown on the roster',
              border: OutlineInputBorder(),
            ),
          ),
          if (widget.readings.isNotEmpty) ...[
            const SizedBox(height: 16),
            const Text('Staff ID on the original roster'),
            const Text('Select an exact match only. Leave blank to continue without an ID.'),
            Wrap(
              spacing: 8,
              children: [
                for (final reading in widget.readings)
                  ChoiceChip(
                    key: ValueKey('review-id-$reading'),
                    label: Text(reading),
                    selected: _selectedId == reading,
                    onSelected: widget.unavailable.contains(reading)
                        ? null
                        : (selected) => setState(() => _selectedId = selected ? reading : null),
                  ),
              ],
            ),
            if (widget.unavailable.isNotEmpty)
              const Text('Repeated or incomplete IDs cannot identify this employee.'),
          ],
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      FilledButton(
        key: const ValueKey('save-roster-staff-name-correction'),
        onPressed: _enteredName.trim().isEmpty
            ? null
            : () {
                FocusScope.of(context).unfocus();
                Navigator.of(context).pop((_enteredName.trim(), _selectedId));
              },
        child: Text(widget.readings.isEmpty ? 'Save name' : 'Confirm employee'),
      ),
    ],
  );
}

List<EventInterval> _rosterIntervals(WorkCodeLegend legend) => [
  for (final window in legend.timeWindows)
    EventInterval(
      startDayOffset: 0,
      startMinute: window.startMinute,
      endDayOffset: window.endDayOffset,
      endMinute: window.endMinute,
    ),
];

bool _unresolvedRosterTime(CivilDate day, String zone, List<EventInterval> intervals) {
  final resolver = CivilTimeResolver();
  for (final part in intervals) {
    for (final (offset, minute, fold) in [
      (part.startDayOffset, part.startMinute, part.startFoldChoice),
      (part.endDayOffset, part.endMinute, part.endFoldChoice),
    ]) {
      if (resolver.resolve(day.addDays(offset), minute, zone).select(fold) == null) {
        return true;
      }
    }
  }
  return false;
}

String _rosterEventTitle(WorkCodeLegend legend, {String? workplace}) {
  return suggestWorkShiftTitle(
    code: legend.code,
    confirmedDescription: legend.assignmentDetails,
    employer: legend.employer.trim().isNotEmpty ? legend.employer : workplace,
    references: legend.flightIds,
  );
}

class ScheduleImportPage extends ConsumerStatefulWidget {
  const ScheduleImportPage({super.key});

  @override
  ConsumerState<ScheduleImportPage> createState() => _ScheduleImportPageState();
}

class _ImportRow {
  const _ImportRow({
    required this.proposal,
    required this.included,
    this.existing,
    this.directoryDigest,
    this.correctionCellId,
    this.planRevision = false,
    this.requiresLinkReview = false,
    this.ambiguousMatch = false,
    this.excludedConflict = false,
    this.coworkerOnly = false,
    this.sameCodeCoworkers,
    this.requiresCoworkerReplacementConfirmation = false,
    this.rosterOccurrenceDate,
    this.reviewedCoworkers,
    this.associations = const [],
    this.reviewedAssociations = const [],
    this.unresolvedAssociations = 0,
    this.sourceName,
  });

  final ScheduleImportProposal proposal;
  final bool included;
  final ScheduleItem? existing;
  final String? directoryDigest;
  // Matching may replace the proposed item ID with an existing occurrence.
  // The source decision must still address its original correction.
  final String? correctionCellId;
  final bool planRevision;
  bool get revisesPlan => planRevision && existing != null &&
      !coworkerOnly && canReviseRosterPlan(existing!, proposal.item);
  bool get changesCode => existing?.workCategory == WorkCategory.shift &&
      proposal.item.workCategory == WorkCategory.shift &&
      existing!.code != proposal.item.code &&
      sameRosterPersonDay(existing!, proposal.item);
  bool get replacesShiftWithDayOff => existing?.workCategory == WorkCategory.shift &&
      proposal.item.isDayOff && sameRosterPersonDay(existing!, proposal.item);
  String get decisionId => correctionCellId ?? proposal.item.id;
  final bool requiresLinkReview;
  final bool ambiguousMatch;
  final bool excludedConflict;
  bool get blockedChange => ambiguousMatch || requiresLinkReview;
  bool get pendingConflict => blockedChange && !excludedConflict;
  final bool coworkerOnly;
  final bool? sameCodeCoworkers;
  final bool requiresCoworkerReplacementConfirmation;
  final CivilDate? rosterOccurrenceDate;
  final List<String>? reviewedCoworkers;
  final List<RosterAssociation> associations, reviewedAssociations;
  final int unresolvedAssociations;
  (String, CivilDate) get occurrenceKey =>
      (proposal.item.id, rosterOccurrenceDate ?? proposal.item.startDate);
  final String? sourceName;

  String? get effectiveSourceName =>
      sourceName ?? proposal.item.importProvenance?.sourceName;

  _ImportRow copyWith({
    ScheduleImportProposal? proposal,
    bool? included,
    String? directoryDigest,
    String? correctionCellId,
    bool? planRevision,
    bool? requiresLinkReview,
    bool? excludedConflict,
    bool? coworkerOnly,
    bool? sameCodeCoworkers,
    bool? requiresCoworkerReplacementConfirmation,
    CivilDate? rosterOccurrenceDate,
    List<RosterAssociation>? associations,
    String? sourceName,
  }) => _ImportRow(
    proposal: proposal ?? this.proposal,
    included: included ?? this.included,
    existing: existing,
    directoryDigest: directoryDigest ?? this.directoryDigest,
    correctionCellId: correctionCellId ?? this.correctionCellId,
    planRevision: planRevision ?? this.planRevision,
    requiresLinkReview: requiresLinkReview ?? this.requiresLinkReview,
    ambiguousMatch: ambiguousMatch,
    excludedConflict: excludedConflict ??
        (proposal == null && requiresLinkReview == null && associations == null &&
            this.excludedConflict),
    coworkerOnly: coworkerOnly ?? this.coworkerOnly,
    sameCodeCoworkers: sameCodeCoworkers ?? this.sameCodeCoworkers,
    requiresCoworkerReplacementConfirmation:
        requiresCoworkerReplacementConfirmation ??
        this.requiresCoworkerReplacementConfirmation,
    rosterOccurrenceDate: rosterOccurrenceDate ?? this.rosterOccurrenceDate,
    reviewedCoworkers: reviewedCoworkers,
    associations: associations ?? this.associations,
    reviewedAssociations: reviewedAssociations,
    unresolvedAssociations: unresolvedAssociations,
    sourceName: sourceName ?? this.sourceName,
  );
}

class _OcrMatchResult {
  const _OcrMatchResult({this.item, this.ambiguous = false});

  final ScheduleItem? item;
  final bool ambiguous;
}

typedef _RosterStaffMatches = ({
  List<(int, RosterGridRow)> rows,
  bool suggested,
  List<String> reviewHits,
});

enum _SmartImportStep {
  chooseFile,
  confirmDates,
  mapColumns,
  chooseStaff,
  review,
}

class _ScheduleImportPageState extends ConsumerState<ScheduleImportPage> {
  final _parser = const IcsScheduleImportParser();
  final _csvParser = const CsvScheduleImportParser();
  final _xlsxParser = const XlsxScheduleImportParser();
  final _ocrParser = const OcrScheduleImportParser();
  final _rosterLegendParser = const RosterLegendImportParser();
  final _fileBridge = const ScheduleImportFileBridge();
  List<_ImportRow> _rows = const [];
  bool _addShiftReminders = true;
  List<ScheduleImportNotice> _notices = const [];
  bool _visualVerificationIncomplete = false;
  bool _visualLayoutLimited = false;

  String get _visualCheckNotice => _visualLayoutLimited
      ? 'The scan exceeded the layout limit. Check the PDF text and colour markings before selecting shifts or codes.'
      : 'The visual cross-check timed out. Selectable PDF text was kept, but every drafted shift starts unchecked. Compare the dates, names and cells with the document before selecting shifts to save.';
  String? _sourceName;
  final _documents = <String, ({
    String name, ScheduleImportSourceType type, String? digest, String parserVersion,
  })>{};
  bool get _hasOlderDocument => _documents.values.any(
    (doc) => doc.parserVersion != doc.type.parserVersion,
  );
  String? _recognizedText;
  bool _loading = false;
  final Stopwatch _processingStopwatch = Stopwatch();
  Timer? _processingTimer;
  final _elapsedLabel = ValueNotifier<String>('00:00 elapsed');
  bool _showProcessingSteps = false;
  int _processingStepIndex = 0;
  bool _processingCancelRequested = false;
  final Set<int> _completedProcessingSteps = {};
  final Set<int> _skippedProcessingSteps = {};

  static const List<String> _processingSteps = [
    'Opening file',
    'Checking selectable text',
    'Reading image regions',
    'Identifying tables and columns',
    'Verifying rows and cells',
    'Preparing review',
  ];
  bool _saving = false;
  bool _committing = false;
  bool _replaceMatches = false;
  ScheduleImportSourceType? _sourceType;
  String? _error;
  Uint8List? _pendingTableBytes;
  String? _pendingTableName;
  ScheduleImportSourceType? _pendingTableType;
  String? _pendingTableSourceUri;
  String? _pendingTableSourceDigest;
  List<String> _tableHeaders = const [];
  Map<String, String> _columnSelections = const {};
  Map<String, String> _pendingHeaderMapping = const {};
  List<EmployeeImportChoice> _pendingEmployees = const [];
  String? _selectedEmployeeKey;
  final _employeeSearch = TextEditingController();
  RosterGridDetection? _rosterDetection;
  ScheduleImportPreview? _supplementalTimetablePreview;
  RosterLegendDetection? _rosterLegendDetection;
  List<WorkCodeLegend> _rosterLegendProposals = const [];
  List<WorkCodeLegend> _savedRosterLegends = const [];
  final _staleDirectoryChoices = <String>{};
  final _alternateScans = <String, List<String>>{};
  List<WorkCodeLegend> _rosterLegendConflicts = const [];
  Set<String> _selectedRosterLegendIds = const {};
  final Map<String, List<WorkCodeLegend>> _rosterLegendProposalsBySource = {};
  final Map<String, List<WorkCodeLegend>> _rosterLegendConflictsBySource = {};
  final Map<String, Map<String, List<WorkCodeLegend>>>
  _rosterLegendConflictPeersBySource = {};
  List<SupervisorProfile> _supervisorProposals = const [];
  List<SupervisorProfile> _savedSupervisorProfiles = const [];
  final Set<String> _directoryMatchedSavedSupervisorIds = {};
  Set<String> _selectedSupervisorIds = const {};
  final _excludedSupervisorIds = <String>{};

  bool _needsIdentityDecision(SupervisorProfile profile) =>
      profile.id.startsWith('review-supervisor-');

  int get _pendingSupervisorCount => _supervisorProposals.where((profile) =>
      _needsIdentityDecision(profile) &&
      !_selectedSupervisorIds.contains(profile.id) &&
      !_excludedSupervisorIds.contains(profile.id)).length;

  bool get _pendingConflicts => _rows.any((row) => row.pendingConflict);
  bool get _hasOutstandingReview =>
      _pendingCells || _pendingSupervisorCount > 0 || _pendingConflicts;
  final Map<String, SupervisorProfile> _manualRosterSupervisorProfiles = {};
  // Name-only legacy drafts have no row ID. Keep ambiguous choices as
  // review evidence, never as selected profiles for the import transaction.
  final List<SupervisorProfile> _unassignedSupervisorProfiles = [];
  final Map<String, String> _rosterSupervisorProfileChoices = {};
  final Set<String> _selectedManualRosterSupervisorCandidateKeys = {};
  String _rosterSupervisorSearch = '';
  int _selectedRosterTable = 0;
  int? _selectedRosterRow;
  // In-memory only. This identifies the already open, fully scanned roster.
  String? _openRosterPdfDigest;
  // Memory only. Draft recovery keeps coordinates but never the file.
  Uint8List? _previewPdf;
  String? _earlierParserVersion;
  String? _pendingTableOriginalName;

  bool get _hasBatchEntries =>
      _rows.isNotEmpty ||
      _rosterLegendProposals.isNotEmpty ||
      _rosterLegendConflicts.isNotEmpty ||
      _supervisorProposals.isNotEmpty;
  String _rosterStaffSearch = '';
  ({RosterGridCandidate table, String query, _RosterStaffMatches result})?
  _lastStaffSearch;
  final GlobalKey _rosterDateCoverageKey = GlobalKey();
  final GlobalKey _unresolvedReviewKey = GlobalKey();
  final GlobalKey _correctedCellKey = GlobalKey();
  int? _correctedCellIndex;
  final ScrollController _reviewScrollController = ScrollController();
  final ExpansibleController _issuesReviewController = ExpansibleController();
  final ExpansibleController _rosterDateReviewController =
      ExpansibleController();
  final _staffSearchFocus = FocusNode(debugLabel: 'Roster staff search');
  final TextEditingController _rosterStaffSearchController =
      TextEditingController();
  bool _showAllRosterStaffRows = false;
  DateTime? _rosterFirstDate;
  bool _suggestedRosterYear = false;
  Map<int, DateTime> _rosterDateOverrides = const {};
  bool _rosterDatesConfirmed = false;
  bool _partialRosterDatesAcknowledged = false;
  String? _rosterDateCoverageNotice;
  bool _appendIncoming = false;
  _SmartImportStep _step = _SmartImportStep.chooseFile;
  bool _coworkerRosterDetected = false;
  String? _rosterTimeZoneId;
  List<_RosterCellReview> _unresolvedRosterCells = const [];
  final _draftStore = const ScheduleImportDraftStore();
  bool _preparedPartial = false;
  bool _continuingReview = false;
  bool get _pendingCells => _unresolvedRosterCells.any((cell) => !cell.isResolved);
  String? _draftId;
  bool _legacyDraft = false;

  String _newDraftId() {
    final random = Random.secure();
    return List.generate(16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
  }

  Timer? _draftSaveTimer;
  bool _draftReady = false;
  bool _draftStoreAvailable = false;
  bool _restoringDraft = false;
  bool _discardingDraft = false;
  bool _draftRecoveryPending = false;
  String? _draftNotice;
  String? _savedWorkplace;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _offerDraftResume());
  }

  Future<void> _loadSavedWorkplace() async {
    try {
      final preferences = await ref.read(preferencesRepositoryProvider).load();
      if (!mounted) return;
      _savedWorkplace = preferences.personalization.work.workplace;
    } on Object {
      // Import remains usable when optional profile information is unavailable.
    }
  }

  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    if (_loading || _saving) {
      _draftSaveTimer?.cancel();
      return;
    }
    _scheduleDraftSave();
  }

  void _scheduleDraftSave() {
    if (!_draftReady || _restoringDraft || !mounted) return;
    _draftSaveTimer?.cancel();
    _draftSaveTimer = Timer(const Duration(milliseconds: 450), () {
      unawaited(_persistDraft());
    });
  }

  Future<void> _persistDraft() async {
    if (!_draftReady ||
        !_draftStoreAvailable ||
        !mounted ||
        !_hasStagedImport ||
        _saving ||
        _discardingDraft) {
      return;
    }
    // A changed or unreachable source must not replace the last verified
    // checkpoint with an empty digest, or erase its recovery notice.
    if (_pendingTableSourceUri != null && _pendingTableBytes == null) return;
    if (_pendingTableBytes != null && _pendingTableSourceUri == null) {
      // Non-Android pickers may not grant a durable document URI. Do not copy
      // private roster contents into preferences as a workaround.
      await _clearDraft();
      if (mounted && _draftNotice == null) {
        setState(
          () => _draftNotice = 'This file source can’t be saved for later. Keep this import open until you continue or choose it again.',
        );
      }
      return;
    }
    try {
      await _draftStore.save(_encodeDraftState());
      _legacyDraft = false;
      if (mounted && _draftNotice != null) {
        setState(() => _draftNotice = null);
      }
    } on Object catch (_) {
      if (mounted && _draftNotice == null) {
        setState(
          () => _draftNotice = 'This import is too large to save for later. Keep it open until you save or discard it.',
        );
      }
    }
  }

  Future<bool> _clearDraft() async {
    if (!_draftStoreAvailable) return true;
    try {
      await _draftStore.clear();
      return true;
    } on Object catch (_) {
      // The import itself remains usable in older/non-Android builds where
      // the native app-private store channel is not registered.
      return false;
    }
  }

  Future<void> _offerDraftResume() async {
    if (!mounted) return;
    try {
      _savedSupervisorProfiles = await ref
          .read(supervisorRepositoryProvider)
          .getItems();
      final result = await _draftStore.load();
      _draftStoreAvailable = true;
      if (!mounted) return;
      if (result.status == ScheduleImportDraftLoadStatus.available &&
          result.state != null) {
        var resumePartial = false;
        final id = result.state!['draftId'];
        if (id != null) {
          try {
            if (id is! String || !RegExp(r'^[a-f0-9]{32}$').hasMatch(id)) {
              throw const FormatException('Invalid draft ID');
            }
            final committed = await ref
                .read(scheduleRepositoryProvider)
                .wasImportDraftCommitted(id);
            if (!mounted) return;
            resumePartial = committed && result.state!.containsKey('partialCommit');
          if (committed && !resumePartial) {
              final cleared = await _clearDraft();
              if (!mounted) return;
              setState(() {
                _draftRecoveryPending = !cleared;
                _draftNotice = cleared
                    ? 'This import was already saved. No entries were added again.'
                    : 'This import was already saved. Discard the remaining draft.';
              });
              return;
            }
          } on Object {
            if (!mounted) return;
            setState(() {
              _draftRecoveryPending = true;
              _draftNotice = 'Could not verify this import. Reopen Smart Import to retry.';
            });
            return;
          }
        }
        final resume = await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (dialogContext) => PopScope<bool>(
            canPop: false,
            child: AlertDialog(
              title: const Text('Resume Smart Import?'),
              content: const Text(
                'A local review draft is available. Resume it to continue, or discard it and start a new import.',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext, false),
                  child: const Text('Discard draft'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(dialogContext, true),
                  child: const Text('Resume import'),
                ),
              ],
            ),
          ),
        );
        if (!mounted) return;
        if (resume == true) {
          _restoringDraft = true;
          try {
            var restored = false;
            try {
              if (_draftList(result.state!['rosterLegendProposals']).isNotEmpty ||
                  _draftList(result.state!['rows']).isNotEmpty) {
                _savedRosterLegends = await ref
                    .read(workCodeLegendRepositoryProvider)
                    .getItems();
                if (!mounted) return;
              }
              setState(() {
                _decodeDraftState(result.state!);
                if (resumePartial) _retainOutstandingReview(result.state!['partialCommit']);
              });
              restored = true;
            } on Object catch (_) {
              if (mounted) {
                setState(() {
                  _clearStagedImportFields();
                  _draftRecoveryPending = true;
                  _draftNotice = 'The saved import could not be opened. It is still saved on this device. Discard it to start a new import.';
                });
              }
            }
            if (restored && mounted) {
              final sourceUri = _pendingTableSourceUri;
              if (sourceUri != null) {
                try {
                  final expectedName = _pendingTableOriginalName ?? _pendingTableName;
                  final expectedDigest = _pendingTableSourceDigest;
                  final source = await _fileBridge.readDraftSource(sourceUri);
                  if (source.name != expectedName ||
                      source.bytes == null ||
                      expectedDigest == null ||
                      sha256.convert(source.bytes!).toString() !=
                          expectedDigest) {
                    throw const FormatException(
                      'The selected file changed since this import was paused.',
                    );
                  }
                  if (!mounted) return;
                  setState(() => _pendingTableBytes = source.bytes);
                } on Object catch (_) {
                  if (mounted) {
                    setState(() {
                      _draftNotice =
                          'The original file is unavailable or has changed. '
                          'Restore the original file and reopen Smart Import '
                          'to resume your saved review.';
                    });
                  }
                }
              }
            }
          } finally {
            _restoringDraft = false;
          }
        } else if (resume == false) {
          _draftRecoveryPending = true;
          await _discardUnreadableDraft();
        }
      } else if (result.status != ScheduleImportDraftLoadStatus.none) {
        setState(() {
          _draftRecoveryPending = true;
          _draftNotice = switch (result.status) {
            ScheduleImportDraftLoadStatus.unsupportedRetained => 'This saved import is from a different app version. It is still saved on this device. Discard it to start a new import.',
            ScheduleImportDraftLoadStatus.invalidRetained => 'The saved import could not be read. It is still saved on this device. Discard it to start a new import.',
            _ => 'The saved import could not be opened. It is still saved on this device. Discard it to start a new import.',
          };
        });
      }
    } on Object catch (_) {
      // Non-Android test targets or older builds may not provide the native
      // store channel. The in-memory import flow remains usable.
      _draftStoreAvailable = false;
    } finally {
      _draftReady = true;
      _scheduleDraftSave();
    }
  }

  bool get _hasStagedImport =>
      _sourceName != null ||
      _rows.isNotEmpty ||
      _pendingTableBytes != null ||
      _rosterDetection != null;

  Widget _draftNoticeCard() {
    final message = _draftNotice;
    if (message == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _NoticeCard(icon: Icons.info_outline, message: message),
          if (_draftRecoveryPending)
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton.icon(
                onPressed: _loading || _saving ? null : _discardUnreadableDraft,
                icon: const Icon(Icons.delete_outline),
                label: const Text('Discard saved draft'),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _discardUnreadableDraft() async {
    if (!_draftRecoveryPending || _loading || _saving) return;
    _discardingDraft = true;
    final cleared = await _clearDraft();
    _discardingDraft = false;
    if (!mounted) return;
    setState(() {
      if (cleared) {
        _clearStagedImportFields();
        _draftRecoveryPending = false;
        _draftNotice = null;
      } else {
        _draftNotice = 'The saved import could not be removed. Your schedule is unchanged.';
      }
    });
  }

  void _clearStagedImportFields() {
    _documents.clear();
    _earlierParserVersion = null;
    _draftId = null;
    _preparedPartial = false;
    _continuingReview = false;
    _legacyDraft = false;
    _previewPdf = null;
    _openRosterPdfDigest = null;
    _step = _SmartImportStep.chooseFile;
    _rows = const [];
    _addShiftReminders = true;
    _notices = const [];
    _visualVerificationIncomplete = false;
    _visualLayoutLimited = false;
    _sourceName = null;
    _recognizedText = null;
    _sourceType = null;
    _rosterDetection = null;
    _lastStaffSearch = null;
    _supplementalTimetablePreview = null;
    _rosterLegendDetection = null;
    _rosterLegendProposals = const [];
    _alternateScans.clear();
    _savedRosterLegends = const [];
    _staleDirectoryChoices.clear();
    _rosterLegendConflicts = const [];
    _selectedRosterLegendIds = const {};
    _rosterLegendProposalsBySource.clear();
    _rosterLegendConflictsBySource.clear();
    _rosterLegendConflictPeersBySource.clear();
    _supervisorProposals = const [];
    _selectedSupervisorIds = const {};
    _excludedSupervisorIds.clear();
    _manualRosterSupervisorProfiles.clear();
    _unassignedSupervisorProfiles.clear();
    _rosterSupervisorProfileChoices.clear();
    _selectedManualRosterSupervisorCandidateKeys.clear();
    _rosterSupervisorSearch = '';
    _selectedRosterTable = 0;
    _selectedRosterRow = null;
    _rosterFirstDate = null;
    _suggestedRosterYear = false;
    _rosterTimeZoneId = null;
    _rosterDateOverrides = const {};
    _rosterDatesConfirmed = false;
    _partialRosterDatesAcknowledged = false;
    _rosterDateCoverageNotice = null;
    _unresolvedRosterCells = const [];
    _coworkerRosterDetected = false;
    _pendingHeaderMapping = const {};
    _pendingEmployees = const [];
    _selectedEmployeeKey = null;
    _pendingTableBytes = null;
    _pendingTableName = null;
    _pendingTableOriginalName = null;
    _pendingTableType = null;
    _pendingTableSourceUri = null;
    _pendingTableSourceDigest = null;
    _tableHeaders = const [];
    _columnSelections = const {};
  }

  void _goBackOneStep() {
    if (_loading && _processingStopwatch.isRunning) {
      _requestProcessingCancel();
      return;
    }
    if (_loading || _saving) return;
    if (_step == _SmartImportStep.review && _continuingReview) {
      _confirmLeavingImport();
      return;
    }
    switch (_step) {
      case _SmartImportStep.review:
        setState(() {
          _step = _rosterDetection != null || _pendingEmployees.isNotEmpty
              ? _SmartImportStep.chooseStaff
              : _SmartImportStep.chooseFile;
        });
      case _SmartImportStep.chooseStaff:
        setState(() {
          _step = _rosterDetection != null
              ? _SmartImportStep.confirmDates
              : _pendingTableBytes != null
              ? _SmartImportStep.mapColumns
              : _SmartImportStep.chooseFile;
        });
      case _SmartImportStep.mapColumns:
        setState(() => _step = _SmartImportStep.chooseFile);
      case _SmartImportStep.confirmDates:
        setState(() => _step = _SmartImportStep.chooseFile);
      case _SmartImportStep.chooseFile:
        if (_hasStagedImport) {
          _confirmLeavingImport();
        } else {
          Navigator.of(context).maybePop();
        }
    }
  }

  Future<void> _confirmLeavingImport() async {
    final discard = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Leave Smart Import?'),
        content: Text(
          _pendingTableBytes != null && _pendingTableSourceUri == null
              ? 'For privacy, the spreadsheet is not copied into recovery storage. If you leave, choose the file again to continue. Discard removes this import from the app.'
              : 'Your unfinished review is saved privately on this device. You can resume it from Smart Import, or discard it now.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Keep reviewing'),
          ),
          FilledButton.tonal(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Discard import'),
          ),
        ],
      ),
    );
    if (discard == true && mounted) await _closeDraft();
  }

  Future<void> _closeDraft() async {
    if (_saving || _loading || _discardingDraft) return;
    _draftSaveTimer?.cancel();
    _discardingDraft = true;
    setState(() => _saving = true);
    final cleared = await _clearDraft();
    if (!mounted) return;
    if (cleared) {
      Navigator.of(context).pop();
      return;
    }
    _discardingDraft = false;
    setState(() {
      _saving = false;
      _error = 'Could not close this review. Saved entries are unchanged. Try again.';
    });
    if (_reviewScrollController.hasClients) {
      _reviewScrollController.jumpTo(_reviewScrollController.position.minScrollExtent);
    }
  }

  _ImportRow _applyLegendEdit(
    _ImportRow row,
    String source,
    List<WorkCodeLegend> candidates,
    WorkCodeLegend original,
    WorkCodeLegend corrected,
  ) {
    final item = row.proposal.item;
    if (row.effectiveSourceName != source ||
        item.kind != ScheduleKind.work ||
        item.code != original.code ||
        _rosterEmployerKey(item.employerName) !=
            _rosterEmployerKey(original.employer) ||
        selectCurrentRosterWorkCodeDefinition(candidates, item.startDate)?.id !=
            original.id) {
      return row;
    }

    // Directory edits cannot reassign saved work or move dated links.
    // Keep separately edited shifts intact and never replace their titles.
    // Only same-code names are independent of the interval. Older batch
    // drafts cannot establish which scope was used in each file.
    final sameCode = row.sameCodeCoworkers ?? false;
    final changedTimes = !listEquals(original.timeWindows, corrected.timeWindows);
    final changedAssignment =
        original.assignmentDetails.trim() != corrected.assignmentDetails.trim() ||
        !setEquals(original.flightIds.toSet(), corrected.flightIds.toSet()) ||
        original.assignmentRole != corrected.assignmentRole;
    final changedScope = original.code != corrected.code ||
        _rosterEmployerKey(original.employer) !=
            _rosterEmployerKey(corrected.employer) ||
        original.effectiveStartDate != corrected.effectiveStartDate ||
        original.effectiveEndDate != corrected.effectiveEndDate ||
        nonTimedRosterCategory(corrected) != null ||
        corrected.timeWindows.isEmpty;
    if (row.existing != null ||
        row.ambiguousMatch ||
        row.coworkerOnly ||
        item.workCategory != WorkCategory.shift ||
        changedScope ||
        row.associations.isNotEmpty ||
        (item.coworkers.isNotEmpty && !sameCode) ||
        item.importProvenance?.uid.startsWith('roster-cell-') != true ||
        item.title != _rosterEventTitle(original, workplace: _savedWorkplace) ||
        (item.codeMeaning ?? '') != original.assignmentDetails ||
        !listEquals(item.intervals, _rosterIntervals(original))) {
      if (!changedTimes && !changedScope && !changedAssignment) return row;
      // A later checkbox tap must never resurrect obsolete derived links.
      // The saved assignment remains independently owned by the repository.
      return row.copyWith(
        included: false,
        requiresLinkReview: row.associations.isNotEmpty || row.coworkerOnly,
      );
    }
    return row.copyWith(
      proposal: ScheduleImportProposal(
        item: item.copyWith(
          title: _rosterEventTitle(corrected, workplace: _savedWorkplace),
          codeMeaning: corrected.assignmentDetails,
          intervals: _rosterIntervals(corrected),
        ),
        sourceText: row.proposal.sourceText,
      ),
    );
  }

  Future<void> _reviewRosterLegend(WorkCodeLegend definition) async {
    final sources = _rosterLegendProposalsBySource.entries
        .where((entry) => entry.value.any((code) => code.id == definition.id))
        .toList();
    if (sources.length != 1) {
      setState(() => _error = 'Check the source file before editing this code.');
      return;
    }
    final source = sources.single;
    final candidates = source.value
        .where((code) =>
            code.code == definition.code &&
            _rosterEmployerKey(code.employer) ==
                _rosterEmployerKey(definition.employer))
        .toList();
    final corrected = await showDialog<WorkCodeLegend>(
      context: context,
      builder: (_) => WorkCodeLegendEditorDialog(
        suggestion: definition,
        persistOnSave: false,
      ),
    );
    if (!mounted || corrected == null) return;
    setState(() {
      _alternateScans.remove(definition.id);
      _rosterLegendProposalsBySource[source.key] = [
        for (final proposal in source.value)
          if (proposal.id == definition.id) corrected else proposal,
      ];
      _rosterLegendProposals = [
        for (final proposals in _rosterLegendProposalsBySource.values)
          ...proposals,
      ];
      _selectedRosterLegendIds = {
        ..._selectedRosterLegendIds.where((id) => id != definition.id),
        if (_changedSavedAssignment(corrected, _savedRosterLegends) == null)
          corrected.id,
      };
      final editedRows = [
        for (final row in _rows)
          _applyLegendEdit(row, source.key, candidates, definition, corrected),
      ];
      final needsReview = editedRows.indexed.any(
        (entry) => _rows[entry.$1].included && !entry.$2.included,
      );
      _rows = editedRows;
      if (needsReview) {
        _notices = [
          ..._notices,
          ScheduleImportNotice(
            'Check ${definition.code} in My schedule. Saved, linked or '
            'edited shifts kept their own times and were deselected.',
          ),
        ];
      }
    });
  }

  Future<void> _reviewRosterLegendConflict(WorkCodeLegend definition) async {
    final corrected = await showDialog<WorkCodeLegend>(
      context: context,
      builder: (_) => WorkCodeLegendEditorDialog(
        suggestion: definition,
        persistOnSave: false,
      ),
    );
    if (!mounted || corrected == null) return;

    final savedDefinitions = await ref
        .read(workCodeLegendRepositoryProvider)
        .getItems();
    if (!mounted) return;
    // An occurrence can share its code, dates and times with a different
    // assignment. Keep the correction selectable unless the saved choice
    // includes the same details, references, role and employer.
    final correctedMatchesSaved = savedDefinitions.any(
      (saved) =>
          _sameLegendScope(saved, corrected) &&
          saved.assignmentDetails.trim() ==
              corrected.assignmentDetails.trim() &&
          saved.assignmentRole == corrected.assignmentRole &&
          setEquals(_legendReferences(saved), _legendReferences(corrected)) &&
          _sameLegendWindows(saved.timeWindows, corrected.timeWindows) &&
          saved.effectiveStartDate == corrected.effectiveStartDate &&
          saved.effectiveEndDate == corrected.effectiveEndDate,
    );

    setState(() {
      for (final entry in _rosterLegendConflictsBySource.entries) {
        if (!entry.value.any((conflict) => conflict.id == definition.id)) {
          continue;
        }
        final updated = correctedMatchesSaved
            ? [
                for (final conflict in entry.value)
                  if (conflict.id != definition.id) conflict,
              ]
            : [
                for (final conflict in entry.value)
                  if (conflict.id == definition.id) corrected else conflict,
              ];
        _rosterLegendConflictsBySource[entry.key] = updated;
        final peerMap = _rosterLegendConflictPeersBySource[entry.key];
        if (peerMap != null) {
          if (correctedMatchesSaved) {
            peerMap.remove(definition.id);
          } else {
            peerMap[definition.id] = [
              for (final peer in peerMap[definition.id] ?? const [])
                if (peer.id != definition.id) peer,
            ];
          }
        }
        break;
      }
      _rosterLegendConflicts = [
        for (final conflicts in _rosterLegendConflictsBySource.values)
          ...conflicts,
      ];
      if (correctedMatchesSaved) {
        _error = null;
      }
    });
  }

  List<WorkCodeLegend> _conflictingLegendPeers(WorkCodeLegend definition) {
    for (final entry in _rosterLegendConflictsBySource.entries) {
      if (entry.value.any((conflict) => conflict.id == definition.id)) {
        // A resumed draft can predate employer filtering, and a correction
        // can change the scope after the conflict was detected.
        final peers = _rosterLegendConflictPeersBySource[entry.key]?[definition.id];
        return [
          for (final peer in peers ?? const <WorkCodeLegend>[])
            if (_sameLegendScope(peer, definition) &&
                peer.overlapsEffectivePeriod(definition))
              peer,
        ];
      }
    }
    return const [];
  }

  Widget _rosterLegendConflictTile(WorkCodeLegend definition) {
    String describe(WorkCodeLegend entry) => [
      entry.timeWindows
          .map((window) => _formatLegendWindow(context, window))
          .join(' / '),
      if (entry.assignmentDetails.trim().isNotEmpty)
        entry.assignmentDetails.trim(),
    ].join(' · ');
    final peers = _conflictingLegendPeers(definition);
    final text = Theme.of(context).textTheme;
    return Padding(
      key: ValueKey('roster-legend-conflict-${definition.id}'),
      padding: const EdgeInsets.symmetric(vertical: StudyShiftSpacing.x2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: StudyShiftSpacing.x1,
        children: [
          Row(
            children: [
              const Icon(Icons.sync_problem_outlined),
              const SizedBox(width: StudyShiftSpacing.x2),
              Expanded(child: Text(definition.code, style: text.titleMedium)),
              IconButton(
                tooltip: 'Review conflict for ${definition.code}',
                onPressed: _saving || _loading
                    ? null
                    : () => _reviewRosterLegendConflict(definition),
                icon: const Icon(Icons.edit_outlined),
              ),
            ],
          ),
          Text('Detected in this roster', style: text.labelLarge),
          Text(describe(definition), style: text.bodyLarge),
          Text(
            'Applies ${definition.effectiveStartDate ?? 'any date'} – ${definition.effectiveEndDate ?? 'any date'}',
            style: text.bodyMedium,
          ),
          for (final peer in peers)
            Text(
              '${_rosterLegendConflicts.any((candidate) => candidate.id == peer.id) ? 'Other detected' : 'Saved'}: ${describe(peer)}',
              style: text.bodyMedium,
            ),
          Text(
            'Check the times and assignment for each date before choosing a definition.',
            style: text.bodyMedium,
          ),
        ],
      ),
    );
  }

  static const _tableFields = <String, String>{
    'date': 'Event date *',
    'title': 'Event or shift name *',
    'category': 'Category *',
    'start': 'Start time',
    'end': 'End time',
    'end_date': 'End date',
    'time_zone': 'Time zone',
    'source_id': 'Source ID',
    'employee': 'Employee / staff row',
    'employee_identity': 'Staff ID or unique staff context',
    'employer': 'Employer',
    'department': 'Department or team',
    'job_role': 'Job role',
    'code': 'Roster code',
    'code_meaning': 'Code meaning',
    'coworkers': 'Coworkers (semicolon-separated)',
    'reporting_instruction': 'Reporting instruction',
    'location': 'Location',
    'notes': 'Notes',
    'supervisor_name': 'Supervisor name',
    'supervisor_phone': 'Supervisor phone',
    'contact_name': 'Contact name',
    'contact_phone': 'Contact phone',
  };

  Future<void> _selectFile({bool appendToBatch = false}) async {
    if (_selectedManualRosterSupervisorCandidateKeys.any(
        (key) => !_manualRosterSupervisorProfiles.containsKey(key))) {
      setState(() => _error = 'Finish or remove the pending supervisor choices first.');
      return;
    }
    if (_hasOutstandingReview) {
      setState(() => _error = 'Review or skip the remaining entries before adding a file.');
      return;
    }
    if (_draftRecoveryPending) {
      final discard = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Start a new import?'),
          content: const Text(
            'The saved import cannot be reopened. Discard that draft before choosing a new file? Your saved schedule will stay unchanged.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Keep saved draft'),
            ),
            FilledButton.tonal(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Discard and continue'),
            ),
          ],
        ),
      );
      if (discard != true || !mounted) return;
      await _discardUnreadableDraft();
      if (!mounted || _draftRecoveryPending) return;
    }
    String? stagedAlias;
    String? originalName;
    String? digest;
    ScheduleImportSourceType? documentType;
    final previousError = _error;
    final previousAppend = _appendIncoming;
    final previousSupervisorIds = _directoryMatchedSavedSupervisorIds.toSet();
    final append = appendToBatch && _hasBatchEntries;
    setState(() {
      _loading = true;
      _error = null;
      _appendIncoming = append;
    });
    try {
      await _loadSavedWorkplace();
      if (!mounted) return;
      var selected = await _fileBridge.openImport();
      if (selected == null) {
        if (mounted) {
          setState(() {
            _appendIncoming = previousAppend;
            _error = previousError;
          });
        }
        return;
      }
      if (!mounted) {
        if (selected.requiresOcr || selected.name.toLowerCase().endsWith('.pdf')) {
          await _fileBridge.discardSelectedOcr();
        }
        return;
      }
      _beginProcessing('Reading the selected file');
      originalName = selected.name;
      digest = selected.bytes == null ? null : sha256.convert(selected.bytes!).toString();
      String? pdfDigest;
      int? textLayerPages;
      final previewBytes = selected.name.toLowerCase().endsWith('.pdf')
          ? selected.bytes
          : null;
      PositionedRosterInspection? inspection;
      List<OcrTextToken> selectablePdfTokens = const [];
      var forceVisualVerification = false;
      var layoutLimited = false;
      if (selected.name.toLowerCase().endsWith('.pdf') &&
          selected.bytes != null) {
        // Returning to the picker and choosing the very same PDF should
        // preserve the current draft. Never reuse a file name or URI alone.
        if (!append) {
          pdfDigest = digest;
          if (_rows.isEmpty &&
              _rosterDetection != null &&
              _sourceName == selected.name &&
              !_visualVerificationIncomplete &&
              pdfDigest == _openRosterPdfDigest) {
            await _fileBridge.discardSelectedOcr();
            if (!mounted || _processingCancelRequested) return;
            setState(() {
              _previewPdf = previewBytes;
              _step = _SmartImportStep.confirmDates;
            });
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('Same PDF selected. Continuing the open review.'),
              ),
            );
            return;
          }
        }
        _setProcessingStage('Reading selectable text and page positions');
        final textLayer = await extractPdfTextLayer(selected.bytes!);
        if (!mounted || _processingCancelRequested) {
          await _fileBridge.discardSelectedOcr();
          return;
        }
        textLayerPages = textLayer?.pageCount;
        selectablePdfTokens = textLayer?.tokens ?? const [];
        if (textLayer != null) {
          inspection = await inspectNativePdfRoster(textLayer);
          if (!mounted || _processingCancelRequested) {
            await _fileBridge.discardSelectedOcr();
            return;
          }
        }
        forceVisualVerification = inspection == null;
        if (!forceVisualVerification) {
          await _fileBridge.discardSelectedOcr();
        }
        selected = textLayer == null
            ? ImportedCalendarFile(name: selected.name, requiresOcr: true)
            : ImportedCalendarFile(
                name: selected.name,
                extractedText: textLayer.text,
                ocrTokens: textLayer.tokens,
                // Selectable text may coexist with image-only table cells or
                // pages. Keep the retained document URI for a local OCR pass.
                requiresOcr: forceVisualVerification,
              );
      }
      if (selected.requiresOcr) {
        if (!await _confirmLocalRecognition() || !mounted) {
          _processingCancelRequested = true;
          await _fileBridge.discardSelectedOcr();
          return;
        }
        _setProcessingStage('Checking scanned regions and page positions');
        ImportedCalendarFile? ocrResult;
        try {
          ocrResult = await _fileBridge.extractSelectedOcr(
            forceVisualVerification: forceVisualVerification,
          );
        } on PlatformException catch (error) {
          final hasUsableSelectableText =
              selected.extractedText?.trim().isNotEmpty == true &&
              selected.ocrTokens.isNotEmpty;
          if (!hasUsableSelectableText) rethrow;
          if (error.code == 'ocr_layout_limit' && textLayerPages != null) {
            // Never relax the native transport or document limits. Recover
            // only when every page has its own positioned roster table.
            final native = await inspectPositionedRoster(selectablePdfTokens);
            if (!mounted || _processingCancelRequested) return;
            final candidates = native?.matrix.candidates ?? const [];
            if (candidates.length != textLayerPages ||
                candidates.map((t) => t.page).toSet().length != textLayerPages ||
                candidates.any((t) => t.isManualRecovery || t.rows.isEmpty ||
                    t.columns.any((column) => column.needsDateConfirmation))) {
              rethrow;
            }
            inspection = native;
            layoutLimited = true;
          } else if (error.code != 'visual_verification_timeout') {
            rethrow;
          }
          selected = ImportedCalendarFile(
            name: selected.name,
            extractedText: selected.extractedText,
            ocrTokens: selected.ocrTokens,
            visualVerificationIncomplete: true,
          );
        }
        // Native extraction consumes its URI at start. A late response must
        // neither merge text nor discard a subsequent picker's pending URI.
        if (!mounted || _processingCancelRequested) return;
        if (ocrResult != null && selected.extractedText == null) {
          selected = ocrResult;
        } else if (ocrResult != null) {
          selected = ImportedCalendarFile(
            name: selected.name,
            extractedText: mergePdfRecognizedText(
              selectableText: selected.extractedText!,
              documentReadText: ocrResult.extractedText!,
            ),
            visualVerificationIncomplete:
                ocrResult.visualVerificationIncomplete,
            ocrTokens: mergePdfTextAndOcrTokens(
              textLayerTokens: selected.ocrTokens,
              ocrTokens: ocrResult.ocrTokens,
            ),
          );
        }
      }
      if (!mounted || _processingCancelRequested) return;
      if (!append) _directoryMatchedSavedSupervisorIds.clear();
      _setProcessingStage('Finding tables, rows and date columns');
      final sourceName = _batchSourceName(selected.name, append: append);
      stagedAlias = sourceName;
      final fileName = selected.name.toLowerCase();
      if (selected.extractedText case final extractedText?) {
        final zone = await ref.read(deviceTimeZoneIdProvider.future);
        if (!mounted || _processingCancelRequested) return;
        final isNamedRoster = fileName.contains('roster');
        final sourceType =
            !isNamedRoster && _isExamTimetable(selected.name, extractedText)
            ? ScheduleImportSourceType.examTimetableOcr
            : fileName.endsWith('.pdf')
            ? ScheduleImportSourceType.pdfOcr
            : ScheduleImportSourceType.imageOcr;
        documentType = sourceType;
        inspection ??= await inspectPositionedRoster(
          selected.ocrTokens,
          selectable: selectablePdfTokens,
        );
        if (!mounted || _processingCancelRequested) return;
        final detection = inspection!.matrix;
        final legendDetection = inspection.legend;
        _setProcessingStage('Checking names, dates and schedule cells');
        _setProcessingStage('Checking saved supervisors');
        final supervisorProposals = _mergeSupervisorProposals(
          await _newSupervisorProfilesFromTokens(
            selected.ocrTokens,
            fallbackText: extractedText,
          ),
          append: append,
        );
        if (!mounted || _processingCancelRequested) return;
        _setProcessingStage('Preparing the document review');
        if (detection.candidates.isNotEmpty) {
          if (!mounted) return;
          final suggested = detection.candidates.length == 1
              ? const RosterGridImportParser().suggestedStartFromPdf(
                  detection.candidates.single,
                  selected.ocrTokens,
                  selected.name,
                )
              : null;
          _rosterStaffSearchController.clear();
          setState(() {
            if (!append) _clearStagedImportFields();
            _rosterStaffSearch = '';
            _showAllRosterStaffRows = false;
            _previewPdf = previewBytes;
            _openRosterPdfDigest = pdfDigest;
            _step = _SmartImportStep.confirmDates;
            _sourceName = sourceName;
            _sourceType = append ? ScheduleImportSourceType.batch : sourceType;
            _recognizedText = extractedText;
            _rosterDetection = detection;
            _rosterLegendDetection = legendDetection;
            _visualLayoutLimited = layoutLimited;
            _stageSupervisorProfiles(supervisorProposals);
            _selectedRosterTable = 0;
            _selectedRosterRow = null;
            _suggestedRosterYear = suggested != null;
            _rosterFirstDate =
                suggested ??
                _inferredRosterFirstDate(detection.candidates.first);
            _rosterDateOverrides = const {};
            _rosterDatesConfirmed = false;
            _partialRosterDatesAcknowledged = false;
            _rosterDateCoverageNotice = null;
            _unresolvedRosterCells = const [];
            _visualVerificationIncomplete =
                selected!.visualVerificationIncomplete;
            _notices = [
              if (append) ..._notices,
              if (_visualVerificationIncomplete)
                ScheduleImportNotice(_visualCheckNotice),
            ];
          });
          return;
        }
        if (isNamedRoster) {
          if (!append && mounted) setState(_clearStagedImportFields);
          _mergeBatchRows(const [], [
            if (selected.visualVerificationIncomplete)
              const ScheduleImportNotice(
                'The visual cross-check timed out. Selectable PDF text was kept, but the roster grid was not recognized. No shifts were added; review the text manually.',
              ),
          ]);
          if (mounted) {
            setState(() {
              _step = _SmartImportStep.review;
              _sourceName = sourceName;
              _sourceType = append
                  ? ScheduleImportSourceType.batch
                  : sourceType;
              _recognizedText = extractedText;
              _rosterLegendDetection = legendDetection;
              _stageSupervisorProfiles(supervisorProposals);
              _error = _unreadableDates;
            });
          }
          return;
        }
        final preview = await _ocrParser.parse(
          text: extractedText,
          sourceName: sourceName,
          timeZoneId: zone,
          examTimetable:
              sourceType == ScheduleImportSourceType.examTimetableOcr,
        );
        if (!mounted || _processingCancelRequested) return;
        final existingItems = await ref
            .read(scheduleRepositoryProvider)
            .getItems();
        final byId = {for (final item in existingItems) item.id: item};
        if (!mounted || _processingCancelRequested) return;
        final unusedExistingOcrItems = existingItems
            .where(_hasOcrProvenance)
            .toList();
        final matchedOcrIds = <String>{};
        final incoming = [
          for (final proposal in preview.proposals)
            _ocrReviewRow(
              proposal,
              byId: byId,
              unusedExistingOcrItems: unusedExistingOcrItems,
              matchedOcrIds: matchedOcrIds,
            ),
        ];
        final rosterGridMissing = isNamedRoster && preview.proposals.isEmpty;
        if (!append && mounted) {
          setState(() {
            _clearStagedImportFields();
            _visualVerificationIncomplete =
                selected!.visualVerificationIncomplete;
          });
        } else if (mounted) {
          setState(() {
            _visualVerificationIncomplete =
                _visualVerificationIncomplete ||
                selected!.visualVerificationIncomplete;
          });
        }
        _mergeBatchRows(incoming, [
          if (!rosterGridMissing) ...preview.notices,
          if (selected.visualVerificationIncomplete)
            ScheduleImportNotice(_visualCheckNotice),
        ]);
        if (mounted) {
          setState(() {
            _step = _SmartImportStep.review;
            _sourceName = sourceName;
            _sourceType = append ? ScheduleImportSourceType.batch : sourceType;
            _recognizedText = extractedText;
            _stageSupervisorProfiles(supervisorProposals);
            if (preview.proposals.isEmpty && supervisorProposals.isEmpty) {
              _error = rosterGridMissing
                  ? _unreadableDates
                  : _unreadableSchedule;
            }
          });
        }
        return;
      }
      final ScheduleImportPreview preview;
      final ScheduleImportSourceType sourceType;
      if (fileName.endsWith('.ics')) {
        sourceType = ScheduleImportSourceType.ics;
        documentType = sourceType;
        final zone = await ref.read(deviceTimeZoneIdProvider.future);
        if (!mounted || _processingCancelRequested) return;
        final text = utf8.decode(selected.bytes!, allowMalformed: false);
        preview = await _parser.parse(
          text,
          sourceName: sourceName,
          floatingTimeZoneId: zone,
        );
      } else if (fileName.endsWith('.csv')) {
        sourceType = ScheduleImportSourceType.csv;
        documentType = sourceType;
        final text = _decodeCsv(selected.bytes!);
        final inspection = await inspectCsvRoster(text);
        if (!mounted || _processingCancelRequested) return;
        final matrix = inspection.matrix;
        if (matrix.candidates.isNotEmpty) {
          final supplementalPreview = await _csvParser
              .parseSupplementalTimetableTables(
                matrix.sourceMatrix,
                sourceName: sourceName,
              );
          final supervisorProposals = _mergeSupervisorProposals(
            await _newSupervisorProfiles(text),
            append: append,
          );
          if (!mounted || _processingCancelRequested) return;
          _stageRosterGrid(
            matrix,
            sourceName: sourceName,
            sourceType: sourceType,
            append: append,
            supervisorProposals: supervisorProposals,
            legendDetection: _rosterLegendParser.detect(matrix.sourceTokens),
            supplementalPreview: supplementalPreview,
          );
          return;
        }
        final headers = inspection.headers;
        final previewRoster = inspection.coworkers;
        if (previewRoster != null) {
          await _stageCoworkerRoster(
            previewRoster,
            sourceName: sourceName,
            sourceType: sourceType,
            append: append,
          );
          return;
        }
        if (_needsColumnMapping(headers)) {
          if (!mounted) return;
          setState(() {
            if (!append) _clearStagedImportFields();
            _step = _SmartImportStep.mapColumns;
            _sourceName = sourceName;
            _sourceType = append ? ScheduleImportSourceType.batch : sourceType;
            _pendingTableBytes = selected?.bytes;
            _pendingTableName = sourceName;
            _pendingTableOriginalName = selected?.name;
            _pendingTableType = sourceType;
            _pendingTableSourceUri = selected?.sourceUri;
            _pendingTableSourceDigest = digest;
            _tableHeaders = headers;
            _columnSelections = _suggestColumns(headers);
          });
          return;
        }
        preview = await _csvParser.parse(text, sourceName: sourceName);
      } else if (fileName.endsWith('.xlsx')) {
        sourceType = ScheduleImportSourceType.xlsx;
        documentType = sourceType;
        final inspection = await inspectXlsxRoster(selected.bytes!);
        if (!mounted || _processingCancelRequested) return;
        final matrix = inspection.matrix;
        if (matrix.candidates.isNotEmpty) {
          final supplementalPreview = await _csvParser
              .parseSupplementalTimetableTables(
                matrix.sourceMatrix,
                sourceName: sourceName,
              );
          final supervisorProposals = _mergeSupervisorProposals(
            await _newSupervisorProfiles(matrix.sourceText),
            append: append,
          );
          if (!mounted || _processingCancelRequested) return;
          _stageRosterGrid(
            matrix,
            sourceName: sourceName,
            sourceType: sourceType,
            append: append,
            supervisorProposals: supervisorProposals,
            legendDetection: _rosterLegendParser.detect(matrix.sourceTokens),
            supplementalPreview: supplementalPreview,
          );
          return;
        }
        final headers = inspection.headers;
        final previewRoster = inspection.coworkers;
        if (previewRoster != null) {
          await _stageCoworkerRoster(
            previewRoster,
            sourceName: sourceName,
            sourceType: sourceType,
            append: append,
          );
          return;
        }
        if (_needsColumnMapping(headers)) {
          if (!mounted) return;
          setState(() {
            if (!append) _clearStagedImportFields();
            _step = _SmartImportStep.mapColumns;
            _sourceName = sourceName;
            _sourceType = append ? ScheduleImportSourceType.batch : sourceType;
            _pendingTableBytes = selected?.bytes;
            _pendingTableName = sourceName;
            _pendingTableOriginalName = selected?.name;
            _pendingTableType = sourceType;
            _pendingTableSourceUri = selected?.sourceUri;
            _pendingTableSourceDigest = digest;
            _tableHeaders = headers;
            _columnSelections = _suggestColumns(headers);
          });
          return;
        }
        preview = await _xlsxParser.parse(
          selected.bytes!,
          sourceName: sourceName,
        );
      } else {
        throw const FormatException(
          'Choose an ICS, CSV, Excel (.xlsx), PDF, or supported image file.',
        );
      }
      if (!mounted || _processingCancelRequested) return;
      final existingItems = await ref
          .read(scheduleRepositoryProvider)
          .getItems();
      if (!mounted || _processingCancelRequested) return;
      final localLegends = await ref
          .read(workCodeLegendRepositoryProvider)
          .getItems();
      if (!mounted || _processingCancelRequested) return;
      final reviewedProposals = [
        for (final proposal in preview.proposals)
          _withLocalLegendMeaning(proposal, localLegends),
      ];
      if (!mounted) return;
      final incoming = _matchExistingRows(reviewedProposals, existingItems);
      if (!append && mounted) setState(_clearStagedImportFields);
      _mergeBatchRows(incoming, preview.notices);
      if (mounted) {
        setState(() {
          _step = _SmartImportStep.review;
          _sourceName = sourceName;
          _sourceType = append ? ScheduleImportSourceType.batch : sourceType;
        });
      }
      if (preview.proposals.isEmpty && preview.notices.isEmpty) {
        setState(() => _error = 'This calendar has no events to review.');
      }
    } on Object catch (error) {
      if (mounted && !_processingCancelRequested) {
        setState(() {
          _error = _friendlyError(error);
        });
      }
    } finally {
      // Publish source evidence only for a successfully staged file. An
      // alias disambiguates display names, it never replaces the picker name.
      if (mounted && !_processingCancelRequested && _error == null &&
          stagedAlias != null && stagedAlias == _sourceName &&
          originalName != null && documentType != null) {
        _documents[stagedAlias] = (
          name: originalName, type: documentType, digest: digest,
          parserVersion: documentType.parserVersion,
        );
      }
      // End processing only after restoring the staged draft. The next
      // setState schedules its automatic save.
      if (mounted && _processingCancelRequested) {
        _appendIncoming = previousAppend;
        _error = previousError;
        _directoryMatchedSavedSupervisorIds
          ..clear()
          ..addAll(previousSupervisorIds);
      }
      _endProcessing();
    }
  }

  void _beginProcessing(String stage) {
    _processingTimer?.cancel();
    _processingStopwatch
      ..reset()
      ..start();
    _elapsedLabel.value = _processingElapsed;
    _showProcessingSteps = false;
    _processingStepIndex = _processingStepFor(stage);
    _processingCancelRequested = false;
    _completedProcessingSteps.clear();
    _skippedProcessingSteps.clear();
    if (_processingStepIndex > 0) {
      _completedProcessingSteps.add(0);
      for (var index = 1; index < _processingStepIndex; index++) {
        _skippedProcessingSteps.add(index);
      }
    }
    if (mounted) setState(() => _loading = true);
    // Ticking the clock must not rebuild the staged roster behind the overlay.
    _processingTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_processingStopwatch.isRunning) {
        _elapsedLabel.value = _processingElapsed;
      }
    });
  }

  void _setProcessingStage(String stage) {
    if (!mounted) return;
    setState(() {
      final nextStep = _processingStepFor(stage);
      if (nextStep > _processingStepIndex) {
        _completedProcessingSteps.add(_processingStepIndex);
        for (var index = _processingStepIndex + 1; index < nextStep; index++) {
          _skippedProcessingSteps.add(index);
        }
        _processingStepIndex = nextStep;
      }
    });
  }

  int _processingStepFor(String stage) {
    if (stage.startsWith('Reading selectable text')) return 1;
    if (stage.startsWith('Checking scanned regions')) return 2;
    if (stage.startsWith('Finding tables') ||
        stage.startsWith('Reading table rows')) {
      return 3;
    }
    if (stage.startsWith('Checking names') ||
        stage.startsWith('Checking saved supervisors') ||
        stage.startsWith('Matching rows')) {
      return 4;
    }
    if (stage.startsWith('Preparing the document review')) return 5;
    return 0;
  }

  String _processingStepStatus(int index) {
    if (_completedProcessingSteps.contains(index)) return 'Complete';
    if (_skippedProcessingSteps.contains(index)) return 'Not needed';
    if (index == _processingStepIndex) {
      return _processingCancelRequested ? 'Stopping' : 'Processing';
    }
    return 'Pending';
  }

  Widget _processingStepRow(BuildContext context, int index) {
    final status = _processingStepStatus(index);
    final colors = Theme.of(context).colorScheme;
    final icon = switch (status) {
      'Complete' => Icons.check_circle,
      'Processing' || 'Stopping' => Icons.radio_button_checked,
      'Not needed' => Icons.remove_circle_outline,
      _ => Icons.radio_button_unchecked,
    };
    final color = switch (status) {
      'Complete' => colors.primary,
      'Processing' || 'Stopping' => colors.tertiary,
      'Not needed' => colors.onSurfaceVariant,
      _ => colors.outline,
    };
    final label = Text(
      _processingSteps[index],
      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
        color: index == _processingStepIndex
            ? colors.onSurface
            : colors.onSurfaceVariant,
        fontWeight: index == _processingStepIndex
            ? FontWeight.w600
            : FontWeight.normal,
      ),
    );
    final state = Text(
      status,
      style: Theme.of(context).textTheme.bodySmall?.copyWith(
        color: colors.onSurfaceVariant,
      ),
    );
    final stack = MediaQuery.textScalerOf(context).scale(14) >= 20;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Semantics(
        container: true,
        liveRegion: index == _processingStepIndex,
        child: Row(
          key: ValueKey('smart-import-processing-step-$index'),
          children: [
            Icon(icon, size: 20, color: color),
            const SizedBox(width: 12),
            Expanded(
              child: stack
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [label, state],
                    )
                  : label,
            ),
            if (!stack) ...[const SizedBox(width: 8), state],
          ],
        ),
      ),
    );
  }

  void _requestProcessingCancel() {
    if (_processingCancelRequested) return;
    setState(() => _processingCancelRequested = true);
  }

  void _endProcessing() {
    _processingTimer?.cancel();
    _processingTimer = null;
    _processingStopwatch.stop();
    _processingCancelRequested = false;
    if (mounted) setState(() => _loading = false);
  }

  String get _processingElapsed {
    final seconds = _processingStopwatch.elapsed.inSeconds;
    final minutes = (seconds ~/ 60).toString().padLeft(2, '0');
    final remainder = (seconds % 60).toString().padLeft(2, '0');
    return '$minutes:$remainder elapsed';
  }

  Widget _processingOverlay(BuildContext context) {
    return ColoredBox(
      color: Theme.of(context).colorScheme.surface,
      child: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: (constraints.maxHeight - 40).clamp(
                  0,
                  double.infinity,
                ),
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: Semantics(
                    container: true,
                    explicitChildNodes: true,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.document_scanner_outlined,
                              size: 24,
                              color: Theme.of(context).colorScheme.primary,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                'Reading your document',
                                key: const ValueKey(
                                  'smart-import-processing-title',
                                ),
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 18),
                        if (_showProcessingSteps)
                          for (
                            var index = 0;
                            index < _processingSteps.length;
                            index++
                          )
                            _processingStepRow(context, index)
                        else
                          _processingStepRow(context, _processingStepIndex),
                        const SizedBox(height: 16),
                        const LinearProgressIndicator(),
                        const SizedBox(height: 10),
                        Text(
                          _processingCancelRequested
                              ? 'Stopping after the current document read.'
                              : 'Your file stays on this device. You can review the results before saving.',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        const SizedBox(height: 6),
                        ValueListenableBuilder<String>(
                          valueListenable: _elapsedLabel,
                          builder: (context, elapsed, _) => Text(
                            elapsed,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                        Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          children: [
                            TextButton(
                              onPressed: () => setState(() {
                                _showProcessingSteps = !_showProcessingSteps;
                              }),
                              child: Text(
                                _showProcessingSteps ? 'Hide steps' : 'Show steps',
                              ),
                            ),
                            TextButton(
                              onPressed: _processingCancelRequested
                                  ? null
                                  : _requestProcessingCancel,
                              child: Text(
                                _processingCancelRequested
                                    ? 'Stopping…'
                                    : 'Cancel processing',
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  bool _needsColumnMapping(List<String> headers) {
    const canonical = {
      'date',
      'end_date',
      'title',
      'category',
      'start',
      'end',
      'time_zone',
      'source_id',
      'employee',
      'employee_identity',
      'employer',
      'department',
      'job_role',
      'code',
      'code_meaning',
      'coworkers',
      'coworker_codes',
      'reporting_instruction',
      'location',
      'notes',
      'supervisor_name',
      'supervisor_phone',
      'contact_name',
      'contact_phone',
    };
    final normalized = headers
        .map((header) => header.trim().toLowerCase())
        .toSet();
    return !{'date', 'title', 'category'}.every(normalized.contains) ||
        normalized.any((header) => !canonical.contains(header)) ||
        headers.any(_looksLikeEmployeeHeader);
  }

  bool _looksLikeEmployeeHeader(String header) {
    final normalized = header
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
        .replaceAll(RegExp(r'^_|_$'), '');
    return const {
      'employee',
      'employee_name',
      'employee_full_name',
      'staff',
      'staff_name',
      'staff_full_name',
      'person',
      'person_name',
      'worker',
      'worker_name',
      'associate',
      'associate_name',
    }.contains(normalized);
  }

  bool _looksLikeEmployeeIdHeader(String header) {
    final normalized = header
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
        .replaceAll(RegExp(r'^_|_$'), '');
    return const {
      'employee_id',
      'staff_id',
      'person_id',
      'worker_id',
      'employee_number',
      'staff_number',
      'person_number',
    }.contains(normalized);
  }

  Future<List<SupervisorProfile>> _newSupervisorProfiles(String text) async {
    return _profilesFromEntries(await parseRosterSupervisors(text));
  }

  Future<List<SupervisorProfile>> _newSupervisorProfilesFromTokens(
    List<OcrTextToken> tokens, {
    required String fallbackText,
  }) async {
    if (tokens.isEmpty) return _newSupervisorProfiles(fallbackText);
    return _profilesFromEntries(await parsePositionedSupervisors(tokens));
  }

  Future<List<SupervisorProfile>> _profilesFromEntries(
    Iterable<ParsedSupervisorRosterEntry> entries,
  ) async {
    if (!mounted || _processingCancelRequested || entries.isEmpty) {
      return const [];
    }
    final existing = await ref.read(supervisorRepositoryProvider).getItems();
    if (!mounted || _processingCancelRequested) return const [];
    _savedSupervisorProfiles = existing;
    final observations = <String, int>{};
    for (final entry in entries) {
      final key = _normalizeStaffName(entry.name);
      observations[key] = (observations[key] ?? 0) + entry.observationCount;
    }
    final proposals = <SupervisorProfile>[];
    for (final entry in entries) {
      final key = _normalizeStaffName(entry.name);
      final matches = existing
          .where((profile) => _normalizeStaffName(profile.name) == key)
          .toList(growable: false);
      if (observations[key] != 1 || matches.length > 1 ||
          (matches.isNotEmpty && matches.single.type != entry.type)) {
        // A repeated observation could be another person or duplicated OCR.
        // Use draft-local proposal IDs, never a name-based saved identity.
        for (var i = 0; i < entry.observationCount; i++) {
          proposals.add(SupervisorProfile(
            id: 'review-supervisor-${_newDraftId()}',
            name: entry.name,
            type: entry.type,
          ));
        }
      } else if (matches.length == 1) {
        _directoryMatchedSavedSupervisorIds.add(matches.single.id);
      } else {
        proposals.add(
          SupervisorProfile(
            id: 'roster-supervisor-${sha256.convert(utf8.encode(jsonEncode([key, entry.type.name]))).toString().substring(0, 24)}',
            name: entry.name,
            type: entry.type,
          ),
        );
      }
    }
    return proposals;
  }

  List<SupervisorProfile> _mergeSupervisorProposals(
    List<SupervisorProfile> incoming, {
    required bool append,
  }) {
    if (!append) return incoming;
    final merged = {
      for (final profile in [
        ..._supervisorProposals,
        ..._selectedManualRosterSupervisors(),
        ...incoming,
      ]) profile.id: profile,
    };
    return List.unmodifiable(merged.values);
  }

  // The next document reuses table/row slots. Carry reviewed profiles in
  // the batch, never the old checkboxes or bindings to those positions.
  void _stageSupervisorProfiles(List<SupervisorProfile> profiles) {
    final previous = _supervisorProposals.map((profile) => profile.id).toSet();
    _selectedSupervisorIds = {
      for (final profile in profiles)
        if ((!_visualLayoutLimited && !previous.contains(profile.id) &&
                !_needsIdentityDecision(profile)) ||
            _selectedSupervisorIds.contains(profile.id))
          profile.id,
    };
    _supervisorProposals = profiles;
    _manualRosterSupervisorProfiles.clear();
    _selectedManualRosterSupervisorCandidateKeys.clear();
    _rosterSupervisorProfileChoices.clear();
    _unassignedSupervisorProfiles.clear();
  }

  String _normalizeStaffName(String name) => name
      .toLowerCase()
      .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
      .trim()
      .replaceAll(RegExp(r'\s+'), ' ');

  Widget _supervisorObservation(SupervisorProfile profile, int position) {
    void decide(bool include) {
      setState(() {
        final ids = {..._selectedSupervisorIds};
        if (include) {
          ids.add(profile.id);
          _excludedSupervisorIds.remove(profile.id);
        } else {
          ids.remove(profile.id);
          _excludedSupervisorIds.add(profile.id);
        }
        _selectedSupervisorIds = ids;
      });
    }

    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(profile.name),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Entry $position. Check for a duplicate or a saved person before adding.'),
          Wrap(spacing: 8, children: [
            ChoiceChip(
              label: const Text('Add as separate person'),
              selected: _selectedSupervisorIds.contains(profile.id),
              onSelected: _loading || _saving ? null : (_) => decide(true),
            ),
            ChoiceChip(
              label: const Text('Exclude entry'),
              selected: _excludedSupervisorIds.contains(profile.id),
              onSelected: _loading || _saving ? null : (_) => decide(false),
            ),
          ]),
        ],
      ),
    );
  }

  String _supervisorReviewSummary() {
    final pending = _pendingSupervisorCount;
    if (pending > 0) {
      return pending == 1
          ? '1 supervisor entry needs review'
          : '$pending supervisor entries need review';
    }
    final savedMatches = _matchedSavedSupervisorProfileCount();
    final newSelections = _newlySelectedSupervisorCount();
    final savedLabel = savedMatches == 1
        ? 'saved supervisor matched'
        : 'saved supervisors matched';
    final newLabel = newSelections == 1
        ? 'new supervisor selected'
        : 'new supervisors selected';
    if (savedMatches == 0 && newSelections == 0) {
      return 'Select supervisors if needed';
    }
    if (savedMatches == 0) return '$newSelections $newLabel';
    if (newSelections == 0) return '$savedMatches $savedLabel';
    return '$savedMatches $savedLabel · $newSelections $newLabel';
  }

  List<_RosterSupervisorCandidate> _availableRosterSupervisorCandidates() {
    final detection = _rosterDetection;
    if (detection == null ||
        _selectedRosterTable < 0 ||
        _selectedRosterTable >= detection.candidates.length) {
      return const [];
    }
    final knownNames = {
      for (final profile in _supervisorProposals)
        _normalizeStaffName(profile.name),
    };
    final rows = detection.candidates[_selectedRosterTable].rows;
    final nameCounts = <String, int>{};
    for (final row in rows) {
      final key = _normalizeStaffName(row.label);
      if (key.isNotEmpty) {
        nameCounts.update(key, (count) => count + 1, ifAbsent: () => 1);
      }
    }
    final candidates = <_RosterSupervisorCandidate>[];
    for (var rowIndex = 0; rowIndex < rows.length; rowIndex++) {
      final row = rows[rowIndex];
      if (row.labelNeedsReview) continue;
      final name = row.label.trim().replaceAll(RegExp(r'\s+'), ' ');
      final key = _normalizeStaffName(name);
      final savedMatches = _savedSupervisorProfiles
          .where((profile) => _normalizeStaffName(profile.name) == key)
          .toList(growable: false);
      final alreadySavedIdentityIsClear =
          name.isNotEmpty && nameCounts[key] == 1 && savedMatches.length == 1;
      if (name.isNotEmpty &&
          !alreadySavedIdentityIsClear &&
          (!knownNames.contains(key) ||
              nameCounts[key]! > 1 ||
              savedMatches.length > 1)) {
        candidates.add(
          _RosterSupervisorCandidate(
            key: '$_selectedRosterTable-$rowIndex',
            name: name,
            rowIndex: rowIndex,
            duplicateName: nameCounts[key]! > 1,
          ),
        );
      }
    }
    return List.unmodifiable(candidates);
  }

  int _matchedSavedSupervisorProfileCount() {
    final matchedProfileIds = <String>{
      for (final id in _directoryMatchedSavedSupervisorIds)
        if (_savedSupervisorProfiles.any((profile) => profile.id == id)) id,
    };
    final detection = _rosterDetection;
    if (detection == null ||
        _selectedRosterTable < 0 ||
        _selectedRosterTable >= detection.candidates.length) {
      return 0;
    }
    final rows = detection.candidates[_selectedRosterTable].rows;
    final counts = <String, int>{};
    for (final row in rows) {
      if (row.labelNeedsReview) continue;
      final key = _normalizeStaffName(row.label);
      if (key.isNotEmpty) {
        counts.update(key, (count) => count + 1, ifAbsent: () => 1);
      }
    }
    for (final key in counts.keys) {
      final savedMatches = _savedSupervisorProfiles.where(
        (profile) => _normalizeStaffName(profile.name) == key,
      );
      if (counts[key] == 1 && savedMatches.length == 1) {
        matchedProfileIds.add(savedMatches.single.id);
      }
    }
    for (final selected in _selectedManualRosterSupervisors()) {
      if (_savedSupervisorProfiles.any((saved) => saved.id == selected.id)) {
        matchedProfileIds.add(selected.id);
      }
    }
    return matchedProfileIds.length;
  }

  int _newlySelectedSupervisorCount() {
    final newManualSelections = _selectedManualRosterSupervisorCandidateKeys
        .where((key) {
          final selected = _manualRosterSupervisorProfiles[key];
          return selected == null ||
              !_savedSupervisorProfiles.any((saved) => saved.id == selected.id);
        })
        .length;
    return _selectedSupervisorIds.length + newManualSelections;
  }

  List<SupervisorProfile> _supervisorProfileOptions(
    _RosterSupervisorCandidate candidate,
  ) {
    final name = _normalizeStaffName(candidate.name);
    final matches = <String, SupervisorProfile>{
      for (final profile in _savedSupervisorProfiles)
        if (_normalizeStaffName(profile.name) == name &&
            !_manualRosterSupervisorProfiles.entries.any((entry) =>
                entry.key != candidate.key && entry.value.id == profile.id))
          profile.id: profile,
    };
    for (final profile in _unassignedSupervisorProfiles) {
      if (profile.id.trim().isEmpty ||
          _normalizeStaffName(profile.name) != name ||
          _savedSupervisorProfiles.any((saved) => saved.id == profile.id) ||
          _manualRosterSupervisorProfiles.entries.any(
            (entry) => entry.key != candidate.key && entry.value.id == profile.id,
          )) {
        continue;
      }
      matches.putIfAbsent(profile.id, () => profile);
    }
    return matches.values.toList(growable: false);
  }

  void _setRosterSupervisorProfileChoice(
    _RosterSupervisorCandidate candidate,
    String? choice,
  ) {
    if (choice == null ||
        !_selectedManualRosterSupervisorCandidateKeys.contains(candidate.key)) {
      return;
    }
    setState(() {
      _rosterSupervisorProfileChoices[candidate.key] = choice;
      if (choice == _createNewSupervisorChoice) {
        _manualRosterSupervisorProfiles.remove(candidate.key);
      } else {
        final matches = _supervisorProfileOptions(candidate);
        final selected = matches.where((profile) => profile.id == choice);
        if (selected.isEmpty) {
          _rosterSupervisorProfileChoices.remove(candidate.key);
          _manualRosterSupervisorProfiles.remove(candidate.key);
          return;
        }
        _manualRosterSupervisorProfiles[candidate.key] = selected.first;
      }
    });
  }

  Map<String, String> _supervisorEvidence() {
    final tables = _rosterDetection?.candidates;
    if (tables == null || _selectedRosterTable < 0 ||
        _selectedRosterTable >= tables.length) {
      return {};
    }
    final table = tables[_selectedRosterTable];
    final result = <String, String>{};
    for (final (index, row) in table.rows.indexed) {
      final key = '$_selectedRosterTable-$index';
      if (!_selectedManualRosterSupervisorCandidateKeys.contains(key) ||
          row.labelNeedsReview) {
        continue;
      }
      result[key] = sha256.convert(utf8.encode(jsonEncode([
        _sourceName, _openRosterPdfDigest, table.page, row.rowId,
        _normalizeStaffName(row.label), row.nameEvidenceRevision,
        row.confirmedNameEvidenceRevision, row.markers,
        for (final cell in row.cells) cell.text,
      ]))).toString();
    }
    return result;
  }

  void _recheckSupervisorEvidence(Map<String, Object?> prior) {
    final current = _supervisorEvidence();
    final rows = _rosterDetection?.candidates;
    final labels = <String, String>{
      if (rows != null && _selectedRosterTable >= 0 && _selectedRosterTable < rows.length)
        for (final (i, row) in rows[_selectedRosterTable].rows.indexed)
          '$_selectedRosterTable-$i': _normalizeStaffName(row.label),
    };
    final invalid = <String>{};
    for (final key in _selectedManualRosterSupervisorCandidateKeys) {
      final profile = _manualRosterSupervisorProfiles[key];
      if (!current.containsKey(key) ||
          (prior.containsKey(key) && prior[key] != current[key]) ||
          (profile != null && labels[key] != _normalizeStaffName(profile.name))) {
        invalid.add(key);
      }
    }
    if (invalid.isEmpty) return;
    for (final key in invalid) {
      _selectedManualRosterSupervisorCandidateKeys.remove(key);
      _rosterSupervisorProfileChoices.remove(key);
      final profile = _manualRosterSupervisorProfiles.remove(key);
      if (profile != null && !_unassignedSupervisorProfiles.contains(profile)) {
        _unassignedSupervisorProfiles.add(profile);
      }
    }
    _notices = [
      ..._notices,
      const ScheduleImportNotice('Roster identity changed. Review affected supervisors again.'),
    ];
  }

  List<SupervisorProfile> _selectedManualRosterSupervisors() => [
    for (final key in _selectedManualRosterSupervisorCandidateKeys)
      ?_manualRosterSupervisorProfiles[key],
  ];

  void _setRosterSupervisorSelected(
    _RosterSupervisorCandidate candidate,
    bool selected,
  ) {
    if (selected) {
      setState(
        () => _selectedManualRosterSupervisorCandidateKeys.add(candidate.key),
      );
      return;
    }
    setState(() {
      _selectedManualRosterSupervisorCandidateKeys.remove(candidate.key);
      _manualRosterSupervisorProfiles.remove(candidate.key);
      _rosterSupervisorProfileChoices.remove(candidate.key);
    });
  }

  void _setRosterSupervisorType(
    _RosterSupervisorCandidate candidate,
    SupervisorType? type,
  ) {
    if (type == null ||
        !_selectedManualRosterSupervisorCandidateKeys.contains(candidate.key) ||
        (_rosterSupervisorProfileChoices[candidate.key] != null &&
            _rosterSupervisorProfileChoices[candidate.key] !=
                _createNewSupervisorChoice)) {
      return;
    }
    final sourceIdentity = sha256
        .convert(utf8.encode(jsonEncode([
          _sourceName, _openRosterPdfDigest, _recognizedText, _savedWorkplace,
          _normalizeStaffName(candidate.name), _rosterFirstDate?.toIso8601String(),
        ])))
        .toString()
        .substring(0, 16);
    final identitySeed =
        '$sourceIdentity-$_selectedRosterTable-${candidate.rowIndex}';
    final id =
        'roster-supervisor-${sha256.convert(utf8.encode(identitySeed)).toString().substring(0, 24)}';
    setState(() {
      _manualRosterSupervisorProfiles[candidate.key] = SupervisorProfile(
        id: id,
        name: candidate.name,
        type: type,
      );
    });
  }

  void _stageRosterGrid(
    RosterGridDetection detection, {
    required String sourceName,
    required ScheduleImportSourceType sourceType,
    required bool append,
    List<SupervisorProfile> supervisorProposals = const [],
    RosterLegendDetection? legendDetection,
    ScheduleImportPreview? supplementalPreview,
  }) {
    if (!mounted) return;
    _rosterStaffSearchController.clear();
    setState(() {
      if (!append) _clearStagedImportFields();
      _step = _SmartImportStep.confirmDates;
      _sourceName = sourceName;
      _sourceType = append ? ScheduleImportSourceType.batch : sourceType;
      _recognizedText = null;
      _previewPdf = null;
      _openRosterPdfDigest = null;
      _rosterDetection = detection;
      _supplementalTimetablePreview = supplementalPreview;
      _rosterLegendDetection = legendDetection;
      _selectedRosterTable = 0;
      _selectedRosterRow = null;
      _rosterStaffSearch = '';
      _showAllRosterStaffRows = false;
      _suggestedRosterYear = false;
      _rosterFirstDate = _inferredRosterFirstDate(detection.candidates.first);
      _rosterDateOverrides = const {};
      _rosterDatesConfirmed = false;
      _partialRosterDatesAcknowledged = false;
      _rosterDateCoverageNotice = null;
      _unresolvedRosterCells = const [];
      _coworkerRosterDetected = false;
      _stageSupervisorProfiles(supervisorProposals);
    });
  }

  Future<void> _stageCoworkerRoster(
    CoworkerRosterPreview preview, {
    required String sourceName,
    required ScheduleImportSourceType sourceType,
    required bool append,
  }) async {
    final savedItems = await ref.read(scheduleRepositoryProvider).getItems();
    if (!mounted || _processingCancelRequested) return;
    final occurrenceRows = await ref
        .read(workOccurrenceCoworkerRepositoryProvider)
        .getAll();
    if (!mounted || _processingCancelRequested) return;
    final occurrenceCoworkersByKey = {
      for (final row in occurrenceRows)
        '${row.shiftItemId}|${row.occurrenceDate}': row,
    };
    final byId = {for (final item in savedItems) item.id: item};
    // Call-outs are eligible only for coworker links. A normal event import
    // must never replace a call-out with a rostered shift.
    final candidates = savedItems.where(
      (item) => _canMatchOcrProposal(item) ||
          item.workCategory == WorkCategory.callOut,
    ).toList();
    final matchedIds = <String>{};
    final incoming = <_ImportRow>[];
    final notices = [
      for (final notice in preview.notices) ScheduleImportNotice(notice),
    ];
    for (final assignment in preview.assignments) {
      final sourceText =
          'Coworker roster · ${assignment.date} · ${assignment.code}';
      // Discover all candidates first. The ambiguity check below must
      // see every employer before deciding whether these are split blocks.
      final matches = candidates.where((item) => _matchesRosterIdentity(
        item, assignment, allowCallOut: true, findPossibleEmployers: true,
      )).toList(growable: false);
      if (matches.isEmpty) {
        notices.add(
          ScheduleImportNotice(
            'No saved shift matches ${assignment.code} on ${assignment.date}; coworkers were not added.',
          ),
        );
        continue;
      }
      if (matches.length > 1 &&
          (matches.any((item) => item.workCategory == WorkCategory.callOut) ||
              !_shareRosterEmployer(matches))) {
        // A shared date and code cannot establish a split across employers
        // or between a scheduled shift and a call-out.
        notices.add(
          ScheduleImportNotice(
            'More than one shift matches ${assignment.code} on ${assignment.date}. No coworkers were added for this date.',
          ),
        );
        continue;
      }
      for (final savedShift in matches) {
        final proposal = ScheduleImportProposal(
          item: savedShift.copyWith(coworkers: assignment.coworkers),
          sourceText: sourceText,
        );
        final row = _ocrReviewRow(
          proposal,
          byId: byId,
          unusedExistingOcrItems: candidates,
          coworkerDate: assignment.date,
          matchedOcrIds: matchedIds,
          rosterProposal: true,
          occurrenceCoworkersByKey: occurrenceCoworkersByKey,
          sourceName: sourceName,
        );
        if (row.existing != null && row.coworkerOnly) {
          incoming.add(
            assignment.sameRosterCodeVerified &&
                    (savedShift.workCategory != WorkCategory.callOut ||
                        (assignment.employer?.trim().isNotEmpty == true &&
                            savedShift.employerName?.trim().isNotEmpty == true))
                ? row
                : row.copyWith(included: false),
          );
        }
      }
    }
    if (!append && mounted) setState(_clearStagedImportFields);
    _mergeBatchRows(incoming, notices);
    if (!mounted) return;
    setState(() {
      _step = _SmartImportStep.review;
      _sourceName = sourceName;
      _sourceType = append ? ScheduleImportSourceType.batch : sourceType;
      _coworkerRosterDetected = true;
      _error = incoming.isEmpty && notices.isEmpty
          ? 'No coworker rows matched saved shifts. Your schedule was not changed.'
          : null;
    });
  }

  void _mergeBatchRows(
    List<_ImportRow> incoming,
    List<ScheduleImportNotice> notices,
  ) {
    final append = _appendIncoming;
    final combinedRows = _mergeCoworkerOnlyRows(
      append ? [..._rows, ...incoming] : incoming,
    );
    final duplicates = _duplicateBatchGroups(combinedRows);
    final duplicateIndexes = duplicates.values
        .expand((indexes) => indexes)
        .toSet();
    setState(() {
      _rows = [
        for (var index = 0; index < combinedRows.length; index++)
          duplicateIndexes.contains(index)
              ? combinedRows[index].copyWith(included: false)
              : _visualVerificationIncomplete &&
                    index >= (append ? _rows.length : 0)
              ? combinedRows[index].copyWith(included: false)
              : combinedRows[index],
      ];
      _notices = [
        if (append) ..._notices,
        ...notices,
        if (duplicates.isNotEmpty)
          const ScheduleImportNotice(
            'Some shifts use the same date and code in more than one file, even when the times differ. They are unchecked until you choose the correct version.',
          ),
      ];
      _appendIncoming = false;
    });
  }

  List<_ImportRow> _mergeCoworkerOnlyRows(List<_ImportRow> rows) {
    final merged = <_ImportRow>[];
    final indexesByOccurrence = <String, int>{};
    for (final row in rows) {
      if (!row.coworkerOnly) {
        merged.add(row);
        continue;
      }
      final key =
          '${row.proposal.item.id}|${row.rosterOccurrenceDate ?? row.proposal.item.startDate}';
      final priorIndex = indexesByOccurrence[key];
      if (priorIndex == null) {
        indexesByOccurrence[key] = merged.length;
        merged.add(row);
        continue;
      }
      final prior = merged[priorIndex];
      final names = [...prior.proposal.item.coworkers];
      final links = _mergeEvidence(prior.associations, row.associations);
      for (final name in [
        for (final raw in row.proposal.item.coworkers)
          if (!row.associations.any((link) => link.name == raw)) raw,
        for (final link in links)
          if (link.isDirectFor(row.proposal.item.code ?? '')) link.name,
      ]) {
        if (!names.any(
          (existing) =>
              existing.trim().toLowerCase() == name.trim().toLowerCase(),
        )) {
          names.add(name);
        }
      }
      merged[priorIndex] = prior.copyWith(
        associations: links,
        proposal: ScheduleImportProposal(
          item: prior.proposal.item.copyWith(coworkers: names),
          sourceText:
              '${prior.proposal.sourceText}\n${row.proposal.sourceText}',
        ),
      );
    }
    return merged;
  }

  String _batchSourceName(String sourceName, {required bool append}) {
    if (!append) return sourceName;
    final existing = {
      ..._documents.keys,
      ..._rosterLegendProposalsBySource.keys,
      ..._rosterLegendConflictsBySource.keys,
      ..._rosterLegendConflictPeersBySource.keys,
      ?_sourceName,
      for (final name
          in _rows.map((row) => row.effectiveSourceName).whereType<String>())
        name,
    };
    if (!existing.contains(sourceName)) return sourceName;
    final extensionIndex = sourceName.lastIndexOf('.');
    final hasExtension = extensionIndex > 0;
    final stem = hasExtension
        ? sourceName.substring(0, extensionIndex)
        : sourceName;
    final extension = hasExtension ? sourceName.substring(extensionIndex) : '';
    var copy = 2;
    var candidate = '$stem ($copy)$extension';
    while (existing.contains(candidate)) {
      copy++;
      candidate = '$stem ($copy)$extension';
    }
    return candidate;
  }

  Map<String, String> _suggestColumns(List<String> headers) {
    final result = <String, String>{};
    final hasEmployeeName = headers.any(_looksLikeEmployeeHeader);
    for (final header in headers) {
      final normalized = header.trim().toLowerCase();
      if (_tableFields.containsKey(normalized)) {
        result[normalized] = header;
      } else if (_looksLikeEmployeeHeader(header)) {
        result['employee'] = header;
      } else if (_looksLikeEmployeeIdHeader(header)) {
        result[hasEmployeeName ? 'employee_identity' : 'employee'] = header;
      }
    }
    return result;
  }

  Future<void> _continueMappedImport() async {
    final sourceName = _pendingTableName;
    final sourceType = _pendingTableType;
    final bytes = _pendingTableBytes;
    if (sourceName == null || sourceType == null || bytes == null) return;
    final mapping = <String, String>{};
    for (final entry in _columnSelections.entries) {
      if (entry.value.isNotEmpty) mapping[entry.value] = entry.key;
    }
    final employeeHeader = mapping.entries
        .where((entry) => entry.value == 'employee')
        .map((entry) => entry.key)
        .toList();
    if (employeeHeader.isNotEmpty) {
      try {
        final identityHeaders = mapping.entries
            .where((entry) => entry.value == 'employee_identity')
            .map((entry) => entry.key)
            .toList(growable: false);
        final identityHeader = identityHeaders.isEmpty
            ? null
            : identityHeaders.first;
        final employees = sourceType == ScheduleImportSourceType.csv
            ? _csvParser.inspectEmployees(
                _decodeCsv(bytes),
                employeeColumn: employeeHeader.first,
                identityColumn: identityHeader,
              )
            : _xlsxParser.inspectEmployees(
                bytes,
                employeeColumn: 'employee',
                identityColumn: identityHeader == null
                    ? null
                    : 'employee_identity',
                headerMapping: mapping,
              );
        if (!mounted) return;
        setState(() {
          _pendingHeaderMapping = mapping;
          _pendingEmployees = employees;
          _employeeSearch.clear();
          _selectedEmployeeKey = null;
          _step = _SmartImportStep.chooseStaff;
        });
        return;
      } on Object catch (error) {
        if (mounted) setState(() => _error = _friendlyError(error));
        return;
      }
    }
    await _applyMappedImport(mapping);
  }

  Future<void> _applyMappedImport(Map<String, String> mapping) async {
    final sourceName = _pendingTableName;
    final sourceType = _pendingTableType;
    final bytes = _pendingTableBytes;
    if (sourceName == null || sourceType == null || bytes == null) return;
    _beginProcessing('Reading table rows');
    setState(() => _error = null);
    try {
      final preview = sourceType == ScheduleImportSourceType.csv
          ? await _csvParser.parse(
              _decodeCsv(bytes),
              sourceName: sourceName,
              headerMapping: mapping,
              selectedEmployeeName: _selectedEmployee?.name,
              selectedEmployeeIdentity:
                  _selectedEmployee?.identityValue.isEmpty == true
                  ? null
                  : _selectedEmployee?.identityValue,
            )
          : await _xlsxParser.parse(
              bytes,
              sourceName: sourceName,
              headerMapping: mapping,
              selectedEmployeeName: _selectedEmployee?.name,
              selectedEmployeeIdentity:
                  _selectedEmployee?.identityValue.isEmpty == true
                  ? null
                  : _selectedEmployee?.identityValue,
            );
      if (!mounted || _processingCancelRequested) return;
      _setProcessingStage('Matching rows with saved schedule data');
      await _showPreview(preview, sourceName, sourceType);
      if (mounted && !_processingCancelRequested) {
        setState(() {
          _pendingTableBytes = null;
          _pendingTableName = null;
          _pendingTableOriginalName = null;
          _pendingTableType = null;
          _pendingTableSourceUri = null;
          _pendingTableSourceDigest = null;
          _tableHeaders = const [];
          _columnSelections = const {};
          _pendingHeaderMapping = const {};
          _pendingEmployees = const [];
          _selectedEmployeeKey = null;
        });
      }
    } on Object catch (error) {
      if (mounted && !_processingCancelRequested) {
        setState(() {
          _error = _friendlyError(error);
        });
      }
    } finally {
      _endProcessing();
    }
  }

  EmployeeImportChoice? get _selectedEmployee {
    final key = _selectedEmployeeKey;
    if (key == null) return null;
    for (final employee in _pendingEmployees) {
      if (employee.selectionKey == key) return employee;
    }
    return null;
  }

  Future<void> _showPreview(
    ScheduleImportPreview preview,
    String sourceName,
    ScheduleImportSourceType sourceType,
  ) async {
    final existingItems = await ref.read(scheduleRepositoryProvider).getItems();
    if (!mounted || _processingCancelRequested) return;
    final localLegends = await ref
        .read(workCodeLegendRepositoryProvider)
        .getItems();
    if (!mounted || _processingCancelRequested) return;
    final reviewedProposals = [
      for (final proposal in preview.proposals)
        _withLocalLegendMeaning(proposal, localLegends),
    ];
    final append = _appendIncoming;
    final matchedRows = _matchExistingRows(reviewedProposals, existingItems);
    final coworkerResult = await _attachEmployeeRowCoworkers(
      matchedRows,
      preview.coworkerLinks,
      sourceName: sourceName,
    );
    if (!mounted || _processingCancelRequested) return;
    _mergeBatchRows(coworkerResult.$1, [
      ...preview.notices,
      ...coworkerResult.$2,
    ]);
    setState(() {
      _step = _SmartImportStep.review;
      _sourceName = sourceName;
      _sourceType = append ? ScheduleImportSourceType.batch : sourceType;
      _error = preview.proposals.isEmpty && preview.notices.isEmpty
          ? 'This calendar has no events to review.'
          : null;
    });
  }

  Future<(List<_ImportRow>, List<ScheduleImportNotice>)>
  _attachEmployeeRowCoworkers(
    List<_ImportRow> sourceRows,
    List<ScheduleImportCoworkerLink> links, {
    required String sourceName,
  }) async {
    if (links.isEmpty) {
      return (sourceRows, const <ScheduleImportNotice>[]);
    }
    final occurrenceRows = await ref
        .read(workOccurrenceCoworkerRepositoryProvider)
        .getAll();
    final coworkersByOccurrence = {
      for (final row in occurrenceRows)
        '${row.shiftItemId}|${row.occurrenceDate}': row.coworkers,
    };
    String codeKey(String? value) =>
        value?.replaceAll(RegExp(r'\s+'), '').toUpperCase() ?? '';

    final rows = [...sourceRows];
    final notices = <ScheduleImportNotice>[];
    for (final link in links) {
      final candidates = <int>[];
      for (var index = 0; index < rows.length; index++) {
        final row = rows[index];
        final item = row.proposal.item;
        if (item.kind != ScheduleKind.work ||
            item.workCategory != WorkCategory.shift ||
            item.startDate != link.date ||
            codeKey(item.code) != codeKey(link.rosterCode)) {
          continue;
        }
        candidates.add(index);
      }
      var matchedIndexes = candidates;
      if (candidates.length > 1) {
        matchedIndexes = link.interval == null
            ? const []
            : candidates.where((index) {
                return rows[index].proposal.item.intervals.contains(
                  link.interval,
                );
              }).toList();
        if (matchedIndexes.length != 1) {
          notices.add(
            ScheduleImportNotice(
              'Coworkers for ${link.rosterCode} on ${link.date} could not be matched to one shift time. Review this link.',
            ),
          );
          continue;
        }
      }
      if (matchedIndexes.length != 1) continue;
      for (final index in matchedIndexes) {
        final row = rows[index];
        final item = row.proposal.item;
        final existing = row.existing;
        final savedSource = existing?.importProvenance;
        final rosterBacked =
            savedSource != null &&
            (savedSource.format == 'Shift & Study CSV v1' ||
                const {
                      'csv-roster-table',
                      'xlsx-roster-table',
                      'pdf-ocr',
                      'image-ocr',
                    }.contains(savedSource.format) &&
                    savedSource.sourceText.startsWith('Roster cell '));
        final occurrenceDate = existing == null ? null : item.startDate;
        final occurrenceKey = existing == null
            ? null
            : '${existing.id}|${item.startDate}';
        final savedCoworkers = existing == null
            ? const <String>[]
            : coworkersByOccurrence[occurrenceKey] ?? existing.coworkers;
        if (existing != null && !rosterBacked && savedCoworkers.isNotEmpty) {
          notices.add(
            ScheduleImportNotice(
              'Coworkers for ${link.rosterCode} on ${link.date} were not changed because the matching saved shift has no roster source. Review that shift separately.',
            ),
          );
          continue;
        }
        // This employee roster supplies the complete named group for its
        // source-identified shift occurrence. Do not retain people from an
        // older version of the same roster row.
        final merged = <String>[];
        for (final name in [...item.coworkers, ...link.coworkerNames]) {
          if (!merged.any(
            (saved) => saved.trim().toLowerCase() == name.trim().toLowerCase(),
          )) {
            merged.add(name);
          }
        }
        if (merged.isEmpty) continue;
        final sameCoworkers =
            merged.length == savedCoworkers.length &&
            merged.every(
              (name) => savedCoworkers.any(
                (saved) =>
                    saved.trim().toLowerCase() == name.trim().toLowerCase(),
              ),
            );
        if (sameCoworkers) {
          if (existing != null && item.coworkers.length != merged.length) {
            rows[index] = row.copyWith(
              proposal: ScheduleImportProposal(
                item: item.copyWith(coworkers: merged),
                sourceText: row.proposal.sourceText,
                studyShiftSeriesId: row.proposal.studyShiftSeriesId,
                studyShiftExpandedThrough:
                    row.proposal.studyShiftExpandedThrough,
              ),
            );
          }
          continue;
        }

        if (existing == null) {
          rows[index] = row.copyWith(
            proposal: ScheduleImportProposal(
              item: item.copyWith(coworkers: merged),
              sourceText: row.proposal.sourceText,
              studyShiftSeriesId: row.proposal.studyShiftSeriesId,
              studyShiftExpandedThrough: row.proposal.studyShiftExpandedThrough,
            ),
          );
          continue;
        }

        final updatedSavedShift = existing.copyWith(coworkers: merged);
        // The dated roster link and the editable shift can diverge after a
        // manual change. Protect names in either record from silent removal.
        final removesSavedName = [...existing.coworkers, ...savedCoworkers].any(
          (saved) => !merged.any(
            (name) => name.trim().toLowerCase() == saved.trim().toLowerCase(),
          ),
        );
        rows[index] = _ImportRow(
          proposal: ScheduleImportProposal(
            item: updatedSavedShift,
            sourceText: row.proposal.sourceText,
          ),
          existing: existing,
          included: !removesSavedName,
          coworkerOnly: true,
          requiresCoworkerReplacementConfirmation: removesSavedName,
          rosterOccurrenceDate: occurrenceDate,
          reviewedCoworkers: coworkersByOccurrence[occurrenceKey],
          sourceName: sourceName,
        );
      }
    }
    return (rows, notices);
  }

  ScheduleImportProposal _withLocalLegendMeaning(
    ScheduleImportProposal proposal,
    List<WorkCodeLegend> legends,
  ) {
    final item = proposal.item;
    if (item.kind != ScheduleKind.work || item.code == null) {
      return proposal;
    }
    final normalizedCode = item.code!.trim().toLowerCase();
    final normalizedEmployer =
        (item.employerName?.trim().isNotEmpty == true
                ? item.employerName
                : _savedWorkplace)
            ?.trim()
            .toLowerCase() ??
        '';
    var matchingLegends = legends.where((legend) {
      final legendEmployer = legend.employer.trim().toLowerCase();
      return legend.code.trim().toLowerCase() == normalizedCode &&
          legend.appliesOn(item.startDate) &&
          (legendEmployer.isEmpty ||
              normalizedEmployer.isEmpty ||
              legendEmployer == normalizedEmployer);
    }).toList();
    final startMinute = item.intervals.isEmpty
        ? null
        : item.intervals.first.startMinute;
    if (matchingLegends.length > 1 && startMinute != null) {
      final timed = matchingLegends.where((legend) {
        if (legend.timeWindows.isEmpty) return false;
        return legend.timeWindows.any((window) {
          if (!window.isValid) return false;
          return window.endDayOffset == 0
              ? startMinute >= window.startMinute &&
                    startMinute < window.endMinute
              : startMinute >= window.startMinute ||
                    startMinute < window.endMinute;
        });
      }).toList();
      if (timed.isNotEmpty) matchingLegends = timed;
    }
    final matchedLegend = matchingLegends.length == 1
        ? matchingLegends.single
        : null;
    final existingMeaning = item.codeMeaning?.trim() ?? '';
    final legendMeaning = matchedLegend?.assignmentDetails.trim() ?? '';
    final meaning = legendMeaning.isNotEmpty ? legendMeaning : existingMeaning;
    final titleIsOnlyCode = item.title.trim().toLowerCase() == normalizedCode;
    final codePrefix = RegExp(
      '^\\s*${RegExp.escape(item.code!.trim())}(?:\\s*[-–—:·|]\\s*|\\s+)(.+)\$',
      caseSensitive: false,
    ).firstMatch(item.title);
    final titleWithoutCode = codePrefix?.group(1)?.trim();
    final titleHasCodePrefix = titleWithoutCode?.isNotEmpty == true;
    if (!titleIsOnlyCode && !titleHasCodePrefix && meaning == existingMeaning) {
      return proposal;
    }
    final titleMeaning = meaning.isNotEmpty ? meaning : titleWithoutCode ?? '';

    final titleEmployer =
        [matchedLegend?.employer, item.employerName, _savedWorkplace]
            .map((value) => value?.trim() ?? '')
            .firstWhere((value) => value.isNotEmpty, orElse: () => '');
    final normalizedMeaning = titleMeaning
        .toLowerCase()
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final titleIsMeaningOnly =
        normalizedMeaning.isNotEmpty &&
        item.title.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim() ==
            normalizedMeaning;
    final generatedTitle =
        titleIsOnlyCode || titleHasCodePrefix || titleIsMeaningOnly;
    final title = generatedTitle
        ? suggestWorkShiftTitle(
            code: item.code!,
            confirmedDescription: titleMeaning,
            employer: titleEmployer,
            references: matchedLegend?.flightIds ?? const [],
          )
        : item.title;
    return ScheduleImportProposal(
      item: item.copyWith(
        title: title,
        codeMeaning: titleMeaning,
        employerName:
            item.employerName ?? (titleEmployer.isEmpty ? null : titleEmployer),
      ),
      sourceText: proposal.sourceText,
      studyShiftSeriesId: proposal.studyShiftSeriesId,
      studyShiftExpandedThrough: proposal.studyShiftExpandedThrough,
    );
  }

  List<_ImportRow> _matchExistingRows(
    List<ScheduleImportProposal> proposals,
    List<ScheduleItem> existingItems,
  ) {
    final byId = {for (final item in existingItems) item.id: item};
    final matchedIds = <String>{};
    return [
      for (final proposal in proposals)
        _matchExistingRow(proposal, existingItems, byId, matchedIds),
    ];
  }

  _ImportRow _matchExistingRow(
    ScheduleImportProposal proposal,
    List<ScheduleItem> existingItems,
    Map<String, ScheduleItem> byId,
    Set<String> matchedIds,
  ) {
    final proposed = proposal.item;
    final exactIdMatch = byId[proposed.id];
    final semanticMatch = exactIdMatch == null
        ? _takeMatchingSavedShift(proposed, existingItems, matchedIds)
        : const _OcrMatchResult();
    final existing =
        exactIdMatch ??
        semanticMatch.item ??
        (semanticMatch.ambiguous
            ? null
            : _takeMatchingSavedDayMarker(proposed, existingItems, matchedIds));
    if (existing != null) matchedIds.add(existing.id);
    final matchedProposal = existing == null
        ? proposal
        : ScheduleImportProposal(
            item: _withItemId(proposed, existing),
            sourceText: proposal.sourceText,
          );
    return _ImportRow(
      proposal: matchedProposal,
      existing: existing,
      included: existing == null && !semanticMatch.ambiguous,
      ambiguousMatch: semanticMatch.ambiguous,
    );
  }

  // Keep supplied timings intact through review and draft recovery. Only
  // synthesize a reminder for new timed shifts at the point of saving.
  bool _newTimedShift(_ImportRow row) =>
      row.existing == null &&
      !row.coworkerOnly &&
      row.proposal.item.kind == ScheduleKind.work &&
      row.proposal.item.workCategory == WorkCategory.shift &&
      !row.proposal.item.hasNoTime;

  bool _canAddReminder(_ImportRow row) =>
      _newTimedShift(row) && row.proposal.item.reminderMinutesBefore == null;

  _OcrMatchResult _takeMatchingSavedShift(
    ScheduleItem proposed,
    List<ScheduleItem> candidates,
    Set<String> matchedIds,
  ) {
    if (!_isTimedCodedShift(proposed)) return const _OcrMatchResult();
    final matches = candidates
        .where((candidate) => _sameImportedShift(candidate, proposed))
        .toList(growable: false);
    if (matches.length != 1 || matchedIds.contains(matches.single.id)) {
      return _OcrMatchResult(ambiguous: matches.isNotEmpty);
    }
    return _OcrMatchResult(item: matches.single);
  }

  bool _isTimedCodedShift(ScheduleItem item) =>
      item.kind == ScheduleKind.work &&
      item.workCategory == WorkCategory.shift &&
      !item.hasNoTime &&
      (item.code?.trim().isNotEmpty ?? false);

  bool _sameImportedShift(ScheduleItem saved, ScheduleItem proposed) {
    String normalizeCode(String? value) =>
        value?.replaceAll(RegExp(r'\s+'), '').toUpperCase() ?? '';
    String normalizeEmployer(String? value) =>
        value?.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase() ?? '';

    final savedEmployer = normalizeEmployer(saved.employerName);
    final proposedEmployer = normalizeEmployer(proposed.employerName);
    return _isTimedCodedShift(saved) &&
        _occursOn(saved, proposed.startDate) &&
        normalizeCode(saved.code) == normalizeCode(proposed.code) &&
        (savedEmployer.isEmpty ||
            proposedEmployer.isEmpty ||
            savedEmployer == proposedEmployer) &&
        saved.intervals.length == proposed.intervals.length &&
        List.generate(
          saved.intervals.length,
          (index) => saved.intervals[index] == proposed.intervals[index],
        ).every((matches) => matches);
  }

  ScheduleItem? _takeMatchingSavedDayMarker(
    ScheduleItem proposed,
    List<ScheduleItem> candidates,
    Set<String> matchedIds,
  ) {
    if (!_isSavedDayMarker(proposed)) return null;
    for (final candidate in candidates) {
      if (!matchedIds.contains(candidate.id) &&
          _sameSavedDayMarker(candidate, proposed)) {
        return candidate;
      }
    }
    return null;
  }

  bool _isSavedDayMarker(ScheduleItem item) =>
      item.kind == ScheduleKind.work &&
      (item.isDayOff ||
          item.workCategory == WorkCategory.dayOff ||
          item.workCategory == WorkCategory.restDay) &&
      item.intervals.isEmpty &&
      (item.code?.trim().isNotEmpty ?? false);

  bool _sameSavedDayMarker(ScheduleItem saved, ScheduleItem proposed) {
    if (!_isSavedDayMarker(saved) ||
        saved.startDate != proposed.startDate ||
        saved.workCategory != proposed.workCategory ||
        saved.code?.trim().toLowerCase() !=
            proposed.code?.trim().toLowerCase()) {
      return false;
    }

    String normalize(String value) =>
        value.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();
    final savedEmployer = normalize(saved.employerName ?? '');
    final proposedEmployer = normalize(proposed.employerName ?? '');
    if (savedEmployer.isNotEmpty &&
        proposedEmployer.isNotEmpty &&
        savedEmployer != proposedEmployer) {
      return false;
    }
    final sameTitle = normalize(saved.title) == normalize(proposed.title);
    return sameTitle ||
        (savedEmployer.isNotEmpty && savedEmployer == proposedEmployer);
  }

  Future<bool> _confirmLocalRecognition() async {
    // Time spent reading and deciding on this disclosure is not document
    // processing time. Keep the progress display honest while it is open.
    final wasRunning = _processingStopwatch.isRunning;
    if (wasRunning) _processingStopwatch.stop();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Document privacy'),
        content: const Text(
          'StudyShift reads this file on device. '
          'Text recognition works offline. '
          'Your document and recognized text are not sent.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Not now'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Continue'),
          ),
        ],
      ),
    );
    if (wasRunning && mounted && confirmed == true) {
      _processingStopwatch.start();
    }
    return confirmed == true;
  }

  DateTime? _inferredRosterFirstDate(RosterGridCandidate candidate) {
    if (candidate.columns.isEmpty) return null;
    final first = candidate.columns.first;
    final month = first.month;
    final year = first.year;
    if (month == null || year == null) return null;
    final date = DateTime(year, month, first.dayNumber);
    if (date.year != year ||
        date.month != month ||
        date.day != first.dayNumber) {
      return null;
    }
    return date;
  }

  Future<void> _chooseRosterFirstDate() async {
    final initial = _rosterFirstDate ?? DateTime.now();
    final selected = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(initial.year - 2),
      lastDate: DateTime(initial.year + 5),
      helpText: 'Confirm the first roster date',
    );
    if (selected != null && mounted) {
      setState(() {
        _suggestedRosterYear = false;
        _rosterFirstDate = DateTime(
          selected.year,
          selected.month,
          selected.day,
        );
        _rosterDateOverrides = const {};
        _rosterDatesConfirmed = false;
        _partialRosterDatesAcknowledged = false;
        _rosterDateCoverageNotice = null;
      });
    }
  }

  Future<void> _chooseRosterColumnDate(
    int columnIndex,
    DateTime current,
  ) async {
    final selected = await showDatePicker(
      context: context,
      initialDate: current,
      firstDate: DateTime(current.year - 2),
      lastDate: DateTime(current.year + 5),
      helpText: 'Confirm roster date ${columnIndex + 1}',
    );
    if (selected == null || !mounted) return;
    setState(() {
      _rosterDateOverrides = {
        ..._rosterDateOverrides,
        columnIndex: DateTime(selected.year, selected.month, selected.day),
      };
      if (columnIndex == 0) {
        _suggestedRosterYear = false;
        _rosterFirstDate = _rosterDateOverrides[0];
      }
      _rosterDatesConfirmed = false;
      _partialRosterDatesAcknowledged = false;
      _rosterDateCoverageNotice = null;
    });
  }

  Future<void> _buildRosterGridDrafts({_ImportRow? recheck}) async {
    final detection = _rosterDetection;
    final firstDate = _rosterFirstDate;
    final selectedRow = _selectedRosterRow;
    if (detection == null ||
        firstDate == null ||
        selectedRow == null ||
        !_rosterDatesConfirmed) {
      return;
    }
    final table = detection.candidates[_selectedRosterTable];
    if (selectedRow < 0 || selectedRow >= table.rows.length) return;
    final lowerSourceName = _sourceName?.toLowerCase() ?? '';
    final importFormat = lowerSourceName.endsWith('.pdf')
        ? 'pdf-ocr'
        : lowerSourceName.endsWith('.csv')
        ? 'csv-roster-table'
        : lowerSourceName.endsWith('.xlsx')
        ? 'xlsx-roster-table'
        : 'image-ocr';
    try {
      const resolver = RosterGridSelectionResolver();
      final selection = resolver.resolve(
        detection: detection,
        candidateIndex: _selectedRosterTable,
        selectedRowIndex: selectedRow,
        firstDate: firstDate,
        dateOverrides: _rosterDateOverrides,
      );
      final linkedPages = resolver.resolveContiguousPagesForPerson(
        detection: detection,
        candidateIndex: _selectedRosterTable,
        selectedRowIndex: selectedRow,
        firstDate: firstDate,
        dateOverrides: _rosterDateOverrides,
      );
      final pageSelections =
          linkedPages ??
          [
            RosterGridPageSelection(
              candidateIndex: _selectedRosterTable,
              rowIndex: selectedRow,
              selection: selection,
            ),
          ];
      final sourceCells =
          <
            ({
              int candidateIndex,
              int rowIndex,
              int columnIndex,
              RosterGridSelectionCell cell,
            })
          >[
            for (final page in pageSelections)
              for (
                var columnIndex = 0;
                columnIndex < page.selection.cells.length;
                columnIndex++
              )
                (
                  candidateIndex: page.candidateIndex,
                  rowIndex: page.rowIndex,
                  columnIndex: columnIndex,
                  cell: page.selection.cells[columnIndex],
                ),
          ];
      final dates = sourceCells.map((source) => source.cell.date).toList();
      final deviceZone = await ref.read(deviceTimeZoneIdProvider.future);
      final rosterZone = _rosterTimeZoneId?.trim().isNotEmpty == true
          ? _rosterTimeZoneId!.trim()
          : deviceZone;
      final zoneCheck = CivilTimeResolver().resolve(
        CivilDate(firstDate.year, firstDate.month, firstDate.day),
        12 * 60,
        rosterZone,
      );
      if (zoneCheck.status == CivilTimeStatus.invalidTimeZone) {
        throw const FormatException(
          'Enter a recognized IANA time zone, such as America/Barbados.',
        );
      }
      final legends = await ref
          .read(workCodeLegendRepositoryProvider)
          .getItems();
      final existingItems = await ref.read(scheduleRepositoryProvider).getItems();
      if (!mounted) return;
      final rosterDays = dates.map(CivilDate.fromDateTime).toSet();
      final legacy = existingItems.where((item) =>
          rosterDays.contains(item.startDate) &&
          _rosterEmployerKey(item.employerName).isEmpty &&
          _isImportedRosterCell(item));
      if (legacy.isNotEmpty) {
        if (recheck != null) {
          throw const FormatException('Review the roster employer again before confirming hours.');
        }
        final employers = <String, String>{
          for (final name in [
            _savedWorkplace,
            for (final item in existingItems)
              if (item.kind == ScheduleKind.work) item.employerName,
            for (final legend in legends)
              if (rosterDays.any(legend.appliesOn)) legend.employer,
          ])
            if (_rosterEmployerKey(name).isNotEmpty) _rosterEmployerKey(name): name!.trim(),
        };
        if (employers.length > 1) {
          final selected = await showDialog<String>(
            context: context,
            builder: (dialog) => SimpleDialog(
              title: const Text('Which employer is this roster for?'),
              children: [
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 24),
                  child: Text('Some older entries have no employer. This choice applies to this review only.'),
                ),
                for (final employer in employers.values)
                  SimpleDialogOption(
                    onPressed: () => Navigator.pop(dialog, employer),
                    child: Text(employer),
                  ),
                SimpleDialogOption(
                  onPressed: () => Navigator.pop(dialog),
                  child: const Text('Cancel'),
                ),
              ],
            ),
          );
          if (!mounted || selected == null) return;
          _savedWorkplace = selected;
        } else if (employers.isNotEmpty) {
          _savedWorkplace = employers.values.single;
        }
      }
      final proposedDefinitions = <WorkCodeLegend>[];
      final currentRosterDefinitions = <WorkCodeLegend>[];
      final definitionConflicts = <WorkCodeLegend>[];
      final definitionConflictPeers = <String, List<WorkCodeLegend>>{};
      if (_rosterDatesConfirmed && dates.isNotEmpty) {
        final orderedDates = [...dates]..sort((a, b) => a.compareTo(b));
        final first = orderedDates.first;
        final last = orderedDates.last;
        final parsedByCode = <String, List<WorkCodeLegend>>{};
        for (final parsed
            in _rosterLegendDetection?.definitions ??
                const <WorkCodeLegend>[]) {
          parsedByCode
              .putIfAbsent(parsed.code.trim().toUpperCase(), () => [])
              .add(parsed);
        }
        // Structured rows can explicitly list separate assignments for the
        // same shift. Conflicting scan readings must stay separate choices.
        final structured = importFormat == 'csv-roster-table' ||
            importFormat == 'xlsx-roster-table';
        for (final codeEntries in parsedByCode.values) {
          final uniqueEntries = <WorkCodeLegend>[];
          for (final entry in codeEntries) {
            final equivalentIndex = uniqueEntries.indexWhere(
              (known) =>
                  _sameLegendWindows(known.timeWindows, entry.timeWindows) &&
                  known.employer.trim().toLowerCase() ==
                      entry.employer.trim().toLowerCase() &&
                  _sameLegendAssignment(known, entry, structured: structured) &&
                  (structured ||
                      setEquals(_legendReferences(known), _legendReferences(entry))),
            );
            if (equivalentIndex >= 0) {
              if (structured) {
                final known = uniqueEntries[equivalentIndex];
                uniqueEntries[equivalentIndex] = known.copyWith(
                  flightIds: {
                    ..._legendReferences(known),
                    ..._legendReferences(entry),
                  }.toList(),
                );
              }
              continue;
            }
            uniqueEntries.add(entry);
          }
          if (uniqueEntries.length > 1) {
            // Multiple incompatible definitions for one code cannot share
            // an effective period. Leave them for manual review.
            final datedEntries = [
              for (final entry in uniqueEntries)
                entry.copyWith(
                  employer: entry.employer.trim().isEmpty
                      ? (_savedWorkplace?.trim() ?? '')
                      : entry.employer,
                  effectiveStartDate: CivilDate(
                    first.year,
                    first.month,
                    first.day,
                  ),
                  effectiveEndDate: CivilDate(last.year, last.month, last.day),
                ),
            ];
            definitionConflicts.addAll(datedEntries);
            for (final entry in datedEntries) {
              definitionConflictPeers[entry.id] = [
                for (final peer in datedEntries)
                  if (peer.id != entry.id) peer,
                for (final saved in legends)
                  if (_sameLegendScope(saved, entry) &&
                      saved.overlapsEffectivePeriod(entry))
                    saved,
              ];
            }
            continue;
          }
          if (uniqueEntries.isEmpty) continue;
          final parsed = uniqueEntries.single;
          final imported = parsed.copyWith(
            employer: parsed.employer.trim().isEmpty
                ? (_savedWorkplace?.trim() ?? '')
                : parsed.employer,
            effectiveStartDate: CivilDate(first.year, first.month, first.day),
            effectiveEndDate: CivilDate(last.year, last.month, last.day),
          );
          final sameCode = legends.where(
            (saved) =>
                saved.code.trim().toUpperCase() ==
                imported.code.trim().toUpperCase(),
          );
          final identicalDefinition = sameCode.any(
            (saved) =>
                _sameLegendWindows(saved.timeWindows, imported.timeWindows) &&
                saved.employer.trim().toLowerCase() ==
                    imported.employer.trim().toLowerCase() &&
                _sameLegendAssignment(saved, imported, structured: structured) &&
                setEquals(
                  _legendReferences(saved),
                  _legendReferences(imported),
                ) &&
                saved.coversPeriod(
                  CivilDate(first.year, first.month, first.day),
                  CivilDate(last.year, last.month, last.day),
                ),
          );
          if (identicalDefinition) {
            currentRosterDefinitions.add(imported);
            continue;
          }
          // Use the incoming definition for this roster period only. Saved
          // definitions can inform historical occurrences, but must not make
          // the new roster's cells ambiguous during this preview.
          currentRosterDefinitions.add(imported);
          final idSeed = [
            _sourceName ?? '',
            imported.employer.trim().toLowerCase(),
            imported.code,
            imported.effectiveStartDate,
            imported.effectiveEndDate,
            imported.timeWindows,
            imported.assignmentDetails,
            imported.flightIds,
          ].join('|');
          proposedDefinitions.add(
            WorkCodeLegend(
              id: 'roster-legend-${sha256.convert(utf8.encode(idSeed))}',
              employer: imported.employer,
              code: imported.code,
              assignmentDetails: imported.assignmentDetails,
              flightIds: imported.flightIds,
              assignmentRole: imported.assignmentRole,
              timeWindows: imported.timeWindows,
              effectiveStartDate: imported.effectiveStartDate,
              effectiveEndDate: imported.effectiveEndDate,
            ),
          );
        }
      }
      // Re-evaluate a newly proposed shift against the edited hours. Keep the
      // original file evidence and all other review decisions untouched.
      if (recheck != null) {
        final item = recheck.proposal.item;
        final edits = _rosterLegendProposals.where((d) =>
            d.code == item.code && d.employer == item.employerName &&
            d.appliesOn(item.startDate)).toList();
        final original = proposedDefinitions.indexWhere(
          (d) => edits.length == 1 && d.id == edits.single.id,
        );
        if (original < 0 || edits.single.timeWindows.isEmpty ||
            _withDirectorySnapshot(recheck, legends).directoryDigest != recheck.directoryDigest ||
            _staleDirectoryChoices.contains(edits.single.id) ||
            !_selectedRosterLegendIds.contains(edits.single.id) ||
            proposedDefinitions[original].effectiveStartDate != edits.single.effectiveStartDate ||
            proposedDefinitions[original].effectiveEndDate != edits.single.effectiveEndDate ||
            listEquals(_rosterIntervals(edits.single), item.intervals) ||
            !listEquals(_rosterIntervals(proposedDefinitions[original]), item.intervals) ||
            !listEquals(proposedDefinitions[original].flightIds, edits.single.flightIds) ||
            proposedDefinitions[original].assignmentDetails != edits.single.assignmentDetails ||
            proposedDefinitions[original].assignmentRole != edits.single.assignmentRole) {
          throw const FormatException('Check the original roster and assignment again.');
        }
        proposedDefinitions[original] = edits.single;
      }
      final replacingCodeKeys = {
        for (final entry in proposedDefinitions)
          '${entry.employer.trim().toLowerCase()}|${entry.code.trim().toUpperCase()}',
      };
      // A partially read time can still produce a usable first interval.
      // Review its dependent changes just like the new Directory definition.
      // In a hybrid legend an apparently valid time does not validate a
      // merged description. Keep OCR-only proposals available but unchecked.
      final printedByCode = <String, List<WorkCodeLegend>>{};
      for (final entry in _rosterLegendDetection?.printedDefinitions ??
          const <WorkCodeLegend>[]) {
        (printedByCode[entry.code] ??= []).add(entry);
      }
      bool printedAgrees(WorkCodeLegend entry) {
        if (printedByCode.isEmpty) return true;
        final printed = printedByCode[entry.code];
        return printed != null &&
            printed.length == 1 &&
            _sameLegendWindows(printed.single.timeWindows, entry.timeWindows) &&
            _sameLegendAssignment(printed.single, entry, structured: false) &&
            printed.single.assignmentRole == entry.assignmentRole &&
            setEquals(_legendReferences(printed.single), _legendReferences(entry));
      }
      final alternateScans = <String, List<String>>{
        for (final entry in proposedDefinitions)
          entry.id: ?_rosterLegendDetection?.scanDescriptions[entry.code],
      };
      final uncertainDefinitionIds = {
        for (final entry in proposedDefinitions)
          if (!_rosterLegendParser.isSafeToPreselect(entry) ||
              alternateScans.containsKey(entry.id) || !printedAgrees(entry))
            entry.id,
      };
      final legendsForDrafts = [
        for (final saved in legends)
          if (!replacingCodeKeys.contains(
            '${saved.employer.trim().toLowerCase()}|${saved.code.trim().toUpperCase()}',
          ))
            saved,
        ...proposedDefinitions,
      ];
      final existingOccurrenceCoworkers = await ref
          .read(workOccurrenceCoworkerRepositoryProvider)
          .getAll();
      final occurrenceCoworkersByKey = {
        for (final assignment in existingOccurrenceCoworkers)
          '${assignment.shiftItemId}|${assignment.occurrenceDate}': assignment,
      };
      final byId = {for (final item in existingItems) item.id: item};
      final existingOcrItems = existingItems
          .where(_canMatchOcrProposal)
          .toList();
      final staffDays = <String, List<ScheduleItem>>{};
      for (final saved in existingItems) {
        if (!rosterDays.contains(saved.startDate)) continue;
        final key = rosterPersonDayKey(saved);
        if (key != null) staffDays.putIfAbsent(key, () => []).add(saved);
      }
      final matchedIds = <String>{};
      final proposals = <_ImportRow>[];
      final unresolved = <_RosterCellReview>[];
      for (final source in sourceCells) {
        final table = detection.candidates[source.candidateIndex];
        final selectedRow = source.rowIndex;
        final columnIndex = source.columnIndex;
        final cell = source.cell;
        final date = cell.date;
        bool offerDayOff() {
          if (columnIndex < 0 || columnIndex >= table.rows[selectedRow].cells.length) {
            return false;
          }
          final on = CivilDate(date.year, date.month, date.day);
          return suggestRosterDayOff(
            table,
            table.rows[selectedRow].cells[columnIndex],
            hasDoubleXDefinition: [...legendsForDrafts, ...definitionConflicts].any(
              (entry) => entry.code.trim().toUpperCase() == 'XX' &&
                  entry.matchesWorkplace(_savedWorkplace) && entry.appliesOn(on),
            ),
          );
        }
        if (cell.needsReview && !canAutomaticallyResolveRosterCodeCell(cell)) {
          unresolved.add(
            _RosterCellReview(
              date: date,
              rawCode: cell.rawCode,
              offerDayOff: offerDayOff(),
              columnIndex: columnIndex,
              candidateIndex: source.candidateIndex,
              rowIndex: selectedRow,
              visualReviewRequired: cell.requiresVisualReview,
              alternatives: cell.alternatives,
            ),
          );
          continue;
        }
        if (cell.rawCode.isEmpty) {
          if (isExplicitNoScheduleItemMeaning(cell.visualMeaning)) {
            continue;
          }
          unresolved.add(
            _RosterCellReview(
              date: date,
              rawCode: '',
              columnIndex: columnIndex,
              candidateIndex: source.candidateIndex,
              rowIndex: selectedRow,
            ),
          );
          continue;
        }
        final normalizedCell = cell.rawCode.trim().toUpperCase();
        final staff = table.rows[selectedRow];
        final staffId = staff.labelNeedsReview ? null : staff.staffId;
        // A regular weekly file can reuse the same name, row and column.
        // Keep old IDs only for the very same saved occurrence.
        String cellKey(String text, String? employer) {
          final day = CivilDate(date.year, date.month, date.day);
          final coordinates = '$_sourceName\n${table.page}\n$selectedRow\n$columnIndex\n$text';
          final legacy = sha256.convert(utf8.encode(coordinates)).toString();
          final prior = byId['roster-ocr-$legacy'];
          final scope = _rosterEmployerKey(employer);
          if (staffId != null && scope.isNotEmpty) {
            return sha256.convert(utf8.encode(jsonEncode([
              'staff-v2', scope, staffId, day.toString(), normalizedCell,
            ]))).toString();
          }
          if (prior != null &&
              prior.startDate == day &&
              (_rosterEmployerKey(prior.employerName) == scope ||
                  (prior.workCategory == WorkCategory.dayOff &&
                      _rosterEmployerKey(prior.employerName).isEmpty &&
                      prior.code?.trim().toUpperCase() == normalizedCell))) {
            return legacy;
          }
          final identity = jsonEncode([coordinates, day.toString(), scope]);
          return sha256.convert(utf8.encode(identity)).toString();
        }

        if (_isOffMarker(normalizedCell)) {
          final sourceText = 'Roster cell ${cell.rawCode}';
          final key = cellKey(sourceText, _savedWorkplace);
          final item = _identifyRosterItem(staffId, ScheduleItem(
            id: 'roster-ocr-$key',
            kind: ScheduleKind.work,
            title: 'Day off',
            startDate: CivilDate(date.year, date.month, date.day),
            intervals: const [],
            code: normalizedCell,
            codeMeaning: 'Day off',
            employerName: _savedWorkplace,
            workCategory: WorkCategory.dayOff,
            importProvenance: ScheduleImportProvenance(
              format: importFormat,
              uid: 'roster-cell-$key',
              sourceName: _sourceName ?? 'schedule.pdf',
              sourceText: sourceText,
              importedAt: DateTime.now().toUtc(),
            ),
          ));
          final proposal = ScheduleImportProposal(
            item: item,
            sourceText: sourceText,
          );
          final replacement = _reviewDayOff(
            item, staffDays[rosterPersonDayKey(item)], matchedIds,
            occurrenceCoworkersByKey,
          );
          if (replacement != null) {
            proposals.add(replacement);
            continue;
          }
          final reviewRow = _ocrReviewRow(
            proposal,
            byId: byId,
            unusedExistingOcrItems: existingOcrItems,
            matchedOcrIds: matchedIds,
            rosterProposal: true,
          );
          proposals.add(
            reviewRow.copyWith(
              included:
                  !_visualVerificationIncomplete &&
                  (reviewRow.existing == null || reviewRow.coworkerOnly) &&
                  !reviewRow.ambiguousMatch,
            ),
          );
          continue;
        }
        final matches = legendsForDrafts.where((legend) {
          return legend.code.trim().toUpperCase() == normalizedCell &&
              legend.matchesWorkplace(_savedWorkplace);
        }).toList();
        final day = CivilDate(date.year, date.month, date.day);
        // A conflicting legend is not an omitted legend. Keep the decision
        // on this occurrence, even if an earlier roster had a usable time.
        final requiresChoice = definitionConflicts.any(
          (entry) =>
              entry.code.trim().toUpperCase() == normalizedCell &&
              entry.matchesWorkplace(_savedWorkplace) &&
              entry.appliesOn(day),
        );
        final legend = requiresChoice
            ? null
            : selectCurrentRosterWorkCodeDefinition(matches, day);
        if (legend == null ||
            (!printedAgrees(legend) &&
                _printedShift(normalizedCell) != null &&
                columnIndex >= 0 &&
                columnIndex < table.rows[selectedRow].cells.length &&
                rosterPdfCodeForReview(table.rows[selectedRow].cells[columnIndex]) == normalizedCell)) {
          unresolved.add(
            _RosterCellReview(
              date: date,
              rawCode: cell.rawCode,
              offerDayOff: offerDayOff(),
              columnIndex: columnIndex,
              candidateIndex: source.candidateIndex,
              rowIndex: selectedRow,
            ),
          );
          continue;
        }
        final canPreselect =
            !_visualVerificationIncomplete &&
            !uncertainDefinitionIds.contains(legend.id);
        final nonTimedCategory = nonTimedRosterCategory(legend);
        if (legend.timeWindows.isEmpty && nonTimedCategory == null) {
          unresolved.add(
            _RosterCellReview(
              date: date,
              rawCode: cell.rawCode,
              columnIndex: columnIndex,
              candidateIndex: source.candidateIndex,
              rowIndex: selectedRow,
            ),
          );
          continue;
        }
        final intervals = _rosterIntervals(legend);
        if (nonTimedCategory == null && _unresolvedRosterTime(day, rosterZone, intervals)) {
          unresolved.add(_RosterCellReview(
            date: date,
            rawCode: cell.rawCode,
            columnIndex: columnIndex,
            candidateIndex: source.candidateIndex,
            rowIndex: selectedRow,
            clockConflict: true,
          ));
          continue;
        }
        final sourceText = 'Roster cell ${cell.rawCode}';
        final key = cellKey(sourceText, legend.employer);
        final title = _rosterEventTitle(legend, workplace: _savedWorkplace);
        final shift = _identifyRosterItem(staffId, ScheduleItem(
          id: 'roster-ocr-$key',
          kind: ScheduleKind.work,
          title: title,
          startDate: CivilDate(date.year, date.month, date.day),
          intervals: intervals,
          timeZoneId: nonTimedCategory == null ? rosterZone : null,
          code: legend.code,
          codeMeaning: legend.assignmentDetails,
          employerName: legend.employer,
          workCategory: nonTimedCategory ?? WorkCategory.shift,
          importProvenance: ScheduleImportProvenance(
            format: importFormat,
            uid: 'roster-cell-$key',
            sourceName: _sourceName ?? 'schedule.pdf',
            sourceText: sourceText,
            importedAt: DateTime.now().toUtc(),
          ),
        ));
        final plans = staffDays[rosterPersonDayKey(shift)];
        final changingCode = plans != null && plans.length == 1 &&
            plans.single.code != shift.code;
        final associationReview = nonTimedCategory == null
            ? const RosterGridImportParser().sharedAssignmentsForCell(
                table,
                selectedRow: selectedRow,
                columnIndex: columnIndex,
                code: normalizedCell,
                date: day,
                employer: legend.employer,
                zone: rosterZone,
                automatic: true,
                isExplicitDayOff: changingCode ? _isOffMarker : null,
                rosterVersion: _documents[_sourceName]?.digest ?? _openRosterPdfDigest ?? '',
                peerReviewEmployer: _savedWorkplace,
                legends: [
                  for(final entry in legendsForDrafts)
                    if (legend.employer.trim().isNotEmpty || entry.id == legend.id ||
                      currentRosterDefinitions.any((d)=>d.code==entry.code && d.employer==entry.employer))
                      entry,
                ],
                conflicts: definitionConflicts,
                mappedDates: {
                  for (final other in sourceCells)
                    if (other.candidateIndex == source.candidateIndex &&
                        (columnIndex - other.columnIndex).abs() == 1)
                      other.columnIndex: CivilDate.fromDateTime(
                        other.cell.date,
                      ),
                },
              )
            : null;
        final item = shift.copyWith(
          coworkers: associationReview?.directNames(normalizedCell) ?? const <String>[],
        );
        final proposal = ScheduleImportProposal(
          item: item,
          sourceText: sourceText,
        );
        final staffChange = _reviewCodeChange(
          item, plans, matchedIds,
          occurrenceCoworkersByKey,
          verified: canPreselect &&
              (associationReview?.unresolved ?? 0) == 0 &&
              (associationReview?.links.isEmpty ?? true) &&
              currentRosterDefinitions.any((entry) =>
                  entry.code == legend.code &&
                  entry.employer == legend.employer &&
                  _sameLegendWindows(entry.timeWindows, legend.timeWindows)),
        );
        if (staffChange != null) {
          proposals.add(staffChange);
          continue;
        }
        final splitMatches = _matchingSavedSplitRosterBlocks(
          item,
          existingOcrItems,
        );
        if (splitMatches != null) {
          for (final existing in splitMatches) {
            matchedIds.add(existing.id);
            final prior =
                occurrenceCoworkersByKey['${existing.id}|${existing.startDate}'];
            // A historical split may consist of separate saved items. A
            // reference on a different block cannot attach a worker here.
            final blockLinks = associationReview?.links
                .where(
                  (e) =>
                      prior?.matchesCurrentScope != false &&
                      _rosterEmployerKey(existing.employerName) ==
                          _rosterEmployerKey(item.employerName) &&
                      e.intervals.any(
                        (peer) => existing.intervals.any(
                          (own) =>
                              peer.startEpochMinute + e.dayOffset * 1440 <
                                  own.endEpochMinute &&
                              own.startEpochMinute <
                                  peer.endEpochMinute + e.dayOffset * 1440,
                        ),
                      ),
                )
                .toList();
            final conflicts = _linkConflicts(
              associationReview, prior?.associations ?? const [], blockLinks ?? const [],
            );
            final evidence = blockLinks == null || blockLinks.isEmpty
                ? const <RosterAssociation>[]
                : _mergeEvidence(prior?.associations ?? const [], blockLinks);
            final mergedCoworkers = [...existing.coworkers];
            for (final coworker
                in blockLinks == null
                    ? item.coworkers
                    : [
                        if (evidence.isNotEmpty) ...?prior?.coworkers,
                        for (final link in evidence)
                          if (link.isDirectFor(existing.code ?? '')) link.name,
                      ]) {
              if (!mergedCoworkers.any(
                (saved) =>
                    saved.trim().toLowerCase() == coworker.trim().toLowerCase(),
              )) {
                mergedCoworkers.add(coworker);
              }
            }
            final coworkerOnly =
                mergedCoworkers.length != existing.coworkers.length ||
                evidence.length > (prior?.associations.length ?? 0);
            proposals.add(
              _ImportRow(
                proposal: ScheduleImportProposal(
                  item: existing.copyWith(coworkers: mergedCoworkers),
                  sourceText: sourceText,
                ),
                existing: existing,
                associations: evidence,
                reviewedAssociations: prior?.associations ?? const [],
                reviewedCoworkers: prior?.coworkers,
                rosterOccurrenceDate: evidence.isEmpty
                    ? null
                    : existing.startDate,
                included: conflicts == 0 && coworkerOnly && canPreselect,
                requiresLinkReview: conflicts > 0,
                unresolvedAssociations: conflicts,
                coworkerOnly: coworkerOnly,
                sourceName: _sourceName,
              ),
            );
          }
          continue;
        }
        final reviewRow = _ocrReviewRow(
          proposal,
          associationReview: associationReview,
          byId: byId,
          unusedExistingOcrItems: existingOcrItems,
          matchedOcrIds: matchedIds,
          rosterProposal: true,
          occurrenceCoworkersByKey: occurrenceCoworkersByKey,
        );
        final priorPlan = reviewRow.existing;
        final revision = canPreselect &&
            currentRosterDefinitions.any((entry) =>
                entry.code == legend.code &&
                entry.employer == legend.employer &&
                _sameLegendWindows(entry.timeWindows, legend.timeWindows)) &&
            priorPlan != null &&
            !reviewRow.coworkerOnly &&
            reviewRow.associations.isEmpty &&
            !occurrenceCoworkersByKey.containsKey('${priorPlan.id}|${priorPlan.startDate}') &&
            canReviseRosterPlan(priorPlan, reviewRow.proposal.item);
        proposals.add(
          reviewRow.copyWith(
            planRevision: revision,
            sameCodeCoworkers: reviewRow.associations.isEmpty,
            included:
                canPreselect &&
                (revision || reviewRow.existing == null || reviewRow.coworkerOnly) &&
                !reviewRow.ambiguousMatch,
          ),
        );
      }
      for (final day in rosterDateCoverage(dates).missing.values) {
        unresolved.add(_RosterCellReview(date: day.toDateTime(), rawCode: ''));
      }
      if (recheck != null) {
        if (!mounted || !_rows.contains(recheck) || _loading || _saving ||
            _step != _SmartImportStep.review) {
          return;
        }
        final original = recheck.proposal.item;
        final matches = proposals.where((r) => r.decisionId == recheck.decisionId).toList();
        if (matches.length != 1 || matches.single.existing != null ||
            !matches.single.included ||
            !listEquals(matches.single.proposal.item.coworkers, original.coworkers) ||
            !listEquals(
              matches.single.associations.map((link) => link.workerKey).toList(),
              recheck.associations.map((link) => link.workerKey).toList(),
            ) ||
            matches.single.blockedChange || matches.single.unresolvedAssociations != 0 ||
            matches.single.proposal.item.startDate != original.startDate ||
            matches.single.proposal.item.timeZoneId != original.timeZoneId ||
            matches.single.proposal.item.employerName != original.employerName ||
            matches.single.proposal.item.code != original.code) {
          throw const FormatException('Review the original roster before saving this shift.');
        }
        final fresh = matches.single;
        final item = fresh.proposal.item;
        final use24 = preferenceUses24Hour(ref.read(appPreferencesProvider).value, context);
        final dateLabel = MaterialLocalizations.of(context)
            .formatMediumDate(item.startDate.toDateTime());
        final confirm = await showDialog<bool>(
          context: context,
          builder: (dialog) => AlertDialog(
            scrollable: true,
            title: Text('Review ${item.code} on $dateLabel'),
            content: Text([
              for (final interval in item.intervals)
                formatInterval(interval, use24Hour: use24),
              if (item.coworkers.isNotEmpty) 'Coworkers: ${item.coworkers.join(', ')}',
            ].join('\n')),
            actions: [
              TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('Cancel')),
              FilledButton(onPressed: () => Navigator.pop(dialog, true), child: const Text('Confirm shift')),
            ],
          ),
        );
        if (!mounted || confirm != true || !_rows.contains(recheck)) return;
        setState(() {
          _rows = [
            for (final row in _rows)
              if (identical(row, recheck))
                _withDirectorySnapshot(fresh.copyWith(
                  proposal: ScheduleImportProposal(
                    item: original.copyWith(intervals: item.intervals),
                    sourceText: row.proposal.sourceText,
                  ),
                ), legends)
              else
                row,
          ];
        });
        return;
      }
      final supplementalPreview = _supplementalTimetablePreview;
      if (supplementalPreview != null &&
          supplementalPreview.proposals.isNotEmpty) {
        final localLegends = await ref
            .read(workCodeLegendRepositoryProvider)
            .getItems();
        final reviewedSupplemental = [
          for (final proposal in supplementalPreview.proposals)
            _withLocalLegendMeaning(proposal, localLegends),
        ];
        proposals.addAll(
          _matchExistingRows(reviewedSupplemental, existingItems),
        );
      }
      if (!mounted) return;
      setState(() {
        final currentSource = _sourceName;
        final retainedRows = [
          for (final row in _rows)
            if (row.effectiveSourceName != currentSource) row,
        ];
        final combinedRows = [
          ...retainedRows,
          for (final row in proposals)
            _withDirectorySnapshot(row, legends),
        ];
        final duplicates = _duplicateBatchGroups(combinedRows);
        final duplicateIndexes = duplicates.values
            .expand((indexes) => indexes)
            .toSet();
        _rows = [
          for (var index = 0; index < combinedRows.length; index++)
            if (duplicateIndexes.contains(index))
              combinedRows[index].copyWith(included: false)
            else if (_visualVerificationIncomplete &&
                combinedRows[index].effectiveSourceName == currentSource)
              combinedRows[index].copyWith(included: false)
            else
              combinedRows[index],
        ];
        if (_appendIncoming) _sourceType = ScheduleImportSourceType.batch;
        _appendIncoming = false;
        _unresolvedRosterCells = unresolved;
        final sourceKey = _sourceName ?? '';
        final previousSourceIds = {
          for (final definition
              in _rosterLegendProposalsBySource[sourceKey] ?? const [])
            definition.id,
        };
        // Rebuilding the same document after returning to staff selection
        // must not opt the user back into definitions they excluded.
        final excludedDefinitions = previousSourceIds.difference(
          _selectedRosterLegendIds,
        );
        final priorApprovals = _reviewedReplacements();
        _savedRosterLegends = legends;
        _alternateScans.removeWhere((id, _) => previousSourceIds.contains(id));
        _alternateScans.addAll(alternateScans);
        _rosterLegendProposalsBySource[sourceKey] = proposedDefinitions;
        _rosterLegendConflictsBySource[sourceKey] = definitionConflicts;
        _rosterLegendConflictPeersBySource[sourceKey] = definitionConflictPeers;
        _rosterLegendProposals = [
          for (final sourceProposals in _rosterLegendProposalsBySource.values)
            ...sourceProposals,
        ];
        _rosterLegendConflicts = [
          for (final sourceConflicts in _rosterLegendConflictsBySource.values)
            ...sourceConflicts,
        ];
        final retainedSelections = _selectedRosterLegendIds
            .difference(previousSourceIds)
            .intersection(
              _rosterLegendProposals.map((entry) => entry.id).toSet(),
            );
        // Appending another file refreshes the directory for the entire batch.
        _recheckReplacements(retainedSelections, priorApprovals);
        _selectedRosterLegendIds = {
          ...retainedSelections,
          ...proposedDefinitions
              .where((entry) => !_visualLayoutLimited && !excludedDefinitions.contains(entry.id))
              .where((entry) => !uncertainDefinitionIds.contains(entry.id))
              .where((entry) => _changedSavedAssignment(entry, legends) == null)
              .map((entry) => entry.id),
        };
        _notices = [
          ...?supplementalPreview?.notices,
          if (_visualVerificationIncomplete)
            ScheduleImportNotice(_visualCheckNotice),
          if (duplicates.isNotEmpty)
            ScheduleImportNotice(
              'Matching date and code entries from multiple roster files start unchecked, even if the times differ. Review the row details and select only the correct version.',
            ),
        ];
        _step = _SmartImportStep.review;
        _error = proposals.isEmpty && unresolved.isEmpty
            ? 'No shift codes were found in the selected row. Check the row choice and date columns.'
            : null;
      });
    } on FormatException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on Object catch (error) {
      if (mounted) setState(() => _error = _friendlyError(error));
    }
  }

  ScheduleItem _identifyRosterItem(String? staffId, ScheduleItem item) {
    if (staffId == null || _rosterEmployerKey(item.employerName).isEmpty) {
      return item;
    }
    final source = item.importProvenance!;
    return item.copyWith(
      importProvenance: ScheduleImportProvenance(
        format: source.format,
        uid: rosterPlanUid(item, staffId),
        sourceName: source.sourceName,
        sourceText: source.sourceText,
        importedAt: source.importedAt,
      ),
    );
  }

  // A staff-day may contain several legitimate tasks. Never pick a sibling
  // by its position or transfer its workers to a different assignment.
  _ImportRow? _reviewCodeChange(
    ScheduleItem item,
    List<ScheduleItem>? plans,
    Set<String> matchedIds,
    Map<String, WorkOccurrenceCoworkers> assignments, {
    required bool verified,
  }) {
    if (item.workCategory != WorkCategory.shift ||
        plans == null || plans.isEmpty ||
        plans.any((saved) => saved.code == item.code)) {
      return null;
    }
    final saved = plans.length == 1 ? plans.single : null;
    final candidate = saved == null ? item : _withItemId(item, saved);
    final eligible = verified &&
        saved != null &&
        !matchedIds.contains(saved.id) &&
        !assignments.containsKey('${saved.id}|${saved.startDate}') &&
        canChangeRosterCode(saved, candidate);
    if (saved != null) matchedIds.add(saved.id);
    return _ImportRow(
      proposal: ScheduleImportProposal(
        item: eligible ? rosterCodeReplacement(saved, candidate) : candidate,
        sourceText: item.importProvenance!.sourceText,
      ),
      existing: saved,
      sourceName: _sourceName,
      included: eligible,
      ambiguousMatch: !eligible,
    );
  }

  // Only explicit roster markers and user-corrected cells arrive here.
  // A repeated day off keeps its original ID even after a plan conversion.
  _ImportRow? _reviewDayOff(
    ScheduleItem item,
    List<ScheduleItem>? plans,
    Set<String> matchedIds,
    Map<String, WorkOccurrenceCoworkers> assignments,
  ) {
    if (!item.isDayOff || plans == null || plans.isEmpty) return null;
    final saved = plans.length == 1 ? plans.single : null;
    final repeated = saved?.isDayOff == true;
    final candidate = saved == null || repeated
        ? saved ?? item
        : rosterDayOffReplacement(saved, item);
    final eligible = saved != null &&
        !repeated &&
        !matchedIds.contains(saved.id) &&
        !assignments.containsKey('${saved.id}|${saved.startDate}') &&
        canConvertRosterPlanToDayOff(saved, candidate);
    if (saved != null) matchedIds.add(saved.id);
    return _ImportRow(
      proposal: ScheduleImportProposal(
        item: candidate,
        sourceText: item.importProvenance!.sourceText,
      ),
      existing: saved,
      sourceName: _sourceName,
      included: eligible && !_visualVerificationIncomplete,
      ambiguousMatch: !repeated && !eligible,
    );
  }

  bool _isOffMarker(String raw) => isExplicitRosterDayOff(raw);

  _ImportRow _withDirectorySnapshot(
    _ImportRow row,
    Iterable<WorkCodeLegend> legends,
  ) {
    final item = row.proposal.item;
    if (item.kind != ScheduleKind.work ||
        item.workCategory == WorkCategory.dayOff) {
      return row;
    }
    return row.copyWith(
      directoryDigest: reviewedDirectoryDigest(
        item,
        row.occurrenceKey.$2,
        row.associations,
        legends,
      ),
    );
  }

  String? _rosterCorrectionItemId(_RosterCellReview review, String code) {
    final date = review.date;
    if (date == null || code.trim().isEmpty) return null;
    final detection = _rosterDetection;
    final candidateIndex = review.candidateIndex ?? _selectedRosterTable;
    final page =
        detection != null &&
            candidateIndex >= 0 &&
            candidateIndex < detection.candidates.length
        ? detection.candidates[candidateIndex].page
        : 0;
    final itemKey = sha256
        .convert(
          utf8.encode(
            '${_sourceName ?? 'roster import'}\n$page\n${date.year}-${date.month}-${date.day}\n${review.columnIndex}\n${code.trim().toUpperCase()}',
          ),
        )
        .toString();
    return 'roster-correction-$itemKey';
  }

  String? _manualRosterCellDefinitionId(_RosterCellReview review) {
    final date = review.date;
    if (date == null) return null;
    final detection = _rosterDetection;
    final candidateIndex = review.candidateIndex ?? _selectedRosterTable;
    final page =
        detection != null &&
            candidateIndex >= 0 &&
            candidateIndex < detection.candidates.length
        ? detection.candidates[candidateIndex].page
        : 0;
    final day = CivilDate(date.year, date.month, date.day);
    final cellIdentity = sha256
        .convert(
          utf8.encode(
            '${_sourceName ?? 'roster import'}\n${detection?.sourceText ?? _recognizedText ?? ''}\n$page\n${review.rowIndex ?? _selectedRosterRow ?? ''}\n${review.columnIndex ?? ''}\n$day',
          ),
        )
        .toString();
    return 'cell-time-$cellIdentity';
  }

  Future<void> _correctRosterCell(
    int index, {
    bool confirmCurrentCode = false,
    bool confirmDayOff = false,
    String? reviewedPdfCode,
    WorkCodeLegend? printedShift,
    bool visualReviewConfirmed = false,
  }) async {
    if (index < 0 || index >= _unresolvedRosterCells.length) return;
    final review = _unresolvedRosterCells[index];
    final date = review.date;
    if (date == null) {
      setState(
        () => _error = 'This saved review item has no date. Start the date check again to correct it safely.',
      );
      return;
    }
    final dateLabel = MaterialLocalizations.of(context).formatMediumDate(date);
    final enteredCode = reviewedPdfCode ?? (confirmDayOff && review.offerDayOff
        ? 'X'
        : confirmCurrentCode
        ? (review.correctedCode ?? review.rawCode)
        : await showDialog<String>(
            context: context,
            builder: (_) => _RosterCellCorrectionDialog(
              dateLabel: dateLabel,
              review: review,
            ),
          ));
    final code = enteredCode?.trim().toUpperCase() ?? '';
    if (code.isEmpty || !mounted) return;

    final sourceName = _sourceName ?? 'roster import';
    final detection = _rosterDetection;
    final day = CivilDate(date.year, date.month, date.day);
    final legacyManualDefinitionId = 'cell-time-$index-$day';
    // A cell index and date alone collide across unrelated roster files. Keep
    // the new ID stable for re-correction of this physical source cell.
    final manualDefinitionId = _manualRosterCellDefinitionId(review)!;

    WorkCodeLegend? definition;
    var createdDefinitionForCell = false;
    var changesSavedAssignment = false;
    // Resolve the code, links and transaction dependency from one read.
    final saved = _isOffMarker(code)
        ? const <WorkCodeLegend>[]
        : await ref.read(workCodeLegendRepositoryProvider).getItems();
    if (!_isOffMarker(code)) {
      if (!mounted) return;
      final newerCodeKeys = {
        for (final legend in _rosterLegendProposals)
          '${legend.employer.trim().toLowerCase()}|${legend.code.trim().toUpperCase()}',
      };
      final byDefinitionId = {
        for (final legend in [
          for (final entry in saved)
            if (!newerCodeKeys.contains(
              '${entry.employer.trim().toLowerCase()}|${entry.code.trim().toUpperCase()}',
            ))
              entry,
          ..._rosterLegendProposals,
        ])
          legend.id: legend,
      };
      final datedDefinitions = byDefinitionId.values
          .where((legend) {
            return legend.code.trim().toUpperCase() == code &&
                legend.matchesWorkplace(_savedWorkplace) &&
                (legend.timeWindows.isNotEmpty ||
                    nonTimedRosterCategory(legend) != null);
          })
          .toList(growable: false);
      final currentDefinition = selectCurrentRosterWorkCodeDefinition(
        datedDefinitions,
        CivilDate(date.year, date.month, date.day),
      );
      final applicableDefinitions = datedDefinitions
          .where(
            (legend) =>
                legend.appliesOn(CivilDate(date.year, date.month, date.day)) ||
                legend.id == currentDefinition?.id,
          )
          .toList(growable: false);
      // Conflicting times are deliberately excluded from automatic drafts,
      // but remain valid explicit choices for a single corrected cell.
      final detectedConflicts = _rosterLegendConflicts
          .where((legend) {
            return legend.code.trim().toUpperCase() == code &&
                legend.matchesWorkplace(_savedWorkplace) &&
                (legend.timeWindows.isNotEmpty ||
                    nonTimedRosterCategory(legend) != null) &&
                legend.appliesOn(CivilDate(date.year, date.month, date.day));
          })
          .toList(growable: false);
      final preferredDefinition = selectCurrentRosterWorkCodeDefinition(
        applicableDefinitions,
        CivilDate(date.year, date.month, date.day),
      );
      final candidates = detectedConflicts.isNotEmpty
          ? [...applicableDefinitions, ...detectedConflicts]
          : preferredDefinition == null
          ? applicableDefinitions
          : [preferredDefinition];
      final options = detectedConflicts.length > 1 ? detectedConflicts : candidates;
      // A printed cell does not validate its merged OCR legend. Let the
      // reviewer supply the times for this occurrence independently.
      if (printedShift != null) {
        definition = WorkCodeLegend(
          id: manualDefinitionId,
          code: code,
          timeWindows: printedShift.timeWindows,
          assignmentDetails: printedShift.assignmentDetails,
          assignmentRole: printedShift.assignmentRole,
          flightIds: printedShift.flightIds,
          employer: _savedWorkplace ?? '',
          effectiveStartDate: day,
          effectiveEndDate: day,
        );
        createdDefinitionForCell = true;
      } else if (reviewedPdfCode != null || candidates.isEmpty) {
        definition = await showDialog<WorkCodeLegend>(
          context: context,
          builder: (_) => WorkCodeLegendEditorDialog(
            rosterDateLabel: dateLabel,
            persistOnSave: false,
            suggestion: WorkCodeLegend(
              id: manualDefinitionId,
              employer: _savedWorkplace ?? '',
              code: code,
              effectiveStartDate: day,
              effectiveEndDate: day,
            ),
          ),
        );
        createdDefinitionForCell = definition != null;
      } else {
        definition = candidates.length == 1
            ? candidates.single
            : await showDialog<WorkCodeLegend>(
                context: context,
                builder: (dialogContext) => SimpleDialog(
                  title: Text(
                    options.every((item) => _sameLegendWindows(
                      options.first.timeWindows, item.timeWindows,
                    ))
                        ? 'Choose an assignment for $dateLabel'
                        : 'Choose a time for $dateLabel',
                  ),
                  children: [
                    for (final option in candidates)
                      SimpleDialogOption(
                        key: ValueKey('roster-cell-definition-${option.id}'),
                        onPressed: () =>
                            Navigator.of(dialogContext).pop(option),
                        child: ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            [
                              detectedConflicts.any((entry) => entry.id == option.id)
                                  ? 'Detected in this roster'
                                  : 'Saved',
                              option.code,
                              if (option.assignmentDetails.trim().isNotEmpty)
                                option.assignmentDetails.trim(),
                            ].join(' · '),
                          ),
                          subtitle: Text(
                            option.timeWindows
                                .map(
                                  (window) => _formatLegendWindow(
                                    dialogContext,
                                    window,
                                  ),
                                )
                                .join(' / '),
                          ),
                        ),
                      ),
                  ],
                ),
              );
      }
      if (definition == null || !mounted) return;
      changesSavedAssignment =
          _changedSavedAssignment(definition, saved) != null;
      // The selected conflicting definition supplies this occurrence only;
      // keep the saved definition and its effective period untouched.
      if (detectedConflicts.any((entry) => entry.id == definition!.id)) {
        final day = CivilDate(date.year, date.month, date.day);
        definition = definition.copyWith(
          effectiveStartDate: day,
          effectiveEndDate: day,
        );
      }
    }

    final correctedSource = review.rawCode.trim().isEmpty
        ? 'Missing roster cell corrected to $code'
        : 'Roster cell ${review.rawCode} corrected to $code';
    final correctionItemId = _rosterCorrectionItemId(review, code)!;
    final previousItemId = review.correctedCode == null
        ? null
        : _rosterCorrectionItemId(review, review.correctedCode!);
    final offMarker = _isOffMarker(code);
    final nonTimedCategory = offMarker
        ? WorkCategory.dayOff
        : nonTimedRosterCategory(definition!);
    final selectedRow = review.rowIndex ?? _selectedRosterRow;
    final candidateIndex = review.candidateIndex ?? _selectedRosterTable;
    final table =
        detection != null &&
            candidateIndex >= 0 &&
            candidateIndex < detection.candidates.length
        ? detection.candidates[candidateIndex]
        : null;
    if (!mounted) return;
    final deviceZone = await ref.read(deviceTimeZoneIdProvider.future);
    final rosterZone = _rosterTimeZoneId?.trim().isNotEmpty == true
        ? _rosterTimeZoneId!.trim()
        : deviceZone;
    if (!mounted) return;
    if (nonTimedCategory == null &&
        _unresolvedRosterTime(day, rosterZone, _rosterIntervals(definition!))) {
      setState(() => _error =
          'Clock change on $dateLabel. Check the shift times and time zone before continuing.');
      return;
    }
    final available =
        nonTimedCategory != null ||
            table == null ||
            selectedRow == null ||
            review.columnIndex == null
        ? const <WorkCodeLegend>[]
        : {
                for (final entry in saved)
                  entry.id: entry,
                for (final entry in _rosterLegendProposals) entry.id: entry,
                for (final entry in [?definition]) entry.id: entry,
              }.values
              .where((entry) => entry.matchesWorkplace(_savedWorkplace))
              .toList();
    if (!mounted) return;
    var coworkers = const <String>[];
    RosterAssociationReview? associationReview;
    if (nonTimedCategory == null &&
        table != null &&
        selectedRow != null &&
        review.columnIndex != null) {
      final day = CivilDate.fromDateTime(date);
      const parser = RosterGridImportParser();
      associationReview = parser.sharedAssignmentsForCell(
          table,
          automatic: true,
          rosterVersion: _documents[sourceName]?.digest ?? '',
          peerReviewEmployer: _savedWorkplace,
          selectedRow: selectedRow,
          columnIndex: review.columnIndex!,
          code: code,
          selectedCodeConfirmed: true,
          date: day,
          employer: definition!.employer,
          zone: rosterZone,
          legends: [
            for (final entry in available)
              if ((entry.code.trim().toUpperCase() !=
                      code.trim().toUpperCase() || entry.id == definition.id) &&
                  (definition.employer.trim().isNotEmpty || entry.id == definition.id ||
                   _rosterLegendProposals.contains(entry) ||
                   (_rosterLegendDetection?.definitions.any((d)=>d.code == entry.code) ?? false)))
                entry,
          ],
          conflicts: _rosterLegendConflicts
              .where(
                (d) => d.code.trim().toUpperCase() != code.trim().toUpperCase(),
              )
              .toList(),
        );
      coworkers = associationReview.directNames(code);
    }
    final lowerSourceName = sourceName.toLowerCase();
    final importFormat = lowerSourceName.endsWith('.pdf')
        ? 'pdf-ocr'
        : lowerSourceName.endsWith('.csv')
        ? 'csv-roster-table'
        : lowerSourceName.endsWith('.xlsx')
        ? 'xlsx-roster-table'
        : 'image-ocr';
    final staff = table != null && selectedRow != null &&
            selectedRow >= 0 && selectedRow < table.rows.length
        ? table.rows[selectedRow]
        : null;
    final staffId = offMarker && staff?.labelNeedsReview == false ? staff?.staffId : null;
    final item = _identifyRosterItem(staffId, ScheduleItem(
      id: correctionItemId,
      kind: ScheduleKind.work,
      title: offMarker
          ? 'Day off'
          : _rosterEventTitle(definition!, workplace: _savedWorkplace),
      startDate: CivilDate(date.year, date.month, date.day),
      intervals: offMarker ? const [] : _rosterIntervals(definition!),
      timeZoneId: nonTimedCategory == null ? rosterZone : null,
      code: code,
      codeMeaning: offMarker ? 'Day off' : definition!.assignmentDetails,
      coworkers: coworkers,
      employerName: offMarker ? _savedWorkplace : definition!.employer,
      workCategory: nonTimedCategory ?? WorkCategory.shift,
      importProvenance: ScheduleImportProvenance(
        format: importFormat,
        uid: correctionItemId,
        sourceName: sourceName,
        sourceText: correctedSource,
        importedAt: DateTime.now().toUtc(),
      ),
    ));
    final existingItems = await ref.read(scheduleRepositoryProvider).getItems();
    final coworkerRows = existingItems.where(_canMatchOcrProposal).toList();
    final occurrenceAssignments = await ref
        .read(workOccurrenceCoworkerRepositoryProvider)
        .getAll();
    final assignments = {
      for (final assignment in occurrenceAssignments)
        '${assignment.shiftItemId}|${assignment.occurrenceDate}': assignment,
    };
    final plans = offMarker && rosterPersonDayKey(item) != null
        ? existingItems.where((saved) => sameRosterPersonDay(saved, item)).toList()
        : null;
    final matched = _reviewDayOff(item, plans, <String>{}, assignments) ??
        _ocrReviewRow(
      ScheduleImportProposal(item: item, sourceText: correctedSource),
      associationReview: associationReview,
      byId: {for (final savedItem in existingItems) savedItem.id: savedItem},
      unusedExistingOcrItems: coworkerRows,
      matchedOcrIds: <String>{},
      rosterProposal: true,
      occurrenceCoworkersByKey: assignments,
      sourceName: sourceName,
    );
    final reviewRow = _withDirectorySnapshot(
      matched.copyWith(correctionCellId: correctionItemId),
      saved,
    );
    if (!mounted) return;
    setState(() {
      // A second decision about the same physical cell replaces its earlier
      // proposal. Visual confirmation must not create a duplicate shift.
      _rows = [
        for (final row in _rows)
          if (row.decisionId != correctionItemId &&
              row.decisionId != previousItemId)
            row,
        reviewRow,
      ];
      _unresolvedRosterCells = [
        for (
          var cellIndex = 0;
          cellIndex < _unresolvedRosterCells.length;
          cellIndex++
        )
          if (cellIndex == index)
            _unresolvedRosterCells[cellIndex].copyWith(
              correctedCode: code,
              visualReviewConfirmed:
                  _unresolvedRosterCells[cellIndex].visualReviewConfirmed ||
                  visualReviewConfirmed,
            )
          else
            _unresolvedRosterCells[cellIndex],
      ];
      _correctedCellIndex = index;
      final selectedDefinition = definition;
      final sourceKey = _sourceName ?? '';
      final priorSourceDefinitions =
          _rosterLegendProposalsBySource[sourceKey] ?? const <WorkCodeLegend>[];
      bool belongsToCell(String id) =>
          id == manualDefinitionId || id == legacyManualDefinitionId;
      // Confirming a colour can reuse the times just entered for this cell.
      // Keep that draft and the user's choice to save it in the directory.
      final reusesCellDraft =
          !createdDefinitionForCell &&
          selectedDefinition != null &&
          belongsToCell(selectedDefinition.id) &&
          priorSourceDefinitions.any(
            (entry) => entry.id == selectedDefinition.id,
          );
      if (createdDefinitionForCell ||
          (!reusesCellDraft &&
              priorSourceDefinitions.any((entry) => belongsToCell(entry.id)))) {
        _rosterLegendProposalsBySource[sourceKey] = [
          for (final entry in priorSourceDefinitions)
            if (!belongsToCell(entry.id)) entry,
          if (createdDefinitionForCell && selectedDefinition != null)
            selectedDefinition,
        ];
        _rosterLegendProposals = [
          for (final definitions in _rosterLegendProposalsBySource.values)
            ...definitions,
        ];
        _selectedRosterLegendIds = {
          for (final id in _selectedRosterLegendIds)
            if (!belongsToCell(id)) id,
        };
      }
      if (reviewedPdfCode == null &&
          !reusesCellDraft &&
          !changesSavedAssignment &&
          selectedDefinition != null &&
          _rosterLegendProposals.any(
            (entry) => entry.id == selectedDefinition.id,
          )) {
        _selectedRosterLegendIds = {
          ..._selectedRosterLegendIds,
          selectedDefinition.id,
        };
      }
      _error = null;
    });
    // Resolving a code can insert the draft summary or shift the review group.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _revealCorrectedCell(index);
    });
  }

  void _revealCorrectedCell(int index, {bool locate = true}) {
    if (!mounted ||
        _step != _SmartImportStep.review ||
        _correctedCellIndex != index ||
        !_reviewScrollController.hasClients) {
      return;
    }
    final target = _correctedCellKey.currentContext;
    if (target != null) {
      unawaited(Scrollable.ensureVisible(target, alignment: .25));
    } else if (locate) {
      // The review group is near the start of the list, above the schedule.
      _issuesReviewController.expand();
      _reviewScrollController.jumpTo(
        _reviewScrollController.position.minScrollExtent,
      );
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _revealCorrectedCell(index, locate: false);
      });
    }
  }

  Widget? _rosterFillHint(_RosterCellReview review) {
    final tables = _rosterDetection?.candidates;
    final index = review.candidateIndex;
    final row = review.rowIndex;
    final column = review.columnIndex;
    if (tables == null || index == null || index < 0 || index >= tables.length ||
        row == null || column == null || row < 0 || column < 0) {
      return null;
    }
    final table = tables[index];
    if (row >= table.rows.length || column >= table.rows[row].cells.length) {
      return null;
    }
    final fills = {
      for (final fill in table.rows[row].cells[column].visualFills)
        if (fill.page == table.page) fill.argb,
    };
    if (fills.isEmpty) return null;
    return _RosterFillHint(
      page: _sourceName?.toLowerCase().endsWith('.pdf') == true
          ? table.page + 1
          : null,
      fills: fills,
    );
  }

  Future<void> _confirmRosterCellVisualMeaning(int index) async {
    if (index < 0 || index >= _unresolvedRosterCells.length) return;
    final review = _unresolvedRosterCells[index];
    if (!review.canConfirmColour) return;
    final date = review.date;
    if (date == null) {
      setState(
        () => _error = 'This review item has no date. Check the date mapping again before importing it.',
      );
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => _RosterCellVisualConfirmationDialog(
        review: review,
        fillHint: _rosterFillHint(review),
        dateLabel: MaterialLocalizations.of(context).formatMediumDate(date),
      ),
    );
    if (confirmed == true && mounted) {
      await _correctRosterCell(
        index,
        confirmCurrentCode: true,
        visualReviewConfirmed: true,
      );
    }
  }

  void _excludeRosterCell(int index) {
    if (index < 0 || index >= _unresolvedRosterCells.length) return;
    final review = _unresolvedRosterCells[index];
    final correctionItemId = review.correctedCode == null
        ? null
        : _rosterCorrectionItemId(review, review.correctedCode!);
    final manualDefinitionId = _manualRosterCellDefinitionId(review);
    final legacyDefinitionId = review.date == null
        ? null
        : 'cell-time-$index-${CivilDate(review.date!.year, review.date!.month, review.date!.day)}';
    setState(() {
      if (correctionItemId != null) {
        _rows = [
          for (final row in _rows)
            if (row.decisionId != correctionItemId) row,
        ];
      }
      final sourceKey = _sourceName ?? '';
      final retainedDefinitions = [
        for (final definition
            in _rosterLegendProposalsBySource[sourceKey] ??
                const <WorkCodeLegend>[])
          if (definition.id != manualDefinitionId &&
              definition.id != legacyDefinitionId)
            definition,
      ];
      _rosterLegendProposalsBySource[sourceKey] = retainedDefinitions;
      _rosterLegendProposals = [
        for (final definitions in _rosterLegendProposalsBySource.values)
          ...definitions,
      ];
      _selectedRosterLegendIds = {
        for (final id in _selectedRosterLegendIds)
          if (id != manualDefinitionId && id != legacyDefinitionId) id,
      };
      _unresolvedRosterCells = [
        for (
          var cellIndex = 0;
          cellIndex < _unresolvedRosterCells.length;
          cellIndex++
        )
          if (cellIndex == index)
            _unresolvedRosterCells[cellIndex].copyWith(excluded: true)
          else
            _unresolvedRosterCells[cellIndex],
      ];
      _error = null;
    });
  }

  String _formatLegendWindow(BuildContext context, WorkCodeTimeWindow window) {
    final start = TimeOfDay(
      hour: window.startMinute ~/ 60,
      minute: window.startMinute % 60,
    ).format(context);
    final end = TimeOfDay(
      hour: window.endMinute ~/ 60,
      minute: window.endMinute % 60,
    ).format(context);
    return '$start–$end${window.endDayOffset > 0 ? ' (+1 day)' : ''}';
  }

  bool _sameLegendScope(WorkCodeLegend left, WorkCodeLegend right) =>
      left.code.trim().toUpperCase() == right.code.trim().toUpperCase() &&
      left.employer.trim().toLowerCase() == right.employer.trim().toLowerCase();

  Set<String> _legendReferences(WorkCodeLegend entry) => {
    for (final id in entry.flightIds)
      if (id.trim().isNotEmpty) id.trim().toUpperCase(),
  };

  bool _sameLegendWindows(
    List<WorkCodeTimeWindow> left,
    List<WorkCodeTimeWindow> right,
  ) {
    if (left.length != right.length) return false;
    int compare(WorkCodeTimeWindow a, WorkCodeTimeWindow b) {
      final start = a.startMinute.compareTo(b.startMinute);
      if (start != 0) return start;
      final end = a.endMinute.compareTo(b.endMinute);
      if (end != 0) return end;
      return a.endDayOffset.compareTo(b.endDayOffset);
    }

    final sortedLeft = [...left]..sort(compare);
    final sortedRight = [...right]..sort(compare);
    return List.generate(
      sortedLeft.length,
      (index) => index,
    ).every((index) => sortedLeft[index] == sortedRight[index]);
  }

  // Resolving a roster cell and replacing a saved directory meaning are
  // separate decisions. Compare the original text, including non-Latin names.
  WorkCodeLegend? _changedSavedAssignment(
    WorkCodeLegend incoming,
    Iterable<WorkCodeLegend> saved,
  ) => _changedSavedAssignments(incoming, saved).firstOrNull;

  Iterable<WorkCodeLegend> _changedSavedAssignments(
    WorkCodeLegend incoming,
    Iterable<WorkCodeLegend> saved,
  ) sync* {
    String details(String value) =>
        value.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();
    for (final entry in _reviewScope(incoming, saved)) {
      final previous = details(entry.assignmentDetails);
      final refs = _legendReferences(entry);
      if (previous.isEmpty && refs.isEmpty) continue;
      if (previous != details(incoming.assignmentDetails) ||
          !setEquals(refs, _legendReferences(incoming))) {
        yield entry;
      }
    }
  }

  Iterable<WorkCodeLegend> _reviewScope(
    WorkCodeLegend proposal,
    Iterable<WorkCodeLegend> saved,
  ) {
    String code(String value) =>
        value.replaceAll(RegExp(r'\s+'), '').toUpperCase();
    final employer = proposal.employer.trim().toLowerCase();
    final key = code(proposal.code);
    return saved.where((entry) =>
        entry.employer.trim().toLowerCase() == employer &&
        code(entry.code) == key &&
        entry.overlapsEffectivePeriod(proposal));
  }

  Map<String, String> _reviewedReplacements() => {
    for (final proposal in _rosterLegendProposals)
      if (_selectedRosterLegendIds.contains(proposal.id))
        proposal.id: ?_replacementReviewKey(proposal),
  };

  void _recheckReplacements(Set<String> selected, Object? reviewed) {
    for (final proposal in _rosterLegendProposals) {
      if (!selected.contains(proposal.id)) continue;
      final key = _replacementReviewKey(proposal);
      final approved = reviewed is Map ? reviewed[proposal.id] : null;
      if (approved != key) {
        selected.remove(proposal.id);
        _staleDirectoryChoices.add(proposal.id);
      }
    }
  }

  // A checkmark only approves the directory details reviewed with this
  // proposal. Keep a fingerprint in the draft, not a second directory copy.
  String? _replacementReviewKey(WorkCodeLegend proposal) {
    final previous = _reviewScope(
      proposal,
      _savedRosterLegends,
    ).toList();
    if (previous.isEmpty) return null;
    previous.sort((a, b) => a.id.compareTo(b.id));
    final reviewed = [
      encodeReviewedLegend(proposal),
      ...previous.map(encodeReviewedLegend),
    ];
    return sha256.convert(utf8.encode(jsonEncode(reviewed))).toString();
  }

  bool _sameLegendAssignment(
    WorkCodeLegend left,
    WorkCodeLegend right, {
    required bool structured,
  }) {
    String normalized(WorkCodeLegend entry) {
      var details = entry.assignmentDetails;
      if (structured) {
        for (final reference in _legendReferences(entry)) {
          details = details.replaceAll(
            RegExp(r'\b' + RegExp.escape(reference) + r'\b', caseSensitive: false),
            ' ',
          );
        }
      }
      return details.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();
    }

    return normalized(left) == normalized(right);
  }

  bool _isImportedWorkRow(_ImportRow row) {
    final item = row.proposal.item;
    final sourceName = row.effectiveSourceName?.trim() ?? '';
    return item.kind == ScheduleKind.work && sourceName.isNotEmpty;
  }

  int _batchSourceCount(List<_ImportRow> rows) => {
    for (final row in rows)
      if (_isImportedWorkRow(row)) row.effectiveSourceName!,
  }.length;

  int _batchFileCount(List<_ImportRow> rows) => {
    for (final row in rows)
      if (row.effectiveSourceName?.trim().isNotEmpty == true)
        row.effectiveSourceName!,
  }.length;

  List<String> _legendProvenanceDetails(WorkCodeLegend definition) {
    if (_rosterLegendProposalsBySource.length <= 1 &&
        _sourceType != ScheduleImportSourceType.batch) {
      return const [];
    }
    for (final entry in _rosterLegendProposalsBySource.entries) {
      if (entry.value.any((proposal) => proposal.id == definition.id)) {
        return ['Source: ${entry.key}'];
      }
    }
    return const [];
  }

  Map<String, List<int>> _duplicateBatchGroups(List<_ImportRow> rows) {
    final grouped = <String, List<int>>{};
    if (_batchSourceCount(rows) < 2) return const {};
    for (var index = 0; index < rows.length; index++) {
      final row = rows[index];
      if (!_isImportedWorkRow(row) || row.coworkerOnly) continue;
      final item = row.proposal.item;
      final codeKey = item.workCategory == WorkCategory.dayOff
          ? 'day-off'
          : item.code?.trim().toUpperCase() ?? '';
      if (codeKey.isEmpty) continue;
      final employerKey = item.employerName?.trim().toUpperCase() ?? '';
      // Revised rosters can change a shift's hours while retaining its date
      // and code. Treat that as a version conflict too, and let the owner
      // choose which row to keep instead of silently importing both shifts.
      // Keep different employers and work categories independent.
      final key =
          '${item.startDate}|$employerKey|${item.workCategory}|$codeKey';
      grouped.putIfAbsent(key, () => []).add(index);
    }
    return {
      for (final entry in grouped.entries)
        if (entry.value
                .map((index) => rows[index].effectiveSourceName!)
                .toSet()
                .length >
            1)
          entry.key: entry.value,
    };
  }

  // A repeated import can add evidence, never silently replace an earlier
  // reviewed row with a new label or role based on the same source geometry.
  int _linkConflicts(
    RosterAssociationReview? review,
    List<RosterAssociation> reviewed,
    List<RosterAssociation> evidence,
  ) {
    if (reviewed.isEmpty) return 0;
    final changed = review?.changedPeerAssignments(reviewed) ?? 0;
    final savedLinks = {for (final link in reviewed) link.workerKey: link};
    final byPerson = {for (final link in reviewed)
      if (link.personKey.isNotEmpty) link.personKey: link};
    return changed + evidence.where((link) {
      final prior = byPerson[link.personKey] ?? savedLinks[link.workerKey];
      if (prior == null) return false;
      // Definition IDs can change on reimport. Compare the dated facts.
      return _normalizeStaffName(prior.name) != _normalizeStaffName(link.name) ||
          prior.code != link.code ||
          prior.role != link.role ||
          (prior.duties.isNotEmpty && prior.duties != link.duties) ||
          prior.zone != link.zone ||
          prior.dayOffset != link.dayOffset ||
          prior.multiple != link.multiple ||
          prior.confidence != link.confidence ||
          !setEquals(prior.shared.toSet(), link.shared.toSet()) ||
          !listEquals(prior.intervals, link.intervals);
    }).length;
  }

  List<RosterAssociation> _mergeEvidence(
    List<RosterAssociation> saved,
    List<RosterAssociation> incoming,
  ) {
    final byWorker = {for (final a in saved) a.workerKey: a};
    final people = {for (final a in saved)
      if (a.personKey.isNotEmpty) (a.personKey,a.code)};
    for (final a in incoming) {
      if (a.personKey.isNotEmpty && !people.add((a.personKey,a.code))) continue;
      byWorker.putIfAbsent(a.workerKey, () => a);
    }
    return List.unmodifiable(byWorker.values);
  }

  _ImportRow _ocrReviewRow(
    ScheduleImportProposal proposal, {
    required Map<String, ScheduleItem> byId,
    required List<ScheduleItem> unusedExistingOcrItems,
    required Set<String> matchedOcrIds,
    bool rosterProposal = false,
    RosterAssociationReview? associationReview,
    CivilDate? coworkerDate,
    Map<String, WorkOccurrenceCoworkers> occurrenceCoworkersByKey = const {},
    String? sourceName,
  }) {
    final exactIdMatch = byId[proposal.item.id];
    if (rosterProposal && proposal.item.workCategory == WorkCategory.dayOff &&
        (exactIdMatch == null || _legacyDayOff(exactIdMatch, proposal.item))) {
      final legacy = unusedExistingOcrItems.where(
        (item) => _legacyDayOff(item, proposal.item),
      ).toList();
      if (legacy.isNotEmpty) {
        // The employer choice is only for matching. Do not rewrite the old
        // unscoped entry, even when matching replacements are enabled.
        return _ImportRow(
          proposal: legacy.length == 1
              ? ScheduleImportProposal(item: legacy.single, sourceText: proposal.sourceText)
              : proposal,
          existing: legacy.length == 1 ? legacy.single : null,
          included: false,
          ambiguousMatch: legacy.length > 1,
          sourceName: sourceName ?? proposal.item.importProvenance?.sourceName,
        );
      }
    }
    if (rosterProposal && exactIdMatch != null &&
        (rosterStaffConflict(exactIdMatch, proposal.item) ||
            !_occursOn(exactIdMatch, coworkerDate ?? proposal.item.startDate) ||
            _rosterEmployerKey(exactIdMatch.employerName) !=
                _rosterEmployerKey(proposal.item.employerName))) {
      return _ImportRow(
        proposal: proposal,
        existing: exactIdMatch,
        included: false,
        ambiguousMatch: true,
        sourceName: sourceName ?? proposal.item.importProvenance?.sourceName,
      );
    }
    final match = exactIdMatch == null
        ? _takeMatchingOcrEvent(
            proposal.item,
            unusedExistingOcrItems,
            matchedOcrIds,
            rosterProposal: rosterProposal,
          )
        : _OcrMatchResult(item: exactIdMatch);
    final existing = match.item;
    if (existing != null) matchedOcrIds.add(existing.id);
    var matchedProposal = existing == null
        ? proposal
        : ScheduleImportProposal(
            item: _withItemId(proposal.item, existing),
            sourceText: proposal.sourceText,
          );
    var coworkerOnly = false;
    CivilDate? rosterOccurrenceDate;
    var revisingLinks = false;
    var evidence = associationReview?.links ?? const <RosterAssociation>[];
    var reviewed = const <RosterAssociation>[];
    var unresolved = associationReview?.unresolved ?? 0;
    if (existing != null && rosterProposal && !match.ambiguous) {
      final isRecurring = existing.recurrence != null;
      final occurrenceDate = coworkerDate ?? proposal.item.startDate;
      final savedOccurrence =
          occurrenceCoworkersByKey['${existing.id}|$occurrenceDate'];
      final priorLinks = savedOccurrence?.associations ?? const <RosterAssociation>[];
      final retired = priorLinks.where((link) =>
          associationReview?.supersedes(link) == true).toSet();
      revisingLinks = retired.isNotEmpty;
      final retained = priorLinks.where((link)=>!retired.contains(link)).toList();
      final conflicts = _linkConflicts(associationReview, retained, evidence);
      // A printed cell and a manually corrected cell refer to the same
      // occurrence. Keep both representations of its reviewed peers in sync.
      final datedCell = !isRecurring &&
          _isImportedRosterCell(proposal.item) &&
          proposal.item.workCategory == WorkCategory.shift &&
          proposal.item.coworkers.isNotEmpty;
      if (evidence.isNotEmpty || conflicts > 0 || datedCell || retired.isNotEmpty) {
        reviewed = priorLinks;
        if (existing.timeZoneId != proposal.item.timeZoneId ||
            _rosterEmployerKey(existing.employerName) !=
                _rosterEmployerKey(proposal.item.employerName) ||
            existing.code?.trim().toUpperCase() !=
                proposal.item.code?.trim().toUpperCase() ||
            savedOccurrence?.matchesCurrentScope == false) {
          // Existing occurrence belongs to a different scope. Never transfer
          // proposed workers to it via a permissive legacy identity match.
          return _ImportRow(
            proposal: matchedProposal,
            existing: existing,
            included: false,
            ambiguousMatch: true,
            unresolvedAssociations: evidence.length,
          );
        }
        if (conflicts > 0) {
          return _ImportRow(
            proposal: matchedProposal,
            existing: existing,
            included: false,
            requiresLinkReview: true,
            associations: evidence,
            reviewedAssociations: reviewed,
            unresolvedAssociations: unresolved + conflicts,
            rosterOccurrenceDate: occurrenceDate,
          );
        }
        // A plain same-code review must not turn saved rich associations
        // into a replacement for the incoming list. _writeOccurrence retains
        // existing evidence when no new association was proposed.
        if (evidence.isNotEmpty || retired.isNotEmpty) evidence = _mergeEvidence(retained, evidence);
      }
      final priorCoworkers = isRecurring
          ? savedOccurrence?.coworkers ?? const <String>[]
          : existing.coworkers;
      final mergedCoworkers = [...priorCoworkers];
      final datedCallOut =
          coworkerDate != null && existing.workCategory == WorkCategory.callOut;
      for (final name in [
        if ((datedCallOut || datedCell || evidence.isNotEmpty) &&
            !isRecurring &&
            savedOccurrence != null)
          ...savedOccurrence.coworkers,
        if (evidence.isEmpty)
          ...proposal.item.coworkers
        else
          for (final link in evidence)
                          if (link.isDirectFor(existing.code ?? '')) link.name,
      ]) {
        if (!mergedCoworkers.any(
          (saved) => saved.trim().toLowerCase() == name.trim().toLowerCase(),
        )) {
          mergedCoworkers.add(name);
        }
      }
      if (retired.isNotEmpty) {
        final removedNames = {for (final link in retired)
          if (link.isDirectFor(existing.code ?? '')) _normalizeStaffName(link.name)};
        for (final link in evidence) {
          if (link.isDirectFor(existing.code ?? '')) removedNames.remove(_normalizeStaffName(link.name));
        }
        mergedCoworkers.removeWhere((name)=>removedNames.contains(_normalizeStaffName(name)));
      }
      coworkerOnly = mergedCoworkers.length != existing.coworkers.length;
      if (isRecurring) {
        coworkerOnly = mergedCoworkers.length != priorCoworkers.length;
        rosterOccurrenceDate = occurrenceDate;
      } else if (datedCallOut) {
        rosterOccurrenceDate = occurrenceDate;
      } else if (datedCell) {
        // Set membership matters even when the two lists have equal length.
        // Preserve independently recorded peers and guard the reviewed date
        // against an intervening edit when saving the union.
        rosterOccurrenceDate = occurrenceDate;
        final datedNames = savedOccurrence?.coworkers
            .map((name) => name.trim().toLowerCase())
            .toSet() ?? const <String>{};
        coworkerOnly = coworkerOnly || mergedCoworkers.any(
          (name) => !datedNames.contains(name.trim().toLowerCase()),
        );
      }
      if (retired.isNotEmpty) {
        rosterOccurrenceDate = occurrenceDate;
        coworkerOnly = true;
      }
      if (evidence.isNotEmpty) {
        rosterOccurrenceDate = occurrenceDate;
        coworkerOnly = coworkerOnly || evidence.length != reviewed.length;
      }
      if (evidence.isNotEmpty && !coworkerOnly) {
        matchedProposal = ScheduleImportProposal(
          item: matchedProposal.item.copyWith(coworkers: mergedCoworkers),
          sourceText: matchedProposal.sourceText,
        );
      }
      if (coworkerOnly) {
        matchedProposal = ScheduleImportProposal(
          item: existing.copyWith(coworkers: mergedCoworkers),
          sourceText: proposal.sourceText,
        );
      }
    }
    return _ImportRow(
      requiresCoworkerReplacementConfirmation: revisingLinks,
      associations: evidence,
      reviewedAssociations: reviewed,
      unresolvedAssociations: unresolved,
      proposal: matchedProposal,
      existing: existing,
      included: (existing == null || coworkerOnly) && !match.ambiguous,
      ambiguousMatch: match.ambiguous,
      coworkerOnly: coworkerOnly,
      rosterOccurrenceDate: rosterOccurrenceDate,
      reviewedCoworkers:
          occurrenceCoworkersByKey['${existing?.id}|$rosterOccurrenceDate']
              ?.coworkers,
      sourceName: sourceName ?? proposal.item.importProvenance?.sourceName,
    );
  }

  _OcrMatchResult _takeMatchingOcrEvent(
    ScheduleItem proposed,
    List<ScheduleItem> candidates,
    Set<String> matchedIds, {
    required bool rosterProposal,
  }) {
    final matches = candidates
        .where(
          (candidate) =>
              !rosterStaffConflict(candidate, proposed) &&
              (!matchedIds.contains(candidate.id) ||
                  (rosterProposal && candidate.recurrence != null)),
        )
        .where(
          (candidate) =>
              _sameOcrEvent(candidate, proposed) ||
              (rosterProposal && _sameRosterShift(candidate, proposed)),
        )
        .toList(growable: false);
    if (matches.length == 1) return _OcrMatchResult(item: matches.single);
    return _OcrMatchResult(ambiguous: matches.length > 1);
  }

  bool _isImportedRosterCell(ScheduleItem item) =>
      item.kind == ScheduleKind.work &&
      (item.importProvenance?.uid.startsWith('roster-cell-') == true ||
          item.importProvenance?.uid.startsWith('roster-correction-') == true);

  bool _legacyDayOff(ScheduleItem saved, ScheduleItem incoming) =>
      _isImportedRosterCell(saved) && _isImportedRosterCell(incoming) &&
      saved.workCategory == WorkCategory.dayOff &&
      incoming.workCategory == WorkCategory.dayOff &&
      saved.startDate == incoming.startDate &&
      saved.code?.trim().toUpperCase() == incoming.code?.trim().toUpperCase() &&
      saved.importProvenance!.sourceName == incoming.importProvenance!.sourceName &&
      _rosterEmployerKey(saved.employerName).isEmpty &&
      _rosterEmployerKey(_savedWorkplace).isNotEmpty &&
      _rosterEmployerKey(incoming.employerName) == _rosterEmployerKey(_savedWorkplace);

  bool _canMatchOcrProposal(ScheduleItem item) =>
      (_isImportedRosterCell(item) && item.workCategory == WorkCategory.dayOff) ||
      _hasOcrProvenance(item) ||
      (item.kind == ScheduleKind.work &&
          item.workCategory == WorkCategory.shift &&
          !item.hasNoTime);

  bool _isExamTimetable(String fileName, String text) => RegExp(
    r'\b(exam(?:ination)?s?|midterms?|finals?|assessment timetable)\b',
    caseSensitive: false,
  ).hasMatch('$fileName\n$text');

  bool _hasOcrProvenance(ScheduleItem item) =>
      switch (item.importProvenance?.format) {
        'pdf-ocr' || 'image-ocr' || 'exam-timetable-ocr' => true,
        _ => false,
      };

  bool _sameOcrEvent(ScheduleItem saved, ScheduleItem proposed) {
    String normalize(String value) =>
        value.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();

    return saved.kind == proposed.kind &&
        _rosterEmployerKey(saved.employerName) ==
            _rosterEmployerKey(proposed.employerName) &&
        saved.deadlineType == proposed.deadlineType &&
        normalize(saved.title) == normalize(proposed.title) &&
        normalize(saved.code ?? '') == normalize(proposed.code ?? '') &&
        saved.startDate == proposed.startDate &&
        saved.timeZoneId == proposed.timeZoneId &&
        saved.intervals.length == proposed.intervals.length &&
        List.generate(
          saved.intervals.length,
          (index) => saved.intervals[index] == proposed.intervals[index],
        ).every((matches) => matches);
  }

  bool _occursOn(ScheduleItem item, CivilDate date) {
    final recurrence = item.recurrence;
    if (recurrence == null) return item.startDate == date;
    return date.compareTo(item.startDate) >= 0 &&
        (recurrence.until == null || date.compareTo(recurrence.until!) <= 0) &&
        recurrence.weekdays.contains(date.weekday) &&
        !recurrence.exceptionDates.contains(date);
  }

  bool _sameRosterShift(ScheduleItem saved, ScheduleItem proposed) {
    return _matchesRosterIdentity(
      saved,
      CoworkerRosterAssignment(
        date: proposed.startDate,
        code: proposed.code ?? '',
        employer: proposed.employerName,
        coworkers: proposed.coworkers,
        sourceRows: const [],
      ),
    );
  }

  List<ScheduleItem>? _matchingSavedSplitRosterBlocks(
    ScheduleItem proposed,
    List<ScheduleItem> candidates,
  ) {
    if (proposed.intervals.length < 2) return null;
    final matches = candidates
        .where(
          (saved) =>
              saved.recurrence == null &&
              !rosterStaffConflict(saved, proposed) &&
              saved.timeZoneId == proposed.timeZoneId &&
              _sameRosterShift(saved, proposed),
        )
        .toList(growable: false);
    if (matches.length < 2 || !_shareRosterEmployer(matches)) return null;

    final expected = [...proposed.intervals]
      ..sort((a, b) => a.startEpochMinute.compareTo(b.startEpochMinute));
    final actual = matches.expand((saved) => saved.intervals).toList()
      ..sort((a, b) => a.startEpochMinute.compareTo(b.startEpochMinute));
    if (actual.length != expected.length) return null;
    for (var index = 0; index < expected.length; index++) {
      if (actual[index] != expected[index]) return null;
    }
    return matches;
  }

  String _rosterEmployerKey(String? value) =>
      value?.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase() ?? '';

  bool _shareRosterEmployer(List<ScheduleItem> matches) {
    final employer = _rosterEmployerKey(matches.first.employerName);
    return employer.isNotEmpty &&
        matches.every((item) => _rosterEmployerKey(item.employerName) == employer);
  }

  bool _matchesRosterIdentity(
    ScheduleItem saved,
    CoworkerRosterAssignment assignment, {
    bool allowCallOut = false,
    bool findPossibleEmployers = false,
  }) {
    String normalizeCode(String? value) =>
        value?.replaceAll(RegExp(r'\s+'), '').toUpperCase() ?? '';

    final savedEmployer = _rosterEmployerKey(saved.employerName);
    final proposedEmployer = _rosterEmployerKey(assignment.employer);
    return saved.kind == ScheduleKind.work &&
        (saved.workCategory == WorkCategory.shift ||
            (allowCallOut && saved.workCategory == WorkCategory.callOut)) &&
        !saved.hasNoTime &&
        _occursOn(saved, assignment.date) &&
        normalizeCode(saved.code).isNotEmpty &&
        normalizeCode(saved.code) == normalizeCode(assignment.code) &&
        ((findPossibleEmployers && proposedEmployer.isEmpty) ||
            savedEmployer == proposedEmployer ||
            (savedEmployer.isEmpty &&
                proposedEmployer == _rosterEmployerKey(_savedWorkplace)) ||
            (proposedEmployer.isEmpty &&
                savedEmployer == _rosterEmployerKey(_savedWorkplace)));
  }

  ScheduleItem _withItemId(ScheduleItem item, ScheduleItem existing) {
    // Keep the saved pair only when the source supplies neither field.
    // A new name must never inherit the previous person's phone number.
    final keepContact = item.contactName == null && item.contactPhone == null;
    final keepSupervisor =
        item.supervisorName == null && item.supervisorPhone == null;
    return ScheduleItem(
      id: existing.id,
      kind: item.kind,
      title: item.title,
      startDate: item.startDate,
      intervals: item.intervals,
      timeZoneId: item.timeZoneId,
      code: item.code,
      codeMeaning: item.codeMeaning,
      employerName: item.employerName,
      departmentName: item.departmentName,
      jobRole: item.jobRole,
      location: item.location,
      notes: item.notes ?? existing.notes,
      reportingInstruction: item.reportingInstruction,
      supervisorName: keepSupervisor ? existing.supervisorName : item.supervisorName,
      supervisorPhone: keepSupervisor ? existing.supervisorPhone : item.supervisorPhone,
      contactName: keepContact ? existing.contactName : item.contactName,
      contactPhone: keepContact ? existing.contactPhone : item.contactPhone,
      coworkers: item.coworkers,
      academicTermId: item.academicTermId,
      recurrence: item.recurrence,
      workCategory: item.workCategory,
      deadlineType: item.deadlineType,
      isDayOff: item.isDayOff,
      allDay: item.allDay,
      isCompleted: item.isCompleted,
      importProvenance: item.importProvenance,
      reminderMinutesBefore: item.hasNoTime
          ? null
          : item.reminderMinutesBefore ?? existing.reminderMinutesBefore,
    );
  }

  Future<void> _editRow(int index) async {
    final row = _rows[index];
    final deviceZone = await ref.read(deviceTimeZoneIdProvider.future);
    if (!mounted) return;
    final item = await showDialog<ScheduleItem>(
      context: context,
      builder: (_) => _ImportProposalEditor(
        item: row.proposal.item,
        deviceZone: deviceZone,
        linkedDate: row.coworkerOnly ? row.rosterOccurrenceDate : null,
        use24Hour: preferenceUses24Hour(
          ref.read(appPreferencesProvider).value,
          context,
        ),
      ),
    );
    if (item != null && mounted) {
      final original = row.proposal.item;
      if (row.associations.isNotEmpty &&
          (item.startDate != original.startDate ||
              item.code != original.code ||
              item.employerName != original.employerName ||
              item.timeZoneId != original.timeZoneId ||
              !listEquals(item.intervals, original.intervals))) {
        setState(
          () => _error = 'The assignment scope changed. Review the roster cell again before changing these times or codes.',
        );
        return;
      }
      setState(() {
        _rows = [
          for (var i = 0; i < _rows.length; i++)
            if (i == index)
              _rows[i].copyWith(
                associations: row.associations
                    .where(
                      (link) => !link.isDirectFor(item.code ?? '') || item.coworkers.any(
                        (n) =>
                            n.trim().toLowerCase() == link.name.toLowerCase(),
                      ),
                    )
                    .toList(),
                proposal: ScheduleImportProposal(
                  item: item,
                  sourceText: row.proposal.sourceText,
                ),
              )
            else
              _rows[i],
        ];
      });
    }
  }

  Set<int> _confirmedRowIndexes() {
    final pendingIds = {
      for (final cell in _unresolvedRosterCells)
        if (!cell.isResolved && cell.correctedCode != null)
          _rosterCorrectionItemId(cell, cell.correctedCode!),
    };
    return {
      for (final (i, row) in _rows.indexed)
        if (row.included && !row.blockedChange &&
            !pendingIds.contains(row.decisionId)) i,
    };
  }

  // Indices belong only to the immutable checkpoint saved before SQLite.
  // Rotate the receipt identity before accepting another transaction.
  void _retainOutstandingReview(Object? checkpoint) {
    final receipt = _draftMap(checkpoint);
    final applied = _draftList(receipt['rows']).cast<int>().toSet();
    final codes = _draftList(receipt['codes']).cast<String>().toSet();
    final supervisors = _draftList(receipt['supervisors']).cast<String>().toSet();
    if (applied.isEmpty || !_hasOutstandingReview ||
        applied.any((i) => i < 0 || i >= _rows.length)) {
      throw const FormatException('Incomplete partial import checkpoint.');
    }
    _rows = [
      for (final (i, row) in _rows.indexed)
        if (!applied.contains(i)) row,
    ];
    _unresolvedRosterCells = [
      for (final cell in _unresolvedRosterCells)
        if (!cell.isResolved) cell,
    ];
    _correctedCellIndex = null;
    _rosterLegendProposals = [
      for (final entry in _rosterLegendProposals)
        if (!codes.contains(entry.id)) entry,
    ];
    _rosterLegendProposalsBySource.updateAll((_, entries) => [
      for (final entry in entries)
        if (!codes.contains(entry.id)) entry,
    ]);
    _selectedRosterLegendIds = _selectedRosterLegendIds.difference(codes);
    _supervisorProposals = [
      for (final profile in _supervisorProposals)
        if (!supervisors.contains(profile.id)) profile,
    ];
    _selectedSupervisorIds = _selectedSupervisorIds.difference(supervisors);
    _manualRosterSupervisorProfiles.clear();
    _selectedManualRosterSupervisorCandidateKeys.clear();
    _rosterSupervisorProfileChoices.clear();
    _continuingReview = true;
    _draftId = _newDraftId();
  }

  Future<void> _importSelected() async {
    if (_saving || _loading) return;
    if (_rows.any((row) => row.included && row.requiresLinkReview)) {
      setState(() => _error = 'Recheck the changed assignment against its roster before saving linked shifts.');
      return;
    }
    final partial = _hasOutstandingReview;
    final indexes = _confirmedRowIndexes();
    final selected = [for (final i in indexes) _rows[i]];
    if (partial && (!_draftStoreAvailable || selected.isEmpty)) {
      setState(() => _error = 'Finish reviewing the remaining shifts before saving.');
      return;
    }
    final selectedCodeDefinitions = _rosterLegendProposals
        .where((entry) => _selectedRosterLegendIds.contains(entry.id))
        .toList(growable: false);
    final selectedSupervisors = [
      ..._supervisorProposals.where(
        (profile) => _selectedSupervisorIds.contains(profile.id),
      ),
      ..._selectedManualRosterSupervisors(),
    ];
    final supervisorIdentityPending = _availableRosterSupervisorCandidates()
        .any((candidate) {
          if (!_selectedManualRosterSupervisorCandidateKeys.contains(
            candidate.key,
          )) {
            return false;
          }
          return _supervisorProfileOptions(candidate).isNotEmpty &&
              !_rosterSupervisorProfileChoices.containsKey(candidate.key);
        });
    if (supervisorIdentityPending) {
      setState(
        () => _error = 'Choose a supervisor profile or add this roster person as a new supervisor.',
      );
      return;
    }
    final supervisorRolePending = _selectedManualRosterSupervisorCandidateKeys
        .any((key) => !_manualRosterSupervisorProfiles.containsKey(key));
    if (supervisorRolePending) {
      setState(
        () => _error = 'Choose Permanent or Acting for each new supervisor.',
      );
      return;
    }
    if (selected.isEmpty &&
        selectedCodeDefinitions.isEmpty &&
        selectedSupervisors.isEmpty) {
      setState(() => _error = 'Select at least one change to apply.');
      return;
    }
    final sourceType = _sourceType;
    if (sourceType == null) {
      setState(() => _error = 'Review an import file before adding events.');
      return;
    }
    final duplicateGroups = _duplicateBatchGroups(_rows);
    final selectedDuplicate = duplicateGroups.values.any(
      (indexes) =>
          indexes
              .where(
                (index) =>
                    _rows[index].included && !_rows[index].ambiguousMatch,
              )
              .length >
          1,
    );
    if (selectedDuplicate) {
      setState(
        () => _error = 'Two roster files contain the same shift date, code and time. Select only the correct version before adding.',
      );
      return;
    }
    final rejectedCount = _rows
        .where((row) => !row.included && row.existing == null)
        .length;
    final skippedDuplicateCount = _rows
        .where((row) => !row.included && row.existing != null)
        .length;
    // Skipping a roster cell removes its draft row, but it was still proposed.
    final skippedCells =
        _unresolvedRosterCells.where((cell) => cell.excluded).length;
    final proposedDirectoryCount =
        _rosterLegendProposals.length +
        _supervisorProposals.length +
        _manualRosterSupervisorProfiles.length;
    final unselectedDirectoryCount =
        proposedDirectoryCount -
        selectedCodeDefinitions.length -
        selectedSupervisors.length;
    final messenger = ScaffoldMessenger.of(context);
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final codeChanges = selected.where((row) => row.changesCode).toList();
      if (codeChanges.isNotEmpty) {
        final use24 = preferenceUses24Hour(ref.read(appPreferencesProvider).value, context);
        String describe(ScheduleItem item) => [
          item.code,
          item.codeMeaning,
          item.intervals.map((part) => formatInterval(part, use24Hour: use24)).join(' / '),
        ].whereType<String>().join(' · ');
        final allowed = await showDialog<bool>(
          context: context,
          builder: (dialog) => AlertDialog(
            scrollable: true,
            title: const Text('Change the planned shift code?'),
            content: Text([
              for (final row in codeChanges)
                '${row.existing!.startDate} · ${row.existing!.employerName}\n'
                'Saved: ${describe(row.existing!)}\n'
                'New: ${describe(row.proposal.item)}',
            ].join('\n\n')),
            actions: [
              TextButton(onPressed: () => Navigator.pop(dialog, false),
                  child: const Text('Back to review')),
              FilledButton(onPressed: () => Navigator.pop(dialog, true),
                  child: const Text('Confirm code change')),
            ],
          ),
        );
        if (!mounted || allowed != true) return;
      }
      final daysOff = [
        for (final row in selected)
          if (row.replacesShiftWithDayOff) row,
      ];
      if (daysOff.isNotEmpty) {
        final use24 = preferenceUses24Hour(ref.read(appPreferencesProvider).value, context);
        final allowed = await showDialog<bool>(
          context: context,
          builder: (dialog) => AlertDialog(
            scrollable: true,
            title: const Text('Replace planned work with a day off?'),
            content: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('The revised roster marks the following work as off. '
                    'The planned hours and shift reminders will be removed. Your notes will stay.'),
                for (final row in daysOff)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text([
                      '${row.existing!.startDate} · ${row.existing!.title}',
                      row.existing!.intervals.map((part) =>
                          formatInterval(part, use24Hour: use24)).join(' / '),
                      'Roster code ${row.proposal.item.code} · Day off',
                    ].join('\n')),
                  ),
              ],
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(dialog, false),
                  child: const Text('Back to review')),
              FilledButton(onPressed: () => Navigator.pop(dialog, true),
                  child: const Text('Confirm day off')),
            ],
          ),
        );
        if (!mounted || allowed != true) return;
      }
      final automatic = {
        for (final row in selected)
          if (row.revisesPlan) row.proposal.item.id,
      };
      final tracked = <String, String>{};
      if (automatic.isNotEmpty) {
        tracked.addAll(await ref.read(workSessionRepositoryProvider)
            .sessionIdsForPlans(automatic));
        if (!mounted) return;
        automatic.removeAll(tracked.keys);
        if (tracked.isNotEmpty) {
          final use24 = preferenceUses24Hour(ref.read(appPreferencesProvider).value, context);
          String times(ScheduleItem item) => item.intervals
              .map((part) => formatInterval(part, use24Hour: use24))
              .join(' / ');
          final allowed = await showDialog<bool>(
            context: context,
            builder: (dialog) => AlertDialog(
              scrollable: true,
              title: const Text('Change the plan for tracked work?'),
              content: Text([
                'Only scheduled hours will change. Recorded work and pauses stay intact.',
                for (final row in selected)
                  if (tracked.containsKey(row.proposal.item.id))
                    '${row.proposal.item.startDate} · ${row.proposal.item.title}\n'
                    '${times(row.existing!)} → ${times(row.proposal.item)}',
              ].join('\n')),
              actions: [
                TextButton(onPressed: () => Navigator.pop(dialog, false),
                    child: const Text('Back to review')),
                FilledButton(onPressed: () => Navigator.pop(dialog, true),
                    child: const Text('Update planned hours')),
              ],
            ),
          );
          if (!mounted || allowed != true) return;
        }
      }
      final eventDuplicateCount = selected
          .where((row) => row.existing != null && !row.coworkerOnly && !row.revisesPlan && !row.changesCode && !row.replacesShiftWithDayOff)
          .length;
      if (_replaceMatches && eventDuplicateCount > 0) {
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            icon: const Icon(Icons.warning_amber_rounded),
            title: const Text('Replace saved events?'),
            content: Text(
              '$eventDuplicateCount matching event${eventDuplicateCount == 1 ? '' : 's'} will be replaced with the reviewed calendar version. This cannot be undone in the app.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Keep saved events'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Replace matching'),
              ),
            ],
          ),
        );
        if (confirmed != true || !mounted) return;
      }
      if (_earlierParserVersion != null || _hasOlderDocument) {
        final reviewed = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            scrollable: true,
            title: const Text('Review earlier import'),
            content: const Text(
              'The importer has changed. Check the saved dates, people, codes '
              'and assignments against the original file. Your edits are still here.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('Back to review'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('Use reviewed entries'),
              ),
            ],
          ),
        );
        if (!mounted || reviewed != true) return;
      }
      setState(() => _committing = true);
      final coworkerUpdates = selected
          .where((row) => row.coworkerOnly && row.existing?.recurrence == null)
          .map((row) => row.proposal.item)
          .toList(growable: false);
      final occurrenceCoworkerUpdates = selected
          .where((row) => row.coworkerOnly && row.rosterOccurrenceDate != null)
          .map((row) {
            final item = row.proposal.item;
            return WorkOccurrenceCoworkers(
              shiftItemId: item.id,
              occurrenceDate: row.rosterOccurrenceDate!,
              rosterCode: item.code!,
              employerName: item.employerName,
              coworkers: item.coworkers,
            );
          })
          .toList(growable: false);
      final coworkerEntriesUpdated = selected
          .where((row) => row.coworkerOnly)
          .length;
      final eventItems = <ScheduleItem>[];
      var hasNewShiftReminder = false;
      for (final row in selected) {
        if (row.coworkerOnly) continue;
        final item = _addShiftReminders && _canAddReminder(row)
            ? row.proposal.item.copyWith(reminderMinutesBefore: 30)
            : row.proposal.item;
        eventItems.add(item);
        if (_newTimedShift(row) && item.reminderMinutesBefore != null) {
          hasNewShiftReminder = true;
        }
      }
      final requestShiftReminderPermission =
          !kIsWeb &&
          defaultTargetPlatform == TargetPlatform.android &&
          hasNewShiftReminder;
      final savedProfiles = {
        for (final profile in _savedSupervisorProfiles) profile.id: profile,
      };
      final savedSupervisorIds = savedProfiles.keys.toSet();
      final supervisorsToSave = selectedSupervisors
          .where((profile) => savedSupervisorIds.add(profile.id))
          .toList(growable: false);
      final skippedBeforeSave =
          (partial ? 0 : skippedDuplicateCount) +
          skippedCells +
          (selectedSupervisors.length - supervisorsToSave.length);
      // Persist before SQLite even if the autosave timer has not fired.
      // A retry after failure must replace the previous prepared subset.
      final checkpoint = partial ? <String, Object?>{
        'rows': indexes.toList(),
        'codes': selectedCodeDefinitions.map((e) => e.id).toList(),
        'supervisors': selectedSupervisors.map((e) => e.id).toList(),
      } : null;
      if (_legacyDraft || partial || _continuingReview || _preparedPartial) {
        _preparedPartial = partial;
        await _draftStore.save({
          ..._encodeDraftState(),
          'partialCommit': ?checkpoint,
        });
        if (!mounted) return;
        _legacyDraft = false;
      }
      final result = await ref
          .read(scheduleRepositoryProvider)
          .applyRosterImport(
            draftId: _draftId,
            eventItems: eventItems,
            reviewedItems: {
              for (final row in selected) row.proposal.item.id: row.existing,
            },
            reviewedOccurrenceNames: {
              for (final row in selected)
                if (row.rosterOccurrenceDate != null &&
                    (row.coworkerOnly ||
                        (row.existing != null &&
                         row.rosterOccurrenceDate == row.proposal.item.startDate &&
                         row.reviewedCoworkers != null)))
                  (row.proposal.item.id, row.rosterOccurrenceDate!):
                      row.reviewedCoworkers,
            },
            rosterAssociations: {
              for (final row in selected)
                if (row.associations.isNotEmpty || row.reviewedAssociations.isNotEmpty)
                  row.occurrenceKey: row.associations,
            },
            reviewedAssociations: {
              for (final row in selected)
                if (row.associations.isNotEmpty || row.reviewedAssociations.isNotEmpty)
                  row.occurrenceKey: row.reviewedAssociations,
            },
            coworkerUpdates: coworkerUpdates,
            occurrenceCoworkerUpdates: occurrenceCoworkerUpdates,
            codeDefinitions: selectedCodeDefinitions,
            reviewedCodeDefinitions: _savedRosterLegends,
            reviewedDirectory: {
              for (final row in selected)
                row.occurrenceKey: ?row.directoryDigest,
            },
            reviewedSupervisors: {
              for (final profile in selectedSupervisors)
                profile.id: savedProfiles.containsKey(profile.id) ? profile : null,
            },
            supervisorProfiles: supervisorsToSave,
            confirmedCodeChangeIds: {for (final row in codeChanges) row.proposal.item.id},
            confirmedDayOffIds: {for (final row in daysOff) row.proposal.item.id},
            automaticPlanIds: automatic,
            confirmedTrackedPlanIds: tracked.keys.toSet(),
            reviewedSessionIds: tracked,
            replaceExisting: _replaceMatches,
            historyDraft: ScheduleImportHistoryDraft(
              sourceType: sourceType,
              parserVersion: _earlierParserVersion ?? sourceType.parserVersion,
              proposedCount: partial
                  ? selected.length + skippedCells + selectedCodeDefinitions.length + selectedSupervisors.length
                  : _rows.length + skippedCells + proposedDirectoryCount,
              rejectedCount: partial ? 0 : rejectedCount + unselectedDirectoryCount,
              skippedCount: skippedBeforeSave,
              warningsCount: _notices.length,
              importedAt: DateTime.now().toUtc(),
            ),
          );
      // Retire the committed draft before a system prompt can suspend the app.
      _draftSaveTimer?.cancel();
      _discardingDraft = !partial;
      if (checkpoint != null && mounted) {
        setState(() => _retainOutstandingReview(checkpoint));
      }
      final draftCleared = partial || await _clearDraft();
      if (!mounted) return;
      ref.invalidate(scheduleItemsProvider);
      ref.invalidate(workOccurrenceCoworkersProvider);
      ref.invalidate(supervisorProfilesProvider);
      String? reminderWarning;
      if (requestShiftReminderPermission && result.inserted > 0) {
        final reminders = ref.read(localReminderServiceProvider);
        try {
          final allowed = await reminders.requestNotificationPermission();
          if (!mounted) return;
          if (allowed) {
            await reminders.reconcile(
              await ref.read(scheduleRepositoryProvider).getItems(),
            );
          } else {
            reminderWarning = 'Enable notifications to receive shift reminders.';
          }
        } on Object catch (_) {
          // Import data is already saved. Notification setup is a separate,
          // recoverable integration and must never roll back the import.
          reminderWarning = 'Shift reminders could not be set up.';
        }
      }
      if (mounted) {
        if (!partial) Navigator.pop(context);
        messenger.showSnackBar(
          SnackBar(
            duration: Duration(seconds: draftCleared && reminderWarning == null ? 4 : 8),
            content: Text(
              'Added ${result.inserted}, replaced ${result.replaced}, skipped ${result.skipped + skippedBeforeSave}.'
              '${result.codeDefinitionsSaved == 0 ? '' : ' Saved ${result.codeDefinitionsSaved} shift ${result.codeDefinitionsSaved == 1 ? 'code' : 'codes'}.'}'
              '${result.codeDefinitionsSkipped == 0 ? '' : ' Kept existing definitions for ${result.codeDefinitionsSkipped} ${result.codeDefinitionsSkipped == 1 ? 'code' : 'codes'}.'}'
              '${result.supervisorsAdded == 0 ? '' : ' Added ${result.supervisorsAdded} supervisor ${result.supervisorsAdded == 1 ? 'profile' : 'profiles'}.'}'
              '${coworkerEntriesUpdated == 0 ? '' : ' Updated coworkers for $coworkerEntriesUpdated ${coworkerEntriesUpdated == 1 ? 'saved shift entry' : 'saved shift entries'}.'}'
              '${draftCleared ? '' : '\nImport saved. Discard the old draft if prompted.'}'
              '${reminderWarning == null ? '' : '\n$reminderWarning'}',
            ),
          ),
        );
      }
    } on Object catch (error) {
      if (mounted) {
        setState(() => _error = _friendlyError(error));
        if (_reviewScrollController.hasClients) {
          _reviewScrollController.jumpTo(
            _reviewScrollController.position.minScrollExtent,
          );
        }
      }
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
          _committing = false;
        });
      }
    }
  }

  String _detectedImportType() {
    if (_sourceType == ScheduleImportSourceType.batch) {
      return 'Multiple timetable files';
    }
    if (_rosterDetection?.candidates.isNotEmpty == true) {
      return 'Employee roster';
    }
    if (_coworkerRosterDetected) return 'Employee roster';
    if (_rows.isEmpty && _supervisorProposals.isNotEmpty) {
      return 'Supervisor roster';
    }
    return switch (_sourceType) {
      ScheduleImportSourceType.ics => 'ICS calendar',
      ScheduleImportSourceType.csv => 'CSV schedule or roster',
      ScheduleImportSourceType.xlsx => 'Excel schedule or roster',
      ScheduleImportSourceType.pdfOcr => 'PDF timetable',
      ScheduleImportSourceType.imageOcr => 'Schedule image',
      ScheduleImportSourceType.examTimetableOcr => 'Exam timetable',
      ScheduleImportSourceType.batch => 'Multiple timetable files',
      null => 'Timetable information',
    };
  }

  PreferredSizeWidget _smartImportAppBar({VoidCallback? onBack}) => AppBar(
    leading: IconButton(
      tooltip: 'Back to previous step',
      onPressed: onBack ?? _goBackOneStep,
      icon: const Icon(Icons.arrow_back),
    ),
    title: const Text('Smart Import'),
    actions: [
      IconButton(
        tooltip: 'Import history',
        onPressed: _loading || _saving
            ? null
            : () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const ScheduleImportHistoryPage(),
                ),
              ),
        icon: const Icon(Icons.history_rounded),
      ),
    ],
  );

  Widget _stepProgress(int step, String title) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      label: 'Step $step of 4: $title',
      value: '$step of 4 steps',
      child: ExcludeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Step $step of 4 · $title'),
            const SizedBox(height: 10),
            Row(
              children: [
                for (var index = 1; index <= 4; index++) ...[
                  if (index > 1)
                    Expanded(
                      child: Container(
                        height: 2,
                        color: index <= step
                            ? colors.primary
                            : colors.outlineVariant,
                      ),
                    ),
                  Container(
                    key: ValueKey('smart-import-step-node-$index'),
                    width: 12,
                    height: 12,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: index <= step ? colors.primary : colors.surface,
                      border: Border.all(
                        color: index <= step
                            ? colors.primary
                            : colors.outlineVariant,
                        width: 2,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFileSelectionPage() => Scaffold(
    appBar: _smartImportAppBar(),
    body: SafeArea(
      child: SingleChildScrollView(
        key: const ValueKey('smart-import-file-list'),
        padding: const EdgeInsets.all(StudyShiftSpacing.pageMargin),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _stepProgress(1, 'Choose file'),
            const SizedBox(height: StudyShiftSpacing.x6),
            _draftNoticeCard(),
            if (_sourceName == null && _pendingTableName == null) ...[
              Text(
                'Import a roster or timetable',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: StudyShiftSpacing.x2),
              const Text(
                'Review your schedule on this device. Changes apply only after you save.',
              ),
            ],
            if (_pendingTableBytes != null && _pendingTableName != null)
              ListTile(
                key: const ValueKey('smart-import-pending-table'),
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.description_outlined),
                title: Text(
                  _pendingTableName!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  '${_pendingTableType == ScheduleImportSourceType.xlsx ? 'Excel' : 'CSV'} selected · column matching not finished',
                ),
              ),
            if (_rosterDetection != null && _sourceName != null)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.description_outlined),
                title: Text(
                  _sourceName!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: const Text('Roster detected · setup not finished'),
              ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              _NoticeCard(icon: Icons.error_outline, message: _error!),
            ],
            const SizedBox(height: StudyShiftSpacing.x4),
            if (_rosterDetection != null && _sourceName != null)
              FilledButton.icon(
                onPressed: _loading || _saving
                    ? null
                    : () =>
                          setState(() => _step = _SmartImportStep.confirmDates),
                icon: const Icon(Icons.arrow_forward_rounded),
                label: const Text('Continue setup'),
              )
            else if (_pendingTableBytes != null && _pendingTableName != null)
              FilledButton.icon(
                key: const ValueKey('smart-import-resume-column-mapping'),
                onPressed: _loading || _saving
                    ? null
                    : () => setState(() => _step = _SmartImportStep.mapColumns),
                icon: const Icon(Icons.arrow_forward_rounded),
                label: const Text('Continue mapping'),
              )
            else if (_rows.isNotEmpty)
              FilledButton.icon(
                key: const ValueKey('smart-import-return-to-review'),
                onPressed: _loading || _saving
                    ? null
                    : () => setState(() => _step = _SmartImportStep.review),
                icon: const Icon(Icons.fact_check_outlined),
                label: const Text('Return to review'),
              )
            else
              GuideHighlight(
                hint: 'Choose a roster or timetable to review',
                inset: const EdgeInsets.all(5),
                child: FilledButton.icon(
                  key: const ValueKey('smart-import-choose-file'),
                  onPressed: _loading || _saving
                      ? null
                      : () => _selectFile(appendToBatch: _hasBatchEntries),
                  icon: _loading
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.file_open_outlined),
                  label: Text(
                    _loading
                        ? 'Reading file…'
                        : _sourceName == null
                        ? 'Choose a file'
                        : 'Add another file',
                  ),
                ),
              ),
            if (_rosterDetection != null && _sourceName != null)
              TextButton(
                key: const ValueKey('smart-import-choose-file'),
                onPressed: _loading || _saving ? null : _selectFile,
                child: const Text('Choose a different file'),
              )
            else if (_rows.isNotEmpty)
              TextButton(
                key: const ValueKey('smart-import-choose-file'),
                onPressed: _loading || _saving
                    ? null
                    : () => _selectFile(appendToBatch: true),
                child: const Text('Add another file'),
              ),
            const SizedBox(height: StudyShiftSpacing.x2),
            if (_rosterDetection == null || _sourceName == null)
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                childrenPadding: const EdgeInsets.only(bottom: 12),
                leading: const Icon(Icons.info_outline),
                title: const Text('Supported formats & help'),
                children: const [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'PDF, images, CSV, Excel (.xlsx), and ICS calendars.',
                    ),
                  ),
                  SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'One roster can include your shifts, shift codes, supervisors, and coworkers.',
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
    ),
  );

  Widget _buildMappedColumnsPage() => Scaffold(
    appBar: _smartImportAppBar(onBack: _goBackOneStep),
    body: SafeArea(
      child: ListView(
        key: const ValueKey('smart-import-column-mapping-list'),
        padding: const EdgeInsets.fromLTRB(
          StudyShiftSpacing.pageMargin,
          20,
          StudyShiftSpacing.pageMargin,
          StudyShiftSpacing.pageMargin,
        ),
        children: [
          _stepProgress(2, 'Check document'),
          _draftNoticeCard(),
          const SizedBox(height: 20),
          Text(
            'Check document',
            style: Theme.of(context).textTheme.headlineSmall
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          const Text(
            'Match the headings so StudyShift knows which values belong to each field.',
          ),
          if (_error != null) ...[
            const SizedBox(height: 16),
            _NoticeCard(icon: Icons.error_outline, message: _error!),
          ],
          const SizedBox(height: 16),
          Card(
            child: ListTile(
              leading: const Icon(Icons.description_outlined),
              title: Text(
                _pendingTableName ?? 'Selected document',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                '${_pendingTableType == ScheduleImportSourceType.xlsx ? 'Excel' : 'CSV'} · ${_tableHeaders.length} columns detected',
              ),
            ),
          ),
          const SizedBox(height: 12),
          _buildColumnMapper(),
          const SizedBox(height: 12),
          if (!kIsWeb)
            _NoticeCard(
              icon: Icons.lock_outline,
              message: _pendingTableSourceUri == null || !_draftStoreAvailable
                  ? 'Finish matching now or choose the file again later. StudyShift does not copy your spreadsheet.'
                  : 'Keep the original file in place to resume matching. StudyShift saves a link to it on this device.',
            ),
        ],
      ),
    ),
  );

  Widget _buildRosterDatesPage(RosterGridDetection detection) {
    final selectedTable = detection.candidates[_selectedRosterTable];
    final localizations = MaterialLocalizations.of(context);
    final deviceZone = ref.watch(deviceTimeZoneIdProvider).asData?.value;
    final firstDate = _rosterFirstDate;
    List<DateTime> mappedDates = const [];
    String? mappingError;
    if (firstDate != null) {
      try {
        mappedDates = const RosterGridImportParser().mapDates(
          selectedTable,
          firstDate,
          dateOverrides: _rosterDateOverrides,
          allowWeekdayMismatch: true,
        );
      } on FormatException catch (error) {
        mappingError = error.message;
      }
    }
    final correctionDates = mappedDates.isNotEmpty
        ? mappedDates
        : mappingError != null && firstDate != null
        ? List.generate(
            selectedTable.columns.length,
            (index) =>
                _rosterDateOverrides[index] ??
                DateTime(firstDate.year, firstDate.month, firstDate.day + index),
          )
        : const <DateTime>[];
    final weekdayMismatchColumns = mappedDates.isEmpty
        ? const <int>[]
        : const RosterGridImportParser().weekdayMismatchColumns(
            selectedTable,
            mappedDates,
          );
    final mismatchColumnLabel = weekdayMismatchColumns
        .take(4)
        .map((index) => '${index + 1}')
        .join(', ');
    final additionalMismatchCount = weekdayMismatchColumns.length - 4;
    final weekdayMismatchMessage = weekdayMismatchColumns.isEmpty
        ? null
        : 'Printed weekdays disagree with the selected dates in columns $mismatchColumnLabel'
              '${additionalMismatchCount > 0 ? ' and $additionalMismatchCount more' : ''}. Check the roster dates before continuing.';
    final coverage = rosterDateCoverage(correctionDates);
    final detectedDateSpanDays = coverage.span;
    final missingRosterDays = coverage.missing;
    final missingRosterDateCount = missingRosterDays.length;
    final unconfirmedInferredColumns = <int>[
      for (final entry in selectedTable.columns.indexed)
        if (entry.$2.needsDateConfirmation &&
            !_rosterDateOverrides.containsKey(entry.$1))
          entry.$1,
    ];
    final inferredDateMessage = unconfirmedInferredColumns.isEmpty
        ? null
        : unconfirmedInferredColumns.length == 1
        ? 'One recovered date needs confirmation.'
        : '${unconfirmedInferredColumns.length} recovered dates need confirmation.';
    final partialDateCoverageMessage = missingRosterDateCount == 0
        ? null
        : missingRosterDateCount == 1
        ? '1 roster date needs review.'
        : '$missingRosterDateCount roster dates need review.';
    final dateSummary = correctionDates.isEmpty
        ? 'No roster dates found'
        : '${localizations.formatShortDate(correctionDates.first)} – '
              '${localizations.formatShortDate(correctionDates.last)} · '
              '${correctionDates.length}/$detectedDateSpanDays dates';
    final detectedColumnCount = selectedTable.columns
        .where((column) => !column.needsDateConfirmation)
        .length;
    final recoveredColumnCount =
        selectedTable.columns.length - detectedColumnCount;
    return Scaffold(
      appBar: _smartImportAppBar(
        onBack: () => setState(() => _step = _SmartImportStep.chooseFile),
      ),
      body: SafeArea(
        child: ListView(
          key: const ValueKey('smart-import-date-list'),
          padding: const EdgeInsets.fromLTRB(
            StudyShiftSpacing.pageMargin,
            16,
            StudyShiftSpacing.pageMargin,
            StudyShiftSpacing.pageMargin + 96,
          ),
          children: [
            _stepProgress(2, 'Check document'),
            _draftNoticeCard(),
            const SizedBox(height: 18),
            Text(
              'Check dates and time zone',
              style: Theme.of(context).textTheme.headlineSmall
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 16),
            Card(
              child: ListTile(
                leading: const Icon(Icons.description_outlined),
                title: Text(
                  _sourceName ?? 'Roster file',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text('${_detectedImportType()} detected'),
              ),
            ),
            if (_visualLayoutLimited) ...[
              const SizedBox(height: 12),
              Text(_visualCheckNotice),
            ],
            if (correctionDates.isNotEmpty) ...[
              const SizedBox(height: 8),
              Card(
                key: const ValueKey('roster-date-coverage-summary'),
                child: ListTile(
                  leading: const Icon(Icons.view_week_outlined),
                  title: Text(
                    dateSummary,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (_suggestedRosterYear && firstDate != null)
                        Text(
                          'Year suggested from the file name: ${firstDate.year}. Check before continuing.',
                        ),
                      if (recoveredColumnCount > 0 ||
                          missingRosterDateCount > 0)
                        Text(
                          '${selectedTable.columns.length} date columns · $detectedColumnCount detected'
                          '${recoveredColumnCount > 0 ? ' · $recoveredColumnCount recovered' : ''}'
                          '${missingRosterDateCount > 0 ? ' · $missingRosterDateCount dates without a column' : ''}',
                        ),
                      TextButton(
                        key: const ValueKey('open-roster-date-review'),
                        onPressed: () {
                          _rosterDateReviewController.expand();
                          final target = _rosterDateCoverageKey.currentContext;
                          if (target != null) {
                            WidgetsBinding.instance.addPostFrameCallback((_) {
                              if (!mounted) return;
                              Scrollable.ensureVisible(
                                target,
                                alignment: .1,
                                duration: const Duration(milliseconds: 180),
                              );
                            });
                          }
                        },
                        child: const Text('View date columns'),
                      ),
                    ],
                  ),
                ),
              ),
            ],
            if (deviceZone != null) ...[
              const SizedBox(height: 12),
              TextFormField(
                key: const ValueKey('roster-time-zone'),
                initialValue: _rosterTimeZoneId ?? deviceZone,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  labelText: 'Roster time zone',
                  hintText: 'America/Barbados',
                  helperText: 'Use the zone where these shifts take place.',
                  border: const OutlineInputBorder(),
                ),
                onChanged: (value) => _rosterTimeZoneId = value,
              ),
            ],
            if (selectedTable.isManualRecovery) ...[
              const SizedBox(height: 8),
              _NoticeCard(
                icon: Icons.table_chart_outlined,
                message: 'We couldn’t confirm all date headings. Check the dates below, then choose your row.',
              ),
              ExpansionTile(
                key: const ValueKey('manual-roster-header-preview'),
                tilePadding: EdgeInsets.zero,
                leading: const Icon(Icons.text_snippet_outlined),
                title: const Text('Text found near the dates'),
                subtitle: const Text('Open only if the dates look wrong'),
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: SelectableText(selectedTable.headerText),
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 12),
            if (detection.candidates.length > 1)
              DropdownButtonFormField<int>(
                key: const ValueKey('roster-table-choice'),
                initialValue: _selectedRosterTable,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Roster date row',
                  border: OutlineInputBorder(),
                ),
                items: [
                  for (
                    var index = 0;
                    index < detection.candidates.length;
                    index++
                  )
                    DropdownMenuItem(
                      value: index,
                      child: Text(
                        'Page ${detection.candidates[index].page + 1} · ${detection.candidates[index].columns.length} dates',
                      ),
                    ),
                ],
                onChanged: (value) => setState(() {
                  final prior = _supervisorEvidence();
                  _selectedRosterTable = value ?? 0;
                  _recheckSupervisorEvidence(prior);
                  _rosterDateOverrides = const {};
                  _rosterDatesConfirmed = false;
                  _partialRosterDatesAcknowledged = false;
                  _rosterDateCoverageNotice = null;
                  _suggestedRosterYear = false;
                  _rosterFirstDate = _inferredRosterFirstDate(
                    detection.candidates[_selectedRosterTable],
                  );
                  _selectedRosterRow = null;
                }),
              ),
            if (detection.candidates.length > 1) const SizedBox(height: 12),
            if (detection.candidates.length > 1) ...[
              Text(
                'When the same person and consecutive dates are clear on every page, all pages are included. Otherwise, only the selected page is included.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
            ],
            ListTile(
              key: const ValueKey('roster-first-date'),
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.calendar_month_outlined),
              title: const Text('Adjust start date'),
              trailing: const Icon(Icons.edit_calendar_outlined),
              onTap: _loading || _saving ? null : _chooseRosterFirstDate,
            ),
            if (weekdayMismatchMessage != null) ...[
              const SizedBox(height: 8),
              _NoticeCard(
                icon: Icons.warning_amber_rounded,
                message: weekdayMismatchMessage,
              ),
            ],
            if (partialDateCoverageMessage != null) ...[
              const SizedBox(height: 8),
              _NoticeCard(
                icon: Icons.warning_amber_rounded,
                message: partialDateCoverageMessage,
              ),
              CheckboxListTile(
                key: const ValueKey('confirm-partial-roster-dates'),
                contentPadding: EdgeInsets.zero,
                value: _partialRosterDatesAcknowledged,
                onChanged: _loading || _saving
                    ? null
                    : (value) => setState(
                        () => _partialRosterDatesAcknowledged = value == true,
                      ),
                title: const Text('I’ll correct or exclude them before saving'),
              ),
            ],
            if (inferredDateMessage != null) ...[
              const SizedBox(height: 8),
              _NoticeCard(
                icon: Icons.event_available_outlined,
                message: inferredDateMessage,
              ),
            ],
            if (mappingError != null) ...[
              const SizedBox(height: 8),
              Text(
                mappingError,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
            if (correctionDates.isNotEmpty)
              Column(
                key: _rosterDateCoverageKey,
                children: [
                  ExpansionTile(
                    key: const ValueKey('roster-date-coverage'),
                    controller: _rosterDateReviewController,
                    leading: const Icon(Icons.view_week_outlined),
                    tilePadding: EdgeInsets.zero,
                    title: const Text('Review dates'),
                    children: [
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          for (final entry in missingRosterDays.entries)
                            Chip(
                              key: ValueKey('roster-missing-date-${entry.key}'),
                              avatar: const Icon(
                                Icons.error_outline,
                                size: 16,
                              ),
                              label: Text(
                                '${localizations.formatShortDate(entry.value.toDateTime())} · no date column',
                              ),
                            ),
                          for (
                            var index = 0;
                            index < correctionDates.length;
                            index++
                          )
                            ActionChip(
                              key: ValueKey('roster-date-column-$index'),
                              label: Text(
                                selectedTable
                                            .columns[index]
                                            .needsDateConfirmation &&
                                        !_rosterDateOverrides.containsKey(index)
                                    ? 'Confirm date · ${localizations.formatShortDate(correctionDates[index])}'
                                    : 'Day ${index + 1} · ${localizations.formatShortDate(correctionDates[index])}',
                              ),
                              onPressed: _loading || _saving
                                  ? null
                                  : () => _chooseRosterColumnDate(
                                      index,
                                      correctionDates[index],
                                    ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ],
              ),
            ExpansionTile(
              leading: const Icon(Icons.settings_suggest_outlined),
              tilePadding: EdgeInsets.zero,
              title: const Text('Detection details'),
              subtitle: const Text('Extra information about this scan'),
              children: [
                ListTile(
                  dense: true,
                  title: const Text('Date tables found'),
                  trailing: Text('${detection.candidates.length}'),
                ),
                ListTile(
                  dense: true,
                  title: const Text('Staff rows found'),
                  trailing: Text('${selectedTable.rows.length}'),
                ),
                if (_recognizedText?.trim().isNotEmpty == true)
                  ListTile(
                    dense: true,
                    title: const Text('Recognized text'),
                    subtitle: Text(
                      _recognizedText!.trim().replaceAll(RegExp(r'\s+'), ' '),
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            StudyShiftSpacing.pageMargin,
            StudyShiftSpacing.x2,
            StudyShiftSpacing.pageMargin,
            StudyShiftSpacing.x3,
          ),
          child: FilledButton(
            key: const ValueKey('confirm-roster-dates'),
            onPressed:
                _loading ||
                    _saving ||
                    firstDate == null ||
                    mappingError != null ||
                    unconfirmedInferredColumns.isNotEmpty ||
                    (partialDateCoverageMessage != null &&
                        !_partialRosterDatesAcknowledged)
                ? null
                : () => setState(() {
                    _rosterDatesConfirmed = true;
                    _rosterDateCoverageNotice = partialDateCoverageMessage;
                    _step = _SmartImportStep.chooseStaff;
                  }),
            child: Text(_suggestedRosterYear ? 'Confirm dates' : 'Continue'),
          ),
        ),
      ),
    );
  }

  // Suggestions belong to search only. They never resolve identity, pick a
  // row, change its evidence or influence coworker matching.
  _RosterStaffMatches _visibleRosterStaffRows(RosterGridCandidate table) {
    final indexed = table.rows.indexed;
    if (_rosterStaffSearch.isEmpty) {
      final visible = _showAllRosterStaffRows ? indexed : indexed.take(6);
      _lastStaffSearch = null;
      return (
        rows: visible.toList(growable: false),
        suggested: false,
        reviewHits: const [],
      );
    }
    // Selection and draft saves rebuild this screen. A new import or a name
    // correction replaces the table, so only reuse this exact table/query.
    final query = _rosterStaffSearch.toLowerCase();
    final previous = _lastStaffSearch;
    if (previous != null &&
        identical(previous.table, table) &&
        previous.query == query) {
      return previous.result;
    }
    final separators = RegExp(r'[^\p{L}\p{M}\p{N}]+', unicode: true);
    List<String> words(String text) => text
        .toLowerCase()
        .split(separators)
        .where((word) => word.isNotEmpty)
        .toList();
    final parts = words(query);
    final compactQuery = parts.join();
    final matches = <(int, RosterGridRow)>[];
    final suggestions = <(int, RosterGridRow)>[];
    for (final entry in indexed) {
      final label = entry.$2.label;
      if (label.toLowerCase().contains(query) ||
          entry.$2.staffId?.toLowerCase() == query ||
          (entry.$2.staffId == null &&
              entry.$2.staffIdReadings.any((id) => id.toLowerCase() == query))) {
        matches.add(entry);
        continue;
      }
      if (parts.isEmpty) continue;
      final available = words(label);
      // A scanner can join a full name or split one word into fragments.
      // Only compare the entire normalized spelling, never a substring.
      final sameSpelling = compactQuery == available.join();
      if (parts.length == 1) {
        if (sameSpelling) suggestions.add(entry);
        continue;
      }
      final missing = [
        for (final part in parts)
          if (!available.remove(part)) part,
      ];
      if (missing.isEmpty) {
        matches.add(entry);
      } else if (sameSpelling ||
          (missing.length == 1 &&
              parts.any((p) => p != missing.single && p.length >= 3) &&
              available.any(
                (word) => _oneLetterDifferent(missing.single, word),
              ))) {
        suggestions.add(entry);
      }
    }
    final suggested = matches.isEmpty && suggestions.isNotEmpty;
    // Plain text with no reliable cells stays outside the selection model.
    final result = (
      rows: suggested ? suggestions : matches,
      suggested: suggested,
      reviewHits: matches.isEmpty && !suggested
          ? table.unmatchedTextRows
                .where((line) => line.toLowerCase().contains(query))
                .toList(growable: false)
          : const <String>[],
    );
    _lastStaffSearch = (table: table, query: query, result: result);
    return result;
  }

  bool _oneLetterDifferent(String query, String word) {
    final left = query.runes.toList();
    final right = word.runes.toList();
    if (left.length < 4 ||
        right.length < 4 ||
        (left.length - right.length).abs() > 1) {
      return false;
    }
    // One substitution, insertion or omission, anchored by another exact
    // word. Skip only the extra rune when the lengths differ.
    var i = 0;
    var j = 0;
    var changed = false;
    while (i < left.length && j < right.length) {
      if (left[i] == right[j]) {
        i++;
        j++;
      } else {
        if (changed) return false;
        changed = true;
        if (left.length >= right.length) i++;
        if (right.length >= left.length) j++;
      }
    }
    return changed || left.length != right.length;
  }

  Future<void> _correctRosterStaffName(int rowIndex) async {
    final detection = _rosterDetection;
    if (detection == null ||
        _selectedRosterTable < 0 ||
        _selectedRosterTable >= detection.candidates.length) {
      return;
    }
    final currentTable = detection.candidates[_selectedRosterTable];
    if (rowIndex < 0 || rowIndex >= currentTable.rows.length) return;
    // Prevent search from reclaiming the keyboard when the dialog closes.
    _staffSearchFocus.unfocus();
    final rowToCorrect = currentTable.rows[rowIndex];
    final alternatives = rowToCorrect.nameConflicts
        .expand((conflict) => conflict.alternatives)
        .map((alternative) => alternative.text.trim())
        .where((value) => value.isNotEmpty)
        .toSet()
        .toList(growable: false);
    final readings = rowToCorrect.staffIdReadings;
    final singlePosition = hasSingleStaffIdPosition(rowToCorrect.nameObservations, readings);
    final unavailable = <String>{
      for (final reading in readings)
        if (!singlePosition || !isScannedStaffIdentifier(reading) || currentTable.rows.any((other) =>
            !identical(other, rowToCorrect) &&
            (other.staffId == reading || other.staffIdReadings.contains(reading))))
          reading,
    };
    final corrected = await showDialog<(String, String?)>(
      context: context,
      builder: (_) => _RosterNameCorrectionDialog(
        initialName: rowToCorrect.label,
        readings: readings,
        unavailable: unavailable,
        initialId: rowToCorrect.staffId,
        alternatives: alternatives,
      ),
    );
    final name = corrected?.$1.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (name == null || name.isEmpty || !mounted) return;
    // The route can restore the last search focus after the dialog pops.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        FocusScope.of(context).unfocus();
      }
    });
    final rows = [...currentTable.rows];
    final row = rows[rowIndex];
    rows[rowIndex] = RosterGridRow(
      label: name,
      cells: row.cells,
      markers: row.markers,
      labelNeedsReview: false,
      nameObservations: row.nameObservations,
      rowId: row.rowId,
      staffId: corrected?.$2,
      staffIdReadings: row.staffIdReadings,
      nameConflicts: row.nameConflicts,
      nameEvidenceRevision: row.nameEvidenceRevision,
      detectedLabel: row.detectedLabel ?? row.label,
      confirmedName: name,
      confirmedNameEvidenceRevision: row.nameEvidenceRevision,
    );
    final candidates = [...detection.candidates];
    candidates[_selectedRosterTable] = RosterGridCandidate(
      page: currentTable.page,
      headerTop: currentTable.headerTop,
      columns: currentTable.columns,
      rows: rows,
      headerText: currentTable.headerText,
      isManualRecovery: currentTable.isManualRecovery,
      unmatchedTextRows: currentTable.unmatchedTextRows,
    );
    setState(() {
      final prior = _supervisorEvidence();
      // Keep an explicitly selected row visible when its corrected name or
      // identifier no longer matches the query that found the scanned row.
      if (_selectedRosterRow == rowIndex &&
          _rosterStaffSearch.isNotEmpty &&
          !_visibleRosterStaffRows(candidates[_selectedRosterTable])
              .rows.any((entry) => entry.$1 == rowIndex)) {
        final query = rows[rowIndex].staffId ?? name;
        _rosterStaffSearch = query;
        _rosterStaffSearchController.value = TextEditingValue(
          text: query,
          selection: TextSelection.collapsed(offset: query.length),
        );
      }
      _rosterDetection = RosterGridDetection(
        candidates,
        sourceMatrix: detection.sourceMatrix,
        sourceText: detection.sourceText,
        sourceTokens: detection.sourceTokens,
      );
      _recheckSupervisorEvidence(prior);
    });
  }

  Widget _rosterUnmatchedText(List<String> lines, {bool found = false}) {
    // Unmatched OCR may contain a whole page, even as a single long line.
    // Keep the search and selection controls reachable without losing evidence.
    final title = found
        ? 'Found in other text'
        : 'Other text found in the document';
    final summary = found
        ? 'No matching staff row. Check the original roster for dates and shifts. Clear search to see all lines.'
        : '${lines.length} ${lines.length == 1 ? 'line' : 'lines'} for review, separate from staff rows.';
    if (lines.length <= 3 && lines.join().length <= 180) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                header: true,
                liveRegion: found,
                child: Text(title, style: Theme.of(context).textTheme.titleMedium),
              ),
              const SizedBox(height: 4),
              Text(summary),
              for (final line in lines) ...[
                const SizedBox(height: 8),
                Text(line),
              ],
            ],
          ),
        ),
      );
    }
    return Card(
      child: ExpansionTile(
        key: ObjectKey(lines),
        shape: const Border(),
        collapsedShape: const Border(),
        initiallyExpanded: found,
        title: Semantics(header: true, liveRegion: found, child: Text(title)),
        subtitle: Text(summary),
        childrenPadding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 240),
            child: ListView.separated(
              primary: false,
              shrinkWrap: true,
              padding: EdgeInsets.zero,
              itemCount: lines.length,
              itemBuilder: (_, index) => Text(lines[index]),
              separatorBuilder: (_, _) => const SizedBox(height: 8),
            ),
          ),
        ],
      ),
    );
  }

  Widget _rosterStaffOption((int, RosterGridRow) entry, {required bool stack}) {
    final (index, row) = entry;
    final choice = RadioListTile<int>(
      key: ValueKey('roster-staff-option-$index'),
      value: index,
      contentPadding: EdgeInsets.zero,
      titleAlignment: ListTileTitleAlignment.top,
      title: Text(row.label, style: Theme.of(context).textTheme.titleMedium),
      subtitle: row.staffId == null &&
              row.staffIdReadings.isNotEmpty &&
              !row.labelNeedsReview
          ? const Text('Name confirmed without a staff ID')
          : row.staffId == null && row.staffIdReadings.isNotEmpty
          ? Text(
              'Staff ID needs review · ${row.staffIdReadings.join(' / ')}. '
              'Review the employee before continuing.',
            )
          : row.labelNeedsReview
          ? const Text(
              'Name unclear — review or confirm the spelling before continuing.',
            )
          : row.markers.isEmpty && row.staffId == null
          ? null
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (row.staffId != null) Text('Staff ID ${row.staffId}'),
                if (row.markers.isNotEmpty) Text('Roster marks: ${row.markers.join(' ')}'),
              ],
            ),
    );
    final key = ValueKey('correct-roster-staff-name-$index');
    final action = row.staffIdReadings.isEmpty ? 'Correct name' : 'Review employee';
    final identifier = row.staffId == null
        ? 'Row ${index + 1}'
        : 'Staff ID ${row.staffId}';
    final tooltip = '$action ${row.label} · $identifier';
    final edit = _loading || _saving
        ? null
        : () => _correctRosterStaffName(index);
    if (stack) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          choice,
          TextButton.icon(
            key: key,
            onPressed: edit,
            icon: const Icon(Icons.edit_outlined),
            label: Text(action, semanticsLabel: tooltip),
          ),
        ],
      );
    }
    return Row(
      children: [
        Expanded(child: choice),
        IconButton(
          key: key,
          tooltip: tooltip,
          onPressed: edit,
          icon: const Icon(Icons.edit_outlined),
        ),
      ],
    );
  }

  Future<void> _reviewPrintedPeers(RosterGridDetection detection) async {
    final index = _selectedRosterTable;
    final table = detection.candidates[index];
    final owner = _selectedRosterRow;
    final first = _rosterFirstDate;
    if (owner == null || first == null || !_rosterDatesConfirmed) return;
    final selection = const RosterGridSelectionResolver().resolve(
      detection: detection,
      candidateIndex: index,
      selectedRowIndex: owner,
      firstDate: first,
      dateOverrides: _rosterDateOverrides,
    );
    final options = <({int row, int column, String code, DateTime date})>[];
    final checked = <(int, int)>{};
    String keyFor(int row, int column) =>
        const RosterGridImportParser().peerReviewKey(
          table, owner, row, column,
          CivilDate.fromDateTime(selection.cells[column].date),
          _savedWorkplace,
        );
    final counts = <String, int>{};
    for (final row in table.rows) {
      counts.update(_normalizeStaffName(row.label), (n) => n + 1, ifAbsent: () => 1);
    }
    final selected = table.rows[owner];
    for (final (column, cell) in selected.cells.indexed) {
      final code = rosterPdfCodeForReview(cell);
      if (code == null || _isOffMarker(code) ||
          column >= selection.cells.length || _printedShift(code) == null) {
        continue;
      }
      for (final (i, row) in table.rows.indexed) {
        if (i == owner || column >= row.cells.length ||
            counts[_normalizeStaffName(row.label)] != 1 ||
            (row.staffId != null && row.staffId == selected.staffId)) {
          continue;
        }
        final peer = row.cells[column];
        if ((!peer.isAmbiguous && !row.labelNeedsReview) ||
            peer.requiresVisualReview ||
            !const RosterGridImportParser().canReviewPrintedPeer(table, i, column) ||
            rosterPdfCodeForReview(peer) != code) {
          continue;
        }
        options.add((row: i, column: column, code: code, date: selection.cells[column].date));
        if (peer.peerReviewKey != null && peer.peerReviewKey == keyFor(i, column)) {
          checked.add((i, column));
        }
      }
    }
    _staffSearchFocus.unfocus();
    final approved = await showDialog<bool>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (context, refresh) => AlertDialog(
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Review PDF coworkers'),
              if (options.isNotEmpty)
                Semantics(
                  liveRegion: true,
                  child: Text(
                    '${checked.length} selected · ${options.length} dated matches',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ),
            ],
          ),
          content: SizedBox(
            width: 440,
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: options.length + 1,
              itemBuilder: (context, i) {
                if (i == 0) {
                  return Text(options.isEmpty
                      ? 'No eligible PDF matches. Check names, staff IDs and colour markings first.'
                      : 'Check each name and code against the PDF. Your choices apply only to the listed dates.');
                }
                final entry = options[i - 1];
                final key = (entry.row, entry.column);
                return CheckboxListTile(
                  value: checked.contains(key),
                  title: Text(table.rows[entry.row].label),
                  subtitle: Text([
                    MaterialLocalizations.of(context).formatMediumDate(entry.date),
                    entry.code,
                    if (table.rows[entry.row].labelNeedsReview)
                      'Verify spelling and code',
                  ].join(' · ')),
                  onChanged: (value) => refresh(() {
                    if (value == true) {
                      checked.add(key);
                    } else {
                      checked.remove(key);
                    }
                  }),
                );
              },
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('Cancel')),
            if (options.isNotEmpty)
              FilledButton(
                onPressed: () => Navigator.pop(dialog, true),
                child: const Text('Apply choices'),
              ),
          ],
        ),
      ),
    );
    if (!mounted || approved != true || detection != _rosterDetection) return;
    final rows = [...table.rows];
    for (final entry in options) {
      final row = rows[entry.row];
      final cells = [...row.cells];
      cells[entry.column] = cells[entry.column].withPeerReview(
        checked.contains((entry.row, entry.column))
            ? keyFor(entry.row, entry.column)
            : null,
      );
      rows[entry.row] = row.withCells(cells);
    }
    final candidates = [...detection.candidates];
    candidates[index] = RosterGridCandidate(
      page: table.page,
      headerTop: table.headerTop,
      columns: table.columns,
      rows: rows,
      headerText: table.headerText,
      isManualRecovery: table.isManualRecovery,
      unmatchedTextRows: table.unmatchedTextRows,
    );
    setState(() => _rosterDetection = RosterGridDetection(
      candidates,
      sourceMatrix: detection.sourceMatrix,
      sourceText: detection.sourceText,
      sourceTokens: detection.sourceTokens,
    ));
  }

  Widget _buildRosterStaffPage(RosterGridDetection detection) {
    final table = detection.candidates[_selectedRosterTable];
    final visible = _visibleRosterStaffRows(table);
    final stack = MediaQuery.textScalerOf(context).scale(14) >= 20;
    final selectionVisible = visible.rows.any(
      (entry) => entry.$1 == _selectedRosterRow,
    );
    final canReviewPeers = selectionVisible &&
        (_rosterLegendDetection?.printedDefinitions.isNotEmpty ?? false);
    final unreviewedPeers = table.rows.indexed.where((entry) =>
        entry.$1 != _selectedRosterRow && entry.$2.labelNeedsReview).length;
    final selectedRowNeedsReview =
        _selectedRosterRow != null &&
        _selectedRosterRow! >= 0 &&
        _selectedRosterRow! < table.rows.length &&
        table.rows[_selectedRosterRow!].labelNeedsReview;
    return Scaffold(
      appBar: _smartImportAppBar(
        onBack: () => setState(() => _step = _SmartImportStep.confirmDates),
      ),
      body: SafeArea(
        child: ListView(
          key: const ValueKey('smart-import-staff-list'),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(
            StudyShiftSpacing.pageMargin,
            16,
            StudyShiftSpacing.pageMargin,
            StudyShiftSpacing.pageMargin + 104,
          ),
          children: [
            _stepProgress(3, 'Find your row'),
            _draftNoticeCard(),
            const SizedBox(height: 18),
            Semantics(
              header: true,
              child: Text(
                'Choose your name',
                style: Theme.of(context).textTheme.headlineSmall
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
            const SizedBox(height: 6),
            if (_error != null) ...[
              const SizedBox(height: 12),
              _NoticeCard(icon: Icons.error_outline, message: _error!),
            ],
            const SizedBox(height: 14),
            TextField(
              key: const ValueKey('roster-staff-search'),
              controller: _rosterStaffSearchController,
              focusNode: _staffSearchFocus,
              onTapOutside: (_) => _staffSearchFocus.unfocus(),
              decoration: InputDecoration(
                prefixIcon: Icon(Icons.search),
                labelText: 'Search names',
                border: OutlineInputBorder(),
                suffixIcon: _rosterStaffSearch.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Clear search',
                        onPressed: () {
                          _rosterStaffSearchController.clear();
                          setState(() {
                            _rosterStaffSearch = '';
                            _showAllRosterStaffRows = false;
                          });
                        },
                        icon: const Icon(Icons.clear_rounded),
                      ),
              ),
              onChanged: (value) => setState(() {
                _rosterStaffSearch = value.trim();
                _showAllRosterStaffRows = value.trim().isNotEmpty;
              }),
            ),
            const SizedBox(height: 8),
            if (visible.reviewHits.isNotEmpty)
              _rosterUnmatchedText(visible.reviewHits, found: true)
            else if (_rosterStaffSearch.isEmpty && table.unmatchedTextRows.isNotEmpty)
              _rosterUnmatchedText(table.unmatchedTextRows),
            if (visible.suggested)
              Semantics(
                liveRegion: true,
                child: const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    'Possible matches · Check spelling and shifts before choosing.',
                  ),
                ),
              ),
            if (selectionVisible && _rosterFirstDate != null)
              RosterSourcePreview(
                key: ObjectKey(table.rows[_selectedRosterRow!]),
                table: table,
                row: table.rows[_selectedRosterRow!],
                firstDate: _rosterFirstDate!,
                overrides: _rosterDateOverrides,
                pdf: _previewPdf,
                definitions: _rosterLegendDetection?.printedDefinitions ?? const [],
              ),
            if (selectionVisible && unreviewedPeers > 0)
              Semantics(
                liveRegion: true,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    '$unreviewedPeers unreviewed ${unreviewedPeers == 1 ? 'row' : 'rows'} '
                    'excluded from automatic coworker matching. '
                    '${canReviewPeers && !selectedRowNeedsReview ? "Use Review PDF coworkers for dated matches. " : ""}'
                    'Use the pencil to correct a name without changing your selection.',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ),
              ),
            RadioGroup<int>(
              groupValue: _selectedRosterRow,
              onChanged: (value) {
                if (_loading || _saving) return;
                FocusScope.of(context).unfocus();
                setState(() => _selectedRosterRow = value);
              },
              child: Column(
                children: [
                  for (final (position, entry) in visible.rows.indexed) ...[
                    if (position > 0)
                      const Divider(height: StudyShiftSpacing.x2),
                    _rosterStaffOption(entry, stack: stack),
                  ],
                ],
              ),
            ),
            if (visible.rows.isEmpty && visible.reviewHits.isEmpty)
              Semantics(
                liveRegion: true,
                child: const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Text('No rows match that search.'),
                ),
              ),
            if (_rosterStaffSearch.isNotEmpty &&
                visible.reviewHits.isEmpty &&
                table.unmatchedTextRows.isNotEmpty)
              _rosterUnmatchedText(table.unmatchedTextRows),
            if (_rosterStaffSearch.isEmpty &&
                !_showAllRosterStaffRows &&
                table.rows.length > 6)
              TextButton(
                onPressed: () => setState(() => _showAllRosterStaffRows = true),
                child: Text('Show all staff'),
              ),
            const SizedBox(height: 16),
            Text(
              'Coworkers are matched by roster code or confirmed assignment. Available services are shown separately.',
              key: const ValueKey('roster-automatic-matching'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (canReviewPeers && !selectedRowNeedsReview)
              TextButton(
                onPressed: _loading || _saving ? null : () => _reviewPrintedPeers(detection),
                child: const Text('Review PDF coworkers'),
              ),
            const SizedBox(height: 4),
            Text(
              'Coworkers link to your shifts; they never create extra shifts.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            StudyShiftSpacing.pageMargin,
            StudyShiftSpacing.x2,
            StudyShiftSpacing.pageMargin,
            StudyShiftSpacing.x3,
          ),
          child: FilledButton.icon(
            onPressed:
                _loading ||
                    _saving ||
                    !selectionVisible ||
                    selectedRowNeedsReview ||
                    !_rosterDatesConfirmed
                ? null
                : _buildRosterGridDrafts,
            icon: const Icon(Icons.fact_check_outlined),
            label: const Text('Continue'),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final page = switch (_step) {
      _SmartImportStep.chooseFile => _buildFileSelectionPage(),
      _SmartImportStep.confirmDates when _rosterDetection != null =>
        _buildRosterDatesPage(_rosterDetection!),
      _SmartImportStep.mapColumns => _buildMappedColumnsPage(),
      _SmartImportStep.chooseStaff when _pendingEmployees.isNotEmpty =>
        _buildEmployeeRowPage(),
      _SmartImportStep.chooseStaff when _rosterDetection != null =>
        _buildRosterStaffPage(_rosterDetection!),
      _ => _buildReviewPage(),
    };
    return PopScope<void>(
      canPop:
          !_loading &&
          !_saving &&
          _step == _SmartImportStep.chooseFile &&
          !_hasStagedImport,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _goBackOneStep();
      },
      child: _loading && _processingStopwatch.isRunning
          ? _processingOverlay(context)
          : AbsorbPointer(absorbing: _saving, child: page),
    );
  }

  Widget _buildEmployeeRowPage() {
    final query = _employeeSearch.text.trim().toLowerCase();
    final employees = query.isEmpty
        ? _pendingEmployees
        : _pendingEmployees.where((employee) =>
            employee.name.toLowerCase().contains(query) ||
            employee.identityValue.toLowerCase().contains(query),
          ).toList(growable: false);
    // Filtering never chooses someone or advances with a hidden selection.
    final selected = employees.any((e) => e.selectionKey == _selectedEmployeeKey)
        ? _selectedEmployeeKey
        : null;
    return Scaffold(
      appBar: _smartImportAppBar(onBack: _goBackOneStep),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                key: const ValueKey('smart-import-employee-list'),
                padding: const EdgeInsets.all(StudyShiftSpacing.pageMargin),
                children: [
                  _stepProgress(3, 'Find your row'),
                  _draftNoticeCard(),
                  const SizedBox(height: 20),
                  Text(
                    'Choose your name',
                    style: Theme.of(context).textTheme.titleLarge
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Choose the employee whose shifts belong in your schedule. '
                    'For duplicate names, map a staff ID in Optional fields.',
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    key: const ValueKey('smart-import-employee-search'),
                    controller: _employeeSearch,
                    autocorrect: false,
                    enableSuggestions: false,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      labelText: 'Search by name or staff ID',
                      prefixIcon: const Icon(Icons.search),
                      suffixIcon: _employeeSearch.text.isEmpty
                          ? null
                          : IconButton(
                              tooltip: 'Clear employee search',
                              onPressed: () => setState(_employeeSearch.clear),
                              icon: const Icon(Icons.clear),
                            ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (employees.isEmpty)
                    const Text(
                      'No match. Try another name or check the staff ID column.',
                    )
                  else
                    Card(
                      child: RadioGroup<String>(
                        groupValue: selected,
                        onChanged: (value) =>
                            setState(() => _selectedEmployeeKey = value),
                        child: Column(
                          children: [
                            for (final employee in employees)
                              RadioListTile<String>(
                                key: ValueKey(
                                  'smart-import-employee-${employee.widgetKeySuffix}',
                                ),
                                value: employee.selectionKey,
                                title: Text(employee.label),
                                subtitle: Text(
                                  employee.sourceRows.length > 1
                                      ? 'Source rows ${employee.sourceRows.map((row) => row.replaceFirst('Row ', '')).join(', ')}'
                                      : employee.sourceRows.single,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(StudyShiftSpacing.pageMargin),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  key: const ValueKey('smart-import-continue-employee'),
                  onPressed:
                      selected == null || _loading || _pendingTableBytes == null
                      ? null
                      : () => _applyMappedImport(_pendingHeaderMapping),
                  icon: const Icon(Icons.arrow_forward_rounded),
                  label: const Text('Continue'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  static const _unreadableDates = "We couldn't read the roster dates.";
  static const _unreadableSchedule =
      "We couldn't find a schedule in this file.";

  void _showPendingShifts() {
    _issuesReviewController.expand();
    final target = _unresolvedReviewKey.currentContext;
    if (target != null) {
      Scrollable.ensureVisible(
        target,
        alignment: 0,
        duration: const Duration(milliseconds: 180),
      );
    } else if (_reviewScrollController.hasClients) {
      // The section is above the lazy list's viewport. Move
      // it into the tree before scrolling to its exact top.
      _reviewScrollController.jumpTo(
        _reviewScrollController.position.minScrollExtent,
      );
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final visible = _unresolvedReviewKey.currentContext;
        if (visible != null) {
          Scrollable.ensureVisible(
            visible,
            alignment: 0,
            duration: const Duration(milliseconds: 180),
          );
        }
      });
    }
  }

  Widget _scanTextDetails() => ExpansionTile(
    key: const ValueKey('smart-import-recognized-text'),
    tilePadding: EdgeInsets.zero,
    title: const Text('View scanned text'),
    children: [
      ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 280),
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: 16),
          child: SelectableText(_recognizedText!.trim()),
        ),
      ),
    ],
  );

  Widget _buildReviewPage() {
    if (_rows.isEmpty &&
        _rosterDetection == null &&
        _unresolvedRosterCells.isEmpty &&
        _rosterLegendProposals.isEmpty &&
        _rosterLegendConflicts.isEmpty &&
        _supervisorProposals.isEmpty &&
        _pendingEmployees.isEmpty &&
        (_error == _unreadableDates || _error == _unreadableSchedule)) {
      return Scaffold(
        appBar: _smartImportAppBar(onBack: _goBackOneStep),
        body: SafeArea(
          child: ListView(
            key: const ValueKey('smart-import-list'),
            padding: const EdgeInsets.all(StudyShiftSpacing.pageMargin),
            children: [
              Text(_error!, style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 8),
              const Text(
                'Nothing was saved. Try the original PDF or a clearer photo showing the dates and times.',
              ),
              const SizedBox(height: 20),
              FilledButton.icon(
                onPressed: _loading || _saving ? null : () => _selectFile(),
                icon: const Icon(Icons.folder_open_outlined),
                label: const Text('Choose another file'),
              ),
              if (_recognizedText?.trim().isNotEmpty == true)
                _scanTextDetails(),
            ],
          ),
        ),
      );
    }
    final use24Hour = _rows.isNotEmpty &&
        preferenceUses24Hour(ref.watch(appPreferencesProvider).value, context);
    final scheduleRows = _rows
        .where(
          (row) =>
              !row.coworkerOnly && row.proposal.item.kind == ScheduleKind.work,
        )
        .toList(growable: false);
    // Corrected cells are appended to the draft. Sort only the display copy
    // and keep the original order for assignments on the same date.
    if (_unresolvedRosterCells.any((cell) => cell.correctedCode != null)) {
      mergeSort(
        scheduleRows,
        compare: (a, b) =>
            a.proposal.item.startDate.compareTo(b.proposal.item.startDate),
      );
    }
    final relationshipOnlyCount = _rows.where((row) => row.coworkerOnly).length;
    final coworkerRows = _rows
        .where((row) => row.coworkerOnly || _coworkerNamesToAdd(row).isNotEmpty)
        .toList(growable: false);
    final studyRows = _rows
        .where(
          (row) =>
              !row.coworkerOnly && row.proposal.item.kind != ScheduleKind.work,
        )
        .toList(growable: false);
    final availableRosterSupervisorCandidates =
        _availableRosterSupervisorCandidates();
    final manualSupervisorProfiles = _selectedManualRosterSupervisors();
    final unclearCodes = _rosterLegendProposals
        .where((entry) => !_rosterLegendParser.isSafeToPreselect(entry))
        .toList();
    final hasAmbiguousOcrTime = unclearCodes.isNotEmpty;
    final unclear = _uncertainRosterKeys();
    final hasScheduleMatches = scheduleRows.any(_selectedEventMatch);
    final hasStudyMatches = studyRows.any(_selectedEventMatch);
    final hasChanges =
        _rows.any((row) => row.included && !row.ambiguousMatch) ||
        _rosterLegendProposals.any(
          (definition) => _selectedRosterLegendIds.contains(definition.id),
        ) ||
        _supervisorProposals.any(
          (profile) => _selectedSupervisorIds.contains(profile.id),
        ) ||
        manualSupervisorProfiles.isNotEmpty;
    // A partial transaction has its own history. Closing an explicitly
    // excluded remainder must not write an empty import or a second receipt.
    final finishExcluded = _continuingReview &&
        !hasChanges &&
        !_hasOutstandingReview &&
        _rows.every((row) => row.excludedConflict ||
            (row.existing != null && !row.coworkerOnly &&
                _importedScheduleChanges(row.existing!, row.proposal.item).isEmpty)) &&
        _rosterLegendProposals.isEmpty &&
        _rosterLegendConflicts.isEmpty &&
        _unresolvedRosterCells.every((cell) => cell.excluded) &&
        _supervisorProposals.every((p) => _excludedSupervisorIds.contains(p.id));
    final hasPendingRows =
        !hasChanges &&
        _rows.any((row) {
          if (row.coworkerOnly || row.ambiguousMatch) return false;
          final existing = row.existing;
          return existing == null ||
              _importedScheduleChanges(existing, row.proposal.item).isNotEmpty;
        });
    // Both sections lead to the same review. Link-only updates are separate.
    final reviewCount = scheduleRows.length + studyRows.length;
    final scheduleItemNoun = reviewCount == 1 ? 'item' : 'items';
    final studyOnly = scheduleRows.isEmpty && studyRows.isNotEmpty;
    final hasAmbiguousMatch = _rows.any((row) => row.ambiguousMatch);
    final pendingRosterReviewCount = _unresolvedRosterCells
        .where((cell) => !cell.isResolved)
        .length;
    final assignmentOnly = _rosterLegendConflicts.isNotEmpty &&
        _rosterLegendConflicts.every((definition) {
          final peers = _conflictingLegendPeers(definition);
          return peers.isNotEmpty && peers.every(
            (peer) => _sameLegendWindows(peer.timeWindows, definition.timeWindows),
          );
        });
    final reviewedDates =
        _unresolvedRosterCells.isNotEmpty && pendingRosterReviewCount == 0;
    // A selected row is a draft, not a promised write. Matches, coworker
    // updates and code definitions are handled separately when saving.
    final selectedNewEntries = scheduleRows.where(
      (row) => row.included && !row.ambiguousMatch && row.existing == null,
    ).length;
    final skippedCells =
        _unresolvedRosterCells.where((cell) => cell.excluded).length;
    final selectedDefinitions = _rosterLegendProposals
        .where((entry) => _selectedRosterLegendIds.contains(entry.id))
        .length;
    final rosterCounts = <String>[
      if (selectedNewEntries > 0)
        '$selectedNewEntries new ${selectedNewEntries == 1 ? 'entry' : 'entries'} ready',
      if (skippedCells > 0) '$skippedCells ${skippedCells == 1 ? 'shift' : 'shifts'} skipped',
    ];
    final issueSummary = <String>[
      if (pendingRosterReviewCount > 0)
        '$pendingRosterReviewCount shift${pendingRosterReviewCount == 1 ? '' : 's'} '
            '${pendingRosterReviewCount == 1 ? 'needs' : 'need'} review',
      if (_rows.any((row) => row.ambiguousMatch)) 'Ambiguous saved matches',
      if (_rosterLegendConflicts.isNotEmpty && !reviewedDates)
        assignmentOnly
            ? 'Different assignments for the same hours'
            : 'Conflicting shift definitions',
      if (hasAmbiguousOcrTime) 'Scanned code times need checking',
      if (_notices.isNotEmpty)
        '${_notices.length} other ${_notices.length == 1 ? 'item' : 'items'}',
    ].join(' · ');
    final reviewSummaryParts = <String>[
      if (_unresolvedRosterCells.isNotEmpty) ...[
        ...rosterCounts,
        if (selectedDefinitions > 0)
          '$selectedDefinitions ${selectedDefinitions == 1 ? 'code' : 'codes'} for Work Directory',
        if (studyRows.isNotEmpty)
          '${studyRows.length} study or calendar ${studyRows.length == 1 ? 'item' : 'items'}',
      ] else if (reviewCount > 0)
        '$reviewCount schedule $scheduleItemNoun ready to review',
      if (relationshipOnlyCount > 0)
        '$relationshipOnlyCount existing ${relationshipOnlyCount == 1 ? 'shift' : 'shifts'} with coworker updates',
    ];
    return Scaffold(
      appBar: _smartImportAppBar(onBack: _goBackOneStep),
      body: SafeArea(
        child: ListView(
          key: const ValueKey('smart-import-list'),
          controller: _reviewScrollController,
          padding: const EdgeInsets.fromLTRB(
            StudyShiftSpacing.pageMargin,
            16,
            StudyShiftSpacing.pageMargin,
            StudyShiftSpacing.pageMargin + 104,
          ),
          children: [
            if (_error != null && _error != _unreadableDates) ...[
              const SizedBox(height: 12),
              _NoticeCard(error: true, message: _error!),
            ],
            _stepProgress(4, 'Review changes'),
            if (_rows.any((row)=>row.requiresCoworkerReplacementConfirmation &&
                row.reviewedAssociations.isNotEmpty))
              const _NoticeCard(
                icon: Icons.people_outline,
                message: 'Assignment changed. Check the revised crew and services under Coworkers before saving.',
              ),
            if (_pendingConflicts && !studyOnly)
              const _NoticeCard(
                icon: Icons.people_outline,
                message: 'Review linked work or uncertain matches. Save the other entries or exclude each change to keep the saved schedule.',
              ),
            if (_pendingSupervisorCount > 0)
              const _NoticeCard(
                icon: Icons.badge_outlined,
                message: 'Open Supervisors to check possible duplicates. Choose which entries to add or exclude.',
              ),
            if (_continuingReview)
              const _NoticeCard(
                icon: Icons.check_circle_outline,
                message: 'Confirmed entries saved. Continue reviewing the remaining entries.',
              ),
            if (_hasOlderDocument && _earlierParserVersion == null)
              const _NoticeCard(icon: Icons.info_outline, message: 'A file used an earlier importer. Review it before saving.'),
            if (_earlierParserVersion != null)
              _NoticeCard(
                icon: Icons.info_outline,
                message: 'Saved with importer version $_earlierParserVersion. '
                    'Check the entries again before saving.',
              ),
            _draftNoticeCard(),
            if (_rosterDateCoverageNotice != null) ...[
              const SizedBox(height: 8),
              _NoticeCard(
                icon: Icons.warning_amber_rounded,
                message: _rosterDateCoverageNotice!,
              ),
            ],
            const SizedBox(height: 20),
            if (pendingRosterReviewCount == 0 &&
                (hasChanges || relationshipOnlyCount > 0))
              Card(
                color: Theme.of(context).colorScheme.surfaceContainer,
                child: ListTile(
                  leading: const Icon(Icons.info_outline_rounded),
                  title: const Text('Draft · Not saved'),
                  subtitle: Text(
                    reviewSummaryParts.isEmpty
                        ? 'Review selected changes before saving'
                        : reviewSummaryParts.join(' · '),
                  ),
                  dense: true,
                ),
              ),
            if (_unresolvedRosterCells.isNotEmpty ||
                _notices.isNotEmpty ||
                _rosterLegendConflicts.isNotEmpty ||
                _rows.any((row) => row.ambiguousMatch) ||
                hasAmbiguousOcrTime)
              _reviewGroup(
                key: const ValueKey('smart-import-group-issues'),
                anchorKey: _unresolvedReviewKey,
                controller: _issuesReviewController,
                icon: issueSummary.isEmpty
                    ? Icons.check_circle_outline
                    : Icons.warning_amber_rounded,
                title: pendingRosterReviewCount > 0
                    ? 'Check shift codes'
                    : issueSummary.isEmpty
                    ? 'Reviewed dates'
                    : 'Items that need attention',
                summary: [
                  if (issueSummary.isNotEmpty) issueSummary,
                  if (pendingRosterReviewCount > 0 || !hasChanges)
                    ...rosterCounts,
                ].join(' · '),
                initiallyExpanded:
                    (pendingRosterReviewCount <= 2 ||
                        (pendingRosterReviewCount <= 5 &&
                            _unresolvedRosterCells.any((cell) =>
                                !cell.isResolved &&
                                _printedShift(_printedCode(cell)) != null))) &&
                    _notices.length <= 2,
                children: [
                  if (_rows.any((row) => row.ambiguousMatch))
                    const ListTile(
                      leading: Icon(Icons.error_outline_rounded),
                      title: Text('Ambiguous saved matches need a decision.'),
                    ),
                  if (_unresolvedRosterCells.isNotEmpty) ...[
                    if (pendingRosterReviewCount > 0)
                      const Padding(
                        padding: EdgeInsets.only(bottom: 8),
                        child: Text('Check each code against your roster. Skip any shift you can’t confirm.'),
                      ),
                    for (
                      var index = 0;
                      index < _unresolvedRosterCells.length;
                      index++
                    )
                      _rosterCellReviewTile(index),
                  ],
                  if (_rosterLegendConflicts.isNotEmpty) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                      child: Text(
                        assignmentOnly
                            ? reviewedDates
                                ? 'These assignments apply only to the dates shown.'
                                : 'Check the assignment for each date. The hours match.'
                            : reviewedDates
                                ? 'These time choices apply only to the dates shown.'
                                : 'Check the hours and assignment for each date. The saved code stays unchanged.',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                    for (final conflict in _rosterLegendConflicts)
                      _rosterLegendConflictTile(conflict),
                  ],
                  for (final code in unclearCodes)
                    ListTile(
                      leading: const Icon(Icons.schedule_outlined),
                      title: Text('Review ${code.code} times'),
                      subtitle: Text([
                        ..._legendProvenanceDetails(code),
                        for (final window in code.timeWindows)
                          _formatLegendWindow(context, window),
                        'Check for missing hours before selecting shifts.',
                      ].join('\n')),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: _saving || _loading
                          ? null
                          : () => _reviewRosterLegend(code),
                    ),
                  for (final notice in _notices)
                    ListTile(
                      leading: const Icon(Icons.info_outline_rounded),
                      title: Text(
                        notice.uid == null
                            ? notice.message
                            : '${notice.uid}: ${notice.message}',
                      ),
                    ),
                ],
              ),
            if (_unresolvedRosterCells.isEmpty) ...[
              const SizedBox(height: 16),
              Text(
                'Review before applying changes',
                style: Theme.of(context).textTheme.titleLarge
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
            ],
            if (_sourceName != null) ...[
              const SizedBox(height: 12),
              ListTile(
                key: const ValueKey('smart-import-review-source'),
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.description_outlined),
                title: Text(
                  _sourceName!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(_detectedImportType()),
              ),
              OutlinedButton.icon(
                key: const ValueKey('smart-import-add-file'),
                onPressed: _loading || _saving || _hasOutstandingReview
                    ? null
                    : () => _selectFile(appendToBatch: _hasBatchEntries),
                icon: const Icon(Icons.add_rounded),
                label: const Text('Add another file'),
              ),
            ],
            if (!finishExcluded && !hasChanges &&
                (!_pendingConflicts || studyOnly) &&
                !_pendingCells && _pendingSupervisorCount == 0 && _error == null) ...[
              const SizedBox(height: 12),
              Card(
                key: const ValueKey('smart-import-empty-review'),
                child: ListTile(
                  leading: const Icon(Icons.info_outline_rounded),
                  title: Text(
                    relationshipOnlyCount > 0
                        ? 'Coworker change needs review'
                        : hasPendingRows
                        ? 'No changes selected'
                        : hasAmbiguousMatch
                        ? 'Nothing is ready to save'
                        : scheduleRows.isNotEmpty || studyOnly
                        ? 'No new changes found'
                        : 'Nothing is ready to save',
                  ),
                  subtitle: Text(
                    relationshipOnlyCount > 0
                        ? 'Select the coworker row below to confirm the replacement, then save. Nothing changes until you do.'
                        : hasPendingRows
                        ? studyOnly
                              ? 'Select the events you want to save below.'
                              : 'Select the changes you want to save below.'
                        : hasAmbiguousMatch
                        ? 'More than one saved event matches. Review the events below before importing.'
                        : studyOnly
                        ? 'These events are already saved.'
                        : scheduleRows.isNotEmpty
                        ? 'This schedule is already saved. Its shifts and coworker links will stay unchanged.'
                        : 'There are no schedule, shift-code or supervisor changes to apply. Review skipped items or go back to correct the dates or staff row.',
                  ),
                ),
              ),
            ],
            if (scheduleRows.isNotEmpty)
              _reviewGroup(
                key: const ValueKey('smart-import-group-schedule'),
                icon: Icons.calendar_month_outlined,
                title: 'My schedule',
                summary: _reviewRowSummary(scheduleRows),
                initiallyExpanded: scheduleRows.length <= 4,
                children: [
                  if (scheduleRows.any(_canAddReminder))
                    SwitchListTile(
                      key: const Key('import-shift-reminders'),
                      contentPadding: EdgeInsets.zero,
                      title: const Text(
                        'Remind me 30 minutes before new shifts',
                      ),
                      subtitle: Text(
                        _addShiftReminders
                            ? 'Only for shifts without a reminder in this import.'
                            : 'Reminders already in the file stay as they are.',
                      ),
                      value: _addShiftReminders,
                      onChanged: _loading || _saving
                          ? null
                          : (value) =>
                                setState(() => _addShiftReminders = value),
                    ),
                  ..._proposalRows(scheduleRows, use24Hour, unclear: unclear),
                  if (hasScheduleMatches)
                    SwitchListTile(
                      key: const ValueKey('replace-matching-import-events'),
                      contentPadding: EdgeInsets.zero,
                      secondary: const Icon(Icons.sync_problem_outlined),
                      title: const Text('Replace matching saved events'),
                      subtitle: const Text(
                        'Off by default. Existing events stay unchanged unless you turn this on and confirm.',
                      ),
                      value: _replaceMatches,
                      onChanged: _loading || _saving
                          ? null
                          : (value) => setState(() => _replaceMatches = value),
                    ),
                ],
              ),
            if (_rosterLegendProposals.isNotEmpty)
              _reviewGroup(
                key: const ValueKey('smart-import-group-codes'),
                icon: Icons.sell_outlined,
                title: 'Shift codes',
                summary:
                    '$selectedDefinitions of ${_rosterLegendProposals.length} selected for Work Directory',
                initiallyExpanded:
                    _rosterLegendProposals.length <= 4 &&
                    _rosterLegendConflicts.isEmpty,
                children: [
                  if (_rosterLegendProposals.length > 1)
                    TextButton(
                      onPressed: _saving || _loading || selectedDefinitions == 0
                          ? null
                          : () => setState(() => _selectedRosterLegendIds = const {}),
                      child: const Text('Clear directory selections'),
                    ),
                  if (hasAmbiguousOcrTime)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                      child: Text(
                        'Check the start and end times before selecting unclear codes.',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  for (final definition in _rosterLegendProposals)
                    ImportCodeRow(
                      key: ValueKey('roster-legend-${definition.id}'),
                      scanDescriptions: _alternateScans[definition.id] ?? const [],
                      value: _selectedRosterLegendIds.contains(definition.id),
                      onChanged: _saving || _loading
                          ? null
                          : (selected) => setState(() {
                              _staleDirectoryChoices.remove(definition.id);
                              final ids = {..._selectedRosterLegendIds};
                              if (selected == true) {
                                ids.add(definition.id);
                              } else {
                                ids.remove(definition.id);
                              }
                              _selectedRosterLegendIds = ids;
                            }),
                      code: definition.code,
                      windows: [
                        for (final window in definition.timeWindows)
                          _formatLegendWindow(context, window),
                      ],
                      details: [
                        ..._legendProvenanceDetails(definition),
                        if (_staleDirectoryChoices.contains(definition.id)) ...[
                          'Work Directory changed or could not be verified. Review this code again.',
                          for (final saved in _reviewScope(definition, _savedRosterLegends))
                            if (saved.timeWindows.isNotEmpty)
                              'Saved hours · ${saved.timeWindows.map((window) => _formatLegendWindow(context, window)).join(', ')}',
                        ],
                        if (definition.assignmentDetails.isNotEmpty)
                          generalizeWorkDetails(definition.assignmentDetails),
                        if (definition.flightIds.isNotEmpty)
                          'Work references: ${definition.flightIds.join(', ')}',
                        if (_changedSavedAssignment(
                              definition,
                              _savedRosterLegends,
                            )
                            case final previous?) ...[
                          if (previous.assignmentDetails.trim().isNotEmpty)
                            'Saved in Work Directory · ${generalizeWorkDetails(previous.assignmentDetails)}',
                          if (previous.flightIds.isNotEmpty)
                            'Saved references · ${previous.flightIds.join(', ')}',
                          if (definition.assignmentDetails.trim().isEmpty &&
                              definition.flightIds.isEmpty)
                            'Selecting this code clears the saved details.'
                          else
                            'Select this code only to replace the saved details.',
                        ],
                        if (!_rosterLegendParser.isSafeToPreselect(
                          definition,
                        ))
                          'Needs review before adding this code.',
                      ],
                      onEdit: _saving || _loading
                          ? null
                          : () => _reviewRosterLegend(definition),
                    ),
                ],
              ),
            if (_rosterDetection != null ||
                _supervisorProposals.isNotEmpty ||
                manualSupervisorProfiles.isNotEmpty)
              _reviewGroup(
                key: const ValueKey('smart-import-group-supervisors'),
                icon: Icons.badge_outlined,
                title: 'Supervisors',
                summary: _supervisorReviewSummary(),
                initiallyExpanded:
                    pendingRosterReviewCount == 0 &&
                    _supervisorProposals.length <= 4 &&
                    manualSupervisorProfiles.length <= 4 &&
                    availableRosterSupervisorCandidates.length <= 4,
                children: [
                  if (availableRosterSupervisorCandidates.isNotEmpty)
                    _buildSupervisorRoleReview(availableRosterSupervisorCandidates),
                  if (availableRosterSupervisorCandidates.isEmpty &&
                      _supervisorProposals.isEmpty)
                    const Text('No new supervisors to review.'),
                  for (final type in SupervisorType.values)
                    if (_supervisorProposals.any(
                      (profile) => profile.type == type,
                    )) ...[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            type == SupervisorType.permanent
                                ? 'Permanent supervisors'
                                : 'Acting supervisors',
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                        ),
                      ),
                      for (final (index, profile) in _supervisorProposals.where(
                        (profile) => profile.type == type,
                      ).indexed)
                        if (_needsIdentityDecision(profile))
                          _supervisorObservation(profile, index + 1)
                        else
                          CheckboxListTile(
                          key: ValueKey('supervisor-profile-${profile.id}'),
                          contentPadding: EdgeInsets.zero,
                          value: _selectedSupervisorIds.contains(profile.id),
                          onChanged: _saving || _loading
                              ? null
                              : (selected) => setState(() {
                                  final ids = {..._selectedSupervisorIds};
                                  if (selected == true) {
                                    ids.add(profile.id);
                                  } else {
                                    ids.remove(profile.id);
                                  }
                                  _selectedSupervisorIds = ids;
                                }),
                          title: Text(profile.name),
                        ),
                    ],
                ],
              ),
            if (coworkerRows.isNotEmpty)
              _reviewGroup(
                key: const ValueKey('smart-import-group-coworkers'),
                icon: Icons.people_outline_rounded,
                title: 'Coworkers',
                summary:
                    '${_coworkerLinkCount(coworkerRows)} shift ${_coworkerLinkCount(coworkerRows) == 1 ? 'link' : 'links'}',
                initiallyExpanded: coworkerRows.length <= 4,
                children: [
                  for (final row in coworkerRows)
                    if (row.coworkerOnly)
                      ..._proposalRows([row], use24Hour, unclear: unclear)
                    else
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.people_outline_rounded),
                        title: Text(row.proposal.item.title),
                        subtitle: Text(
                          [
                            MaterialLocalizations.of(context).formatMediumDate(
                              DateTime(
                                row.proposal.item.startDate.year,
                                row.proposal.item.startDate.month,
                                row.proposal.item.startDate.day,
                              ),
                            ),
                            if (row.proposal.item.code?.isNotEmpty == true)
                              'Code ${row.proposal.item.code}',
                            _coworkerNamesToAdd(row).join(', '),
                          ].where((part) => part.isNotEmpty).join(' · '),
                        ),
                        trailing: const Icon(Icons.link_rounded),
                      ),
                ],
              ),
            if (studyRows.isNotEmpty)
              _reviewGroup(
                key: const ValueKey('smart-import-group-study-calendar'),
                icon: Icons.school_outlined,
                title: 'Study / calendar items',
                summary: _reviewRowSummary(studyRows),
                initiallyExpanded: studyRows.length <= 4,
                children: [
                  ..._proposalRows(studyRows, use24Hour),
                  if (hasStudyMatches && !hasScheduleMatches)
                    SwitchListTile(
                      key: const ValueKey('replace-matching-import-events'),
                      contentPadding: EdgeInsets.zero,
                      secondary: const Icon(Icons.sync_problem_outlined),
                      title: const Text('Replace matching saved events'),
                      subtitle: const Text(
                        'Off by default. Existing events stay unchanged unless you turn this on and confirm.',
                      ),
                      value: _replaceMatches,
                      onChanged: _loading || _saving
                          ? null
                          : (value) => setState(() => _replaceMatches = value),
                    ),
                ],
              ),
            if (_rows.isNotEmpty && _batchFileCount(_rows) > 1)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  '${_batchFileCount(_rows)} files are staged for one review and save.',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            // Keep the recognition notice beside its scanned evidence.
            if (_error == _unreadableDates) ...[
              const SizedBox(height: 12),
              const _NoticeCard(error: true, message: _unreadableDates),
            ],
            if (_rosterDetection == null &&
                _recognizedText?.trim().isNotEmpty == true) ...[
              const SizedBox(height: 8),
              _scanTextDetails(),
            ],
          ],
        ),
      ),
      bottomNavigationBar: finishExcluded
          ? SafeArea(
              minimum: const EdgeInsets.all(16),
              child: FilledButton(
                onPressed: _saving || _loading ? null : _closeDraft,
                child: const Text('Finish review'),
              ),
            )
          : !hasChanges && pendingRosterReviewCount == 0
          ? null
          : SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  StudyShiftSpacing.pageMargin,
                  StudyShiftSpacing.x2,
                  StudyShiftSpacing.pageMargin,
                  StudyShiftSpacing.x3,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_hasOutstandingReview && _draftStoreAvailable && _confirmedRowIndexes().isNotEmpty)
                      OutlinedButton(
                        key: const ValueKey('smart-import-save-confirmed'),
                        onPressed: _saving || _loading ? null : _importSelected,
                        child: const Text('Save confirmed entries only'),
                      ),
                    FilledButton.icon(
                      key: !hasChanges
                          ? const ValueKey('smart-import-review-shifts')
                          : const ValueKey('smart-import-save-changes'),
                      onPressed: _saving || _loading
                          ? null
                          : pendingRosterReviewCount > 0
                          ? _showPendingShifts
                          : _pendingSupervisorCount > 0 || _pendingConflicts
                          ? null
                          : _importSelected,
                      icon: _committing
                          ? const SizedBox.square(
                              dimension: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Icon(
                              pendingRosterReviewCount > 0
                                  ? Icons.fact_check_outlined
                                  : Icons.check_rounded,
                            ),
                      label: Text(
                        _committing
                            ? 'Saving changes…'
                            : pendingRosterReviewCount > 0
                            ? 'Review shifts'
                            : 'Save changes',
                      ),
                    ),
                  ],
                ),
              ),
            ),
    );
  }

  Widget _reviewGroup({
    required Key key,
    Key? anchorKey,
    ExpansibleController? controller,
    required IconData icon,
    required String title,
    required String summary,
    bool initiallyExpanded = false,
    required List<Widget> children,
  }) => Card(
    key: anchorKey,
    margin: const EdgeInsets.symmetric(vertical: 6),
    clipBehavior: Clip.antiAlias,
    child: ExpansionTile(
      key: key,
      controller: controller,
      leading: Icon(icon),
      title: Text(title),
      subtitle: Text(summary),
      initiallyExpanded: initiallyExpanded,
      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      children: children,
    ),
  );

  String? _printedCode(_RosterCellReview review) {
    final tables = _rosterDetection?.candidates;
    final table = review.candidateIndex;
    final row = review.rowIndex;
    final column = review.columnIndex;
    if (tables == null || table == null || table < 0 || table >= tables.length) {
      return null;
    }
    final rows = tables[table].rows;
    if (row == null || row < 0 || row >= rows.length) return null;
    final cells = rows[row].cells;
    if (column == null || column < 0 || column >= cells.length) return null;
    return rosterPdfCodeForReview(cells[column]);
  }

  WorkCodeLegend? _printedShift(String? code) {
    if (code == null || _isOffMarker(code)) return null;
    final matches = _rosterLegendDetection?.printedDefinitions
        .where((entry) => entry.code.trim().toUpperCase() == code);
    if (matches == null || matches.length != 1) return null;
    final legend = matches.single;
    return legend.timeWindows.isNotEmpty &&
            _rosterLegendParser.isSafeToPreselect(legend)
        ? legend
        : null;
  }

  Widget _rosterCellReviewTile(int index) {
    final review = _unresolvedRosterCells[index];
    final pdfCode = _printedCode(review);
    final printedShift = _printedShift(pdfCode);
    final dateLabel = review.date == null
        ? 'Date needs review'
        : MaterialLocalizations.of(context).formatMediumDate(review.date!);
    final rawLabel = review.rawCode.trim().isEmpty
        ? review.alternatives.isEmpty
              ? 'No shift code was detected for this date.'
              : 'The scan found more than one possible reading.'
        : 'Scanned code: ${review.rawCode}';
    final stateLabel = review.excluded
        ? 'Skipped'
        : review.correctedCode != null
        ? 'Corrected to ${review.correctedCode}'
        : null;
    return Padding(
      key: ValueKey('roster-cell-review-$index'),
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        key: _correctedCellIndex == index ? _correctedCellKey : null,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(
                  review.isResolved
                      ? Icons.check_circle_outline
                      : Icons.help_outline,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      dateLabel,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    const SizedBox(height: 4),
                    if (review.excluded ||
                        review.correctedCode == null ||
                        (review.correctedCode != pdfCode &&
                            review.rawCode.trim().toUpperCase() !=
                                review.correctedCode!.trim().toUpperCase()))
                      if (printedShift != null && !review.isResolved) ...[
                        Text(
                          printedShift.timeWindows
                              .map((w) => _formatLegendWindow(context, w))
                              .join(' / '),
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        if (printedShift.assignmentDetails.trim().isNotEmpty)
                          Text(printedShift.assignmentDetails.trim()),
                        const SizedBox(height: 4),
                        Text(rawLabel, style: Theme.of(context).textTheme.bodySmall),
                      ] else
                        Text(rawLabel),
                    if (review.visualReviewRequired &&
                        !review.visualReviewConfirmed &&
                        !review.excluded) ...[
                      ?_rosterFillHint(review),
                      Text(
                        review.canConfirmColour
                            ? 'Check the colour against your roster.'
                            : 'Choose a code first, then check the colour.',
                      ),
                    ],
                    if (review.clockConflict && !review.isResolved)
                      const Text('Clock change: a shift time is missing or occurs twice. Check the code and time zone.'),
                    if (stateLabel != null)
                      if (!review.excluded && review.correctedCode == pdfCode &&
                          review.rawCode.trim().toUpperCase() != pdfCode)
                        Tooltip(message: rawLabel, child: Text(stateLabel))
                      else
                        Text(stateLabel),
                  ],
                ),
              ),
            ],
          ),
          if (!review.isResolved)
            Padding(
              padding: const EdgeInsets.only(left: 36, top: 4),
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: 4,
                children: [
                  if (printedShift != null &&
                      review.correctedCode == null &&
                      !review.excluded)
                    FilledButton.tonal(
                      key: ValueKey('confirm-pdf-shift-$index'),
                      onPressed: _loading || _saving
                          ? null
                          : () => _correctRosterCell(
                              index,
                              reviewedPdfCode: pdfCode,
                              printedShift: printedShift,
                            ),
                      child: Text(
                        'Confirm PDF shift $pdfCode',
                        semanticsLabel: [
                          'Confirm PDF shift $pdfCode',
                          dateLabel,
                          for (final window in printedShift.timeWindows)
                            _formatLegendWindow(context, window),
                        ].join(', '),
                      ),
                    ),
                  if (pdfCode != null &&
                      review.correctedCode == null &&
                      !review.excluded &&
                      !(pdfCode == 'X' && review.offerDayOff))
                    TextButton(
                      key: ValueKey('review-pdf-code-$index'),
                      onPressed: _loading || _saving
                          ? null
                          : () => _correctRosterCell(index, reviewedPdfCode: pdfCode),
                      child: Text(_isOffMarker(pdfCode)
                          ? 'Confirm PDF day off ($pdfCode)'
                          : 'Enter times for PDF code $pdfCode'),
                    ),
                  if (review.offerDayOff && review.correctedCode == null)
                    TextButton(
                      key: ValueKey('confirm-day-off-$index'),
                      onPressed: _loading || _saving
                          ? null
                          : () => _correctRosterCell(index, confirmDayOff: true),
                      child: const Text('Confirm day off (X)'),
                    ),
                  if (review.canConfirmColour)
                    TextButton(
                      key: ValueKey('confirm-roster-cell-visual-$index'),
                      onPressed: _loading || _saving
                          ? null
                          : () => _confirmRosterCellVisualMeaning(index),
                      child: const Text('Keep this code'),
                    ),
                  TextButton(
                    key: ValueKey('correct-roster-cell-$index'),
                    onPressed: _loading || _saving
                        ? null
                        : () => _correctRosterCell(index),
                    child: const Text('Check code'),
                  ),
                  TextButton(
                    key: ValueKey('exclude-roster-cell-$index'),
                    onPressed: _loading || _saving
                        ? null
                        : () => _excludeRosterCell(index),
                    child: const Text('Skip shift'),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Set<(String, String, String)> _uncertainRosterKeys() => {
    for (final source in _rosterLegendProposalsBySource.entries)
      for (final legend in source.value)
        if (!_rosterLegendParser.isSafeToPreselect(legend))
          (
            source.key,
            _rosterEmployerKey(legend.employer),
            legend.code.trim().toUpperCase(),
          ),
  };

  (String?, String, String?) _rowRosterKey(_ImportRow row) => (
    row.effectiveSourceName ?? _sourceName,
    _rosterEmployerKey(row.proposal.item.employerName),
    row.proposal.item.code?.trim().toUpperCase(),
  );

  List<Widget> _proposalRows(
    List<_ImportRow> rows,
    bool use24Hour, {
    Set<(String, String, String)> unclear = const {},
  }) => [
    for (var index = 0; index < rows.length; index++) ...[
      if (index > 0) const Divider(height: 1),
      _ProposalCard(
        row: rows[index],
        checkTime: unclear.contains(_rowRosterKey(rows[index])),
        use24Hour: use24Hour,
        enabled: !_saving && !_loading,
        onSelected: (selected) {
          final rowIndex = _rows.indexOf(rows[index]);
          if (rowIndex < 0 || _rows[rowIndex].ambiguousMatch) return;
          setState(() {
            _rows = [
              for (var itemIndex = 0; itemIndex < _rows.length; itemIndex++)
                if (itemIndex == rowIndex)
                  _rows[itemIndex].copyWith(included: selected)
                else
                  _rows[itemIndex],
            ];
          });
        },
        onToggleExclusion: () {
          final row = rows[index];
          if (!row.blockedChange || !_rows.contains(row)) return;
          setState(() {
            _rows = [
              for (final current in _rows)
                if (identical(current, row))
                  current.copyWith(included: false, excludedConflict: !row.excludedConflict)
                else
                  current,
            ];
          });
        },
        onEdit: () => _editRow(_rows.indexOf(rows[index])),
        onRecheck: rows[index].requiresLinkReview &&
                rows[index].existing == null && !rows[index].excludedConflict &&
                !rows[index].ambiguousMatch && !rows[index].coworkerOnly &&
                rows[index].unresolvedAssociations == 0 &&
                rows[index].associations.isNotEmpty &&
                rows[index].associations.every((link) =>
                    link.dayOffset == 0 &&
                    link.decision == CrewDecision.unreviewed &&
                    link.code == rows[index].proposal.item.code &&
                    link.isDirectFor(rows[index].proposal.item.code ?? '')) &&
                rows[index].effectiveSourceName == _sourceName &&
                _sourceType != ScheduleImportSourceType.batch &&
                !_visualLayoutLimited && !_visualVerificationIncomplete &&
                _rosterDetection != null
            ? () => _buildRosterGridDrafts(recheck: rows[index])
            : null,
      ),
    ],
  ];

  bool _selectedEventMatch(_ImportRow row) =>
      row.included &&
      !row.ambiguousMatch &&
      !row.coworkerOnly &&
      !row.revisesPlan &&
      !row.changesCode &&
      !row.replacesShiftWithDayOff &&
      row.existing != null;

  String _reviewRowSummary(List<_ImportRow> rows) {
    final selected = rows.where((row) => row.included && !row.ambiguousMatch);
    final newCount = selected.where((row) => row.existing == null).length;
    final recoded = selected.where((row) => row.changesCode).length;
    final cancellations = selected.where((row) => row.replacesShiftWithDayOff).length;
    final revisions = selected.where((row) => row.revisesPlan).length;
    final matches = rows.where(_selectedEventMatch).length;
    if (matches > 0 || revisions > 0 || cancellations > 0 || recoded > 0) {
      return [
        if (recoded > 0) '$recoded code change${recoded == 1 ? '' : 's'} to confirm',
        if (cancellations > 0) '$cancellations day off change${cancellations == 1 ? '' : 's'} to confirm',
        if (revisions > 0) '$revisions planned time update${revisions == 1 ? '' : 's'}',
        if (newCount > 0) '$newCount new',
        if (matches > 0 && _replaceMatches)
          '$matches to replace after confirmation'
        else if (matches > 0)
          '$matches matched · keeping saved events',
      ].join(' · ');
    }
    if (newCount > 0) return '$newCount ${newCount == 1 ? 'item' : 'items'}';
    return '${rows.length} ${rows.length == 1 ? 'item' : 'items'} · none selected';
  }

  int _coworkerLinkCount(List<_ImportRow> rows) => rows.fold(0, (total, row) {
    return total + _coworkerNamesToAdd(row).length;
  });

  List<String> _coworkerNamesToAdd(_ImportRow row) {
    final item = row.proposal.item;
    if (row.coworkerOnly && row.rosterOccurrenceDate != null) {
      return item.coworkers;
    }
    final existingCoworkers = row.existing?.coworkers ?? const <String>[];
    return item.coworkers
        .where(
          (name) => !existingCoworkers.any(
            (saved) => saved.trim().toLowerCase() == name.trim().toLowerCase(),
          ),
        )
        .toList(growable: false);
  }

  Widget _buildSupervisorRoleReview(
    List<_RosterSupervisorCandidate> availableRosterSupervisorCandidates,
  ) {
    final search = _normalizeStaffName(_rosterSupervisorSearch);
    final visibleCandidates = availableRosterSupervisorCandidates
        .where(
          (candidate) => _normalizeStaffName(candidate.name).contains(search),
        )
        .toList(growable: false);
    final count = availableRosterSupervisorCandidates.length;
    return ExpansionTile(
      key: const ValueKey('roster-supervisor-role-review'),
      leading: const Icon(Icons.person_search_outlined),
      title: const Text('Identify supervisors'),
      subtitle: Text(
        '$count roster ${count == 1 ? 'name' : 'names'}',
      ),
      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      children: [
        const Padding(
          padding: EdgeInsets.only(bottom: 8),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text('Select only people you know are supervisors.'),
          ),
        ),
        if (availableRosterSupervisorCandidates.isNotEmpty) ...[
          if (availableRosterSupervisorCandidates.length > 6) ...[
            TextField(
              key: const ValueKey('roster-supervisor-search'),
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                labelText: 'Search roster names',
                border: OutlineInputBorder(),
              ),
              onChanged: (value) => setState(() {
                _rosterSupervisorSearch = value;
              }),
            ),
            const SizedBox(height: 8),
          ],
          if (visibleCandidates.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text('No roster names match that search.'),
              ),
            ),
          for (final candidate in visibleCandidates)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Column(
                children: [
                  CheckboxListTile(
                    key: ValueKey(
                      'roster-supervisor-candidate-${candidate.key}',
                    ),
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    visualDensity: VisualDensity.compact,
                    value: _selectedManualRosterSupervisorCandidateKeys
                        .contains(candidate.key),
                    onChanged: _saving || _loading
                        ? null
                        : (selected) => _setRosterSupervisorSelected(
                            candidate,
                            selected == true,
                          ),
                    title: Text(candidate.name),
                    subtitle: candidate.duplicateName
                        ? Text('Roster row ${candidate.rowIndex + 1}')
                        : null,
                  ),
                  if (_selectedManualRosterSupervisorCandidateKeys.contains(
                        candidate.key,
                      ) &&
                      _supervisorProfileOptions(candidate).isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(left: 48, right: 8),
                      child: DropdownButtonFormField<String>(
                        key: ValueKey(
                          'roster-supervisor-profile-${candidate.key}',
                        ),
                        initialValue:
                            _rosterSupervisorProfileChoices[candidate.key],
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Match supervisor profile',
                          border: OutlineInputBorder(),
                        ),
                        items: [
                          for (final profile in _supervisorProfileOptions(
                            candidate,
                          ))
                            DropdownMenuItem(
                              value: profile.id,
                              child: Text(
                                _savedSupervisorOptionLabel(profile),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          const DropdownMenuItem(
                            value: _createNewSupervisorChoice,
                            child: Text('Add as a new supervisor'),
                          ),
                        ],
                        onChanged: _saving || _loading
                            ? null
                            : (choice) => _setRosterSupervisorProfileChoice(
                                candidate,
                                choice,
                              ),
                      ),
                    ),
                  if (_selectedManualRosterSupervisorCandidateKeys.contains(
                        candidate.key,
                      ) &&
                      (_supervisorProfileOptions(candidate).isEmpty ||
                          _rosterSupervisorProfileChoices[candidate.key] ==
                              _createNewSupervisorChoice))
                    Padding(
                      padding: const EdgeInsets.only(left: 48, right: 8),
                      child: DropdownButtonFormField<SupervisorType>(
                        key: ValueKey(
                          'roster-supervisor-type-${candidate.key}',
                        ),
                        initialValue:
                            _manualRosterSupervisorProfiles[candidate.key]
                                ?.type,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Supervisor role',
                          border: OutlineInputBorder(),
                        ),
                        items: const [
                          DropdownMenuItem(
                            value: SupervisorType.permanent,
                            child: Text('Permanent supervisor'),
                          ),
                          DropdownMenuItem(
                            value: SupervisorType.acting,
                            child: Text('Acting supervisor'),
                          ),
                        ],
                        onChanged: _saving || _loading
                            ? null
                            : (type) =>
                                  _setRosterSupervisorType(candidate, type),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ],
    );
  }

  String _savedSupervisorOptionLabel(SupervisorProfile profile) {
    final role = profile.type == SupervisorType.permanent
        ? 'Permanent'
        : 'Acting';
    final suffix = profile.id.length > 4
        ? profile.id.substring(profile.id.length - 4)
        : profile.id;
    if (!_savedSupervisorProfiles.any((saved) => saved.id == profile.id)) {
      return 'Earlier draft · $role · ID …$suffix';
    }
    final phone = profile.phone.trim();
    return 'Saved · $role · ID …$suffix${phone.isNotEmpty ? ' · $phone' : ''}';
  }

  Widget _buildColumnMapper() {
    final hasEmployeeIdentity = _tableHeaders.any(
      (header) =>
          _looksLikeEmployeeHeader(header) ||
          _looksLikeEmployeeIdHeader(header),
    );
    final requiredFields = [
      'date',
      'title',
      'category',
      if (hasEmployeeIdentity) 'employee',
    ];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(StudyShiftSpacing.x3),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Match your roster columns',
              style: Theme.of(context).textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 4),
            Text(
              hasEmployeeIdentity
                  ? 'Match the required columns, including the staff identity. You will choose one employee before reviewing changes.'
                  : 'Choose which heading in ${_pendingTableName ?? 'this file'} contains each StudyShift field. Unmapped columns are ignored.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            for (final field in requiredFields)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _columnDropdown(field, requiredField: true),
              ),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: const Text('Optional fields'),
              subtitle: const Text(
                'Roster code, supervisor, contact and other details',
              ),
              children: [
                for (final field in _tableFields.keys.where(
                  (field) => !requiredFields.contains(field),
                ))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: _columnDropdown(field),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                key: const ValueKey('smart-import-map-columns-continue'),
                onPressed:
                    _loading ||
                        _saving ||
                        _pendingTableBytes == null ||
                        requiredFields.any(
                          (field) => (_columnSelections[field] ?? '').isEmpty,
                        )
                    ? null
                    : _continueMappedImport,
                icon: _loading
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.fact_check_outlined),
                label: Text(
                  _loading ? 'Reading columns…' : 'Match columns and preview',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _columnDropdown(String field, {bool requiredField = false}) {
    final current = _columnSelections[field] ?? '';
    final usedByOthers = {
      for (final entry in _columnSelections.entries)
        if (entry.key != field && entry.value.isNotEmpty) entry.value,
    };
    final options = <DropdownMenuItem<String>>[
      if (!requiredField)
        const DropdownMenuItem(value: '', child: Text('Do not import')),
      for (final header in _tableHeaders)
        if (!usedByOthers.contains(header) || header == current)
          DropdownMenuItem(value: header, child: Text(header)),
    ];
    return DropdownButtonFormField<String>(
      key: ValueKey('column-map-$field'),
      initialValue: current.isEmpty && requiredField ? null : current,
      isExpanded: true,
      isDense: false,
      items: options,
      // Wrap the chosen heading without making every closed field as tall
      // as the longest option in the file.
      selectedItemBuilder: (_) => [
        for (final option in options)
          if (option.value == current)
            option.child
          else
            const SizedBox.shrink(),
      ],
      decoration: InputDecoration(
        labelText: _tableFields[field],
        border: const OutlineInputBorder(),
        helperText: requiredField ? 'Required' : null,
      ),
      onChanged: (value) => setState(() {
        _columnSelections = {..._columnSelections, field: value ?? ''};
      }),
    );
  }

  Map<String, Object?> _encodeDraftState() => {
    'draftId': _draftId ??= _newDraftId(),
    if (_continuingReview) 'continuingReview': true,
    'parserVersion': _earlierParserVersion ?? _sourceType?.parserVersion,
    'documents': {
      for (final entry in _documents.entries)
        entry.key: {
          'name': entry.value.name,
          'type': entry.value.type.name,
          'digest': entry.value.digest,
          'parserVersion': entry.value.parserVersion,
        },
    },
    if (_sourceType == ScheduleImportSourceType.pdfOcr &&
        _earlierParserVersion == null &&
        !_visualVerificationIncomplete)
      'pdfDigest': _openRosterPdfDigest,
    'step': _step.name,
    'addShiftReminders': _addShiftReminders,
    'visualVerificationIncomplete': _visualVerificationIncomplete,
    'visualLayoutLimited': _visualLayoutLimited,
    'checkedLegendDependencies': true,
    if (_alternateScans.isNotEmpty) 'alternateScans': _alternateScans,
    'sourceName': _sourceName,
    'recognizedText': _recognizedText,
    'sourceType': _sourceType?.name,
    'rows': _rows.map(_encodeImportRow).toList(),
    'notices': [
      for (final notice in _notices)
        {'message': notice.message, 'uid': notice.uid},
    ],
    'rosterDetection': _rosterDetection == null
        ? null
        : _encodeRosterDetection(_rosterDetection!),
    'rosterLegendDetection': _rosterLegendDetection == null
        ? null
        : _encodeRosterLegendDetection(_rosterLegendDetection!),
    'supplementalPreview': _supplementalTimetablePreview == null
        ? null
        : _encodePreview(_supplementalTimetablePreview!),
    'rosterLegendProposalsBySource': {
      for (final entry in _rosterLegendProposalsBySource.entries)
        entry.key: entry.value.map(encodeReviewedLegend).toList(),
    },
    'rosterLegendConflictsBySource': {
      for (final entry in _rosterLegendConflictsBySource.entries)
        entry.key: entry.value.map(encodeReviewedLegend).toList(),
    },
    'rosterLegendConflictPeersBySource': {
      for (final entry in _rosterLegendConflictPeersBySource.entries)
        entry.key: {
          for (final peerEntry in entry.value.entries)
            peerEntry.key: peerEntry.value.map(encodeReviewedLegend).toList(),
        },
    },
    'supervisorProposals': _supervisorProposals.map(_encodeSupervisor).toList(),
    'selectedSupervisorIds': _selectedSupervisorIds.toList(),
    'excludedSupervisorIds': _excludedSupervisorIds.toList(),
    'directoryMatchedSavedSupervisorIds': _directoryMatchedSavedSupervisorIds
        .toList(),
    if (_unassignedSupervisorProfiles.isNotEmpty)
      'unassignedSupervisorProfiles':
          _unassignedSupervisorProfiles.map(_encodeSupervisor).toList(),
    'manualSupervisorCandidateProfiles': [
      for (final entry in _manualRosterSupervisorProfiles.entries)
        {'candidateKey': entry.key, 'profile': _encodeSupervisor(entry.value)},
    ],
    'selectedManualSupervisorCandidateKeys':
        _selectedManualRosterSupervisorCandidateKeys.toList(),
    'supervisorEvidence': _supervisorEvidence(),
    'manualSupervisorProfileChoices': _rosterSupervisorProfileChoices,
    // Keep the previous fields for drafts written by older app versions.
    'manualSupervisorProfiles': _manualRosterSupervisorProfiles.values
        .map(_encodeSupervisor)
        .toList(),
    'selectedManualSupervisorNames':
        _selectedManualRosterSupervisorCandidateKeys.toList(),
    'supervisorSearch': _rosterSupervisorSearch,
    'selectedRosterTable': _selectedRosterTable,
    'selectedRosterRow': _selectedRosterRow,
    'rosterStaffSearch': _rosterStaffSearch,
    'showAllRosterStaffRows': _showAllRosterStaffRows,
    'rosterFirstDate': _rosterFirstDate?.toIso8601String(),
    if (_suggestedRosterYear) 'suggestedRosterYear': true,
    'rosterDateOverrides': {
      for (final entry in _rosterDateOverrides.entries)
        entry.key.toString(): entry.value.toIso8601String(),
    },
    'rosterDatesConfirmed': _rosterDatesConfirmed,
    'partialRosterDatesAcknowledged': _partialRosterDatesAcknowledged,
    'rosterDateCoverageNotice': _rosterDateCoverageNotice,
    'reviewWorkplace': _savedWorkplace,
    'rosterTimeZone': _rosterTimeZoneId,
    'coworkerRosterDetected': _coworkerRosterDetected,
    'unresolvedRosterCells': _unresolvedRosterCells
        .map((cell) => cell.toJson())
        .toList(),
    'selectedRosterLegendIds': _selectedRosterLegendIds.toList(),
    'reviewedReplacements': _reviewedReplacements(),
    'staleDirectoryChoices': _staleDirectoryChoices.toList(),
    'rosterLegendProposals': _rosterLegendProposals
        .map(encodeReviewedLegend)
        .toList(),
    'rosterLegendConflicts': _rosterLegendConflicts
        .map(encodeReviewedLegend)
        .toList(),
    'replaceMatches': _replaceMatches,
    'pendingTableName': _pendingTableName,
    'pendingTableOriginalName': _pendingTableOriginalName,
    'pendingTableType': _pendingTableType?.name,
    'pendingTableSourceUri': _pendingTableSourceUri,
    'tableHeaders': _tableHeaders,
    'columnSelections': _columnSelections,
    'pendingHeaderMapping': _pendingHeaderMapping,
    'pendingEmployees': _pendingEmployees
        .map(
          (employee) => {
            'name': employee.name,
            'identityValue': employee.identityValue,
            'sourceRows': employee.sourceRows,
          },
        )
        .toList(),
    'selectedEmployeeKey': _selectedEmployeeKey,
    'tableSourceDigest': _pendingTableBytes == null
        ? null
        : sha256.convert(_pendingTableBytes!).toString(),
  };

  void _decodeDraftState(Map<String, Object?> state) {
    _preparedPartial = state.containsKey('partialCommit');
    _draftId = state['draftId'] as String?;
    _continuingReview = state['continuingReview'] == true;
    _legacyDraft = _draftId == null;
    final step = _draftEnum(_SmartImportStep.values, state['step']);
    if (step == null) {
      throw const FormatException('Unsupported saved import step.');
    }
    _step = step;
    _addShiftReminders = state['addShiftReminders'] != false;
    _visualLayoutLimited = state['visualLayoutLimited'] == true;
    _visualVerificationIncomplete =
        state['visualVerificationIncomplete'] == true;
    _sourceName = _draftString(state['sourceName']);
    _recognizedText = _draftString(state['recognizedText']);
    _sourceType = _draftEnum(
      ScheduleImportSourceType.values,
      state['sourceType'],
    );
    _rows = _draftList(state['rows']).map(_decodeImportRow).toList();
    // Older previews could infer an entire crew from time overlap alone.
    // Retain the draft but never commit those links under the new policy.
    if (state['rosterCoworkerScope'] == 'overlappingShiftTimes') {
      _rows = [for (final row in _rows)
        if (row.proposal.item.coworkers.isNotEmpty)
          row.copyWith(included:false,requiresLinkReview:true)
        else row];
    }
    _notices = _draftList(state['notices']).map((value) {
      final map = _draftMap(value);
      return ScheduleImportNotice(
        _draftString(map['message']) ?? '',
        uid: _draftString(map['uid']),
      );
    }).toList();
    final detection = state['rosterDetection'];
    _rosterDetection = detection == null
        ? null
        : _decodeRosterDetection(_draftMap(detection));
    if (_sourceName?.isNotEmpty != true || _sourceType == null) {
      throw const FormatException('Saved import source details are missing.');
    }
    _documents.clear();
    for (final entry in _draftMap(state['documents'] ?? const {}).entries) {
      final data = _draftMap(entry.value);
      final type = _draftEnum(ScheduleImportSourceType.values, data['type']);
      final name = _draftString(data['name']);
      final digest = _draftString(data['digest']);
      final parser = _draftString(data['parserVersion']);
      if (type == null || type == ScheduleImportSourceType.batch ||
          name == null || name.isEmpty || entry.key.isEmpty ||
          parser == null || !RegExp(r'^[0-9]{1,8}$').hasMatch(parser) ||
          digest != null && !RegExp(r'^[a-f0-9]{64}$').hasMatch(digest)) {
        throw const FormatException('Invalid roster source evidence.');
      }
      _documents[entry.key] = (
        name: name, type: type, digest: digest, parserVersion: parser,
      );
    }
    // Unversioned drafts predate the second roster parser contract.
    final version = _draftString(state['parserVersion']) ?? '1';
    _earlierParserVersion = version == _sourceType!.parserVersion
        ? null
        : RegExp(r'^[0-9]{1,8}$').hasMatch(version) ? version : 'unknown';
    final digest = _draftString(state['pdfDigest']);
    _openRosterPdfDigest = _sourceType == ScheduleImportSourceType.pdfOcr &&
            _earlierParserVersion == null &&
            !_visualVerificationIncomplete &&
            digest != null &&
            RegExp(r'^[0-9a-f]{64}$').hasMatch(digest)
        ? digest
        : null;
    final legendDetection = state['rosterLegendDetection'];
    _rosterLegendDetection = legendDetection == null
        ? null
        : _decodeRosterLegendDetection(_draftMap(legendDetection));
    final supplemental = state['supplementalPreview'];
    _supplementalTimetablePreview = supplemental == null
        ? null
        : _decodePreview(_draftMap(supplemental));
    _rosterLegendProposalsBySource
      ..clear()
      ..addAll(_decodeLegendMap(state['rosterLegendProposalsBySource']));
    _rosterLegendConflictsBySource
      ..clear()
      ..addAll(_decodeLegendMap(state['rosterLegendConflictsBySource']));
    _supervisorProposals = _draftList(state['supervisorProposals'])
        .map((value) => _decodeSupervisor(_draftMap(value)))
        .toList();
    _excludedSupervisorIds
      ..clear()
      ..addAll(_draftList(state['excludedSupervisorIds']).whereType<String>());
    _selectedSupervisorIds = _draftList(state['selectedSupervisorIds'])
        .whereType<String>()
        .toSet();
    _directoryMatchedSavedSupervisorIds
      ..clear()
      ..addAll(
        _draftList(state['directoryMatchedSavedSupervisorIds'])
            .whereType<String>(),
      );
    _selectedRosterTable = _draftInt(state['selectedRosterTable']) ?? 0;
    _unassignedSupervisorProfiles
      ..clear()
      ..addAll(
        _draftList(state['unassignedSupervisorProfiles']).map(
          (value) => _decodeSupervisor(_draftMap(value)),
        ),
      );
    var ambiguousLegacyName = false;
    _RosterSupervisorCandidate? legacyCandidateForName(
      String name, {
      SupervisorProfile? profile,
    }) {
      for (final candidate in _availableRosterSupervisorCandidates()) {
        if (_normalizeStaffName(candidate.name) == _normalizeStaffName(name)) {
          if (candidate.duplicateName) {
            ambiguousLegacyName = true;
            if (profile != null) _unassignedSupervisorProfiles.add(profile);
            return null;
          }
          return candidate;
        }
      }
      return null;
    }

    final candidateProfiles = _draftList(
      state['manualSupervisorCandidateProfiles'],
    );
    _manualRosterSupervisorProfiles
      ..clear()
      ..addEntries(
        candidateProfiles.isNotEmpty
            ? candidateProfiles.map((value) {
                final map = _draftMap(value);
                final key = _draftString(map['candidateKey']);
                if (key == null) return null;
                final profile = _decodeSupervisor(_draftMap(map['profile']));
                return MapEntry(key, profile);
              }).whereType<MapEntry<String, SupervisorProfile>>()
            : _draftList(state['manualSupervisorProfiles']).map((value) {
                final profile = _decodeSupervisor(_draftMap(value));
                final candidate = legacyCandidateForName(
                  profile.name,
                  profile: profile,
                );
                return candidate == null
                    ? null
                    : MapEntry(candidate.key, profile);
              }).whereType<MapEntry<String, SupervisorProfile>>(),
      );
    final candidateKeys = _draftList(
      state['selectedManualSupervisorCandidateKeys'],
    ).whereType<String>().toSet();
    final legacySelectedNames = _draftList(
      state['selectedManualSupervisorNames'],
    ).whereType<String>();
    _selectedManualRosterSupervisorCandidateKeys
      ..clear()
      ..addAll(
        candidateKeys.isNotEmpty
            ? candidateKeys
            : legacySelectedNames
                  .map((name) {
                    return legacyCandidateForName(name)?.key ?? '';
                  })
                  .where((key) => key.isNotEmpty),
      );
    if (ambiguousLegacyName) {
      _notices.add(
        const ScheduleImportNotice(
          'Several rows have the same name. Review the earlier choice in '
          'Supervisors and select the correct row again.',
        ),
      );
    }
    _rosterSupervisorProfileChoices
      ..clear()
      ..addAll({
        for (final entry in _draftMap(
          state['manualSupervisorProfileChoices'],
        ).entries)
          if (entry.value is String) entry.key: entry.value as String,
      });
    _recheckSupervisorEvidence(_draftMap(state['supervisorEvidence'] ?? const {}));
    _rosterSupervisorSearch = _draftString(state['supervisorSearch']) ?? '';
    _selectedRosterRow = _draftInt(state['selectedRosterRow']);
    _rosterStaffSearch = _draftString(state['rosterStaffSearch']) ?? '';
    _rosterStaffSearchController.value = TextEditingValue(
      text: _rosterStaffSearch,
      selection: TextSelection.collapsed(offset: _rosterStaffSearch.length),
    );
    _showAllRosterStaffRows = state['showAllRosterStaffRows'] == true;
    _rosterFirstDate = _draftDateTime(state['rosterFirstDate']);
    _suggestedRosterYear = state['suggestedRosterYear'] == true;
    _rosterDateOverrides = {
      for (final entry in _draftMap(state['rosterDateOverrides']).entries)
        if (int.tryParse(entry.key) != null &&
            _draftDateTime(entry.value) != null)
          int.parse(entry.key): _draftDateTime(entry.value)!,
    };
    _rosterDatesConfirmed = state['rosterDatesConfirmed'] == true;
    _partialRosterDatesAcknowledged =
        state['partialRosterDatesAcknowledged'] == true;
    _rosterDateCoverageNotice = _draftString(state['rosterDateCoverageNotice']);
    _savedWorkplace = _draftString(state['reviewWorkplace']) ?? _savedWorkplace;
    _rosterTimeZoneId = _draftString(state['rosterTimeZone']);
    _coworkerRosterDetected = state['coworkerRosterDetected'] == true;
    _unresolvedRosterCells = [
      for (final value in _draftList(state['unresolvedRosterCells']))
        if (_RosterCellReview.fromJson(value) case final review?)
          review
        else if (value is String)
          _RosterCellReview(date: null, rawCode: value),
    ];
    _alternateScans
      ..clear()
      ..addAll(_decodeScanDescriptions(state['alternateScans']));
    _selectedRosterLegendIds = _draftList(state['selectedRosterLegendIds'])
        .whereType<String>()
        .toSet();
    _rosterLegendProposals = _draftList(state['rosterLegendProposals'])
        .map((value) => _decodeLegend(_draftMap(value)))
        .toList();
    // Older previews selected shifts even when their scanned time was
    // uncertain. Keep edits, but require a fresh selection in that file.
    if (state['checkedLegendDependencies'] != true) {
      final uncertain = _uncertainRosterKeys();
      if (uncertain.isNotEmpty) {
        _rows = _rows.map((row) {
          final item = row.proposal.item;
          if (row.included &&
              item.kind == ScheduleKind.work &&
              uncertain.contains(_rowRosterKey(row))) {
            return row.copyWith(included: false);
          }
          return row;
        }).toList();
      }
    }
    _staleDirectoryChoices
      ..clear()
      ..addAll(_draftList(state['staleDirectoryChoices']).whereType<String>());
    _recheckReplacements(
      _selectedRosterLegendIds,
      state['reviewedReplacements'],
    );
    _rosterLegendConflicts = _draftList(state['rosterLegendConflicts'])
        .map((value) => _decodeLegend(_draftMap(value)))
        .toList();
    _rosterLegendConflictPeersBySource
      ..clear()
      ..addAll({
        for (final sourceEntry in _draftMap(
          state['rosterLegendConflictPeersBySource'],
        ).entries)
          if (sourceEntry.value is Map)
            sourceEntry.key: {
              for (final peerEntry in _draftMap(sourceEntry.value).entries)
                peerEntry.key: _draftList(peerEntry.value)
                    .map((value) => _decodeLegend(_draftMap(value)))
                    .toList(),
            },
      });
    _replaceMatches = state['replaceMatches'] == true;
    final savedEmployees = _draftList(state['pendingEmployees']);
    if (step == _SmartImportStep.mapColumns ||
        (step == _SmartImportStep.chooseStaff && savedEmployees.isNotEmpty)) {
      _pendingTableName = _draftString(state['pendingTableName']);
      _pendingTableOriginalName = _draftString(state['pendingTableOriginalName']);
      _pendingTableType = _draftEnum(
        ScheduleImportSourceType.values,
        state['pendingTableType'],
      );
      _pendingTableSourceUri = _draftString(state['pendingTableSourceUri']);
      _pendingTableSourceDigest = _draftString(state['tableSourceDigest']);
      _tableHeaders = _draftList(state['tableHeaders'])
          .whereType<String>()
          .toList();
      _columnSelections = {
        for (final entry in _draftMap(state['columnSelections']).entries)
          if (entry.value is String) entry.key: entry.value as String,
      };
      _pendingHeaderMapping = {
        for (final entry in _draftMap(state['pendingHeaderMapping']).entries)
          if (entry.value is String) entry.key: entry.value as String,
      };
      _pendingEmployees = savedEmployees
          .map((value) => _decodeEmployeeChoice(_draftMap(value)))
          .toList();
      _selectedEmployeeKey = _draftString(state['selectedEmployeeKey']);
      if (_pendingTableName?.isNotEmpty != true ||
          _pendingTableType == null ||
          _pendingTableSourceUri?.isNotEmpty != true ||
          _pendingTableSourceDigest?.isNotEmpty != true ||
          _tableHeaders.isEmpty ||
          (step == _SmartImportStep.chooseStaff &&
              (!_pendingHeaderMapping.containsValue('employee') ||
                  _pendingEmployees.any((choice) => choice.sourceRows.isEmpty) ||
                  _pendingEmployees
                          .map((choice) => choice.selectionKey)
                          .toSet()
                          .length !=
                      _pendingEmployees.length))) {
        throw const FormatException('Saved spreadsheet review is incomplete.');
      }
      // A pending sheet in a batch was added to the rows already under
      // review. Restore this intent for existing drafts as well as new ones.
      _appendIncoming =
          _sourceType == ScheduleImportSourceType.batch && _hasBatchEntries;
    } else if (step == _SmartImportStep.chooseStaff &&
        _rosterDetection == null) {
      throw const FormatException('Saved employee review is incomplete.');
    }
    if (_rosterDetection case final roster?) {
      if (roster.candidates.isEmpty ||
          _selectedRosterTable < 0 ||
          _selectedRosterTable >= roster.candidates.length) {
        throw const FormatException('Saved roster table selection is invalid.');
      }
      final row = _selectedRosterRow;
      if (row != null &&
          (row < 0 ||
              row >= roster.candidates[_selectedRosterTable].rows.length)) {
        throw const FormatException('Saved roster row selection is invalid.');
      }
    }
    if (_step == _SmartImportStep.review &&
        _rows.isEmpty &&
        _supervisorProposals.isEmpty &&
        _rosterLegendProposals.isEmpty &&
        _rosterLegendConflicts.isEmpty &&
        _unresolvedRosterCells.isEmpty &&
        _notices.isEmpty &&
        _rosterDetection == null) {
      throw const FormatException('Saved review contains no proposed changes.');
    }
    _pendingTableBytes = null;
    if (step != _SmartImportStep.mapColumns &&
        step != _SmartImportStep.chooseStaff) {
      _pendingTableName = null;
      _pendingTableOriginalName = null;
      _pendingTableType = null;
      _pendingTableSourceUri = null;
      _pendingTableSourceDigest = null;
      _tableHeaders = const [];
      _columnSelections = const {};
      _pendingHeaderMapping = const {};
      _pendingEmployees = const [];
      _selectedEmployeeKey = null;
    }
    _error = null;
  }

  Map<String, List<WorkCodeLegend>> _decodeLegendMap(Object? value) => {
    for (final entry in _draftMap(value).entries)
      entry.key: _draftList(entry.value)
          .map((item) => _decodeLegend(_draftMap(item)))
          .toList(),
  };

  @override
  void dispose() {
    _draftSaveTimer?.cancel();
    _elapsedLabel.dispose();
    _processingTimer?.cancel();
    if (_draftReady && _hasStagedImport) unawaited(_persistDraft());
    _employeeSearch.dispose();
    _staffSearchFocus.dispose();
    _rosterStaffSearchController.dispose();
    _reviewScrollController.dispose();
    super.dispose();
  }
}

Map<String, Object?> _encodeImportRow(_ImportRow row) => {
  'proposal': {
    'item': encodeReviewedItem(row.proposal.item),
    'sourceText': row.proposal.sourceText,
    'seriesId': row.proposal.studyShiftSeriesId,
    'expandedThrough': row.proposal.studyShiftExpandedThrough?.toString(),
  },
  'included': row.included,
  'existing': row.existing == null ? null : encodeReviewedItem(row.existing!),
  if (row.directoryDigest != null) 'directoryDigest': row.directoryDigest,
  if (row.planRevision) 'planRevision': true,
  if (row.correctionCellId != null) 'correctionCellId': row.correctionCellId,
  if (row.requiresLinkReview) 'requiresLinkReview': true,
  'ambiguous': row.ambiguousMatch,
  if (row.excludedConflict) 'excludedConflict': true,
  'coworkerOnly': row.coworkerOnly,
  if (row.sameCodeCoworkers != null)
    'sameCodeCoworkers': row.sameCodeCoworkers,
  'confirmCoworkerReplacement': row.requiresCoworkerReplacementConfirmation,
  'occurrenceDate': row.rosterOccurrenceDate?.toString(),
  'reviewedCoworkers': row.reviewedCoworkers,
  if (row.associations.isNotEmpty)
    'associations': [for (final e in row.associations) e.toJson()],
  if (row.reviewedAssociations.isNotEmpty)
    'reviewedAssociations': [
      for (final e in row.reviewedAssociations) e.toJson(),
    ],
  if (row.unresolvedAssociations != 0)
    'unresolvedAssociations': row.unresolvedAssociations,
  'sourceName': row.sourceName,
};

_ImportRow _decodeImportRow(Object? value) {
  final row = _draftMap(value);
  final proposal = _draftMap(row['proposal']);
  return _ImportRow(
    proposal: ScheduleImportProposal(
      item: _decodeScheduleItem(proposal['item']),
      sourceText: _draftString(proposal['sourceText']) ?? '',
      studyShiftSeriesId: _draftString(proposal['seriesId']),
      studyShiftExpandedThrough: _draftCivilDate(proposal['expandedThrough']),
    ),
    included: row['included'] == true,
    existing: row['existing'] == null
        ? null
        : _decodeScheduleItem(row['existing']),
    directoryDigest: _draftString(row['directoryDigest']),
    correctionCellId: _draftString(row['correctionCellId']),
    planRevision: row['planRevision'] == true,
    requiresLinkReview: row['requiresLinkReview'] == true,
    ambiguousMatch: row['ambiguous'] == true,
    excludedConflict: row['excludedConflict'] == true,
    coworkerOnly: row['coworkerOnly'] == true,
    sameCodeCoworkers: row['sameCodeCoworkers'] as bool?,
    requiresCoworkerReplacementConfirmation:
        row['confirmCoworkerReplacement'] == true,
    rosterOccurrenceDate: _draftCivilDate(row['occurrenceDate']),
    associations: [
      for (final e in _draftList(row['associations']))
        RosterAssociation.fromJson(_draftMap(e)),
    ],
    reviewedAssociations: [
      for (final e in _draftList(row['reviewedAssociations']))
        RosterAssociation.fromJson(_draftMap(e)),
    ],
    unresolvedAssociations: _draftInt(row['unresolvedAssociations']) ?? 0,
    reviewedCoworkers: row['reviewedCoworkers'] == null
        ? null
        : _draftList(row['reviewedCoworkers']).cast<String>(),
    sourceName: _draftString(row['sourceName']),
  );
}

ScheduleItem _decodeScheduleItem(Object? value) {
  final map = _draftMap(value);
  final kind = _draftEnum(ScheduleKind.values, map['kind']);
  final startDate = _draftCivilDate(map['startDate']);
  if (kind == null || startDate == null) {
    throw const FormatException('Saved import event is incomplete.');
  }
  final recurrenceValue = map['recurrence'];
  final recurrenceMap = recurrenceValue == null
      ? null
      : _draftMap(recurrenceValue);
  final provenanceValue = map['importProvenance'];
  final provenanceMap = provenanceValue == null
      ? null
      : _draftMap(provenanceValue);
  final importedAt = provenanceMap == null
      ? null
      : DateTime.tryParse(_draftString(provenanceMap['importedAt']) ?? '');
  return ScheduleItem(
    id: _draftString(map['id']) ?? '',
    kind: kind,
    title: _draftString(map['title']) ?? '',
    startDate: startDate,
    intervals: _draftList(map['intervals']).map(_decodeInterval).toList(),
    timeZoneId: _draftString(map['timeZoneId']),
    code: _draftString(map['code']),
    codeMeaning: _draftString(map['codeMeaning']),
    coworkers: _draftList(map['coworkers']).whereType<String>().toList(),
    employerName: _draftString(map['employerName']),
    departmentName: _draftString(map['departmentName']),
    jobRole: _draftString(map['jobRole']),
    location: _draftString(map['location']),
    notes: _draftString(map['notes']),
    reportingInstruction: _draftString(map['reportingInstruction']),
    supervisorName: _draftString(map['supervisorName']),
    supervisorPhone: _draftString(map['supervisorPhone']),
    contactName: _draftString(map['contactName']),
    contactPhone: _draftString(map['contactPhone']),
    academicTermId: _draftString(map['academicTermId']),
    recurrence: recurrenceMap == null
        ? null
        : WeeklyRecurrence(
            weekdays: _draftList(recurrenceMap['weekdays'])
                .whereType<int>()
                .toSet(),
            until: _draftCivilDate(recurrenceMap['until']),
            exceptionDates: _draftList(recurrenceMap['exceptions'])
                .map(_draftCivilDate)
                .whereType<CivilDate>()
                .toSet(),
          ),
    workCategory: _draftEnum(WorkCategory.values, map['workCategory']),
    deadlineType: _draftEnum(DeadlineType.values, map['deadlineType']),
    allDay: map['allDay'] == true,
    isCompleted: map['isCompleted'] == true,
    actualIntervals: map['actualIntervals'] == null
        ? null
        : _draftList(map['actualIntervals']).map(_decodeInterval).toList(),
    importProvenance: provenanceMap == null || importedAt == null
        ? null
        : ScheduleImportProvenance(
            format: _draftString(provenanceMap['format']) ?? '',
            uid: _draftString(provenanceMap['uid']) ?? '',
            sourceName: _draftString(provenanceMap['sourceName']) ?? '',
            sourceText: _draftString(provenanceMap['sourceText']) ?? '',
            importedAt: importedAt.toUtc(),
          ),
    reminderMinutesBefore: _draftInt(map['reminderMinutesBefore']),
  );
}

EventInterval _decodeInterval(Object? value) {
  final map = _draftMap(value);
  return EventInterval(
    startDayOffset: _draftInt(map['startDayOffset']) ?? 0,
    startMinute: _draftInt(map['startMinute']) ?? 0,
    endDayOffset: _draftInt(map['endDayOffset']) ?? 0,
    endMinute: _draftInt(map['endMinute']) ?? 0,
    startFoldChoice: _draftEnum(
      CivilTimeFoldChoice.values,
      map['startFoldChoice'],
    ),
    endFoldChoice: _draftEnum(CivilTimeFoldChoice.values, map['endFoldChoice']),
  );
}

Map<String, Object?> _encodeRosterDetection(RosterGridDetection detection) => {
  'candidates': [
    for (final candidate in detection.candidates)
      {
        'page': candidate.page,
        'headerTop': candidate.headerTop,
        'headerText': candidate.headerText,
        'manualRecovery': candidate.isManualRecovery,
        'unmatchedTextRows': candidate.unmatchedTextRows,
        'columns': [
          for (final column in candidate.columns)
            {
              'day': column.dayNumber,
              'weekday': column.weekday,
              'month': column.month,
              'year': column.year,
              'confirmDate': column.needsDateConfirmation,
              'observations': column.observations
                  .map((token) => token.toJson())
                  .toList(),
            },
        ],
        'rows': [
          for (final row in candidate.rows)
            {
              'label': row.label,
              'rowId': row.rowId,
              'staffId': ?row.staffId,
              if (row.staffIdReadings.isNotEmpty) 'staffIdReadings': row.staffIdReadings,
              'markers': row.markers,
              'labelNeedsReview': row.labelNeedsReview,
              'nameConflicts': row.nameConflicts
                  .map((conflict) => conflict.toJson())
                  .toList(),
              'nameEvidenceRevision': row.nameEvidenceRevision,
              'detectedLabel': row.detectedLabel,
              'confirmedName': row.confirmedName,
              'confirmedNameEvidenceRevision':
                  row.confirmedNameEvidenceRevision,
              'nameObservations': row.nameObservations
                  .map((token) => token.toJson())
                  .toList(),
              'cells': [
                for (final cell in row.cells)
                  {
                    'text': cell.text,
                    'ambiguous': cell.isAmbiguous,
                    'embeddedStaffLabel': cell.hasEmbeddedStaffLabel,
                    'multipleCodeText': cell.hasMultipleCodeText,
                    'uncertainColumn': cell.hasUncertainColumn,
                    'requiresVisualReview': cell.requiresVisualReview,
                    if (cell.visualMeaning != null)
                      'visualMeaning': cell.visualMeaning,
                    if (cell.visualFills.isNotEmpty)
                      'visualFills': [
                        for (final fill in cell.visualFills) fill.toJson(),
                      ],
                    'observations': cell.observations
                        .map((token) => token.toJson())
                        .toList(),
                    'alternatives': cell.alternatives
                        .map((alternative) => alternative.toJson())
                        .toList(),
                    'confirmedReading': cell.confirmedReading,
                    if (cell.peerReviewKey != null) 'peerReviewKey': cell.peerReviewKey,
                  },
              ],
            },
        ],
      },
  ],
};

RosterGridDetection _decodeRosterDetection(Map<String, Object?> map) =>
    RosterGridDetection([
      for (final value in _draftList(map['candidates']))
        _decodeRosterCandidate(_draftMap(value)),
    ]);

RosterGridCandidate _decodeRosterCandidate(Map<String, Object?> map) {
  final page = _draftInt(map['page']) ?? 0;
  // Older drafts retained page colours on arbitrary OCR tokens, but not
  // which cells they covered. Never infer a legend or transfer fills from
  // one token to a shift. Ask for review only on affected legacy pages.
  late final hadPageFills = _hasDraftPageFills(map, page);
  final candidate = RosterGridCandidate(
    page: page,
    headerTop: (_draftNumber(map['headerTop']) ?? 0).toDouble(),
    headerText: _draftString(map['headerText']) ?? '',
    isManualRecovery: map['manualRecovery'] == true,
    unmatchedTextRows: _draftList(map['unmatchedTextRows'])
        .whereType<String>()
        .toList(growable: false),
    columns: [
      for (final value in _draftList(map['columns']))
        _decodeRosterColumn(_draftMap(value)),
    ],
    rows: [
      for (final value in _draftList(map['rows']))
        _decodeRosterRow(_draftMap(value), page, () => hadPageFills),
    ],
  );
  return const RosterGridImportParser().normalizeRecoveredDateReviews(
    candidate,
  );
}

RosterGridColumn _decodeRosterColumn(Map<String, Object?> map) =>
    RosterGridColumn(
      dayNumber: _draftInt(map['day']) ?? 0,
      weekday: _draftInt(map['weekday']),
      month: _draftInt(map['month']),
      year: _draftInt(map['year']),
      needsDateConfirmation: map['confirmDate'] == true,
      observations: [
        for (final value in _draftList(map['observations']))
          OcrTextToken.fromJson(_draftMap(value)),
      ],
    );

bool _hasDraftPageFills(Map<String, Object?> map, int page) {
  bool hasRegion(Object? value) =>
      value is Map &&
      _draftList(value['visualRegions'])
          .any((region) => region is Map && region['page'] == page);

  bool hasFills(Object? value) =>
      hasRegion(value) ||
      (value is Map &&
          _draftList(value['corroboratingObservations']).any(hasRegion));

  bool hasEvidence(Object? value) =>
      value is Map && _draftList(value['observations']).any(hasFills);

  return _draftList(map['columns']).any(hasEvidence) ||
      _draftList(map['rows']).any(
        (row) =>
            row is Map &&
            (_draftList(row['nameObservations']).any(hasFills) ||
                _draftList(row['cells']).any(hasEvidence)),
      );
}

RosterGridRow _decodeRosterRow(
  Map<String, Object?> map,
  int page,
  bool Function() hadPageFills,
) {
  final observations = [
    for (final value in _draftList(map['nameObservations']))
      OcrTextToken.fromJson(_draftMap(value)),
  ];
  final currentRevision = rosterNameEvidenceRevision(observations);
  final confirmedName = _draftString(map['confirmedName']);
  final confirmedRevision = _draftString(map['confirmedNameEvidenceRevision']);
  final savedEvidenceRevision = _draftString(map['nameEvidenceRevision']);
  final evidenceChanged =
      savedEvidenceRevision != null &&
      savedEvidenceRevision.isNotEmpty &&
      savedEvidenceRevision != currentRevision;
  final confirmationIsCurrent =
      confirmedName != null &&
      confirmedRevision != null &&
      confirmedRevision == currentRevision;
  final detectedLabel = _draftString(map['detectedLabel']);
  final savedLabel = _draftString(map['label']) ?? '';
  final label = confirmationIsCurrent
      ? confirmedName
      : detectedLabel ?? savedLabel;
  final rawConflicts = _draftList(map['nameConflicts']);
  final readings = _draftList(map['staffIdReadings']).whereType<String>().toList();
  final id = _draftString(map['staffId']);
  return RosterGridRow(
    label: label,
    rowId: _draftString(map['rowId']) ?? '',
    staffId: evidenceChanged ||
            (readings.isNotEmpty && (!confirmationIsCurrent || id == null ||
                !isScannedStaffIdentifier(id) || !readings.contains(id) ||
                !hasSingleStaffIdPosition(observations, readings)))
        ? null
        : id,
    staffIdReadings: readings,
    labelNeedsReview:
        evidenceChanged ||
        (!confirmationIsCurrent &&
            (map['labelNeedsReview'] == true || confirmedName != null)),
    markers: [
      for (final marker in _draftList(map['markers']))
        if (marker is String) marker,
    ],
    nameObservations: observations,
    nameConflicts: evidenceChanged
        ? const []
        : [
            for (final value in rawConflicts)
              ?RosterNameConflictGroup.fromJson(value),
          ],
    nameEvidenceRevision: currentRevision,
    detectedLabel: detectedLabel ?? savedLabel,
    confirmedName: confirmationIsCurrent ? confirmedName : null,
    confirmedNameEvidenceRevision: confirmationIsCurrent
        ? confirmedRevision
        : null,
    cells: [
      for (final value in _draftList(map['cells']))
        _decodeRosterCell(_draftMap(value), page, hadPageFills),
    ],
  );
}

RosterGridCell _decodeRosterCell(
  Map<String, Object?> map,
  int page,
  bool Function() hadPageFills,
) {
  final raw = map['visualFills'];
  final fills = OcrVisualRegion.decodeList(raw);
  final meaning = _draftString(map['visualMeaning']);
  final invalidFills =
      raw != null &&
      (raw is! List ||
          fills.length != raw.length ||
          fills.any((fill) => fill.page != page));
  final review =
      map['requiresVisualReview'] == true ||
      invalidFills ||
      (map['requiresVisualReview'] is! bool && hadPageFills()) ||
      (fills.isNotEmpty && (meaning == null || meaning.trim().isEmpty)) ||
      (fills.isEmpty && meaning != null);
  return RosterGridCell(
    text: _draftString(map['text']) ?? '',
    isAmbiguous: map['ambiguous'] == true,
    hasEmbeddedStaffLabel: map['embeddedStaffLabel'] == true,
    hasMultipleCodeText: map['multipleCodeText'] == true,
    hasUncertainColumn: map['uncertainColumn'] == true,
    visualFills: invalidFills ? const [] : fills,
    visualMeaning: review ? null : meaning,
    requiresVisualReview: review,
    observations: [
      for (final value in _draftList(map['observations']))
        OcrTextToken.fromJson(_draftMap(value)),
    ],
    alternatives: [
      for (final value in _draftList(map['alternatives']))
        ?RosterReadingAlternative.fromJson(value),
    ],
    confirmedReading: _draftString(map['confirmedReading']),
    peerReviewKey: _draftString(map['peerReviewKey']),
  );
}

WorkCodeLegend _decodeLegend(Map<String, Object?> map) => WorkCodeLegend(
  id: _draftString(map['id']) ?? '',
  employer: _draftString(map['employer']) ?? '',
  code: _draftString(map['code']) ?? '',
  assignmentDetails: _draftString(map['assignmentDetails']) ?? '',
  flightIds: _draftList(map['flightIds']).whereType<String>().toList(),
  assignmentRole: map['assignmentRole'] == null
      ? null
      : AssignmentRole.fromJson(_draftMap(map['assignmentRole'])),
  timeWindows: [
    for (final value in _draftList(map['windows']))
      _decodeLegendWindow(_draftMap(value)),
  ],
  effectiveStartDate: _draftCivilDate(map['effectiveStart']),
  effectiveEndDate: _draftCivilDate(map['effectiveEnd']),
);

WorkCodeTimeWindow _decodeLegendWindow(Map<String, Object?> map) =>
    WorkCodeTimeWindow(
      startMinute: _draftInt(map['start']) ?? 0,
      endMinute: _draftInt(map['end']) ?? 0,
      endDayOffset: _draftInt(map['endDayOffset']) ?? 0,
    );

EmployeeImportChoice _decodeEmployeeChoice(Map<String, Object?> map) {
  final name = _draftString(map['name']);
  if (name == null || name.trim().isEmpty) {
    throw const FormatException('Saved employee selection is incomplete.');
  }
  return EmployeeImportChoice(
    name: name,
    identityValue: _draftString(map['identityValue']) ?? '',
    sourceRows: _draftList(map['sourceRows']).whereType<String>().toList(),
  );
}

Map<String, Object?> _encodeRosterLegendDetection(
  RosterLegendDetection value,
) => {
  'definitions': value.definitions.map(encodeReviewedLegend).toList(),
  if (value.printedDefinitions.isNotEmpty)
    'printedDefinitions': value.printedDefinitions.map(encodeReviewedLegend).toList(),
  if (value.scanDescriptions.isNotEmpty) 'scanDescriptions': value.scanDescriptions,
  'hasHeading': value.hasLegendHeading,
  'ignoredRows': value.ignoredRows,
};

Map<String, List<String>> _decodeScanDescriptions(Object? value) =>
    value == null ? {} : _draftMap(value).map((id, readings) =>
        MapEntry(id, _draftList(readings).whereType<String>().toList()));

RosterLegendDetection _decodeRosterLegendDetection(Map<String, Object?> map) =>
    RosterLegendDetection(
      scanDescriptions: _decodeScanDescriptions(map['scanDescriptions']),
      printedDefinitions: _draftList(map['printedDefinitions'])
          .map((value) => _decodeLegend(_draftMap(value)))
          .toList(),
      definitions: _draftList(map['definitions'])
          .map((value) => _decodeLegend(_draftMap(value)))
          .toList(),
      hasLegendHeading: map['hasHeading'] == true,
      ignoredRows: _draftInt(map['ignoredRows']) ?? 0,
    );

Map<String, Object?> _encodeSupervisor(SupervisorProfile profile) => {
  'id': profile.id,
  'name': profile.name,
  'type': profile.type.name,
  'phone': profile.phone,
  'notes': profile.notes,
};

SupervisorProfile _decodeSupervisor(Map<String, Object?> map) =>
    SupervisorProfile(
      id: _draftString(map['id']) ?? '',
      name: _draftString(map['name']) ?? '',
      type:
          _draftEnum(SupervisorType.values, map['type']) ??
          SupervisorType.permanent,
      phone: _draftString(map['phone']) ?? '',
      notes: _draftString(map['notes']) ?? '',
    );

Map<String, Object?> _encodePreview(ScheduleImportPreview preview) => {
  'proposals': [
    for (final proposal in preview.proposals)
      {
        'item': encodeReviewedItem(proposal.item),
        'sourceText': proposal.sourceText,
        'seriesId': proposal.studyShiftSeriesId,
        'expandedThrough': proposal.studyShiftExpandedThrough?.toString(),
      },
  ],
  'notices': [
    for (final notice in preview.notices)
      {'message': notice.message, 'uid': notice.uid},
  ],
  'coworkerLinks': [
    for (final link in preview.coworkerLinks)
      {
        'date': link.date.toString(),
        'rosterCode': link.rosterCode,
        'names': link.coworkerNames,
        'interval': link.interval == null
            ? null
            : encodeReviewedInterval(link.interval!),
      },
  ],
};

ScheduleImportPreview _decodePreview(Map<String, Object?> map) =>
    ScheduleImportPreview(
      proposals: [
        for (final value in _draftList(map['proposals']))
          _decodeProposal(_draftMap(value)),
      ],
      notices: [
        for (final value in _draftList(map['notices']))
          _decodeNotice(_draftMap(value)),
      ],
      coworkerLinks: [
        for (final value in _draftList(map['coworkerLinks']))
          _decodeCoworkerLink(_draftMap(value)),
      ],
    );

ScheduleImportProposal _decodeProposal(Map<String, Object?> map) =>
    ScheduleImportProposal(
      item: _decodeScheduleItem(map['item']),
      sourceText: _draftString(map['sourceText']) ?? '',
      studyShiftSeriesId: _draftString(map['seriesId']),
      studyShiftExpandedThrough: _draftCivilDate(map['expandedThrough']),
    );

ScheduleImportNotice _decodeNotice(Map<String, Object?> map) =>
    ScheduleImportNotice(
      _draftString(map['message']) ?? '',
      uid: _draftString(map['uid']),
    );

ScheduleImportCoworkerLink _decodeCoworkerLink(Map<String, Object?> map) {
  final date = _draftCivilDate(map['date']);
  if (date == null) {
    throw const FormatException('Saved coworker link date is invalid.');
  }
  return ScheduleImportCoworkerLink(
    date: date,
    rosterCode: _draftString(map['rosterCode']) ?? '',
    coworkerNames: _draftList(map['names']).whereType<String>().toList(),
    interval: map['interval'] == null ? null : _decodeInterval(map['interval']),
  );
}

Map<String, Object?> _draftMap(Object? value) {
  if (value is! Map || value.keys.any((key) => key is! String)) {
    throw const FormatException('Saved import draft is invalid.');
  }
  return Map<String, Object?>.from(value);
}

List<Object?> _draftList(Object? value) =>
    value is List ? value.cast<Object?>() : const [];

String? _draftString(Object? value) => value is String ? value : null;
int? _draftInt(Object? value) => value is int ? value : null;
num? _draftNumber(Object? value) => value is num ? value : null;

T? _draftEnum<T extends Enum>(List<T> values, Object? value) {
  if (value is! String) return null;
  for (final candidate in values) {
    if (candidate.name == value) return candidate;
  }
  return null;
}

CivilDate? _draftCivilDate(Object? value) {
  if (value is! String) return null;
  final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(value);
  if (match == null) return null;
  final date = CivilDate(
    int.parse(match[1]!),
    int.parse(match[2]!),
    int.parse(match[3]!),
  );
  return date.isValid ? date : null;
}

DateTime? _draftDateTime(Object? value) =>
    value is String ? DateTime.tryParse(value) : null;

class _ProposalCard extends StatelessWidget {
  const _ProposalCard({
    required this.checkTime,
    required this.row,
    required this.use24Hour,
    required this.onSelected,
    required this.onEdit,
    required this.onToggleExclusion,
    required this.onRecheck,
    required this.enabled,
  });

  final bool checkTime;
  final _ImportRow row;
  final bool use24Hour;
  final ValueChanged<bool> onSelected;
  final VoidCallback onEdit;
  final VoidCallback onToggleExclusion;
  final VoidCallback? onRecheck;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final item = row.proposal.item;
    // A dated coworker link can refer to a later week of a saved series.
    final date = (row.coworkerOnly ? row.occurrenceKey.$2 : item.startDate)
        .toDateTime();
    final localizations = MaterialLocalizations.of(context);
    final time = item.hasNoTime
        ? 'All day'
        : item.intervals
              .map((part) => formatInterval(part, use24Hour: use24Hour))
              .join(' · ');
    final category = item.kind == ScheduleKind.deadline
        ? deadlineTypeName(item.deadlineType!)
        : scheduleKindName(item.kind);
    final codeLabel = item.kind == ScheduleKind.work
        ? 'Shift code'
        : item.kind == ScheduleKind.personal
        ? 'Code'
        : 'Course code';
    final existing = row.existing;
    final changedFields = existing == null
        ? const <String>[]
        : _importedScheduleChanges(existing, item);
    final coworkersToAdd = row.coworkerOnly && row.rosterOccurrenceDate != null
        ? item.coworkers
        : row.coworkerOnly && existing != null
        ? item.coworkers
              .where(
                (name) => !existing.coworkers.any(
                  (saved) =>
                      saved.trim().toLowerCase() == name.trim().toLowerCase(),
                ),
              )
              .toSet()
              .toList(growable: false)
        : const <String>[];
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: row.included,
                  onChanged: !enabled || row.ambiguousMatch || row.requiresLinkReview
                      ? null
                      : (value) => onSelected(value ?? false),
                  title: Text(item.title),
                  subtitle: Text([
                    localizations.formatFullDate(date),
                    if (row.changesCode && !row.ambiguousMatch) 'Review change from ${row.existing!.code} to ${item.code}',
                    if (row.replacesShiftWithDayOff) 'Replace scheduled shift after confirmation',
                    if (row.revisesPlan) 'Update planned hours only',
                    if (row.requiresLinkReview) 'Assignment changed. Review the original roster again.',
                    if (checkTime) 'Check ${item.code} times',
                    time,
                    if (item.title.trim().toLowerCase() != category.toLowerCase())
                      category,
                  ].join(' · ')),
                ),
              ),
              IconButton(
                tooltip: 'Review or correct ${item.title} · ${localizations.formatMediumDate(date)}',
                constraints: const BoxConstraints.tightFor(width: 48, height: 48),
                onPressed: enabled ? onEdit : null,
                icon: const Icon(Icons.edit_outlined),
              ),
            ],
          ),
          if (onRecheck != null)
            TextButton(
              onPressed: enabled ? onRecheck : null,
              child: const Text('Review hours and coworkers'),
            ),
          if (row.blockedChange)
            TextButton.icon(
              onPressed: enabled ? onToggleExclusion : null,
              icon: Icon(row.excludedConflict ? Icons.undo : Icons.remove_circle_outline),
              label: Text(row.excludedConflict ? 'Undo exclusion' : 'Exclude this change'),
            ),
          if (row.ambiguousMatch && !row.excludedConflict)
            Padding(
              padding: const EdgeInsets.only(left: 44, bottom: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.warning_amber_rounded,
                    size: 18,
                    color: Theme.of(context).colorScheme.error,
                    semanticLabel: 'Ambiguous saved match',
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      row.changesCode
                          ? 'Review linked work before changing this assignment. The saved shift and coworkers will stay unchanged.'
                          : item.isDayOff
                          ? 'This day off conflicts with saved work. Check the original shift before making changes.'
                          : 'Ambiguous match: multiple saved events match this import. Review before adding.',
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (item.code != null)
            Padding(
              padding: const EdgeInsets.only(left: 44, bottom: 4),
              child: Text('$codeLabel: ${item.code}'),
            ),
          if (!isWorkPlaceholder(item.codeMeaning ?? ''))
            Padding(
              padding: const EdgeInsets.only(left: 44, bottom: 4),
              child: Text('Code assignment: ${item.codeMeaning}'),
            ),
          if (row.unresolvedAssociations > 0)
            const Padding(
              padding: EdgeInsets.only(left: 44, bottom: 4),
              child: Text(
                'Some assignments need a clearer roster or matching employer definitions. Uncertain rows were skipped.',
              ),
            ),
          if (row.requiresCoworkerReplacementConfirmation && row.reviewedAssociations.isNotEmpty)
            for (final prior in row.reviewedAssociations)
              if (!row.associations.any((a)=>a.workerKey==prior.workerKey))
                Padding(
                  padding: const EdgeInsets.only(left:44,bottom:4),
                  child: Text('Previous assignment · ${prior.name} (${prior.code})'),
                ),
          if (row.associations.isNotEmpty)
            ExpansionTile(
              title: const Text('Coworkers and services'),
              children: [
                for (final e in row.associations)
                  ListTile(title: Text(e.name), subtitle: Text(e.description)),
              ],
            ),
          if (!row.coworkerOnly && item.coworkers.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(left: 44, bottom: 4),
              child: Text('Coworkers: ${item.coworkers.join(', ')}'),
            ),
          if (item.location != null)
            Padding(
              padding: const EdgeInsets.only(left: 44, bottom: 4),
              child: Text('Location: ${item.location}'),
            ),
          if (item.recurrence != null)
            Padding(
              padding: const EdgeInsets.only(left: 44, bottom: 4),
              child: Text(_recurrenceDescription(context, item.recurrence!)),
            ),
          if (row.coworkerOnly && existing != null)
            Padding(
              padding: const EdgeInsets.only(left: 44, bottom: 4),
              child: ExpansionTile(
                key: ValueKey('import-coworkers-${item.id}'),
                tilePadding: EdgeInsets.zero,
                childrenPadding: const EdgeInsets.only(
                  left: 8,
                  right: 8,
                  bottom: 8,
                ),
                title: Text(
                  '${coworkersToAdd.length} ${coworkersToAdd.length == 1 ? 'coworker' : 'coworkers'} ${row.rosterOccurrenceDate == null ? 'to add' : 'in reviewed roster'}',
                ),
                subtitle: Text(
                  row.requiresCoworkerReplacementConfirmation
                      ? 'Replaces saved coworkers. Check this row to confirm removals; shift time and code stay unchanged.'
                      : 'Saved shift time and code stay unchanged.',
                ),
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        for (final name in coworkersToAdd)
                          Chip(label: Text(name)),
                      ],
                    ),
                  ),
                ],
              ),
            )
          else if (existing != null)
            Padding(
              padding: const EdgeInsets.only(left: 44, bottom: 4),
              child: Text(
                changedFields.isEmpty
                    ? 'Already saved with no schedule changes. Leave unchecked to keep it.'
                    : 'Changed since saved: ${changedFields.join(', ')}. Leave unchecked to keep the saved event.',
                style: TextStyle(
                  color: changedFields.isEmpty
                      ? Theme.of(context).colorScheme.onSurfaceVariant
                      : Theme.of(context).colorScheme.error,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

String _recurrenceDescription(
  BuildContext context,
  WeeklyRecurrence recurrence,
) {
  const weekdayNames = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  final weekdays = [
    for (var day = DateTime.monday; day <= DateTime.sunday; day++)
      if (recurrence.weekdays.contains(day)) weekdayNames[day - 1],
  ];
  final end = recurrence.until;
  final ending = end == null
      ? ''
      : ' through ${MaterialLocalizations.of(context).formatMediumDate(DateTime(end.year, end.month, end.day))}';
  final exceptions = recurrence.exceptionDates.length;
  final skipped = exceptions == 0
      ? ''
      : '; $exceptions ${exceptions == 1 ? 'date' : 'dates'} skipped';
  return 'Repeats weekly on ${weekdays.join(', ')}$ending$skipped';
}

List<String> _importedScheduleChanges(
  ScheduleItem saved,
  ScheduleItem proposed,
) {
  final changes = <String>[];
  if (saved.title != proposed.title) changes.add('title');
  if (saved.startDate.compareTo(proposed.startDate) != 0) {
    changes.add('date');
  }
  if (saved.kind != proposed.kind ||
      saved.workCategory != proposed.workCategory ||
      saved.deadlineType != proposed.deadlineType ||
      saved.allDay != proposed.allDay) {
    changes.add('category');
  }
  if (saved.intervals.length != proposed.intervals.length ||
      saved.intervals.indexed.any(
        (entry) => proposed.intervals[entry.$1] != entry.$2,
      )) {
    changes.add('time');
  }
  if (saved.timeZoneId != proposed.timeZoneId) changes.add('time zone');
  if (saved.code != proposed.code) changes.add('code');
  if (saved.employerName != proposed.employerName) changes.add('employer');
  if (saved.coworkers.length != proposed.coworkers.length ||
      saved.coworkers.indexed.any(
        (entry) =>
            entry.$1 >= proposed.coworkers.length ||
            proposed.coworkers[entry.$1] != entry.$2,
      )) {
    changes.add('coworkers');
  }
  if (saved.location != proposed.location) changes.add('location');
  if (saved.notes != proposed.notes) changes.add('notes');
  if (!_sameRecurrence(saved.recurrence, proposed.recurrence)) {
    changes.add('recurrence');
  }
  if (proposed.reminderMinutesBefore != null &&
      saved.reminderMinutesBefore != proposed.reminderMinutesBefore) {
    changes.add('reminder');
  }
  return changes;
}

bool _sameRecurrence(WeeklyRecurrence? first, WeeklyRecurrence? second) {
  if (first == null || second == null) return first == second;
  final sameUntil = first.until == null
      ? second.until == null
      : second.until != null && first.until!.compareTo(second.until!) == 0;
  return sameUntil &&
      _sameSet(first.weekdays, second.weekdays) &&
      _sameSet(first.exceptionDates, second.exceptionDates);
}

bool _sameSet<T>(Set<T> first, Set<T> second) =>
    first.length == second.length && first.containsAll(second);

class _NoticeCard extends StatelessWidget {
  const _NoticeCard({required this.message, this.error = false, this.icon});

  final String message;
  final bool error;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => Card(
    color: error ? Theme.of(context).colorScheme.errorContainer : null,
    child: ListTile(
      leading: Icon(
        icon ?? (error ? Icons.warning_amber_rounded : Icons.info_outline),
      ),
      title: Text(message),
    ),
  );
}

class _ImportProposalEditor extends StatefulWidget {
  const _ImportProposalEditor({
    required this.item,
    required this.deviceZone,
    required this.linkedDate,
    required this.use24Hour,
  });

  final ScheduleItem item;
  final String deviceZone;
  final CivilDate? linkedDate;
  final bool use24Hour;

  @override
  State<_ImportProposalEditor> createState() => _ImportProposalEditorState();
}

class _ImportProposalEditorState extends State<_ImportProposalEditor> {
  final _formKey = GlobalKey<FormState>();
  late final _title = TextEditingController(text: widget.item.title);
  late final _code = TextEditingController(text: widget.item.code ?? '');
  late final _codeMeaning = TextEditingController(
    text: widget.item.codeMeaning == null
        ? ''
        : generalizeWorkDetails(widget.item.codeMeaning!),
  );
  late final _reportingInstruction = TextEditingController(
    text: widget.item.reportingInstruction ?? '',
  );
  late final _supervisorName = TextEditingController(
    text: widget.item.supervisorName ?? '',
  );
  late final _supervisorPhone = TextEditingController(
    text: widget.item.supervisorPhone ?? '',
  );
  late final _contactName = TextEditingController(
    text: widget.item.contactName ?? '',
  );
  late final _coworkers = TextEditingController(
    text: widget.item.coworkers.join('\n'),
  );
  late final _contactPhone = TextEditingController(
    text: widget.item.contactPhone ?? '',
  );
  late final _location = TextEditingController(
    text: widget.item.location ?? '',
  );
  late final _notes = TextEditingController(text: widget.item.notes ?? '');
  late final _zone = TextEditingController(
    text: widget.item.timeZoneId ?? widget.deviceZone,
  );
  late CivilDate _date = widget.item.startDate;
  late bool _allDay =
      widget.item.allDay ||
      widget.item.workCategory?.isAllDay == true ||
      widget.item.deadlineType == DeadlineType.assignment;
  late TimeOfDay _start = widget.item.intervals.isEmpty
      ? const TimeOfDay(hour: 9, minute: 0)
      : _time(widget.item.intervals.single.startMinute);
  late TimeOfDay _end = widget.item.intervals.isEmpty
      ? const TimeOfDay(hour: 10, minute: 0)
      : _time(widget.item.intervals.single.endMinute);
  late bool _overnight =
      widget.item.intervals.isNotEmpty &&
      widget.item.intervals.single.endDayOffset == 1;
  late _ImportCategory _category = _categoryFor(widget.item);
  String? _error;

  @override
  void dispose() {
    _title.dispose();
    _code.dispose();
    _codeMeaning.dispose();
    _reportingInstruction.dispose();
    _supervisorName.dispose();
    _supervisorPhone.dispose();
    _contactName.dispose();
    _coworkers.dispose();
    _contactPhone.dispose();
    _location.dispose();
    _notes.dispose();
    _zone.dispose();
    super.dispose();
  }

  static TimeOfDay _time(int minute) =>
      TimeOfDay(hour: minute ~/ 60, minute: minute % 60);

  static _ImportCategory _categoryFor(ScheduleItem item) {
    if (item.kind == ScheduleKind.work) {
      return switch (item.workCategory!) {
        WorkCategory.shift => _ImportCategory.shift,
        WorkCategory.overtime => _ImportCategory.overtime,
        WorkCategory.callOut => _ImportCategory.callOut,
        WorkCategory.training => _ImportCategory.training,
        WorkCategory.restDay => _ImportCategory.restDay,
        WorkCategory.leave => _ImportCategory.leave,
        WorkCategory.dayOff => _ImportCategory.dayOff,
      };
    }
    if (item.kind == ScheduleKind.classSession) {
      return _ImportCategory.classSession;
    }
    if (item.kind == ScheduleKind.deadline) {
      return item.deadlineType == DeadlineType.assignment
          ? _ImportCategory.assignment
          : _ImportCategory.examination;
    }
    return _ImportCategory.personal;
  }

  List<_ImportCategory> get _categories => _allDay
      ? const [
          _ImportCategory.personal,
          _ImportCategory.assignment,
          _ImportCategory.restDay,
          _ImportCategory.leave,
          _ImportCategory.dayOff,
        ]
      : const [
          _ImportCategory.personal,
          _ImportCategory.shift,
          _ImportCategory.overtime,
          _ImportCategory.callOut,
          _ImportCategory.training,
          _ImportCategory.classSession,
          _ImportCategory.examination,
        ];

  String _categoryLabel(_ImportCategory category) => switch (category) {
    _ImportCategory.personal => 'Personal event',
    _ImportCategory.shift => 'Work shift',
    _ImportCategory.overtime => 'Overtime',
    _ImportCategory.callOut => 'Call-out',
    _ImportCategory.training => 'Training',
    _ImportCategory.classSession => 'Class',
    _ImportCategory.examination => 'Examination',
    _ImportCategory.assignment => 'Assignment',
    _ImportCategory.restDay => 'Rest day',
    _ImportCategory.leave => 'Leave',
    _ImportCategory.dayOff => 'Day off',
  };

  Future<void> _pickDate() async {
    final value = await showDatePicker(
      context: context,
      initialDate: DateTime(_date.year, _date.month, _date.day),
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (value != null) setState(() => _date = CivilDate.fromDateTime(value));
  }

  String _formatTime(TimeOfDay time) => MaterialLocalizations.of(context)
      .formatTimeOfDay(time, alwaysUse24HourFormat: widget.use24Hour);

  Future<void> _pickTime({required bool start}) async {
    final value = await showTimePicker(
      context: context,
      initialTime: start ? _start : _end,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          alwaysUse24HourFormat: widget.use24Hour,
        ),
        child: child!,
      ),
    );
    if (value != null) setState(() => start ? _start = value : _end = value);
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    final zone = _zone.text.trim();
    final resolver = CivilTimeResolver();
    final interval = _allDay
        ? null
        : EventInterval(
            startDayOffset: 0,
            startMinute: _start.hour * 60 + _start.minute,
            endDayOffset: _overnight ? 1 : 0,
            endMinute: _end.hour * 60 + _end.minute,
          );
    if (interval != null) {
      if (!interval.isValid) {
        setState(() => _error = 'Choose an end time after the start.');
        return;
      }
      for (final (day, minute) in [
        (_date, interval.startMinute),
        (_date.addDays(interval.endDayOffset), interval.endMinute),
      ]) {
        final time = resolver.resolve(day, minute, zone);
        if (time.status != CivilTimeStatus.unique) {
          setState(
            () => _error =
                'Choose a time that is valid and unambiguous in $zone.',
          );
          return;
        }
      }
    } else {
      _category = switch (_category) {
        _ImportCategory.shift ||
        _ImportCategory.overtime ||
        _ImportCategory.callOut ||
        _ImportCategory.training => _ImportCategory.restDay,
        _ImportCategory.classSession ||
        _ImportCategory.examination => _ImportCategory.assignment,
        _ => _category,
      };
    }

    final kind = switch (_category) {
      _ImportCategory.personal => ScheduleKind.personal,
      _ImportCategory.shift ||
      _ImportCategory.overtime ||
      _ImportCategory.callOut ||
      _ImportCategory.training ||
      _ImportCategory.restDay ||
      _ImportCategory.leave ||
      _ImportCategory.dayOff => ScheduleKind.work,
      _ImportCategory.classSession => ScheduleKind.classSession,
      _ImportCategory.examination ||
      _ImportCategory.assignment => ScheduleKind.deadline,
    };
    final workCategory = switch (_category) {
      _ImportCategory.shift => WorkCategory.shift,
      _ImportCategory.overtime => WorkCategory.overtime,
      _ImportCategory.callOut => WorkCategory.callOut,
      _ImportCategory.training => WorkCategory.training,
      _ImportCategory.restDay => WorkCategory.restDay,
      _ImportCategory.leave => WorkCategory.leave,
      _ImportCategory.dayOff => WorkCategory.dayOff,
      _ => null,
    };
    final deadlineType = switch (_category) {
      _ImportCategory.assignment => DeadlineType.assignment,
      _ImportCategory.examination => DeadlineType.examination,
      _ => null,
    };
    try {
      Navigator.pop(
        context,
        ScheduleItem(
          id: widget.item.id,
          kind: kind,
          title: _title.text.trim(),
          startDate: _date,
          intervals: interval == null ? const [] : [interval],
          timeZoneId: interval == null ? widget.item.timeZoneId : zone,
          code: _optional(_code.text),
          codeMeaning: kind == ScheduleKind.work
              ? _optional(_codeMeaning.text)
              : null,
          reportingInstruction: kind == ScheduleKind.work
              ? _optional(_reportingInstruction.text)
              : null,
          supervisorName: kind == ScheduleKind.work
              ? _optional(_supervisorName.text)
              : null,
          supervisorPhone: kind == ScheduleKind.work
              ? _optional(_supervisorPhone.text)
              : null,
          contactName: kind == ScheduleKind.work
              ? _optional(_contactName.text)
              : null,
          contactPhone: kind == ScheduleKind.work
              ? _optional(_contactPhone.text)
              : null,
          coworkers: kind == ScheduleKind.work
              ? _coworkers.text
                    .split(RegExp(r'[\n;]'))
                    .map((name) => name.trim())
                    .where((name) => name.isNotEmpty)
                    .toList(growable: false)
              : const [],
          location: _optional(_location.text),
          notes: _optional(_notes.text),
          recurrence: widget.item.recurrence,
          workCategory: workCategory,
          deadlineType: deadlineType,
          allDay: kind == ScheduleKind.personal && _allDay,
          importProvenance: widget.item.importProvenance,
        ),
      );
    } on Object catch (error) {
      setState(() => _error = error.toString());
    }
  }

  String? _optional(String value) => value.trim().isEmpty ? null : value.trim();

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Review event'),
    content: SizedBox(
      width: 460,
      child: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: _title,
                decoration: const InputDecoration(labelText: 'Name'),
                validator: (value) => value == null || value.trim().isEmpty
                    ? 'Enter an event name.'
                    : null,
              ),
              if (widget.item.recurrence != null)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.repeat_rounded),
                  title: const Text('Repeat pattern'),
                  subtitle: Text(
                    '${_recurrenceDescription(context, widget.item.recurrence!)}. Kept as imported.',
                  ),
                ),
              TextFormField(
                key: const ValueKey('import-event-code'),
                controller: _code,
                decoration: const InputDecoration(labelText: 'Code · optional'),
                textCapitalization: TextCapitalization.characters,
              ),
              DropdownButtonFormField<_ImportCategory>(
                initialValue: _categories.contains(_category)
                    ? _category
                    : _ImportCategory.personal,
                decoration: const InputDecoration(labelText: 'Add as'),
                items: [
                  for (final category in _categories)
                    DropdownMenuItem(
                      value: category,
                      child: Text(_categoryLabel(category)),
                    ),
                ],
                onChanged: (value) {
                  if (value != null) setState(() => _category = value);
                },
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('All day'),
                value: _allDay,
                onChanged: (value) => setState(() {
                  _allDay = value;
                  if (!_categories.contains(_category)) {
                    _category = _ImportCategory.personal;
                  }
                }),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(widget.linkedDate == null ? 'Date' : 'Roster date'),
                subtitle: Text(
                  MaterialLocalizations.of(context).formatFullDate(
                    (widget.linkedDate ?? _date).toDateTime(),
                  ),
                ),
                trailing: widget.linkedDate == null
                    ? const Icon(Icons.edit_calendar_outlined)
                    : null,
                onTap: widget.linkedDate == null ? _pickDate : null,
              ),
              if (!_allDay) ...[
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Starts'),
                  subtitle: Text(_formatTime(_start)),
                  onTap: () => _pickTime(start: true),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Ends'),
                  subtitle: Text(_formatTime(_end)),
                  onTap: () => _pickTime(start: false),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Ends the next day'),
                  value: _overnight,
                  onChanged: (value) => setState(() => _overnight = value),
                ),
                TextFormField(
                  controller: _zone,
                  decoration: const InputDecoration(labelText: 'Time zone'),
                  autocorrect: false,
                  validator: (value) => value == null || value.trim().isEmpty
                      ? 'Choose a time zone.'
                      : null,
                ),
              ],
              TextFormField(
                controller: _location,
                decoration: const InputDecoration(
                  labelText: 'Location · optional',
                ),
              ),
              if (_category == _ImportCategory.shift ||
                  _category == _ImportCategory.overtime ||
                  _category == _ImportCategory.training ||
                  _category == _ImportCategory.restDay ||
                  _category == _ImportCategory.leave ||
                  _category == _ImportCategory.dayOff) ...[
                TextFormField(
                  key: const ValueKey('import-code-meaning'),
                  controller: _codeMeaning,
                  decoration: const InputDecoration(
                    labelText: 'Work details · optional',
                    helperText:
                        'Use only the meaning confirmed by your source.',
                  ),
                  maxLines: 2,
                  maxLength: 2000,
                ),
                TextFormField(
                  key: const ValueKey('import-reporting-instruction'),
                  controller: _reportingInstruction,
                  decoration: const InputDecoration(
                    labelText: 'Reporting instructions · optional',
                  ),
                  maxLines: 2,
                  maxLength: 2000,
                ),
                TextFormField(
                  key: const ValueKey('import-supervisor-name'),
                  controller: _supervisorName,
                  decoration: const InputDecoration(
                    labelText: 'Supervisor · optional',
                  ),
                  maxLength: 512,
                ),
                TextFormField(
                  key: const ValueKey('import-supervisor-phone'),
                  controller: _supervisorPhone,
                  decoration: const InputDecoration(
                    labelText: 'Supervisor phone · optional',
                  ),
                  keyboardType: TextInputType.phone,
                  maxLength: 256,
                ),
                TextFormField(
                  key: const ValueKey('import-contact-name'),
                  controller: _contactName,
                  decoration: const InputDecoration(
                    labelText: 'Shift contact · optional',
                  ),
                  maxLength: 512,
                ),
                TextFormField(
                  key: const ValueKey('import-contact-phone'),
                  controller: _contactPhone,
                  decoration: const InputDecoration(
                    labelText: 'Contact phone · optional',
                  ),
                  keyboardType: TextInputType.phone,
                  maxLength: 256,
                ),
                TextFormField(
                  key: const ValueKey('import-coworkers'),
                  controller: _coworkers,
                  decoration: const InputDecoration(
                    labelText: 'Coworkers · optional',
                    hintText: 'One name per line',
                    helperText: 'Matching roster rows are added automatically.',
                    alignLabelWithHint: true,
                  ),
                  minLines: 2,
                  maxLines: 4,
                  maxLength: 6000,
                ),
              ],
              TextFormField(
                controller: _notes,
                decoration: const InputDecoration(
                  labelText: 'Notes · optional',
                ),
                minLines: 2,
                maxLines: 4,
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton.icon(
        onPressed: _save,
        icon: const Icon(Icons.check_rounded),
        label: const Text('Save review'),
      ),
    ],
  );
}

String _decodeCsv(List<int> bytes) {
  try {
    return utf8.decode(bytes, allowMalformed: false);
  } on FormatException {
    throw const FormatException(
      'Couldn’t read the text in this CSV. Save the spreadsheet as CSV UTF-8 or Excel (.xlsx), then choose it again.',
    );
  }
}

String _friendlyError(Object error) => error is FormatException
    ? error.message.toString()
    : error is PlatformException && error.code == 'ocr_layout_limit'
    ? 'Too much layout information to verify. Choose a smaller file or export the table as XLSX.'
    : error is PlatformException && error.code == 'ocr_failed'
    ? 'Could not read the document on this device. Try the original PDF or spreadsheet.'
    : 'Could not prepare the import. Check the file and try again.';
