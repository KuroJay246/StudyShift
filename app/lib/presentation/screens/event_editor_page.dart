import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../application/dependencies.dart';
import '../../domain/academic_term.dart';
import '../../domain/civil_time_resolver.dart';
import '../../domain/schedule.dart';
import '../../domain/planner_personalization.dart';
import '../../domain/supervisor_profile.dart';
import '../../domain/work_code_legend.dart';
import '../../domain/work_overtime.dart' show callOutOvertimeMultiplier;
import '../../domain/work_occurrence_coworkers.dart';
import '../../domain/work_details_text.dart';
import '../../data/preferences_repository.dart';
import '../../platform/local_reminders.dart';
import '../../platform/widget_launch_destination.dart';
import '../schedule_format.dart';
import '../widgets/roster_team.dart';
import '../study_terminology.dart';
import '../design/studyshift_spacing.dart';
import '../app_theme.dart';
import 'work_code_legend_page.dart';

class EventEditorPage extends ConsumerStatefulWidget {
  const EventEditorPage({
    super.key,
    required this.kind,
    this.existing,
    this.initialDate,
    this.initialTitle,
    this.initialStartMinute,
    this.initialEndMinute,
    this.initialDeadlineType,
    this.initialWorkCategory,
  });
  final ScheduleKind kind;
  final ScheduleItem? existing;
  final CivilDate? initialDate;
  final String? initialTitle;
  final int? initialStartMinute;
  final int? initialEndMinute;
  final DeadlineType? initialDeadlineType;
  final WorkCategory? initialWorkCategory;
  @override
  ConsumerState<EventEditorPage> createState() => _EventEditorPageState();
}

enum _LeaveEditor { keep, save, discard }

class _EventEditorPageState extends ConsumerState<EventEditorPage> {
  final _formKey = GlobalKey<FormState>();
  late final _title = TextEditingController(
    text: widget.existing?.title ?? widget.initialTitle ?? '',
  );
  late final _code = TextEditingController(text: widget.existing?.code ?? '');
  late final _employer = TextEditingController(
    text: widget.existing?.employerName ?? '',
  );
  late final _department = TextEditingController(
    text: widget.existing?.departmentName ?? '',
  );
  late final _jobRole = TextEditingController(
    text: widget.existing?.jobRole ?? '',
  );
  late final _codeMeaning = TextEditingController(
    text: widget.existing?.codeMeaning == null
        ? ''
        : generalizeWorkDetails(widget.existing!.codeMeaning!),
  );
  late final _location = TextEditingController(
    text: widget.existing?.location ?? '',
  );
  late final _notes = TextEditingController(text: widget.existing?.notes ?? '');
  late final _reportingInstruction = TextEditingController(
    text: widget.existing?.reportingInstruction ?? '',
  );
  late final _supervisorName = TextEditingController(
    text: widget.existing?.supervisorName ?? '',
  );
  late final _supervisorPhone = TextEditingController(
    text: widget.existing?.supervisorPhone ?? '',
  );
  late final _contactName = TextEditingController(
    text: widget.existing?.contactName ?? '',
  );
  late final _coworkers = TextEditingController(
    text: widget.existing?.coworkers.join('\n') ?? '',
  );
  late final _contactPhone = TextEditingController(
    text: widget.existing?.contactPhone ?? '',
  );
  late final _timeZone = TextEditingController(
    text: widget.existing?.timeZoneId ?? '',
  );
  late CivilDate _date =
      widget.existing?.startDate ??
      widget.initialDate ??
      CivilDate.fromDateTime(DateTime.now());
  late final List<TimeOfDay> _starts = widget.existing == null
      ? [
          _timeFromMinute(
            widget.initialStartMinute ??
                _minute(_defaultStartTime(widget.kind)),
          ),
        ]
      : [
          for (final i in widget.existing!.intervals)
            TimeOfDay(hour: i.startMinute ~/ 60, minute: i.startMinute % 60),
        ];
  late final List<TimeOfDay> _ends = widget.existing == null
      ? [
          _timeFromMinute(
            widget.initialEndMinute ?? _minute(_defaultEndTime(widget.kind)),
          ),
        ]
      : [
          for (final i in widget.existing!.intervals)
            TimeOfDay(hour: i.endMinute ~/ 60, minute: i.endMinute % 60),
        ];
  late WorkCategory _workCategory =
      widget.existing?.workCategory ??
      widget.initialWorkCategory ??
      WorkCategory.shift;
  late DeadlineType _deadlineType =
      widget.existing?.deadlineType ??
      widget.initialDeadlineType ??
      DeadlineType.assignment;
  late final Set<int> _weekdays = {...?widget.existing?.recurrence?.weekdays};
  String? _academicTermId;
  CivilDate? _until;
  bool _repeat = false;
  bool _allDay = false;
  int? _reminderMinutesBefore;
  bool _saving = false;
  bool _closeAfterSave = false;
  String? _reminderNotice;
  late final _eventId =
      widget.existing?.id ?? 'evt-${DateTime.now().microsecondsSinceEpoch}';
  late final _fields = [
    _title,
    _code,
    _employer,
    _department,
    _jobRole,
    _codeMeaning,
    _location,
    _notes,
    _reportingInstruction,
    _supervisorName,
    _supervisorPhone,
    _contactName,
    _contactPhone,
    _coworkers,
    _timeZone,
  ];
  late final _fieldChanges = Listenable.merge(_fields);
  late final Map<TextEditingController, String> _originalText;
  late final List<Object?> _originalOptions;
  String? _originalTerm;

  List<Object?> get _options => [
    _date,
    _endDayOffset,
    _starts.length,
    ..._starts,
    ..._ends,
    _workCategory,
    _deadlineType,
    _until,
    _repeat,
    _allDay,
    _reminderMinutesBefore,
    _fold,
    ...(_weekdays.toList()..sort()),
  ];

  bool get _dirty =>
      _fields.any((field) => field.text != _originalText[field]) ||
      _academicTermId != _originalTerm ||
      !listEquals(_options, _originalOptions);

  // A late profile or device lookup must neither replace typed text nor
  // trigger a discard warning for an untouched form.
  void _suggest(TextEditingController field, String value) {
    if (field.text.isNotEmpty || field.text != _originalText[field]) return;
    _originalText[field] = value;
    field.text = value;
  }

  bool _didSuggestDeviceZone = false;
  bool _didApplyWorkProfileDefaults = false;
  bool _didApplyCourseDefault = false;
  bool _didApplyTermDefault = false;
  bool _meaningManuallyEdited = false;
  bool _timeManuallyEdited = false;
  bool _manualCodeEntry = false;
  CivilTimeFoldChoice? _fold;
  String? _error;
  String? _selectedLegendId;
  int _endDayOffset = 0;
  bool _endDateManuallyEdited = false;

  bool get _hasNoTime =>
      (widget.kind == ScheduleKind.work && _workCategory.isAllDay) ||
      (widget.kind == ScheduleKind.deadline &&
          _deadlineType == DeadlineType.assignment) ||
      (widget.kind == ScheduleKind.personal && _allDay);

  @override
  void initState() {
    super.initState();
    _repeat = widget.existing?.recurrence != null;
    _academicTermId = widget.existing?.academicTermId;
    _meaningManuallyEdited = (widget.existing?.codeMeaning ?? '').isNotEmpty;
    _until = widget.existing?.recurrence?.until;
    _allDay = widget.existing?.allDay ?? false;
    _reminderMinutesBefore = widget.existing?.reminderMinutesBefore;
    _endDayOffset = widget.existing?.intervals.isNotEmpty == true
        ? widget.existing!.intervals.last.endDayOffset
        : (!_hasNoTime && _minute(_ends.last) <= _minute(_starts.last))
        ? 1
        : 0;
    _originalText = {for (final field in _fields) field: field.text};
    _originalOptions = _options;
    _originalTerm = _academicTermId;
  }

  @override
  void dispose() {
    _title.dispose();
    _code.dispose();
    _employer.dispose();
    _department.dispose();
    _jobRole.dispose();
    _codeMeaning.dispose();
    _location.dispose();
    _notes.dispose();
    _reportingInstruction.dispose();
    _supervisorName.dispose();
    _supervisorPhone.dispose();
    _contactName.dispose();
    _coworkers.dispose();
    _contactPhone.dispose();
    _timeZone.dispose();
    super.dispose();
  }

  // Dated roster links belong to one occurrence. Keep them separate from
  // editable names so an edit cannot promote them to the whole series.
  Widget _callOutTeam(
    List<WorkOccurrenceCoworkers> links,
    List<SupervisorProfile> profiles,
    bool use24Hour,
  ) {
    final saved = widget.existing!;
    if (_repeat ||
        saved.recurrence != null ||
        saved.startDate != _date ||
        saved.intervals.isEmpty ||
        saved.intervals.length != _starts.length ||
        saved.intervals.length != _ends.length) {
      return const SizedBox.shrink();
    }
    for (var i = 0; i < _starts.length; i++) {
      final interval = saved.intervals[i];
      final offset = i == _ends.length - 1
          ? _endDayOffset
          : _minute(_ends[i]) <= _minute(_starts[i]) ? 1 : 0;
      if (interval.startDayOffset != 0 ||
          interval.startMinute != _minute(_starts[i]) ||
          interval.endMinute != _minute(_ends[i]) ||
          interval.endDayOffset != offset) {
        return const SizedBox.shrink();
      }
    }
    String key(String? value) => value?.trim().toLowerCase() ?? '';
    final employer = key(saved.employerName);
    final code = key(saved.code);
    if (employer.isEmpty || code.isEmpty) return const SizedBox.shrink();
    final matching = links.where(
      (link) => link.shiftItemId == saved.id &&
          link.occurrenceDate == _date &&
          key(link.employerName) == employer &&
          key(link.rosterCode) == code,
    ).singleOrNull;
    if (matching == null || matching.coworkers.isEmpty) {
      return const SizedBox.shrink();
    }
    final team = RosterTeam.forShift(saved, _date, matching);
    if (team.isEmpty) return const SizedBox.shrink();
    final names = team.names;
    // Ambiguous names stay unlabelled even if the profiles share a role.
    final roles = <String, SupervisorType?>{};
    for (final profile in profiles) {
      final normalized = normalizeSupervisorName(profile.name);
      if (normalized.isEmpty) continue;
      roles[normalized] = roles.containsKey(normalized) ? null : profile.type;
    }
    String label(String name) {
      final type = roles[normalizeSupervisorName(name)];
      if (type == null) return name;
      final role = type == SupervisorType.acting
          ? 'Acting supervisor'
          : 'Permanent supervisor';
      return '$name · $role';
    }

    return ListenableBuilder(
      listenable: Listenable.merge([_code, _employer, _timeZone]),
      builder: (context, child) {
        if (key(_code.text) != code ||
            key(_employer.text) != employer ||
            _timeZone.text.trim() != saved.timeZoneId) {
          return const SizedBox.shrink();
        }
        return ExpansionTile(
          key: const ValueKey('call-out-roster-team'),
          tilePadding: EdgeInsets.zero,
          title: Text(
            team.assignments.isEmpty
                ? 'On this roster (${names.length})'
                : team.summary,
          ),
          children: [
            for (final a in team.assignments)
              RosterAssignmentRow(a, use24Hour: use24Hour),
            for (final name in names)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(label(name)),
              ),
          ],
        );
      },
    );
  }

  List<WorkCodeLegend> _eligibleLegends(List<WorkCodeLegend> legends) {
    if (_workCategory != WorkCategory.callOut) return legends;
    return legends
        .where((entry) => nonTimedRosterCategory(entry) == null)
        .toList(growable: false);
  }

  void _applyLegendSuggestion(List<WorkCodeLegend> legends) {
    final employer = _employer.text.trim().toLowerCase();
    final code = _code.text.trim().toLowerCase();
    if (code.isEmpty) return;
    final matches = legends
        .where(
          (entry) =>
              entry.code.trim().toLowerCase() == code && entry.appliesOn(_date),
        )
        .toList();
    WorkCodeLegend? suggestion;
    if (employer.isEmpty) {
      if (matches.length == 1 && matches.single.employer.isEmpty) {
        suggestion = matches.single;
      }
    } else {
      final eligible = matches.where((entry) {
        final entryEmployer = entry.employer.trim().toLowerCase();
        return entryEmployer == employer || entryEmployer.isEmpty;
      });
      final exactEmployer = eligible
          .where((entry) => entry.employer.trim().isNotEmpty)
          .toList();
      final bestMatches = exactEmployer.isNotEmpty
          ? exactEmployer
          : eligible.toList();
      // Never guess between overlapping seasonal definitions. The selector
      // presents each applicable variant so the user can choose explicitly.
      if (bestMatches.length == 1) suggestion = bestMatches.single;
    }
    if (suggestion == null) return;
    setState(() => _applyLegendEntry(suggestion!));
  }

  void _applyLegendEntry(WorkCodeLegend legend) {
    if (!_meaningManuallyEdited) {
      final assignment = generalizeWorkDetails(legend.assignmentDetails.trim());
      final flights = legend.flightIds
          .map((flight) => flight.trim())
          .where((flight) => flight.isNotEmpty)
          .toSet()
          .toList();
      final details = [
        if (assignment.isNotEmpty) assignment,
        if (flights.isNotEmpty) 'References: ${flights.join(', ')}',
      ].join('\n');
      if (details.isNotEmpty) _codeMeaning.text = details;
    }
    final windows = legend.timeWindows;
    if (!_timeManuallyEdited && windows.isNotEmpty && windows.length <= 2) {
      _starts
        ..clear()
        ..addAll(
          windows.map(
            (window) => TimeOfDay(
              hour: window.startMinute ~/ 60,
              minute: window.startMinute % 60,
            ),
          ),
        );
      _ends
        ..clear()
        ..addAll(
          windows.map(
            (window) => TimeOfDay(
              hour: window.endMinute ~/ 60,
              minute: window.endMinute % 60,
            ),
          ),
        );
      _endDayOffset = windows.last.endDayOffset;
      _endDateManuallyEdited = false;
    }
  }

  WorkCodeLegend? _legendForCode(List<WorkCodeLegend> legends) {
    if (_selectedLegendId != null) {
      for (final legend in legends) {
        if (legend.id == _selectedLegendId && legend.appliesOn(_date)) {
          return legend;
        }
      }
    }
    final code = _code.text.trim().toLowerCase();
    if (code.isEmpty) return null;
    final employer = _employer.text.trim().toLowerCase();
    final matches = legends.where((legend) {
      if (legend.code.trim().toLowerCase() != code) return false;
      if (!legend.appliesOn(_date)) return false;
      final entryEmployer = legend.employer.trim().toLowerCase();
      return employer.isEmpty
          ? legends
                    .where(
                      (item) =>
                          item.code.trim().toLowerCase() == code &&
                          item.appliesOn(_date),
                    )
                    .length ==
                1
          : entryEmployer == employer || entryEmployer.isEmpty;
    }).toList();
    if (matches.length != 1) return null;
    return matches.single;
  }

  List<WorkCodeLegend> _legendOptions(List<WorkCodeLegend> legends) {
    final employer = _employer.text.trim().toLowerCase();
    return legends.where((legend) {
      if (!legend.appliesOn(_date)) return false;
      final entryEmployer = legend.employer.trim().toLowerCase();
      return employer.isEmpty ||
          entryEmployer.isEmpty ||
          entryEmployer == employer;
    }).toList();
  }

  String _legendLabel(WorkCodeLegend legend, bool use24Hour) {
    final employer = legend.employer.trim();
    final timeWindows = legend.timeWindows;
    final time = timeWindows.isEmpty
        ? ''
        : ' · ${timeWindows.map((window) => '${formatMinute(window.startMinute, use24Hour: use24Hour)}–${formatMinute(window.endMinute, use24Hour: use24Hour)}${window.endDayOffset > 0 ? ' (+${window.endDayOffset} day)' : ''}').join(' / ')}';
    final start = legend.effectiveStartDate;
    final end = legend.effectiveEndDate;
    final dateRange = start == null && end == null
        ? ''
        : ' · ${start == null ? 'Any start' : _shortLegendDate(start)}–${end == null ? 'Any end' : _shortLegendDate(end)}';
    final assignment = generalizeWorkDetails(legend.assignmentDetails.trim());
    final flights = legend.flightIds
        .map((flight) => flight.trim())
        .where((flight) => flight.isNotEmpty)
        .toSet()
        .toList();
    final detailLabels = [
      if (assignment.isNotEmpty) assignment,
      if (flights.isNotEmpty) 'References: ${flights.join(', ')}',
    ];
    final assignmentLabel = detailLabels.isEmpty
        ? ''
        : ' · ${detailLabels.join(' · ')}';
    return '${employer.isEmpty ? '' : '$employer · '}${legend.code}$time$dateRange$assignmentLabel';
  }

  String _shortLegendDate(CivilDate date) =>
      '${date.month}/${date.day}/${date.year}';

  Future<void> _pickDate() async {
    final term = _selectedAcademicTerm(
      ref.read(academicTermsProvider).asData?.value ?? const [],
    );
    final first = term == null
        ? DateTime(2000)
        : DateTime(
            term.startDate.year,
            term.startDate.month,
            term.startDate.day,
          );
    final endDate = _date.addDays(_endDayOffset);
    final last = term == null
        ? DateTime(2100, 12, 31)
        : endDate.compareTo(term.endDate) > 0
        ? DateTime(endDate.year, endDate.month, endDate.day)
        : DateTime(term.endDate.year, term.endDate.month, term.endDate.day);
    final initial = DateTime(_date.year, _date.month, _date.day);
    FocusManager.instance.primaryFocus?.unfocus();
    final picked = await showDatePicker(
      context: context,
      initialDate: initial.isBefore(first)
          ? first
          : initial.isAfter(last)
          ? last
          : initial,
      firstDate: first,
      lastDate: last,
    );
    if (picked != null) {
      setState(() {
        final nextDate = CivilDate.fromDateTime(picked);
        if (_endDateManuallyEdited) {
          final selectedEnd = _date.addDays(_endDayOffset);
          _endDayOffset =
              DateTime.utc(selectedEnd.year, selectedEnd.month, selectedEnd.day)
                  .difference(
                    DateTime.utc(nextDate.year, nextDate.month, nextDate.day),
                  )
                  .inDays;
        }
        _date = nextDate;
        _selectedLegendId = null;
      });
      _applyLegendSuggestion(
        _eligibleLegends(ref.read(workCodeLegendsProvider).asData?.value ?? const []),
      );
    }
  }

  Future<void> _pickEndDate() async {
    final endDate = _date.addDays(_endDayOffset);
    final term = _selectedAcademicTerm(
      ref.read(academicTermsProvider).asData?.value ?? const [],
    );
    final termEnd = term?.endDate;
    final last = termEnd != null && termEnd.compareTo(_date) >= 0
        ? DateTime(termEnd.year, termEnd.month, termEnd.day)
        : DateTime(2100, 12, 31);
    FocusManager.instance.primaryFocus?.unfocus();
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime(endDate.year, endDate.month, endDate.day),
      firstDate: DateTime(_date.year, _date.month, _date.day),
      lastDate: last,
    );
    if (picked == null) return;
    final selected = CivilDate.fromDateTime(picked);
    setState(() {
      _endDayOffset = DateTime.utc(
        selected.year,
        selected.month,
        selected.day,
      ).difference(DateTime.utc(_date.year, _date.month, _date.day)).inDays;
      _endDateManuallyEdited = true;
    });
  }

  Future<void> _pickUntil() async {
    final term = _selectedAcademicTerm(
      ref.read(academicTermsProvider).asData?.value ?? const [],
    );
    final selectedEnd = _until;
    final initial = selectedEnd != null && selectedEnd.compareTo(_date) >= 0
        ? selectedEnd
        : _date;
    if (term != null && _date.compareTo(term.endDate) > 0) return;
    FocusManager.instance.primaryFocus?.unfocus();
    final picked = await showDatePicker(
      context: context,
      initialDate: term != null && initial.compareTo(term.endDate) > 0
          ? DateTime(term.endDate.year, term.endDate.month, term.endDate.day)
          : DateTime(initial.year, initial.month, initial.day),
      firstDate: DateTime(_date.year, _date.month, _date.day),
      lastDate: term == null
          ? DateTime(2100, 12, 31)
          : DateTime(term.endDate.year, term.endDate.month, term.endDate.day),
    );
    if (picked != null) setState(() => _until = CivilDate.fromDateTime(picked));
  }

  AcademicTerm? _selectedAcademicTerm(List<AcademicTerm> terms) {
    for (final term in terms) {
      if (term.id == _academicTermId) return term;
    }
    return null;
  }

  Future<void> _pickTime(int index, bool start) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final selected = await showTimePicker(
      context: context,
      initialTime: start ? _starts[index] : _ends[index],
    );
    if (selected != null) {
      setState(() {
        _timeManuallyEdited = true;
        (start ? _starts : _ends)[index] = selected;
        if (!_endDateManuallyEdited && index == _starts.length - 1) {
          _endDayOffset = _minute(_ends[index]) <= _minute(_starts[index])
              ? 1
              : 0;
        }
      });
    }
  }

  int _minute(TimeOfDay time) => time.hour * 60 + time.minute;

  CalendarColorCategory get _colorCategory => switch (widget.kind) {
    ScheduleKind.work =>
      _workCategory == WorkCategory.training
          ? CalendarColorCategory.training
          : CalendarColorCategory.work,
    ScheduleKind.classSession => CalendarColorCategory.school,
    ScheduleKind.deadline => CalendarColorCategory.deadline,
    ScheduleKind.personal => CalendarColorCategory.personal,
  };

  String get _colorCategoryName => switch (_colorCategory) {
    CalendarColorCategory.work => 'Work',
    CalendarColorCategory.training => 'Training',
    CalendarColorCategory.school => 'Study',
    CalendarColorCategory.deadline => 'Deadline',
    CalendarColorCategory.personal => 'Personal',
  };

  Color _currentCategoryColor(AppPreferences? preferences) {
    final stored = switch (_colorCategory) {
      CalendarColorCategory.work => preferences?.workColor,
      CalendarColorCategory.training => preferences?.trainingColor,
      CalendarColorCategory.school => preferences?.schoolColor,
      CalendarColorCategory.deadline => preferences?.deadlineColor,
      CalendarColorCategory.personal => preferences?.personalColor,
    };
    if (stored != null) return Color(stored);
    final theme = Theme.of(context);
    final palette =
        theme.extension<SchedulePalette>() ??
        (theme.brightness == Brightness.dark
                ? AppTheme.dark()
                : AppTheme.light())
            .extension<SchedulePalette>()!;
    return switch (_colorCategory) {
      CalendarColorCategory.work => palette.work,
      CalendarColorCategory.training => palette.training,
      CalendarColorCategory.school => palette.school,
      CalendarColorCategory.deadline => palette.deadline,
      CalendarColorCategory.personal => palette.personal,
    };
  }

  Future<void> _chooseCategoryColor(AppPreferences? preferences) async {
    final picked = await _showCalendarColorPicker(
      context,
      _currentCategoryColor(preferences),
    );
    if (picked == null) return;
    await ref
        .read(preferencesRepositoryProvider)
        .setCalendarColor(_colorCategory, picked.toARGB32());
    ref.invalidate(appPreferencesProvider);
  }

  Future<void> _save() async {
    if (_saving || ModalRoute.of(context)?.isCurrent == false) return;
    if (!_formKey.currentState!.validate() || (_repeat && _weekdays.isEmpty)) {
      setState(
        () => _error = _repeat && _weekdays.isEmpty
            ? 'Choose at least one weekday.'
            : null,
      );
      return;
    }
    if (_repeat && _until != null && _until!.compareTo(_date) < 0) {
      setState(
        () => _error = 'The end date must be on or after the start date.',
      );
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    late final ScheduleItem item;
    try {
      final zone = _timeZone.text.trim();
      if (zone.isEmpty) {
        throw const FormatException('Enter a time zone before saving.');
      }
      final zoneCheck = CivilTimeResolver().resolve(_date, 12 * 60, zone);
      if (zoneCheck.status == CivilTimeStatus.invalidTimeZone) {
        throw FormatException('“$zone” is not a recognized time zone.');
      }
      final intervals = <EventInterval>[];
      if (!_hasNoTime) {
        for (var i = 0; i < _starts.length; i++) {
          final start = _minute(_starts[i]), end = _minute(_ends[i]);
          final offset = i == _ends.length - 1
              ? _endDayOffset
              : end <= start
              ? 1
              : 0;
          final interval = EventInterval(
            startDayOffset: 0,
            startMinute: start,
            endDayOffset: offset,
            endMinute: end,
            startFoldChoice: _fold,
            endFoldChoice: _fold,
          );
          if (!interval.isValid) {
            throw const FormatException(
              'Each interval must have a later end time.',
            );
          }
          for (final (day, minute) in [
            (_date, start),
            (_date.addDays(offset), end),
          ]) {
            final result = CivilTimeResolver().resolve(day, minute, zone);
            if (result.status == CivilTimeStatus.nonexistent) {
              throw FormatException(
                '${formatMinute(minute, use24Hour: true)} does not exist on $day because clocks change. Choose a different time.',
              );
            }
            if (result.status == CivilTimeStatus.invalidTimeZone) {
              throw FormatException(
                'The device time zone “$zone” is not recognized.',
              );
            }
            if (result.status == CivilTimeStatus.ambiguous && _fold == null) {
              throw FormatException(
                '${formatMinute(minute, use24Hour: true)} occurs twice on $day. Choose which occurrence below.',
              );
            }
          }
          intervals.add(interval);
        }
        if (hasOverlappingIntervals(intervals)) {
          throw const FormatException(
            'Shift intervals cannot overlap. Adjust the times before saving.',
          );
        }
      }
      final recurrence = _repeat
          ? WeeklyRecurrence(
              weekdays: _weekdays,
              until: _until,
              exceptionDates:
                  widget.existing?.recurrence?.exceptionDates ?? const {},
            )
          : null;
      // Display terminology can change without rewriting an imported assignment.
      final originalMeaning = widget.existing?.codeMeaning;
      final keepOriginalMeaning = originalMeaning != null &&
          widget.existing?.code == _code.text.trim() &&
          _codeMeaning.text == generalizeWorkDetails(originalMeaning);
      item = ScheduleItem(
        id: _eventId,
        kind: widget.kind,
        title: _title.text.trim(),
        startDate: _date,
        intervals: intervals,
        isCompleted: widget.existing?.isCompleted ?? false,
        actualIntervals: widget.existing?.actualIntervals,
        timeZoneId: zone,
        code: _code.text.trim().isEmpty ? null : _code.text.trim(),
        employerName:
            widget.kind == ScheduleKind.work && _employer.text.trim().isNotEmpty
            ? _employer.text.trim()
            : null,
        departmentName:
            widget.kind == ScheduleKind.work &&
                _department.text.trim().isNotEmpty
            ? _department.text.trim()
            : null,
        jobRole:
            widget.kind == ScheduleKind.work && _jobRole.text.trim().isNotEmpty
            ? _jobRole.text.trim()
            : null,
        codeMeaning:
            widget.kind == ScheduleKind.work &&
                _codeMeaning.text.trim().isNotEmpty
            ? (keepOriginalMeaning ? originalMeaning : _codeMeaning.text.trim())
            : null,
        coworkers: widget.kind == ScheduleKind.work
            ? _coworkers.text
                  .split(RegExp(r'[\n;]'))
                  .map((name) => name.trim())
                  .where((name) => name.isNotEmpty)
                  .toList(growable: false)
            : const [],
        location: _location.text.trim().isEmpty ? null : _location.text.trim(),
        notes: _notes.text.trim().isEmpty ? null : _notes.text.trim(),
        reportingInstruction:
            widget.kind == ScheduleKind.work &&
                _reportingInstruction.text.trim().isNotEmpty
            ? _reportingInstruction.text.trim()
            : null,
        supervisorName:
            widget.kind == ScheduleKind.work &&
                _supervisorName.text.trim().isNotEmpty
            ? _supervisorName.text.trim()
            : null,
        supervisorPhone:
            widget.kind == ScheduleKind.work &&
                _supervisorPhone.text.trim().isNotEmpty
            ? _supervisorPhone.text.trim()
            : null,
        contactName:
            widget.kind == ScheduleKind.work &&
                _contactName.text.trim().isNotEmpty
            ? _contactName.text.trim()
            : null,
        contactPhone:
            widget.kind == ScheduleKind.work &&
                _contactPhone.text.trim().isNotEmpty
            ? _contactPhone.text.trim()
            : null,
        academicTermId: _academicTermId,
        recurrence: recurrence,
        workCategory: widget.kind == ScheduleKind.work ? _workCategory : null,
        deadlineType: widget.kind == ScheduleKind.deadline
            ? _deadlineType
            : null,
        allDay: widget.kind == ScheduleKind.personal && _allDay,
        importProvenance: widget.existing?.importProvenance,
        reminderMinutesBefore: _hasNoTime ? null : _reminderMinutesBefore,
      );
      await ref.read(scheduleRepositoryProvider).save(item);
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = error.toString().replaceFirst('FormatException: ', '');
          _saving = false;
        });
      }
      return;
    }

    // Drift's committed event stream drives the schedule and widget providers.
    // A failure after this point must never offer to save the event again.
    if (!mounted) return;
    if (item.reminderMinutesBefore != null) {
      try {
        final reminders = ref.read(localReminderServiceProvider);
        final repository = ref.read(scheduleRepositoryProvider);
        final permission = await reminders.requestPermissions();
        if (permission.notificationsAllowed) {
          await reminders.reconcile(await repository.getItems());
        } else {
          _reminderNotice =
              'Saved. Enable notifications to receive this reminder.';
        }
      } on Object {
        _reminderNotice = 'Saved. Check reminder setup in Settings.';
      }
    }
    if (mounted) setState(() => _closeAfterSave = true);
  }

  WidgetDestinationTap? _interruptingTap;

  Future<void> _confirmDiscard() async {
    if (_saving || ModalRoute.of(context)?.isCurrent != true) return;
    final interrupted = _interruptingTap != null;
    final choice = await showDialog<_LeaveEditor>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        actionsOverflowButtonSpacing: 4,
        title: Text(interrupted ? 'Open widget selection?' : 'Discard changes?'),
        content: Text(interrupted
            ? 'Save or discard your changes to continue, or stay here to finish editing.'
            : 'Your changes to this event have not been saved.'),
        actions: [
          TextButton(
            style: TextButton.styleFrom(minimumSize: const Size.square(48)),
            onPressed: () => Navigator.pop(dialog, _LeaveEditor.keep),
            child: const Text('Keep editing'),
          ),
          TextButton(
            style: TextButton.styleFrom(minimumSize: const Size.square(48)),
            onPressed: () => Navigator.pop(dialog, _LeaveEditor.discard),
            child: const Text('Discard'),
          ),
          if (interrupted)
            FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size.square(48)),
              onPressed: () => Navigator.pop(dialog, _LeaveEditor.save),
              child: const Text('Save and open'),
            ),
        ],
      ),
    );
    final tap = _interruptingTap;
    _interruptingTap = null;
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
    if (choice == _LeaveEditor.discard) {
      Navigator.pop(context);
    } else if (choice == _LeaveEditor.save) {
      await _save();
      if (!_closeAfterSave) tap?.cancel();
    } else {
      tap?.cancel();
    }
  }

  Future<void> _openWorkReferences() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => const WorkCodeLegendPage()),
    );
    if (!mounted) return;
    ref.invalidate(workCodeLegendsProvider);
    ref.invalidate(supervisorProfilesProvider);
  }

  @override
  Widget build(BuildContext context) {
    final route = ModalRoute.of(context);
    ref.listen(warmWidgetDestinationsProvider, (_, next) {
      next.whenData((tap) {
        if (_interruptingTap != null) {
          _interruptingTap = tap;
        } else if (!_saving && route?.isCurrent == true && _dirty) {
          _interruptingTap = tap;
          _confirmDiscard();
        }
      });
    });
    if (_closeAfterSave && route?.isCurrent == true) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_closeAfterSave || !route!.isCurrent) return;
        _closeAfterSave = false;
        final messenger = ScaffoldMessenger.maybeOf(context);
        Navigator.pop(context);
        if (_reminderNotice case final notice?) {
          messenger?.showSnackBar(SnackBar(content: Text(notice)));
        }
      });
    }
    return ListenableBuilder(
      listenable: _fieldChanges,
      builder: (_, child) => PopScope(
        canPop: !_saving && !_dirty,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && !_saving) _confirmDiscard();
        },
        child: AbsorbPointer(
          absorbing: _saving,
          child: ExcludeFocus(excluding: _saving, child: child!),
        ),
      ),
      child: _editor(context),
    );
  }

  Widget _editor(BuildContext context) {
    final preferences = ref.watch(appPreferencesProvider).value;
    final workProfile =
        preferences?.personalization.work ?? WorkProfilePreferences.defaults;
    final studyProfile =
        preferences?.personalization.study ?? StudyProfilePreferences.defaults;
    final savedCodeExists = widget.existing?.code?.trim().isNotEmpty == true;
    final showRosterCodeFields =
        workProfile.usesRosterCodes != RosterCodeUsage.no || savedCodeExists;
    if (preferences != null &&
        widget.kind == ScheduleKind.work &&
        widget.existing == null &&
        !_didApplyWorkProfileDefaults) {
      _didApplyWorkProfileDefaults = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final workplace = workProfile.workplace;
        final role = workProfile.jobTitle ?? workProfile.occupation;
        if (_employer.text.trim().isEmpty && workplace != null) {
          _suggest(_employer, workplace);
        }
        if (_jobRole.text.trim().isEmpty && role != null) {
          _suggest(_jobRole, role);
        }
      });
    }
    final courseTermLabel = studyCourseTermLabel(studyProfile.courseTerm);
    final classTermLabel = studyClassTermLabel(studyProfile.classTerm);
    final legendsAsync = ref.watch(workCodeLegendsProvider);
    final legends = _eligibleLegends(legendsAsync.asData?.value ?? const []);
    final termsAsync =
        widget.kind == ScheduleKind.classSession ||
            widget.kind == ScheduleKind.deadline
        ? ref.watch(academicTermsProvider)
        : null;
    final terms = termsAsync?.asData?.value ?? const <AcademicTerm>[];
    final isStudyEntry =
        widget.kind == ScheduleKind.classSession ||
        widget.kind == ScheduleKind.deadline;
    final newStudyEntry =
        preferences != null && isStudyEntry && widget.existing == null;
    // Course suggestions do not depend on the academic term stream.
    if (newStudyEntry &&
        widget.kind == ScheduleKind.classSession &&
        !_didApplyCourseDefault) {
      _didApplyCourseDefault = true;
      if (studyProfile.courses.length == 1) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || _title.text.trim().isNotEmpty) return;
          _suggest(_title, studyProfile.courses.single);
        });
      }
    }
    if (newStudyEntry &&
        termsAsync?.hasValue == true &&
        !_didApplyTermDefault) {
      _didApplyTermDefault = true;
      final institution = studyProfile.institution?.trim().toLowerCase();
      final matchingTerms = institution == null
          ? const <AcademicTerm>[]
          : terms
                .where(
                  (term) =>
                      term.institution.trim().toLowerCase() == institution &&
                      term.contains(_date),
                )
                .toList(growable: false);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (_academicTermId == null &&
            matchingTerms.length == 1 &&
            matchingTerms.single.contains(_date)) {
          setState(() => _originalTerm = _academicTermId = matchingTerms.single.id);
        }
      });
    }
    final selectedTerm = _selectedAcademicTerm(terms);
    final studyProfileContext = [studyProfile.institution, studyProfile.program]
        .whereType<String>()
        .map((value) => value.trim())
        .where((value) => value.isNotEmpty)
        .join(' · ');
    final supervisorsAsync = widget.kind == ScheduleKind.work
        ? ref.watch(supervisorProfilesProvider)
        : null;
    final supervisors =
        supervisorsAsync?.asData?.value ?? const <SupervisorProfile>[];
    final showCallOutTeam = widget.kind == ScheduleKind.work &&
        _workCategory == WorkCategory.callOut && widget.existing != null;
    final rosterLinks = showCallOutTeam
        ? ref.watch(workOccurrenceCoworkersProvider).asData?.value
        : null;
    final selectedSupervisor = supervisors
        .where(
          (profile) =>
              profile.name.trim().toLowerCase() ==
              _supervisorName.text.trim().toLowerCase(),
        )
        .singleOrNull;
    final deviceZone = ref.watch(deviceTimeZoneIdProvider).asData?.value;
    if (!_didSuggestDeviceZone &&
        widget.existing == null &&
        deviceZone != null) {
      _suggest(_timeZone, deviceZone);
      _didSuggestDeviceZone = true;
    }
    final loc = MaterialLocalizations.of(context);
    final title = widget.existing == null
        ? 'Add ${widget.kind == ScheduleKind.deadline
              ? deadlineTypeName(_deadlineType).toLowerCase()
              : widget.kind == ScheduleKind.work
              ? workCategoryName(_workCategory).toLowerCase()
              : widget.kind == ScheduleKind.classSession
              ? classTermLabel.toLowerCase()
              : 'event'}'
        : widget.kind == ScheduleKind.work
        ? 'Edit ${workCategoryName(_workCategory).toLowerCase()}'
        : widget.kind == ScheduleKind.classSession
        ? 'Edit ${classTermLabel.toLowerCase()}'
        : 'Edit ${scheduleKindName(widget.kind).toLowerCase()}';
    final eventTitleLabel = switch (widget.kind) {
      ScheduleKind.work => switch (_workCategory) {
        WorkCategory.shift => 'Shift title',
        WorkCategory.training => 'Training title',
        WorkCategory.restDay => 'Rest day title',
        WorkCategory.leave => 'Leave title',
        WorkCategory.dayOff => 'Day off title',
        WorkCategory.overtime => 'Overtime title',
        WorkCategory.callOut => 'Shift title',
      },
      ScheduleKind.classSession => studyClassTitleLabel(studyProfile.classTerm),
      ScheduleKind.deadline =>
        _deadlineType == DeadlineType.assignment
            ? 'Assignment title'
            : 'Exam title',
      ScheduleKind.personal => 'Event title',
    };
    final eventTitleError = switch (widget.kind) {
      ScheduleKind.work => switch (_workCategory) {
        WorkCategory.shift => 'Enter a shift title.',
        WorkCategory.training => 'Enter a training title.',
        WorkCategory.restDay => 'Enter a title for the rest day.',
        WorkCategory.leave => 'Enter a title for this leave.',
        WorkCategory.dayOff => 'Enter a title for this day off.',
        WorkCategory.overtime => 'Enter an overtime title.',
        WorkCategory.callOut => 'Enter a shift title.',
      },
      ScheduleKind.classSession => studyClassTitleError(studyProfile.classTerm),
      ScheduleKind.deadline =>
        _deadlineType == DeadlineType.assignment
            ? 'Enter an assignment title.'
            : 'Enter an exam title.',
      ScheduleKind.personal => 'Enter an event title.',
    };
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final availableHeight =
        MediaQuery.sizeOf(context).height -
        MediaQuery.paddingOf(context).top -
        keyboard -
        StudyShiftSpacing.appBarHeight;
    // Keep room for editing when a landscape keyboard covers most of the form.
    final saveInToolbar =
        keyboard > 0 && availableHeight < 4 * kMinInteractiveDimension;
    const saveKey = ValueKey('event-save-button');
    final saveLabel = _closeAfterSave
        ? 'Saved'
        : _saving
        ? 'Saving…'
        : widget.existing == null
        ? 'Save event'
        : 'Save changes';
    final saveIcon = _saving && !_closeAfterSave
        ? const SizedBox.square(
            dimension: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : const Icon(Icons.check_rounded);
    final onSave = _saving ? null : _save;
    return Scaffold(
      appBar: AppBar(
        title: Text(title),
        actions: [
          if (saveInToolbar)
            IconButton(
              key: saveKey,
              tooltip: saveLabel,
              style: IconButton.styleFrom(minimumSize: const Size.square(48)),
              onPressed: onSave,
              icon: saveIcon,
            ),
        ],
      ),
      bottomNavigationBar: saveInToolbar
          ? null
          : SafeArea(
              top: false,
              minimum: EdgeInsets.only(bottom: keyboard),
              child: Container(
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surface,
                  border: Border(
                    top: BorderSide(
                      color: Theme.of(context).colorScheme.outlineVariant,
                    ),
                  ),
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: StudyShiftSpacing.pageMargin,
                  vertical: StudyShiftSpacing.x2,
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 52),
                  child: FilledButton.icon(
                    key: saveKey,
                    onPressed: onSave,
                    icon: saveIcon,
                    label: Text(saveLabel),
                  ),
                ),
              ),
            ),
      body: SafeArea(
        child: Form(
          key: _formKey,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(
              StudyShiftSpacing.pageMargin,
              StudyShiftSpacing.x2,
              StudyShiftSpacing.pageMargin,
              StudyShiftSpacing.x3,
            ),
            children: [
              _sectionHeading(
                'Essential details',
                widget.kind == ScheduleKind.work
                    ? Icons.work_outline_rounded
                    : widget.kind == ScheduleKind.classSession
                    ? Icons.school_outlined
                    : Icons.event_outlined,
              ),
              const SizedBox(height: 10),
              TextFormField(
                key: const ValueKey('event-title-field'),
                controller: _title,
                autofocus: false,
                decoration: InputDecoration(
                  labelText: eventTitleLabel,
                  hintText: switch (widget.kind) {
                    ScheduleKind.work =>
                      _workCategory == WorkCategory.callOut
                          ? 'e.g. Extra cover'
                          : 'e.g. Shift',
                    ScheduleKind.classSession =>
                      classTermLabel == 'Class'
                          ? 'e.g. Chemistry lecture'
                          : 'e.g. Chemistry ${classTermLabel.toLowerCase()}',
                    ScheduleKind.deadline =>
                      _deadlineType == DeadlineType.assignment
                          ? 'e.g. Research paper'
                          : 'e.g. Final examination',
                    ScheduleKind.personal => 'e.g. Appointment',
                  },
                ),
                textCapitalization: TextCapitalization.sentences,
                validator: (value) => value == null || value.trim().isEmpty
                    ? eventTitleError
                    : null,
              ),
              if (widget.existing == null &&
                  isStudyEntry &&
                  studyProfileContext.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    studyProfileContext,
                    key: const ValueKey('study-profile-context'),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              if (widget.existing == null &&
                  isStudyEntry &&
                  (studyProfile.courses.length > 1 ||
                      (widget.kind == ScheduleKind.deadline &&
                          studyProfile.courses.isNotEmpty)))
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      for (final course in studyProfile.courses)
                        ActionChip(
                          label: Text(course),
                          tooltip: 'Use $course as the title',
                          onPressed: () => setState(() => _title.text = course),
                        ),
                    ],
                  ),
                ),
              const SizedBox(height: 14),
              if (widget.kind == ScheduleKind.work)
                DropdownButtonFormField<WorkCategory>(
                  initialValue: _workCategory,
                  isExpanded: true,
                  menuMaxHeight: _dropdownMenuMaxHeight(context),
                  decoration: const InputDecoration(labelText: 'Work type'),
                  items: [
                    for (final category in WorkCategory.values)
                      if (category != WorkCategory.overtime ||
                          _workCategory == WorkCategory.overtime)
                        DropdownMenuItem(
                          value: category,
                          child: Text(workCategoryName(category)),
                        ),
                  ],
                  onChanged: (category) {
                    if (category != null) {
                      setState(() {
                        final wasAllDay = _workCategory.isAllDay;
                        _workCategory = category;
                        if (wasAllDay && !category.isAllDay) {
                          // Saved rest-day, leave, and day-off entries have no
                          // intervals. When one is converted to timed work,
                          // seed the editor's time controls before the frame
                          // reads the last interval for overnight/split rules.
                          if (_starts.isEmpty) {
                            _starts.add(_defaultStartTime(ScheduleKind.work));
                          }
                          if (_ends.isEmpty) {
                            _ends.add(_defaultEndTime(ScheduleKind.work));
                          }
                          _endDayOffset =
                              _minute(_ends.last) <= _minute(_starts.last)
                              ? 1
                              : 0;
                          _endDateManuallyEdited = false;
                        }
                      });
                    }
                  },
                ),
              if (widget.kind == ScheduleKind.work &&
                  _workCategory == WorkCategory.callOut)
                ListenableBuilder(
                  listenable: Listenable.merge([_employer, _title]),
                  builder: (context, _) {
                    final employer = preferences?.overtimeEmployerFor(
                      employer: _employer.text,
                      title: _title.text,
                    );
                    final rate = preferences?.callOutMultiplierForEmployer(employer) ??
                        callOutOvertimeMultiplier;
                    return Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        '${workRateText(rate)} from the first hour, including extra time.',
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: Theme.of(context).colorScheme.primary,
                        ),
                      ),
                    );
                  },
                ),
              if (widget.kind == ScheduleKind.deadline)
                DropdownButtonFormField<DeadlineType>(
                  initialValue: _deadlineType,
                  isExpanded: true,
                  menuMaxHeight: _dropdownMenuMaxHeight(context),
                  decoration: const InputDecoration(labelText: 'School item'),
                  items: [
                    for (final type in DeadlineType.values)
                      DropdownMenuItem(
                        value: type,
                        child: Text(deadlineTypeName(type)),
                      ),
                  ],
                  onChanged: (type) {
                    if (type != null) setState(() => _deadlineType = type);
                  },
                ),
              if (widget.kind == ScheduleKind.personal)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('All day'),
                  value: _allDay,
                  onChanged: (value) => setState(() => _allDay = value),
                ),
              const SizedBox(height: 10),
              _sectionHeading('Date and time', Icons.schedule_rounded),
              const SizedBox(height: 6),
              if (widget.kind == ScheduleKind.work && _hasNoTime)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    '${workCategoryName(_workCategory)} · all day',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ),
              if (widget.kind == ScheduleKind.deadline &&
                  _deadlineType == DeadlineType.assignment)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Text('Assignment · due this day'),
                ),
              LayoutBuilder(
                builder: (context, constraints) {
                  final startDate = _datePickerButton(
                    key: const ValueKey('event-start-date-button'),
                    valueKey: const ValueKey('event-start-date-value'),
                    label:
                        widget.kind == ScheduleKind.deadline &&
                            _deadlineType == DeadlineType.assignment
                        ? 'Due date'
                        : 'Start date',
                    date: _date,
                    onPressed: _pickDate,
                    loc: loc,
                  );
                  if (_hasNoTime) return startDate;
                  final endDate = _datePickerButton(
                    key: const ValueKey('event-end-date-button'),
                    valueKey: const ValueKey('event-end-date-value'),
                    label: 'End date',
                    date: _date.addDays(_endDayOffset),
                    onPressed: _pickEndDate,
                    loc: loc,
                  );
                  final largeText =
                      MediaQuery.textScalerOf(context).scale(14) > 17;
                  if (constraints.maxWidth < 360 || largeText) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [startDate, const SizedBox(height: 8), endDate],
                    );
                  }
                  return Row(
                    children: [
                      Expanded(child: startDate),
                      const SizedBox(width: 8),
                      Expanded(child: endDate),
                    ],
                  );
                },
              ),
              if (!_hasNoTime) ...[
                for (var i = 0; i < _starts.length; i++) ...[
                  if (i > 0) const SizedBox(height: 12),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                _starts.length == 1
                                    ? 'Time'
                                    : 'Interval ${i + 1}',
                                style: Theme.of(context).textTheme.labelLarge,
                              ),
                            ),
                            if (_starts.length > 1)
                              IconButton(
                                tooltip: 'Remove interval ${i + 1}',
                                style: IconButton.styleFrom(
                                  minimumSize: const Size.square(48),
                                ),
                                onPressed: () => setState(() {
                                  _starts.removeAt(i);
                                  _ends.removeAt(i);
                                  _endDayOffset =
                                      _minute(_ends.last) <=
                                          _minute(_starts.last)
                                      ? 1
                                      : 0;
                                  _endDateManuallyEdited = false;
                                }),
                                icon: const Icon(
                                  Icons.remove_circle_outline,
                                  size: 18,
                                ),
                              ),
                          ],
                        ),
                        LayoutBuilder(
                          builder: (context, constraints) {
                            final largeText =
                                MediaQuery.textScalerOf(context).scale(14) > 17;
                            final starts = _timePickerButton(
                              key: ValueKey('event-start-time-$i'),
                              label: 'Starts',
                              value: _starts[i].format(context),
                              onPressed: () => _pickTime(i, true),
                            );
                            final ends = _timePickerButton(
                              key: ValueKey('event-end-time-$i'),
                              label: 'Ends',
                              value: _ends[i].format(context),
                              onPressed: () => _pickTime(i, false),
                            );
                            if (constraints.maxWidth < 320 || largeText) {
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  starts,
                                  const Padding(
                                    padding: EdgeInsets.symmetric(vertical: 2),
                                    child: Icon(Icons.arrow_downward_rounded),
                                  ),
                                  ends,
                                ],
                              );
                            }
                            return Row(
                              children: [
                                Expanded(child: starts),
                                const Padding(
                                  padding: EdgeInsets.symmetric(horizontal: 4),
                                  child: Icon(
                                    Icons.arrow_forward_rounded,
                                    size: 16,
                                  ),
                                ),
                                Expanded(child: ends),
                              ],
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                ],
                if (widget.kind == ScheduleKind.work &&
                    _starts.length < 2 &&
                    _endDayOffset == 0 &&
                    _minute(_ends.last) + 60 < 1440)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: () => setState(() {
                        final nextStart = _minute(_ends.last) + 60;
                        final nextEnd = nextStart + 4 * 60;
                        _starts.add(_timeFromMinute(nextStart % 1440));
                        _ends.add(_timeFromMinute(nextEnd % 1440));
                        _endDayOffset = nextEnd >= 1440 ? 1 : 0;
                        _endDateManuallyEdited = false;
                      }),
                      icon: const Icon(Icons.add),
                      label: const Text('Add split interval'),
                    ),
                  ),
              ],
              if (!_hasNoTime) ...[
                const SizedBox(height: 10),
                DropdownButtonFormField<int?>(
                  key: const ValueKey('event-reminder-field'),
                  initialValue: _reminderMinutesBefore,
                  isExpanded: true,
                  menuMaxHeight: _dropdownMenuMaxHeight(context),
                  decoration: const InputDecoration(labelText: 'Reminder'),
                  items: [
                    for (final offset in reminderOffsets)
                      DropdownMenuItem<int?>(
                        value: offset,
                        child: Text(reminderOffsetLabel(offset)),
                      ),
                  ],
                  onChanged: (value) =>
                      setState(() => _reminderMinutesBefore = value),
                ),
              ],
              const SizedBox(height: 4),
              ListTile(
                key: const ValueKey('event-color-field'),
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  Icons.palette_outlined,
                  color: _currentCategoryColor(preferences),
                ),
                title: Text('$_colorCategoryName color'),
                subtitle: Text(
                  'Used for all ${_colorCategoryName.toLowerCase()} items',
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'Choose $_colorCategoryName color',
                      onPressed: () => _chooseCategoryColor(preferences),
                      icon: CircleAvatar(
                        radius: 12,
                        backgroundColor: _currentCategoryColor(preferences),
                      ),
                    ),
                    if (_hasCustomCategoryColor(preferences))
                      IconButton(
                        tooltip: 'Use theme default color',
                        onPressed: () async {
                          await ref
                              .read(preferencesRepositoryProvider)
                              .clearCalendarColor(_colorCategory);
                          ref.invalidate(appPreferencesProvider);
                        },
                        icon: const Icon(Icons.restart_alt_rounded),
                      ),
                  ],
                ),
              ),
              if (widget.kind == ScheduleKind.classSession ||
                  (widget.kind == ScheduleKind.work &&
                      (_workCategory != WorkCategory.callOut || _repeat))) ...[
                const SizedBox(height: 10),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Repeat weekly'),
                  subtitle: const Text('Choose the weekdays for this series.'),
                  value: _repeat,
                  onChanged: (value) => setState(() {
                    _repeat = value;
                    final term = _selectedAcademicTerm(terms);
                    if (value &&
                        term != null &&
                        (_until == null ||
                            _until!.compareTo(_date) < 0 ||
                            _until!.compareTo(term.endDate) > 0)) {
                      _until = term.endDate;
                    }
                  }),
                ),
                if (_repeat) ...[
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.event_repeat_outlined),
                    title: const Text('End date · optional'),
                    subtitle: Text(
                      _until == null
                          ? 'No end date'
                          : loc.formatMediumDate(
                              DateTime(
                                _until!.year,
                                _until!.month,
                                _until!.day,
                              ),
                            ),
                    ),
                    trailing: _until == null
                        ? const Icon(Icons.calendar_month_outlined)
                        : IconButton(
                            tooltip: 'Clear end date',
                            onPressed: () => setState(() => _until = null),
                            icon: const Icon(Icons.close_rounded),
                          ),
                    onTap: _pickUntil,
                  ),
                  Wrap(
                    spacing: 6,
                    children: [
                      for (var day = 1; day <= 7; day++)
                        FilterChip(
                          label: Text(
                            ['M', 'T', 'W', 'T', 'F', 'S', 'S'][day - 1],
                            semanticsLabel: const [
                              'Monday',
                              'Tuesday',
                              'Wednesday',
                              'Thursday',
                              'Friday',
                              'Saturday',
                              'Sunday',
                            ][day - 1],
                          ),
                          selected: _weekdays.contains(day),
                          onSelected: (selected) => setState(() {
                            selected
                                ? _weekdays.add(day)
                                : _weekdays.remove(day);
                          }),
                        ),
                    ],
                  ),
                ],
              ],
              const SizedBox(height: 10),
              if (widget.kind == ScheduleKind.work) ...[
                const SizedBox(height: 12),
                ExpansionTile(
                  key: const ValueKey('work-details-section'),
                  title: const Text('Work details'),
                  subtitle: Text(
                    showRosterCodeFields
                        ? 'Workplace, team, roster code and location'
                        : 'Workplace, team and location',
                  ),
                  tilePadding: EdgeInsets.zero,
                  childrenPadding: const EdgeInsets.only(bottom: 12),
                  children: [
                    TextFormField(
                      key: const ValueKey('work-employer-field'),
                      controller: _employer,
                      decoration: const InputDecoration(
                        labelText: 'Workplace · optional',
                      ),
                      textCapitalization: TextCapitalization.words,
                      onChanged: (_) {
                        _selectedLegendId = null;
                        _applyLegendSuggestion(legends);
                      },
                    ),
                    const SizedBox(height: 8),
                    TextFormField(
                      key: const ValueKey('work-department-field'),
                      controller: _department,
                      decoration: const InputDecoration(
                        labelText: 'Department or team · optional',
                        counterText: '',
                      ),
                      textCapitalization: TextCapitalization.words,
                      maxLength: 512,
                    ),
                    const SizedBox(height: 8),
                    TextFormField(
                      key: const ValueKey('work-role-field'),
                      controller: _jobRole,
                      decoration: const InputDecoration(
                        labelText: 'Role · optional',
                        counterText: '',
                      ),
                      textCapitalization: TextCapitalization.words,
                      maxLength: 512,
                    ),
                    const SizedBox(height: 8),
                    if (!showRosterCodeFields) ...[
                      const SizedBox.shrink(),
                    ] else if (legendsAsync.isLoading)
                      _referenceStatus('Loading saved shift codes…')
                    else if (legendsAsync.hasError)
                      TextButton.icon(
                        onPressed: () =>
                            ref.invalidate(workCodeLegendsProvider),
                        icon: const Icon(Icons.refresh_rounded),
                        label: const Text('Could not load shift codes · Retry'),
                      )
                    else if (legends.isNotEmpty)
                      DropdownButtonFormField<String?>(
                        key: const ValueKey('work-code-legend-selector'),
                        initialValue: _legendForCode(legends)?.id,
                        isExpanded: true,
                        menuMaxHeight: _dropdownMenuMaxHeight(context),
                        decoration: _workCategory == WorkCategory.callOut
                            ? const InputDecoration(labelText: 'Shift code (optional)')
                            : const InputDecoration(
                                labelText: 'Choose a saved shift code',
                                helperText: 'Selecting a code fills its usual time and duties. You can still edit them.',
                                helperMaxLines: 2,
                              ),
                        items: [
                          const DropdownMenuItem<String?>(
                            value: null,
                            child: Text('Choose a code'),
                          ),
                          for (final legend in _legendOptions(legends))
                            DropdownMenuItem<String?>(
                              value: legend.id,
                              child: Text(
                                _legendLabel(
                                  legend,
                                  preferences?.use24HourTime ?? false,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: (id) {
                          if (id == null) {
                            setState(() {
                              _selectedLegendId = null;
                              _manualCodeEntry = true;
                            });
                            return;
                          }
                          WorkCodeLegend? selected;
                          for (final legend in legends) {
                            if (legend.id == id) {
                              selected = legend;
                              break;
                            }
                          }
                          if (selected == null) return;
                          setState(() {
                            _selectedLegendId = id;
                            _manualCodeEntry = false;
                            if (_employer.text.trim().isEmpty &&
                                selected!.employer.isNotEmpty) {
                              _employer.text = selected.employer;
                            }
                            // A time-only code must not inherit duties or
                            // references from a different assignment.
                            if (_code.text.trim().isNotEmpty &&
                                _code.text.trim().toUpperCase() !=
                                    selected!.code.trim().toUpperCase()) {
                              _codeMeaning.clear();
                            }
                            _code.text = selected!.code;
                            _meaningManuallyEdited = false;
                            _timeManuallyEdited = false;
                            _applyLegendEntry(selected);
                          });
                        },
                      ),
                    if (showRosterCodeFields &&
                        legends.isNotEmpty &&
                        !_manualCodeEntry)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          key: const ValueKey('manual-roster-code-toggle'),
                          onPressed: () => setState(() {
                            _manualCodeEntry = true;
                            _selectedLegendId = null;
                          }),
                          icon: const Icon(Icons.edit_outlined),
                          label: const Text('Enter code manually'),
                        ),
                      ),
                    if (showRosterCodeFields &&
                        (legends.isEmpty || _manualCodeEntry) &&
                        !legendsAsync.isLoading)
                      TextFormField(
                        key: const ValueKey('work-code-field'),
                        controller: _code,
                        decoration: const InputDecoration(
                          labelText: 'Roster code · optional',
                          hintText: 'Enter a code not saved in Shift Legend',
                        ),
                        textCapitalization: TextCapitalization.characters,
                        onChanged: (_) {
                          _selectedLegendId = null;
                          _applyLegendSuggestion(legends);
                        },
                      ),
                    if (showRosterCodeFields &&
                        legends.isEmpty &&
                        !legendsAsync.isLoading &&
                        !legendsAsync.hasError)
                      TextButton.icon(
                        key: const ValueKey('manage-roster-references'),
                        onPressed: _openWorkReferences,
                        icon: const Icon(Icons.menu_book_outlined),
                        label: const Text('Set up shift codes'),
                      ),
                    if (showRosterCodeFields &&
                        _workCategory != WorkCategory.callOut &&
                        _code.text.isNotEmpty &&
                        _legendForCode(legends) == null)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: InputDecorator(
                          key: const ValueKey('work-code-legacy-value'),
                          decoration: const InputDecoration(
                            labelText: 'Saved roster code',
                            helperText: 'This existing code is preserved. Add it to Shift code legend to select it for new shifts.',
                            helperMaxLines: 3,
                          ),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Text(_code.text),
                          ),
                        ),
                      ),
                    const SizedBox(height: 12),
                    TextFormField(
                      key: const ValueKey('work-location-field'),
                      controller: _location,
                      decoration: const InputDecoration(
                        labelText: 'Location · optional',
                      ),
                      textCapitalization: TextCapitalization.words,
                    ),
                    const SizedBox(height: 8),
                    TextFormField(
                      key: const ValueKey('work-code-assignment-field'),
                      controller: _codeMeaning,
                      decoration: const InputDecoration(
                        labelText: 'Work details · optional',
                        hintText: 'Tasks or assignments covered by this code',
                        alignLabelWithHint: true,
                        counterText: '',
                      ),
                      textCapitalization: TextCapitalization.sentences,
                      maxLength: 2000,
                      minLines: 1,
                      maxLines: 3,
                      onChanged: (_) => _meaningManuallyEdited = true,
                    ),
                  ],
                ),
              ],

              ExpansionTile(
                key: const ValueKey('additional-details-section'),
                title: const Text('Additional details'),
                subtitle: Text(switch (widget.kind) {
                  ScheduleKind.work => 'Notes, supervisor and shift contacts',
                  ScheduleKind.classSession || ScheduleKind.deadline =>
                    '$courseTermLabel details, location and notes',
                  ScheduleKind.personal => 'Location and notes',
                }),
                tilePadding: EdgeInsets.zero,
                childrenPadding: const EdgeInsets.only(bottom: 12),
                children: [
                  if (widget.kind == ScheduleKind.classSession ||
                      widget.kind == ScheduleKind.deadline) ...[
                    TextFormField(
                      key: const ValueKey('event-code-field'),
                      controller: _code,
                      decoration: InputDecoration(
                        labelText: '$courseTermLabel code · optional',
                      ),
                      textCapitalization: TextCapitalization.characters,
                    ),
                    const SizedBox(height: 12),
                    if (termsAsync!.hasValue)
                      DropdownButtonFormField<String?>(
                        key: const ValueKey('academic-term-field'),
                        initialValue: _academicTermId,
                        isExpanded: true,
                        menuMaxHeight: _dropdownMenuMaxHeight(context),
                        decoration: InputDecoration(
                          labelText: 'Academic term · optional',
                          helperText: selectedTerm == null
                              ? 'Link this study event to an institution and semester.'
                              : 'Dates are limited to ${selectedTerm.name}.',
                          helperMaxLines: 2,
                        ),
                        items: [
                          const DropdownMenuItem<String?>(
                            value: null,
                            child: Text('No term'),
                          ),
                          for (final term in terms)
                            DropdownMenuItem<String?>(
                              value: term.id,
                              child: Text(
                                '${term.institution} · ${term.name}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: (value) => setState(() {
                          _academicTermId = value;
                          final term = _selectedAcademicTerm(terms);
                          if (term != null) {
                            if (_date.compareTo(term.startDate) < 0) {
                              _date = term.startDate;
                            } else if (_date.compareTo(term.endDate) > 0) {
                              _date = term.endDate;
                            }
                            if (_repeat &&
                                (_until == null ||
                                    _until!.compareTo(_date) < 0 ||
                                    _until!.compareTo(term.endDate) > 0)) {
                              _until = term.endDate;
                            }
                          }
                        }),
                      )
                    else if (termsAsync.hasError)
                      TextButton.icon(
                        onPressed: () => ref.invalidate(academicTermsProvider),
                        icon: const Icon(Icons.refresh_rounded),
                        label: const Text(
                          'Academic terms could not be loaded. Retry',
                        ),
                      )
                    else
                      const LinearProgressIndicator(),
                    const SizedBox(height: 12),
                  ],
                  if (widget.kind != ScheduleKind.work) ...[
                    TextFormField(
                      key: const ValueKey('personal-location-field'),
                      controller: _location,
                      decoration: const InputDecoration(
                        labelText: 'Location · optional',
                      ),
                      textCapitalization: TextCapitalization.words,
                    ),
                    const SizedBox(height: 12),
                  ],
                  TextFormField(
                    key: const ValueKey('event-notes-field'),
                    controller: _notes,
                    decoration: const InputDecoration(
                      labelText: 'Notes · optional',
                    ),
                    minLines: 2,
                    maxLines: 5,
                    textCapitalization: TextCapitalization.sentences,
                  ),
                  if (widget.kind == ScheduleKind.work) ...[
                    const SizedBox(height: 14),
                    TextFormField(
                      controller: _reportingInstruction,
                      decoration: const InputDecoration(
                        labelText: 'Reporting instructions · optional',
                        hintText: 'e.g. Where and when to report',
                        alignLabelWithHint: true,
                      ),
                      textCapitalization: TextCapitalization.sentences,
                      minLines: 2,
                      maxLines: 4,
                      maxLength: 2000,
                    ),
                    const SizedBox(height: 8),
                    if (rosterLinks != null && rosterLinks.isNotEmpty)
                      _callOutTeam(
                        rosterLinks,
                        supervisors,
                        preferenceUses24Hour(preferences, context),
                      ),
                    if (supervisorsAsync?.isLoading == true)
                      _referenceStatus('Loading saved supervisors…')
                    else if (supervisorsAsync?.hasError == true)
                      TextButton.icon(
                        onPressed: () =>
                            ref.invalidate(supervisorProfilesProvider),
                        icon: const Icon(Icons.refresh_rounded),
                        label: const Text('Could not load supervisors · Retry'),
                      )
                    else if (supervisors.isNotEmpty)
                      DropdownButtonFormField<String?>(
                        key: const ValueKey('saved-supervisor-selector'),
                        initialValue: selectedSupervisor?.id,
                        isExpanded: true,
                        menuMaxHeight: _dropdownMenuMaxHeight(context),
                        decoration: InputDecoration(
                          labelText: 'Supervisor · optional',
                          helperText:
                              selectedSupervisor == null &&
                                  _supervisorName.text.trim().isNotEmpty
                              ? 'Saved name: ${_supervisorName.text}. Choose a listed supervisor to change it.'
                              : 'Choose a saved supervisor; their phone is filled in below.',
                          helperMaxLines: 3,
                        ),
                        items: [
                          const DropdownMenuItem<String?>(
                            value: null,
                            child: Text('Choose a supervisor'),
                          ),
                          for (final profile in supervisors)
                            DropdownMenuItem<String?>(
                              value: profile.id,
                              child: Text(
                                '${profile.name} · ${profile.type == SupervisorType.acting ? 'Acting' : 'Permanent'}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: (id) {
                          if (id == null) return;
                          final profile = supervisors
                              .where((entry) => entry.id == id)
                              .firstOrNull;
                          if (profile == null) return;
                          setState(() {
                            _supervisorName.text = profile.name;
                            _supervisorPhone.text = profile.phone;
                          });
                        },
                      ),
                    if (supervisors.isEmpty &&
                        supervisorsAsync?.isLoading != true &&
                        supervisorsAsync?.hasError != true)
                      TextButton.icon(
                        onPressed: _openWorkReferences,
                        icon: const Icon(Icons.people_outline_rounded),
                        label: const Text('Set up supervisor list'),
                      ),
                    const SizedBox(height: 16),
                    if (supervisors.isEmpty &&
                        supervisorsAsync?.isLoading != true) ...[
                      TextFormField(
                        key: const ValueKey('supervisor-name-field'),
                        controller: _supervisorName,
                        decoration: const InputDecoration(
                          labelText: 'Supervisor · optional',
                        ),
                        textCapitalization: TextCapitalization.words,
                        maxLength: 512,
                      ),
                      const SizedBox(height: 12),
                    ],
                    TextFormField(
                      key: const ValueKey('supervisor-phone-field'),
                      controller: _supervisorPhone,
                      decoration: const InputDecoration(
                        labelText: 'Supervisor phone · optional',
                      ),
                      keyboardType: TextInputType.phone,
                      maxLength: 256,
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _contactName,
                      decoration: const InputDecoration(
                        labelText: 'Shift contact · optional',
                      ),
                      textCapitalization: TextCapitalization.words,
                      maxLength: 512,
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _contactPhone,
                      decoration: const InputDecoration(
                        labelText: 'Contact phone · optional',
                      ),
                      keyboardType: TextInputType.phone,
                      maxLength: 256,
                    ),
                    const SizedBox(height: 12),
                    ExpansionTile(
                      key: const ValueKey('coworkers-expansion'),
                      tilePadding: EdgeInsets.zero,
                      title: const Text('Coworkers · optional'),
                      subtitle: Text(
                        _coworkers.text.isEmpty
                            ? 'Roster import fills names that share this shift and date.'
                            : '${_coworkers.text.split(RegExp(r'[\n;]')).where((name) => name.trim().isNotEmpty).length} names on this shift',
                      ),
                      children: [
                        TextFormField(
                          key: const ValueKey('coworkers-field'),
                          controller: _coworkers,
                          decoration: const InputDecoration(
                            hintText: 'One name per line',
                            helperText: 'Roster imports fill this list from matching shifts.',
                            alignLabelWithHint: true,
                          ),
                          textCapitalization: TextCapitalization.words,
                          minLines: 2,
                          maxLines: 5,
                          maxLength: 6000,
                        ),
                      ],
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 8),
              ExpansionTile(
                key: const ValueKey('advanced-details-section'),
                initiallyExpanded:
                    deviceZone == null ||
                    (widget.existing?.timeZoneId == null &&
                        widget.existing != null),
                title: const Text('Advanced'),
                subtitle: const Text('Time zone and clock changes'),
                tilePadding: EdgeInsets.zero,
                childrenPadding: const EdgeInsets.only(bottom: 12),
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Time zone',
                        style: Theme.of(context).textTheme.labelLarge,
                      ),
                      const SizedBox(height: 8),
                      Semantics(
                        label: 'Time zone',
                        child: TextFormField(
                          key: const ValueKey('event-time-zone-field'),
                          controller: _timeZone,
                          decoration: InputDecoration(
                            hintText: deviceZone ?? 'e.g. America/Barbados',
                            helperText:
                                widget.existing?.timeZoneId == null &&
                                    widget.existing != null
                                ? 'This older event needs a time zone before you save it.'
                                : 'Normally this is set automatically from your device.',
                            helperMaxLines: 2,
                          ),
                          keyboardType: TextInputType.url,
                          autocorrect: false,
                          validator: (value) =>
                              value == null || value.trim().isEmpty
                              ? 'Enter a time zone.'
                              : null,
                        ),
                      ),
                    ],
                  ),
                  if (widget.existing?.timeZoneId == null &&
                      widget.existing != null &&
                      deviceZone != null)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: () =>
                            setState(() => _timeZone.text = deviceZone),
                        icon: const Icon(Icons.my_location_outlined),
                        label: Text('Use device time zone: $deviceZone'),
                      ),
                    ),
                  if (!_hasNoTime)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: DropdownButtonFormField<CivilTimeFoldChoice?>(
                        initialValue: _fold,
                        isExpanded: true,
                        menuMaxHeight: _dropdownMenuMaxHeight(context),
                        decoration: const InputDecoration(
                          labelText: 'If the clock time repeats',
                          helperText:
                              'Usually leave this set to ask only if needed.',
                          helperMaxLines: 2,
                        ),
                        items: const [
                          DropdownMenuItem(
                            value: null,
                            child: Text('Ask me if needed'),
                          ),
                          DropdownMenuItem(
                            value: CivilTimeFoldChoice.earlier,
                            child: Text('Use the earlier time'),
                          ),
                          DropdownMenuItem(
                            value: CivilTimeFoldChoice.later,
                            child: Text('Use the later time'),
                          ),
                        ],
                        onChanged: (value) => setState(() => _fold = value),
                      ),
                    ),
                ],
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  double _dropdownMenuMaxHeight(BuildContext context) {
    final mediaQuery = MediaQuery.of(context);
    final availableHeight =
        mediaQuery.size.height - mediaQuery.viewInsets.bottom;
    return (availableHeight * .56).clamp(0.0, 360.0).toDouble();
  }

  Widget _sectionHeading(String label, IconData icon) => Padding(
    padding: const EdgeInsets.only(top: 8, bottom: 4),
    child: Row(
      children: [
        Icon(icon, size: 19, color: Theme.of(context).colorScheme.primary),
        const SizedBox(width: 10),
        Expanded(
          child: Text(label, style: Theme.of(context).textTheme.titleMedium),
        ),
      ],
    ),
  );

  ButtonStyle _pickerStyle() {
    final theme = Theme.of(context);
    return OutlinedButton.styleFrom(
      alignment: AlignmentDirectional.centerStart,
      backgroundColor:
          theme.inputDecorationTheme.fillColor ??
          theme.colorScheme.surfaceContainerLow,
      minimumSize: const Size.fromHeight(StudyShiftSpacing.inputHeight),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    );
  }

  Widget _datePickerButton({
    required Key key,
    required Key valueKey,
    required String label,
    required CivilDate date,
    required VoidCallback onPressed,
    required MaterialLocalizations loc,
  }) => OutlinedButton(
    key: key,
    onPressed: onPressed,
    style: _pickerStyle(),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: Theme.of(context).textTheme.labelSmall),
        const SizedBox(height: 2),
        Text(
          key: valueKey,
          loc.formatMediumDate(DateTime(date.year, date.month, date.day)),
          maxLines: 2,
          style: Theme.of(context).textTheme.labelLarge,
        ),
      ],
    ),
  );

  Widget _referenceStatus(String message) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Row(
      children: [
        const SizedBox.square(
          dimension: 16,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
        const SizedBox(width: 10),
        Expanded(child: Text(message)),
      ],
    ),
  );

  Widget _timePickerButton({
    required Key key,
    required String label,
    required String value,
    required VoidCallback onPressed,
  }) => OutlinedButton(
    key: key,
    onPressed: onPressed,
    style: _pickerStyle(),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: Theme.of(context).textTheme.labelSmall),
        const SizedBox(height: 1),
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.titleSmall,
        ),
      ],
    ),
  );

  bool _hasCustomCategoryColor(AppPreferences? preferences) =>
      switch (_colorCategory) {
        CalendarColorCategory.work => preferences?.workColor != null,
        CalendarColorCategory.training => preferences?.trainingColor != null,
        CalendarColorCategory.school => preferences?.schoolColor != null,
        CalendarColorCategory.deadline => preferences?.deadlineColor != null,
        CalendarColorCategory.personal => preferences?.personalColor != null,
      };
}

TimeOfDay _defaultStartTime(ScheduleKind kind) => switch (kind) {
  ScheduleKind.work => const TimeOfDay(hour: 9, minute: 0),
  ScheduleKind.classSession => const TimeOfDay(hour: 10, minute: 0),
  ScheduleKind.deadline => const TimeOfDay(hour: 9, minute: 0),
  ScheduleKind.personal => const TimeOfDay(hour: 9, minute: 0),
};

TimeOfDay _defaultEndTime(ScheduleKind kind) => switch (kind) {
  ScheduleKind.work => const TimeOfDay(hour: 17, minute: 0),
  ScheduleKind.classSession => const TimeOfDay(hour: 11, minute: 30),
  ScheduleKind.deadline => const TimeOfDay(hour: 11, minute: 0),
  ScheduleKind.personal => const TimeOfDay(hour: 10, minute: 0),
};

TimeOfDay _timeFromMinute(int minute) =>
    TimeOfDay(hour: (minute ~/ 60) % 24, minute: minute % 60);

Future<Color?> _showCalendarColorPicker(BuildContext context, Color initial) {
  const colors = <({String name, Color color})>[
    (name: 'Blue', color: Color(0xFF2563EB)),
    (name: 'Teal', color: Color(0xFF0F9D8A)),
    (name: 'Violet', color: Color(0xFF7C4DFF)),
    (name: 'Amber', color: Color(0xFFF59E0B)),
    (name: 'Red', color: Color(0xFFEF4444)),
    (name: 'Green', color: Color(0xFF16A34A)),
    (name: 'Pink', color: Color(0xFFEC4899)),
    (name: 'Orange', color: Color(0xFFEA580C)),
    (name: 'Indigo', color: Color(0xFF4F46E5)),
    (name: 'Cyan', color: Color(0xFF0891B2)),
    (name: 'Rose', color: Color(0xFFE11D48)),
    (name: 'Slate', color: Color(0xFF64748B)),
  ];
  final choices = [
    if (!colors.any((choice) => choice.color.toARGB32() == initial.toARGB32()))
      (name: 'Current', color: initial),
    ...colors,
  ];
  return showDialog<Color>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Choose a calendar color'),
      content: SizedBox(
        width: 320,
        height: (choices.length / 2).ceil() * 48,
        child: LayoutBuilder(
          builder: (context, constraints) {
            Widget buildColor(BuildContext context, int index) {
              final choice = choices[index];
              final selected = choice.color.toARGB32() == initial.toARGB32();
              void select() => Navigator.pop(context, choice.color);
              return Semantics(
                button: true,
                selected: selected,
                label: '${choice.name} calendar color',
                onTap: select,
                excludeSemantics: true,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: InkWell(
                    key: ValueKey(
                      'calendar-color-${choice.name.toLowerCase()}',
                    ),
                    borderRadius: BorderRadius.circular(12),
                    onTap: select,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Row(
                        children: [
                          CircleAvatar(
                            radius: 12,
                            backgroundColor: choice.color,
                            child: selected
                                ? Icon(
                                    Icons.check_rounded,
                                    size: 16,
                                    color: choice.color.computeLuminance() > .45
                                        ? Colors.black
                                        : Colors.white,
                                  )
                                : null,
                          ),
                          const SizedBox(width: 10),
                          Expanded(child: Text(choice.name)),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            }

            // Give longer names a whole row and allow the text to wrap.
            if (constraints.maxWidth < 280 ||
                MediaQuery.textScalerOf(context).scale(14) > 17) {
              return ListView.builder(
                itemCount: choices.length,
                itemBuilder: buildColor,
              );
            }
            return GridView.builder(
              itemCount: choices.length,
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                mainAxisExtent: 48,
                crossAxisSpacing: 8,
              ),
              itemBuilder: buildColor,
            );
          },
        ),
      ),
    ),
  );
}
